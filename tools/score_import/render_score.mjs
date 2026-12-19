import { readFile, stat, writeFile } from 'node:fs/promises';
import { join } from 'node:path';
import { pathToFileURL } from 'node:url';
import * as alphaTab from '@coderline/alphatab';
import { playbackProjection } from './guitar_pro.mjs';

const pageWidth = 1600;
const pageHeight = 2264;
const pageMargin = 32;
const maxPages = 64;
const maxScoreBytes = 32 * 1024 * 1024;
const maxEncodedBytes = 40 * 1024 * 1024;
const maxPreparedBytes = 512 * 1024 * 1024;
const modes = new Set(['standard', 'tablature', 'combined']);

let musicGlyphs;

function loadMusicGlyphs() {
  return musicGlyphs ??= readFile(new URL(
    './node_modules/@coderline/alphatab/dist/font/Bravura.svg',
    import.meta.url,
  ), 'utf8').then(font => {
    const units = Number(font.match(/units-per-em="(\d+)"/)?.[1]);
    const defaultAdvance = Number(font.match(/<font\b[^>]*horiz-adv-x="(\d+)"/)?.[1]);
    const glyphs = new Map();
    for (const [tag, unicode] of font.matchAll(/<glyph\b[^>]*unicode="([^"]+)"[^>]*>/g)) {
      const hex = /^&#x([\da-f]+);$/i.exec(unicode);
      const code = hex ? parseInt(hex[1], 16) : unicode.codePointAt(0);
      if (!hex && unicode.length !== 1) continue;
      glyphs.set(code, {
        advance: Number(tag.match(/\bhoriz-adv-x="([^"]+)"/)?.[1] ?? defaultAdvance),
        path: tag.match(/\bd="([^"]*)"/)?.[1].replace(/\s+/g, ' '),
      });
    }
    if (!units || !defaultAdvance || !glyphs.size) throw new Error('无法读取 Bravura 乐谱字形。');
    return { units, glyphs };
  });
}

