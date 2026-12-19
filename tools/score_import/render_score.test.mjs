import assert from 'node:assert/strict';
import { execFile } from 'node:child_process';
import { mkdtemp, readdir, readFile, rm, rmdir, writeFile } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import test from 'node:test';
import { fileURLToPath } from 'node:url';
import { promisify } from 'node:util';
import { exporter, importer, model } from '@coderline/alphatab';
import { renderScoreFile } from './render_score.mjs';

async function withScore(name, source, run) {
  const directory = await mkdtemp(join(tmpdir(), 'beatpeck-render-'));
  const path = join(directory, name);
  try {
    await writeFile(path, source);
    return await run(path);
  } finally {
    await rm(path, { force: true });
    await rmdir(directory);
  }
}

function checkSvg(page) {
  assert.ok(page.svg.startsWith(`<svg xmlns="http://www.w3.org/2000/svg" width="${page.width}" height="${page.height}" viewBox="0 0 ${page.width} ${page.height}">`));
  assert.ok(page.svg.endsWith('</svg>'));
  assert.match(page.svg, /<path id="glyph-\d+" d="[^"]+"/);
  assert.match(page.svg, /<use href="#glyph-\d+"/);
  assert.doesNotMatch(page.svg, /class="at"|<image\b/);
  assert.equal(page.png, undefined);
}

test('renders original Guitar Pro notation with standard, TAB, and combined layouts', async () => {
  const score = importer.ScoreLoader.loadAlphaTex(String.raw`
    \title "Pentatonic"
    \track "Electric Guitar"
    :8 3.6 5.6 3.5 5.5 3.4 5.4 3.3 5.3
  `);
  const bytes = new exporter.Gp7Exporter().export(score);
  await withScore('original score.gp', bytes, async path => {
    const standard = await renderScoreFile(path, 0, 'standard');
    const tablature = await renderScoreFile(path, 0, 'tablature');
    const combined = await renderScoreFile(path, 0, 'combined');
    assert.equal(combined.title, 'Pentatonic');
    assert.deepEqual(combined.tracks, [{ index: 0, name: 'Electric Guitar', hasTab: true }]);
    for (const [result, mode] of [[standard, 'standard'], [tablature, 'tablature'], [combined, 'combined']]) {
      assert.equal(result.actualMode, mode);
      assert.equal(result.pages.length, 1);
      checkSvg(result.pages[0]);
    }
    assert.ok(combined.pages[0].height > Math.max(standard.pages[0].height, tablature.pages[0].height));
    assert.notEqual(standard.pages[0].svg, tablature.pages[0].svg);
  });
});

test('renders plain MusicXML using standard notation when fingering is absent', async () => {
  const source = `<?xml version="1.0" encoding="UTF-8"?>
    <score-partwise version="4.0"><work><work-title>Warm-up</work-title></work>
    <part-list><score-part id="P1"><part-name>Piano</part-name></score-part></part-list>
    <part id="P1"><measure number="1"><attributes><divisions>1</divisions>
    <time><beats>4</beats><beat-type>4</beat-type></time><clef><sign>G</sign><line>2</line></clef>
    </attributes><note><pitch><step>C</step><octave>4</octave></pitch><duration>4</duration>
    <type>whole</type></note></measure></part></score-partwise>`;
  await withScore('warmup.musicxml', source, async path => {
    const result = await renderScoreFile(path, 0, 'tablature');
    assert.equal(result.title, 'Warm-up');
    assert.deepEqual(result.tracks, [{ index: 0, name: 'Piano', hasTab: false }]);
    assert.equal(result.actualMode, 'standard');
    checkSvg(result.pages[0]);
  });
});

test('practice engraving hides the written tempo and keeps playback anchors', async () => {
  const score = importer.ScoreLoader.loadAlphaTex(String.raw`\tempo 137 :4 3.6 5.6 3.5 5.5`);
  await withScore('practice-tempo.gp', new exporter.Gp7Exporter().export(score), async path => {
    const preview = await renderScoreFile(path);
    const practice = await renderScoreFile(path, 0, 'combined', true, true);
    assert.notEqual(practice.pages[0].svg, preview.pages[0].svg);
    assert.deepEqual(practice.anchors.map(anchor => anchor.position), [0, 1, 2, 3]);
  });
});

test('prepares only both preview variants for every track in a single invocation', async () => {
  const score = importer.ScoreLoader.loadAlphaTex(String.raw`
    \tempo 137
    \track "Electric Guitar" :4 3.6 5.6 3.5 5.5 |
    \track "Drums" \instrument percussion :4 36 38 36 38
  `);
  await withScore('prepared score.gp', new exporter.Gp7Exporter().export(score), async path => {
    const directory = await mkdtemp(join(tmpdir(), 'beatpeck-prepared-'));
    try {
      const script = fileURLToPath(new URL('./render_score.mjs', import.meta.url));
      const { stdout } = await promisify(execFile)(process.execPath, [script, path, 'prepare', directory]);
      const tracks = [
        { index: 0, name: 'Electric Guitar', hasTab: true },
        { index: 1, name: 'Drums', hasTab: false },
      ];
      assert.deepEqual(JSON.parse(stdout), { tracks });
      const modes = [[0, 'standard'], [0, 'tablature'], [0, 'combined'], [1, 'standard']];
      assert.deepEqual((await readdir(directory)).sort(), [
        ...modes.flatMap(([index, mode]) => [`track-${index}-${mode}.json`, `track-${index}-${mode}-written.json`]),
      ].sort());
      for (const [index, mode] of modes) {
        const practice = JSON.parse(await readFile(join(directory, `track-${index}-${mode}.json`), 'utf8'));
        const written = JSON.parse(await readFile(join(directory, `track-${index}-${mode}-written.json`), 'utf8'));
        assert.deepEqual(practice.tracks, tracks);
        assert.equal(practice.actualMode, mode);
        assert.equal(written.actualMode, mode);
        assert.deepEqual(practice.anchors.map(anchor => anchor.position), [0, 1, 2, 3]);
        checkSvg(practice.pages[0]);
        checkSvg(written.pages[0]);
      }
      const written = JSON.parse(await readFile(join(directory, 'track-0-combined-written.json'), 'utf8'));
      const original = await renderScoreFile(path);
      assert.equal(written.pages[0].svg, original.pages[0].svg);
      const practice = JSON.parse(await readFile(join(directory, 'track-0-combined.json'), 'utf8'));
      assert.notEqual(practice.pages[0].svg, written.pages[0].svg);
    } finally {
      for (const file of await readdir(directory)) await rm(join(directory, file));
      await rmdir(directory);
    }
  });
});

