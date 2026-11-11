import { readFile, stat } from 'node:fs/promises';
import { pathToFileURL } from 'node:url';
import * as alphaTab from '@coderline/alphatab';
import { playbackProjection } from './guitar_pro.mjs';

const pageWidth = 1600;
const pageHeight = 2264;
const pageMargin = 32;
const maxPages = 64;
const maxScoreBytes = 32 * 1024 * 1024;
const maxEncodedBytes = 40 * 1024 * 1024;
const modes = new Set(['standard', 'tablature', 'combined']);

let skiaSetup;

function skia() {
  skiaSetup ??= (async () => {
    const backend = await import('@coderline/alphaskia');
    const musicFont = await readFile(new URL(
      './node_modules/@coderline/alphatab/dist/font/Bravura.otf',
      import.meta.url,
    ));
    const fontData = musicFont.buffer.slice(musicFont.byteOffset, musicFont.byteOffset + musicFont.byteLength);
    alphaTab.Environment.enableAlphaSkia(fontData, backend);
    return backend;
  })();
  return skiaSetup;
}

function hasTab(staff) {
  return !staff.isPercussion && staff.tuning.length > 0 && staff.bars.some(bar =>
    bar.voices.some(voice => voice.beats.some(beat =>
      beat.notes.some(note => note.isStringed && note.fret >= 0))));
}

function collectPages(layouts) {
  const pages = [];
  let current;
  for (const layout of layouts) {
    const bottom = Math.ceil(layout.y + layout.height) + pageMargin;
    if (!current || bottom - current.top > pageHeight) {
      current = { top: Math.max(0, Math.floor(layout.y) - pageMargin), bottom, layouts: [] };
      pages.push(current);
    }
    current.layouts.push(layout);
    current.bottom = bottom;
  }
  if (pages.length === 0) throw new Error('没有可显示的谱面。');
  if (pages.length > maxPages) throw new Error(`谱例超过 ${maxPages} 页，请选择较短的谱例。`);
  return pages;
}

function playbackAnchors(renderer, pages, projection, trackIndex) {
  const { attacks } = projection.tracks[trackIndex];
  if (attacks.length > 100000) return [];
  const anchors = [];
  let previousBeat;
  let previousMeasure;
  for (const { position, beat, measure } of attacks) {
    // A simile or ornament can score attacks without separate engraved notes.
    if (beat.voice.bar.masterBar !== measure.bar ||
        (beat === previousBeat && measure === previousMeasure)) return [];
    previousBeat = beat;
    previousMeasure = measure;
    const beatBounds = renderer.boundsLookup?.findBeat(beat);
    if (!beatBounds) return [];
    const bounds = beatBounds.barBounds.masterBarBounds.visualBounds;
    const page = pages.findIndex(page => bounds.y >= page.top && bounds.y < page.bottom);
    if (page < 0) return [];
    const top = bounds.y - pages[page].top;
    const offset = position.subtract(projection.origin);
    anchors.push({
      position: Number(offset.numerator) / Number(offset.denominator),
      page,
      x: beatBounds.onNotesX,
      top,
      bottom: top + bounds.h,
    });
  }
  return anchors;
}

