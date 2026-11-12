import { readFile } from 'node:fs/promises';
import { pathToFileURL } from 'node:url';
import { importer, LogLevel, midi, model, Settings } from '@coderline/alphatab';

// Use exact quarter-note fractions rather than quantizing written tuplets to MIDI ticks.
class Position {
  constructor(numerator, denominator = 1) {
    const n = BigInt(numerator);
    const d = BigInt(denominator);
    const divisor = gcd(n, d);
    if (d <= 0n) throw new Error('Invalid rhythmic denominator');
    this.numerator = n / divisor;
    this.denominator = d / divisor;
  }

  add(other) {
    return new Position(
      this.numerator * other.denominator + other.numerator * this.denominator,
      this.denominator * other.denominator,
    );
  }

  subtract(other) {
    return this.add(other.scale(-1));
  }

  scale(numerator, denominator = 1) {
    return new Position(this.numerator * BigInt(numerator), this.denominator * BigInt(denominator));
  }

  compare(other) {
    const difference = this.numerator * other.denominator - other.numerator * this.denominator;
    return difference < 0n ? -1 : difference > 0n ? 1 : 0;
  }

  inDivisions(divisions) {
    return this.numerator * (divisions / this.denominator);
  }
}

const zero = new Position(0);
const midiQuarter = 960;
const maxMeasures = 10000;

function gcd(a, b) {
  if (a < 0n) a = -a;
  while (b !== 0n) [a, b] = [b, a % b];
  return a;
}

function automationPosition(quarterNotes) {
  // GP encodes automation offsets as floating-point ratios of the bar. Recover
  // simple fractions from those ratios before falling back to decimal precision.
  let remainder = quarterNotes;
  let previousNumerator = 0;
  let numerator = 1;
  let previousDenominator = 1;
  let denominator = 0;
  const precision = 1_000_000;
  while (Number.isFinite(remainder)) {
    const integer = Math.floor(remainder);
    const nextNumerator = integer * numerator + previousNumerator;
    const nextDenominator = integer * denominator + previousDenominator;
    if (nextDenominator > precision) break;
    if (Math.abs(nextNumerator / nextDenominator - quarterNotes) < 1e-10) {
      return new Position(nextNumerator, nextDenominator);
    }
    [previousNumerator, numerator] = [numerator, nextNumerator];
    [previousDenominator, denominator] = [denominator, nextDenominator];
    remainder = 1 / (remainder - integer);
  }
  return new Position(Math.round(quarterNotes * precision), precision);
}

function writtenDuration(beat) {
  const unit = beat.duration < 0
    ? new Position(-4 * beat.duration)
    : new Position(4, beat.duration);
  const dots = 2 ** beat.dots;
  const duration = unit.scale(2 * dots - 1, dots);
  return beat.tupletNumerator > 0 && beat.tupletDenominator > 0
    ? duration.scale(beat.tupletDenominator, beat.tupletNumerator)
    : duration;
}

function voiceBeats(voice, masterBar) {
  if (voice.isEmpty) return [];
  const timedGrace = voice.beats.some(beat => beat.graceType !== model.GraceType.None);
  let start = zero;
  const beats = voice.beats.filter(beat => !beat.isEmpty).map(beat => {
    const duration = timedGrace ? new Position(beat.playbackDuration, midiQuarter) : writtenDuration(beat);
    const timing = {
      beat,
      duration,
      start: timedGrace ? new Position(beat.playbackStart, midiQuarter) : start,
    };
    start = start.add(duration);
    return timing;
  });
  const feel = masterBar.tripletFeel;
  if (feel === model.TripletFeel.NoTripletFeel) return beats;
  const interval = new Position(1, feel % 2 === 0 ? 2 : 4);
  const pairLength = interval.scale(2);
  const phase = new Position(masterBar.anacrusisOffset, midiQuarter);
  for (let i = 0; i + 1 < beats.length; i++) {
    const first = beats[i];
    const second = beats[i + 1];
    const phased = first.start.add(phase);
    const aligned = (phased.numerator * pairLength.denominator) %
      (phased.denominator * pairLength.numerator) === 0n;
    if (!aligned || first.duration.compare(interval) !== 0 || second.duration.compare(interval) !== 0 ||
        second.start.compare(first.start.add(interval)) !== 0) continue;
    const long = feel <= 2 ? pairLength.scale(2, 3) : pairLength.scale(3, 4);
    first.duration = feel <= 4 ? long : pairLength.subtract(long);
    second.start = first.start.add(first.duration);
    second.duration = pairLength.subtract(first.duration);
    i++;
  }
  return beats;
}

function playbackBar(bar) {
  while (bar?.simileMark) {
    const previous = bar.simileMark === model.SimileMark.Simple
      ? bar.previousBar
      : bar.previousBar?.previousBar;
    if (!previous) break;
    bar = previous;
  }
  return bar;
}

