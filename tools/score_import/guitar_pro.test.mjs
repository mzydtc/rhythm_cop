import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { mkdtempSync, rmSync, rmdirSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import test from 'node:test';
import { fileURLToPath } from 'node:url';
import { exporter, importer, model } from '@coderline/alphatab';
import { scoreToMusicXml } from './guitar_pro.mjs';

test('decodes real GP bytes and projects an exact septuplet and a repeated 3/4 bar', () => {
  const score = importer.ScoreLoader.loadAlphaTex(String.raw`
    \title "Repeat & Tuplet"
    \ro :4 {tu 7} 0.6 * 7 |
    \rc 2 \ts 3 4 :4 (0.6 2.5) r 3.6
  `);
  const directory = mkdtempSync(join(tmpdir(), 'rhythm-cop-gp-'));
  const file = join(directory, 'repeat septuplet.gp');
  try {
    writeFileSync(file, new exporter.Gp7Exporter().export(score));
    const script = fileURLToPath(new URL('./guitar_pro.mjs', import.meta.url));
    const xml = execFileSync(process.execPath, [script, file], { encoding: 'utf8' });
    assert.match(xml, /<work-title>Repeat &amp; Tuplet<\/work-title>/);
    assert.deepEqual([...xml.matchAll(/<measure number="([^"]+)"/g)].map(match => match[1]), ['1', '2', '1', '2']);
    assert.equal([...xml.matchAll(/<divisions>7<\/divisions>/g)].length, 2);
    assert.equal([...xml.matchAll(/<\/unpitched><duration>4<\/duration>/g)].length, 14);
    assert.equal([...xml.matchAll(/<note>/g)].length, 18);
    assert.equal([...xml.matchAll(/<time><beats>3<\/beats><beat-type>4<\/beat-type><\/time>/g)].length, 2);
    assert.equal([...xml.matchAll(/<forward><duration>1<\/duration><\/forward>/g)].length, 2);
  } finally {
    rmSync(file, { force: true });
    rmdirSync(directory);
  }
});

test('projects swung offbeats and keeps the first attack of tied notes', () => {
  const score = importer.ScoreLoader.loadAlphaTex(':8 0.6 1.6 :4 2.6 2.6 3.6');
  score.masterBars[0].tripletFeel = model.TripletFeel.Triplet8th;
  const beats = score.tracks[0].staves[0].bars[0].voices[0].beats;
  beats[3].notes[0].isTieDestination = true;
  beats[3].notes[0].tieOrigin = beats[2].notes[0];
  const xml = scoreToMusicXml(score);
  assert.match(xml, /<divisions>3<\/divisions>/);
  assert.match(xml, /<\/unpitched><duration>2<\/duration><\/note><note><unpitched>/);
  assert.match(xml, /<\/unpitched><duration>1<\/duration><\/note><note><unpitched>/);
  assert.equal([...xml.matchAll(/<note>/g)].length, 4);
  assert.match(xml, /<forward><duration>3<\/duration><\/forward>/);
});

test('expands tremolo picking into distinct attacks', () => {
  const score = importer.ScoreLoader.loadAlphaTex(':4 0.6 r r r');
  score.tracks[0].staves[0].bars[0].voices[0].beats[0].tremoloSpeed = model.Duration.Sixteenth;
  const xml = scoreToMusicXml(score);
  assert.match(xml, /<divisions>4<\/divisions>/);
  assert.equal([...xml.matchAll(/<\/unpitched><duration>1<\/duration>/g)].length, 4);
});