function renderPages(score, trackIndex, settings, backend, projection) {
  const renderer = new alphaTab.rendering.ScoreRenderer(settings);
  renderer.width = pageWidth;
  const layouts = [];
  let width;
  let error;
  let currentCanvas;
  let currentTop;
  renderer.error.on(failure => { error = failure; });
  renderer.partialLayoutFinished.on(layout => {
    if (layout.width > 0 && layout.height > 0) layouts.push(layout);
  });
  renderer.renderFinished.on(layout => { width = Math.ceil(layout.totalWidth); });
  renderer.partialRenderFinished.on(chunk => {
    const image = chunk.renderResult;
    try {
      currentCanvas.drawImage(image, chunk.x, chunk.y - currentTop, chunk.width, chunk.height);
    } finally {
      image[Symbol.dispose]();
    }
  });

  try {
    renderer.renderScore(score, [trackIndex]);
    if (error) throw error;
    if (!Number.isInteger(width) || width <= 0 || width > 4096) throw new Error('谱面宽度超出可渲染范围。');

    const layoutPages = collectPages(layouts);
    const anchors = projection && playbackAnchors(renderer, layoutPages, projection, trackIndex);
    let bytes = 0;
    const pages = layoutPages.map(page => {
      const height = page.bottom - page.top;
      if (height > 4096) throw new Error('单行谱面过高。');
      const canvas = new backend.AlphaSkiaCanvas();
      currentCanvas = canvas;
      currentTop = page.top;
      try {
        canvas.beginRender(width, height);
        canvas.color = backend.AlphaSkiaCanvas.rgbaToColor(255, 255, 255, 255);
        canvas.fillRect(0, 0, width, height);
        for (const layout of page.layouts) renderer.renderResult(layout.id);
        if (error) throw error;
        const image = canvas.endRender();
        try {
          const encoded = image.toPng();
          if (!encoded) throw new Error('无法编码谱面预览。');
          const png = Buffer.from(encoded).toString('base64');
          bytes += png.length;
          if (bytes > maxEncodedBytes) throw new Error('谱面预览过大，请选择较短的谱例。');
          return { width, height, png };
        } finally {
          image[Symbol.dispose]();
        }
      } finally {
        currentCanvas = undefined;
        canvas[Symbol.dispose]();
      }
    });
    return { pages, anchors };
  } finally {
    renderer.destroy();
  }
}

export async function renderScoreFile(file, trackIndex = 0, mode = 'combined', playback = false) {
  if (!modes.has(mode)) throw new Error('未知的谱面显示方式。');
  if ((await stat(file)).size > maxScoreBytes) throw new Error('谱例文件过大。');
  const settings = new alphaTab.Settings();
  settings.core.logLevel = alphaTab.LogLevel.None;
  const score = alphaTab.importer.ScoreLoader.loadScoreFromBytes(await readFile(file), settings);
  const track = score.tracks[trackIndex];
  if (!track) throw new Error('找不到要显示的轨道。');
  const projection = playback ? playbackProjection(score, settings) : undefined;
  const tracks = score.tracks.map((track, index) => ({
    index,
    name: track.name || `Track ${index + 1}`,
    hasTab: track.staves.some(hasTab),
  }));
  const actualMode = tracks[trackIndex].hasTab ? mode : 'standard';
  for (const staff of track.staves) {
    const stringed = hasTab(staff);
    staff.showStandardNotation = actualMode !== 'tablature';
    staff.showTablature = actualMode !== 'standard' && stringed;
    if (staff.showStandardNotation && stringed) {
      staff.standardNotationLineCount = alphaTab.model.Staff.DefaultStandardNotationLineCount;
    }
    staff.showSlash = false;
    staff.showNumbered = false;
  }

  settings.core.engine = 'skia';
  settings.core.enableLazyLoading = true;
  settings.display.scale = 1.6;
  if (playback) settings.display.systemPaddingBottom = 22;
  const backend = await skia();
  const { pages, anchors } = renderPages(score, trackIndex, settings, backend, projection);
  return { title: score.title ?? '', tracks, pages, actualMode, anchors };
}

if (process.argv[1] && pathToFileURL(process.argv[1]).href === import.meta.url) {
  try {
    const [, , file, trackIndex, mode, playback] = process.argv;
    if (!file) throw new Error('请提供谱例文件。');
    const index = trackIndex === undefined ? 0 : Number(trackIndex);
    if (!Number.isSafeInteger(index) || index < 0) throw new Error('轨道编号无效。');
    process.stdout.write(JSON.stringify(await renderScoreFile(file, index, mode, playback === 'playback')));
  } catch (error) {
    process.stderr.write(`${error instanceof Error ? error.message : String(error)}\n`);
    process.exitCode = 1;
  }
}