function svgChunk(source, { units, glyphs }, fontSize, definitions) {
  // alphaTab's SVG backend emits music glyphs as font-dependent private-use
  // characters. Embed their outlines so the same page works in Flutter and browsers.
  return source.slice(source.indexOf('>') + 1, -'</svg>'.length).replace(
    /<g transform="(translate\([^"]+\))" class="at" ><text([^>]*)>([^<]*)<\/text><\/g>/g,
    (_, transform, attributes, text) => {
      const scale = fontSize * Number(attributes.match(/font-size: ([\d.e+-]+)%/)?.[1] ?? 100) / (100 * units);
      const fill = attributes.match(/ fill="([^"]+)"/)?.[1] ?? '#000000';
      const symbols = Array.from(text.matchAll(/&#(\d+);/g), ([, code]) => {
        const glyph = glyphs.get(Number(code));
        if (!glyph) throw new Error(`找不到乐谱字形 ${code}。`);
        return { code, ...glyph };
      });
      let x = attributes.includes('text-anchor="middle"')
        ? -symbols.reduce((width, glyph) => width + glyph.advance, 0) / 2
        : 0;
      const paths = [];
      for (const { code, path, advance } of symbols) {
        if (path) {
          definitions.set(code, path);
          paths.push(`<use href="#glyph-${code}" x="${x}"/>`);
        }
        x += advance;
      }
      return `<g transform="${transform} scale(${scale} ${-scale})" fill="${fill}">${paths.join('')}</g>`;
    },
  ).replace(
    / style='stroke: none; font:(?:(bold) )?(?:(italic) )?([\d.]+)px ([\s\S]*?); (?:dominant-baseline: (\w+))?'/g,
    (_, weight, style, size, family, baseline) => {
      const fonts = family.replace(/["']/g, '').replace(/&/g, '&amp;').replace(/</g, '&lt;');
      return ` font-size="${size}" font-family="${fonts}"` +
        (weight ? ` font-weight="${weight}"` : '') +
        (style ? ` font-style="${style}"` : '') +
        (baseline ? ` dominant-baseline="${baseline}"` : '');
    },
  );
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

function playbackAnchors(renderer, barPages, projection, trackIndex) {
  const { attacks } = projection.tracks[trackIndex];
  if (attacks.length > 100000) return [];
  const anchors = [];
  const seenBeats = new Map();
  for (const { position, beat, measure } of attacks) {
    // A simile or ornament can score attacks without separate engraved notes.
    if (beat.voice.bar.masterBar !== measure.bar) continue;
    let beats = seenBeats.get(measure);
    if (!beats) {
      beats = new Set();
      seenBeats.set(measure, beats);
    }
    if (beats.has(beat)) continue;
    beats.add(beat);
    const beatBounds = renderer.boundsLookup?.findBeat(beat);
    if (!beatBounds) continue;
    const bar = beatBounds.barBounds.masterBarBounds;
    // The page margins overlap. The owning render chunk identifies the page.
    const page = barPages.get(bar.index);
    if (!page) continue;
    const bounds = bar.visualBounds;
    const top = bounds.y - page.top;
    const offset = position.subtract(projection.origin);
    anchors.push({
      position: Number(offset.numerator) / Number(offset.denominator),
      page: page.index,
      x: beatBounds.onNotesX,
      top,
      bottom: top + bounds.h,
    });
  }
  return anchors;
}

function renderPages(score, trackIndex, settings, font, playback, projection) {
  const renderer = new alphaTab.rendering.ScoreRenderer(settings);
  renderer.width = pageWidth;
  const layouts = [];
  let width;
  let error;
  let currentTop;
  let currentSvg;
  let currentGlyphs;
  renderer.error.on(failure => { error = failure; });
  renderer.partialLayoutFinished.on(layout => {
    if (layout.width > 0 && layout.height > 0) layouts.push(layout);
  });
  renderer.renderFinished.on(layout => { width = Math.ceil(layout.totalWidth); });
  const fontSize = settings.display.resources.engravingSettings.musicFontSize;
  renderer.partialRenderFinished.on(chunk => {
    const content = svgChunk(chunk.renderResult, font, fontSize, currentGlyphs);
    currentSvg.push(`<g transform="translate(${chunk.x} ${chunk.y - currentTop})">${content}</g>`);
  });

  try {
    renderer.renderScore(score, [trackIndex]);
    if (error) throw error;
    if (!Number.isInteger(width) || width <= 0 || width > 4096) throw new Error('谱面宽度超出可渲染范围。');

    const layoutPages = collectPages(layouts);
    const barPages = new Map();
    let bytes = 0;
    const pages = layoutPages.map((page, index) => {
      const height = page.bottom - page.top;
      if (height > 4096) throw new Error('单行谱面过高。');
      const systems = [];
      const pageLocation = { index, top: page.top };
      for (const chunk of page.layouts) {
        if (chunk.firstMasterBarIndex < 0) continue;
        const top = chunk.y - page.top;
        systems.push({ top, bottom: top + chunk.height });
        for (let bar = chunk.firstMasterBarIndex; bar <= chunk.lastMasterBarIndex; bar++) {
          barPages.set(bar, pageLocation);
        }
      }
      currentTop = page.top;
      currentSvg = [];
      currentGlyphs = new Map();
      for (const layout of page.layouts) renderer.renderResult(layout.id);
      if (error) throw error;
      const defs = Array.from(currentGlyphs, ([code, path]) =>
        `<path id="glyph-${code}" d="${path}"/>`).join('');
      const svg = `<svg xmlns="http://www.w3.org/2000/svg" width="${width}" height="${height}" viewBox="0 0 ${width} ${height}">` +
        `<defs>${defs}</defs><rect width="${width}" height="${height}" fill="#ffffff"/>${currentSvg.join('')}</svg>`;
      bytes += Buffer.byteLength(svg);
      if (bytes > maxEncodedBytes) throw new Error('谱面预览过大，请选择较短的谱例。');
      return { width, height, svg, systems };
    });
    let anchors;
    if (playback) {
      try {
        // Keep MIDI projection independent of the preview engraving.
        anchors = playbackAnchors(
          renderer, barPages, projection ?? playbackProjection(score, settings), trackIndex,
        );
      } catch {
        // Engraving is still usable when the importer cannot project playback.
        anchors = [];
      }
    }
    return { pages, anchors };
  } finally {
    renderer.destroy();
  }
}

async function readScore(file) {
  if (file !== '--stdin') {
    if ((await stat(file)).size > maxScoreBytes) throw new Error('谱例文件过大。');
    return readFile(file);
  }
  const chunks = [];
  let length = 0;
  for await (const chunk of process.stdin) {
    length += chunk.length;
    if (length > maxScoreBytes) throw new Error('谱例文件过大。');
    chunks.push(chunk);
  }
  return Buffer.concat(chunks, length);
}

async function loadScore(file) {
  const settings = new alphaTab.Settings();
  settings.core.logLevel = alphaTab.LogLevel.None;
  const score = alphaTab.importer.ScoreLoader.loadScoreFromBytes(await readScore(file), settings);
  const tracks = score.tracks.map((track, index) => ({
    index,
    name: track.name || `Track ${index + 1}`,
    hasTab: track.staves.some(hasTab),
  }));
  return { score, tracks, settings };
}

async function renderTrack({ score, tracks, settings }, trackIndex, mode, playback, usePracticeTempo, projection) {
  const track = score.tracks[trackIndex];
  if (!track) throw new Error('找不到要显示的轨道。');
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

  settings.core.engine = 'svg';
  if (usePracticeTempo) {
    settings.notation.elements.set(alphaTab.NotationElement.EffectTempo, false);
  } else {
    settings.notation.elements.delete(alphaTab.NotationElement.EffectTempo);
  }
  settings.core.enableLazyLoading = true;
  settings.display.scale = 1.6;
  const font = await loadMusicGlyphs();
  const { pages, anchors } = renderPages(score, trackIndex, settings, font, playback, projection);
  return { title: score.title ?? '', tracks, pages, actualMode, anchors };
}

export async function renderScoreFile(file, trackIndex = 0, mode = 'combined', playback = false, usePracticeTempo = false) {
  if (!modes.has(mode)) throw new Error('未知的谱面显示方式。');
  return renderTrack(await loadScore(file), trackIndex, mode, playback, usePracticeTempo);
}

async function prepareScoreFile(file, directory) {
  if (file !== '--stdin' && (!directory || !(await stat(directory)).isDirectory())) throw new Error('请提供谱例准备目录。');
  const loaded = await loadScore(file);
  const { score, tracks, settings } = loaded;
  const projection = playbackProjection(score, settings);
  const files = {};
  const limit = file === '--stdin' ? maxScoreBytes : maxPreparedBytes;
  let bytes = 0;
  for (const { index, hasTab } of tracks) {
    for (const mode of hasTab ? modes : ['standard']) {
      for (const usePracticeTempo of [true, false]) {
        const engraving = await renderTrack(loaded, index, mode, usePracticeTempo, usePracticeTempo, projection);
        const output = JSON.stringify(engraving);
        bytes += Buffer.byteLength(output);
        if (bytes > limit) throw new Error('谱例预览过大，请选择较短的谱例。');
        const suffix = usePracticeTempo ? '' : '-written';
        const name = `track-${index}-${mode}${suffix}.json`;
        if (file === '--stdin') {
          files[name] = output;
        } else {
          await writeFile(join(directory, name), output, { flag: 'wx' });
        }
      }
    }
  }
  return file === '--stdin' ? { tracks, files } : { tracks };
}

if (process.argv[1] && pathToFileURL(process.argv[1]).href === import.meta.url) {
  try {
    const [, , file, trackIndex, mode, playback] = process.argv;
    if (!file) throw new Error('请提供谱例文件。');
    if (trackIndex === 'prepare') {
      process.stdout.write(JSON.stringify(await prepareScoreFile(file, mode)));
    } else {
      const index = trackIndex === undefined ? 0 : Number(trackIndex);
      if (!Number.isSafeInteger(index) || index < 0) throw new Error('轨道编号无效。');
      const practice = playback === 'practice';
      process.stdout.write(JSON.stringify(await renderScoreFile(file, index, mode, practice || playback === 'playback', practice || playback === 'practice-preview')));
    }
  } catch (error) {
    process.stderr.write(`${error instanceof Error ? error.message : String(error)}\n`);
    process.exitCode = 1;
  }
}