function masterBarLength(score, bar) {
  const nominal = new Position(bar.timeSignatureNumerator * 4, bar.timeSignatureDenominator);
  if (!bar.isAnacrusis && !bar.isFreeTime) return nominal;
  let length = zero;
  for (const track of score.tracks) {
    for (const staff of track.staves) {
      const source = staff.bars[bar.index];
      if (!source) continue;
      for (const voice of source.voices) {
        for (const beat of voiceBeats(voice, bar)) {
          const end = beat.start.add(beat.duration);
          if (end.compare(length) > 0) length = end;
        }
      }
    }
  }
  return length.compare(zero) > 0 ? length : nominal;
}

function playbackMeasures(score, settings) {
  const discard = () => {};
  let beats = 0;
  const generator = new midi.MidiFileGenerator(score, settings, {
    addTimeSignature: discard,
    addRest: discard,
    addNote: discard,
    addControlChange: discard,
    addProgramChange: discard,
    addTempo: discard,
    addNoteBend: discard,
    addBend: discard,
    finishTrack: discard,
    addTickShift: discard,
    addMetronome: () => {
      if (++beats > maxMeasures * 16) throw new Error('The score expands to too many beats');
    },
  });
  generator.generate();
  const bars = generator.tickLookup.masterBars;
  if (bars.length === 0 || bars.length > maxMeasures) throw new Error('Invalid number of measures');

  let position = zero;
  let previousBpm;
  return bars.map(({ masterBar: bar, start, tempoChanges }) => {
    const length = masterBarLength(score, bar);
    // Guitar Pro automation offsets are expressed in playback ticks by alphaTab.
    const tempos = new Map();
    for (const change of tempoChanges) {
      const offset = Math.max(0, change.tick - start);
      const local = automationPosition(offset / midiQuarter);
      if (local.compare(length) >= 0 || change.tempo === previousBpm) continue;
      tempos.set(offset, { position: local, bpm: change.tempo });
      previousBpm = change.tempo;
    }
    const measure = { bar, start: position, length, tempos: [...tempos.values()] };
    position = position.add(length);
    return measure;
  });
}

function collectAttacks(track, measures) {
  const attacks = [];
  for (const measure of measures) {
    for (const staff of track.staves) {
      const bar = playbackBar(staff.bars[measure.bar.index]);
      if (!bar) continue;
      for (const voice of bar.voices) {
        for (const { beat, start, duration } of voiceBeats(voice, bar.masterBar)) {
          const position = measure.start.add(start);
          const anchor = { beat, measure };
          if (beat.deadSlapped) attacks.push({ position, duration, ...anchor });
          const notes = beat.notes.filter(note => !note.isTieDestination);
          if (!notes.length) continue;
          if (beat.hasRasgueado || notes.some(note => note.ornament !== 0)) {
            throw new Error(`Unsupported ornamental rhythm in ${track.name}, measure ${measure.bar.index + 1}`);
          }
          const tremoloMarks = beat.tremoloPicking?.marks ?? 0;
          if (!tremoloMarks && notes.every(note => !note.isTrill)) {
            attacks.push({ position, duration, ...anchor });
            continue;
          }
          for (const note of notes) {
            const trill = note.isTrill && !staff.isPercussion;
            if ((trill || tremoloMarks) && note.tieDestination) {
              throw new Error(`Unsupported tied tremolo or trill in ${track.name}, measure ${measure.bar.index + 1}`);
            }
            const step = trill
              ? new Position(4, note.trillSpeed)
              : duration.scale(1, 2 ** tremoloMarks);
            if (step.compare(zero) <= 0) throw new Error('Invalid trill or tremolo duration');
            for (let offset = zero; offset.compare(duration) < 0; offset = offset.add(step)) {
              const remaining = duration.subtract(offset);
              const length = step.compare(remaining) <= 0 ? step : remaining;
              attacks.push({ position: position.add(offset), duration: length, ...anchor });
              if (attacks.length > 400000) throw new Error('The score expands to too many attacks');
            }
          }
        }
      }
    }
  }
  attacks.sort((a, b) => a.position.compare(b.position));
  const unique = [];
  for (const attack of attacks) {
    const last = unique.at(-1);
    if (!last || last.position.compare(attack.position) !== 0) unique.push(attack);
    else if (attack.duration.compare(last.duration) > 0) last.duration = attack.duration;
  }
  return unique;
}