test('renders both staves when MusicXML specifies guitar strings and frets', async () => {
  const source = `<?xml version="1.0" encoding="UTF-8"?>
    <score-partwise version="4.0">
    <part-list><score-part id="P1"><part-name>Guitar</part-name></score-part></part-list>
    <part id="P1"><measure number="1"><attributes><divisions>1</divisions>
    <time><beats>4</beats><beat-type>4</beat-type></time><clef><sign>TAB</sign><line>5</line></clef>
    <staff-details><staff-lines>6</staff-lines>
    ${[['E', 2], ['A', 2], ['D', 3], ['G', 3], ['B', 3], ['E', 4]].map(([step, octave], index) =>
      `<staff-tuning line="${index + 1}"><tuning-step>${step}</tuning-step><tuning-octave>${octave}</tuning-octave></staff-tuning>`).join('')}
    </staff-details></attributes>
    <note><pitch><step>E</step><octave>4</octave></pitch><duration>4</duration><type>whole</type>
    <notations><technical><string>1</string><fret>0</fret></technical></notations></note>
    </measure></part></score-partwise>`;
  await withScore('guitar.musicxml', source, async path => {
    const standard = await renderScoreFile(path, 0, 'standard');
    const combined = await renderScoreFile(path, 0, 'combined');
    assert.deepEqual(combined.tracks, [{ index: 0, name: 'Guitar', hasTab: true }]);
    assert.equal(combined.actualMode, 'combined');
    checkSvg(combined.pages[0]);
    assert.ok(combined.pages[0].height > standard.pages[0].height);
  });
});

test('paginates a longer score without splitting systems', async () => {
  const score = importer.ScoreLoader.loadAlphaTex(
    Array.from({ length: 52 }, () => ':8 3.6 5.6 3.5 5.5 3.4 5.4 3.3 5.3').join(' | '),
  );
  await withScore('long score.gp', new exporter.Gp7Exporter().export(score), async path => {
    const result = await renderScoreFile(path);
    const playback = await renderScoreFile(path, 0, 'combined', true);
    assert.ok(result.pages.length > 1);
    const pageLayouts = score => score.pages.map(({ width, height, systems }) => ({ width, height, systems }));
    assert.deepEqual(pageLayouts(playback), pageLayouts(result));
    assert.equal(playback.anchors.length, 52 * 8);
    assert.ok(playback.anchors.some(anchor => anchor.page > 0));
    for (const anchor of playback.anchors) {
      const page = playback.pages[anchor.page];
      assert.ok(anchor.top >= 0 && anchor.bottom < page.height,
        `Attack at ${anchor.position} falls outside page ${anchor.page + 1}`);
      assert.ok(page.systems.some(system => system.top <= anchor.top && system.bottom >= anchor.bottom));
    }
    for (const page of result.pages) {
      checkSvg(page);
      assert.ok(page.height <= 2264);
    }
  });
});

test('keeps engraved notes when a tremolo has additional scored attacks', async () => {
  const score = importer.ScoreLoader.loadAlphaTex(':4 3.6 5.6 r r');
  score.tracks[0].staves[0].bars[0].voices[0].beats[0].tremoloSpeed = model.Duration.Sixteenth;
  await withScore('tremolo.gp', new exporter.Gp7Exporter().export(score), async path => {
    const { pages, anchors } = await renderScoreFile(path, 0, 'combined', true);
    checkSvg(pages[0]);
    assert.deepEqual(anchors.map(anchor => anchor.position), [0, 1]);
  });
});

test('locates engraved notes in performance order through a repeat', async () => {
  const score = importer.ScoreLoader.loadAlphaTex(String.raw`
    \ro :4 3.6 r 5.6 r | \rc 2 :4 3.5 5.5 r r
  `);
  await withScore('repeat.gp', new exporter.Gp7Exporter().export(score), async path => {
    const { pages, anchors } = await renderScoreFile(path, 0, 'combined', true);
    assert.deepEqual(anchors.map(anchor => anchor.position), [0, 2, 4, 5, 8, 10, 12, 13]);
    for (const [i, anchor] of anchors.entries()) {
      const { page, x, top, bottom } = anchor;
      assert.ok(x > 0 && x < pages[page].width);
      assert.ok(top < bottom && bottom < pages[page].height);
      if (i >= 4) assert.equal(x, anchors[i - 4].x);
    }
  });
});