function xml(value) {
  return String(value)
    .replace(/[\u0000-\u0008\u000b\u000c\u000e-\u001f\ufffe\uffff]/gu, '')
    .replace(/[&<>"']/gu, character => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&apos;' })[character]);
}

function writeMeasure(measure, attacks, number) {
  const { bar, start, length, tempos } = measure;
  const local = attacks.map(attack => ({ ...attack, position: attack.position.subtract(start) }));
  let divisions = length.denominator;
  for (const value of [...local.flatMap(attack => [attack.position, attack.duration]), ...tempos.map(tempo => tempo.position)]) {
    divisions = divisions / gcd(divisions, value.denominator) * value.denominator;
  }
  if (divisions > BigInt(Number.MAX_SAFE_INTEGER) || length.inDivisions(divisions) > BigInt(Number.MAX_SAFE_INTEGER)) {
    throw new Error(`Rhythm divisions are too large in measure ${number}`);
  }
  const beats = bar.timeSignatureNumerator;
  const unit = bar.timeSignatureDenominator;
  const nominal = new Position(beats * 4, unit);
  const implicit = length.compare(nominal) !== 0 ? ' implicit="yes"' : '';
  const entries = [`<measure number="${xml(number)}"${implicit}><attributes><divisions>${divisions}</divisions><time><beats>${beats}</beats><beat-type>${unit}</beat-type></time></attributes>`];
  for (const tempo of tempos) {
    entries.push(`<direction><direction-type><metronome><beat-unit>quarter</beat-unit><per-minute>${tempo.bpm}</per-minute></metronome></direction-type><offset sound="yes">${tempo.position.inDivisions(divisions)}</offset><sound tempo="${tempo.bpm}"/></direction>`);
  }
  let cursor = zero;
  for (const [index, attack] of local.entries()) {
    const gap = attack.position.subtract(cursor);
    if (gap.compare(zero) > 0) entries.push(`<forward><duration>${gap.inDivisions(divisions)}</duration></forward>`);
    const untilNext = (local[index + 1]?.position ?? length).subtract(attack.position);
    const sounding = attack.duration.compare(untilNext) < 0 ? attack.duration : untilNext;
    if (sounding.compare(zero) <= 0) throw new Error(`Invalid attack in measure ${number}`);
    entries.push(`<note><unpitched><display-step>C</display-step><display-octave>4</display-octave></unpitched><duration>${sounding.inDivisions(divisions)}</duration></note>`);
    cursor = attack.position.add(sounding);
  }
  if (cursor.compare(length) < 0) entries.push(`<forward><duration>${length.subtract(cursor).inDivisions(divisions)}</duration></forward>`);
  return `${entries.join('')}</measure>`;
}

/** Keeps the engraved beat attached to each attack in performance order. */
export function playbackProjection(score, settings) {
  if (score.tracks.length === 0) throw new Error('The Guitar Pro score has no tracks');
  const measures = playbackMeasures(score, settings);
  const tracks = score.tracks.map(track => ({ track, attacks: collectAttacks(track, measures) }));
  // A grace note before the very first downbeat needs its own leading pickup.
  let firstAttack = zero;
  for (const { attacks } of tracks) {
    if (attacks.length && attacks[0].position.compare(firstAttack) < 0) firstAttack = attacks[0].position;
  }
  if (firstAttack.compare(zero) < 0) {
    measures.unshift({
      bar: measures[0].bar,
      start: firstAttack,
      length: zero.subtract(firstAttack),
      tempos: [{ position: zero, bpm: score.tempo }],
      leading: true,
    });
  }
  return { measures, tracks, origin: firstAttack };
}

/** Exports the rhythmic projection of an alphaTab score as MusicXML 4.0. */
export function scoreToMusicXml(score, settings = new Settings(), projection = playbackProjection(score, settings)) {
  const { measures, tracks } = projection;
  const parts = [];
  const partNames = [];
  for (const [index, { track, attacks }] of tracks.entries()) {
    const id = `P${index + 1}`;
    partNames.push(`<score-part id="${id}"><part-name>${xml(track.name || `Track ${index + 1}`)}</part-name></score-part>`);
    let nextAttack = 0;
    const bars = measures.map(measure => {
      const end = measure.start.add(measure.length);
      const first = nextAttack;
      while (nextAttack < attacks.length && attacks[nextAttack].position.compare(end) < 0) nextAttack++;
      const number = measure.leading ? '0' : (measure.bar.barNumberText || String(measure.bar.index + 1));
      return writeMeasure(measure, attacks.slice(first, nextAttack), number);
    });
    if (nextAttack !== attacks.length) throw new Error(`An attack in ${track.name} falls beyond the last measure`);
    parts.push(`<part id="${id}">${bars.join('')}</part>`);
  }
  const title = score.title ? `<work><work-title>${xml(score.title)}</work-title></work>` : '';
  return `<?xml version="1.0" encoding="UTF-8"?>\n<score-partwise version="4.0">${title}<part-list>${partNames.join('')}</part-list>${parts.join('')}</score-partwise>\n`;
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  try {
    if (process.argv.length !== 3) throw new Error('Usage: node guitar_pro.mjs <score.gp>');
    const settings = new Settings();
    settings.core.logLevel = LogLevel.None;
    const data = await readFile(process.argv[2]);
    const score = importer.ScoreLoader.loadScoreFromBytes(data, settings);
    process.stdout.write(scoreToMusicXml(score, settings));
  } catch (error) {
    process.stderr.write(`${error.message}\n`);
    process.exitCode = 1;
  }
}
