use crate::{analysis::AnalysisInput, clear_error, lock, reset_take_status, set_error};
use once_cell::sync::Lazy;
use ringbuf::{
    traits::{Consumer, Producer, Split},
    HeapProd, HeapRb,
};
use std::{
    fs::File,
    io::{Seek, SeekFrom, Write},
    sync::{
        atomic::{AtomicBool, AtomicU32, AtomicU64, AtomicU8, Ordering},
        mpsc, Arc, Mutex,
    },
    thread::JoinHandle,
};

const NO_SEEK: u64 = u64::MAX;
const TAKE_BEAT_LIMIT: usize = 8192;

pub struct Controls {
    pub monitor: AtomicBool,
    pub monitor_gain: AtomicU32,
    pub click: AtomicBool,
    pub click_gain: AtomicU32,
    click_sound: AtomicU32,
    click_pan: AtomicU32,
    click_divisions: AtomicU32,
    max_silent_beats: AtomicU32,
    silence_probability: AtomicU32,
    audible_beat_mask: AtomicU32,
    allow_silent_bar: AtomicBool,
    fixed_len: AtomicU32,
    fixed_start: AtomicU64,
    fixed_bits: [AtomicU64; 8],
    silent_beat_number: AtomicU64,
    take_beat_epoch: AtomicU64,
    take_beat_count: AtomicU32,
    take_beats: Box<[AtomicU64]>,
    tempo_timeline_enabled: AtomicBool,
    pub playback_gain: AtomicU32,
    pub beat_frames: AtomicU64,
    pub beats_per_bar: AtomicU32,
    pub position: AtomicU64,
    pending_seek: AtomicU64,
    pub stream_frame: AtomicU64,
    pub origin: AtomicU64,
    pub playing: AtomicBool,
    pub output_peak: AtomicU32,
}
impl Default for Controls {
    fn default() -> Self {
        Self {
            monitor: AtomicBool::new(false),
            monitor_gain: AtomicU32::new(0.7f32.to_bits()),
            click: AtomicBool::new(false),
            click_gain: AtomicU32::new(0.25f32.to_bits()),
            click_sound: AtomicU32::new(0),
            click_pan: AtomicU32::new(0),
            click_divisions: AtomicU32::new(1),
            max_silent_beats: AtomicU32::new(0),
            silence_probability: AtomicU32::new(25),
            audible_beat_mask: AtomicU32::new(0),
            allow_silent_bar: AtomicBool::new(false),
            fixed_len: AtomicU32::new(0),
            fixed_start: AtomicU64::new(0),
            fixed_bits: std::array::from_fn(|_| AtomicU64::new(0)),
            silent_beat_number: AtomicU64::new(0),
            take_beat_epoch: AtomicU64::new(0),
            take_beat_count: AtomicU32::new(0),
            take_beats: (0..TAKE_BEAT_LIMIT).map(|_| AtomicU64::new(0)).collect(),
            tempo_timeline_enabled: AtomicBool::new(false),
            playback_gain: AtomicU32::new(0.8f32.to_bits()),
            beat_frames: AtomicU64::new(28800f64.to_bits()),
            beats_per_bar: AtomicU32::new(4),
            position: AtomicU64::new(0),
            pending_seek: AtomicU64::new(NO_SEEK),
            stream_frame: AtomicU64::new(0),
            origin: AtomicU64::new(0),
            playing: AtomicBool::new(false),
            output_peak: AtomicU32::new(0),
        }
    }
}
pub static CONTROLS: Lazy<Arc<Controls>> = Lazy::new(|| Arc::new(Controls::default()));
pub enum Action {
    Record(RecordSink, mpsc::Sender<Result<u64, &'static str>>),
    Finish(mpsc::Sender<(u64, Option<RecordSink>)>),
    Load(Vec<f32>, u32, u32, mpsc::Sender<Vec<f32>>),
    Anchor(mpsc::Sender<Result<u64, &'static str>>),
    TempoTimeline(
        Vec<TempoStage>,
        f64,
        Option<TempoLoop>,
        mpsc::Sender<Vec<TempoStage>>,
    ),
}

pub struct TempoStage {
    frame: f64,
    beat: f64,
    beat_frames: f64,
}

pub struct TempoLoop {
    start_frame: f64,
    start_beat: f64,
    frames: f64,
    beats: f64,
}
static ACTIONS: Lazy<Mutex<Option<mpsc::Sender<Action>>>> = Lazy::new(|| Mutex::new(None));
static RECORD_FAILED: AtomicBool = AtomicBool::new(false);
static RECORD_END: AtomicU64 = AtomicU64::new(0);
#[derive(Default)]
struct Recording {
    active: bool,
    detached: Option<RecordSink>,
}
static RECORDING: Lazy<Mutex<Recording>> = Lazy::new(|| Mutex::new(Recording::default()));

pub struct RecordSink {
    producer: HeapProd<f32>,
    done: Arc<AtomicBool>,
    failed: Arc<AtomicBool>,
    writer: Option<JoinHandle<Result<(), String>>>,
}
impl RecordSink {
    fn new(path: &str, rate: u32, channels: u32) -> Result<Self, String> {
        crate::validate_parameters(rate, channels, 128)?;
        let path = path.to_owned();
        let (producer, mut consumer) =
            HeapRb::<f32>::new(rate as usize * channels as usize * 4).split();
        let done = Arc::new(AtomicBool::new(false));
        let failed = Arc::new(AtomicBool::new(false));
        let end = done.clone();
        let error = failed.clone();
        let writer = std::thread::Builder::new()
            .spawn(move || {
                let result = (|| {
                    let mut file = File::create(path).map_err(|e| e.to_string())?;
                    file.write_all(&[0; 44]).map_err(|e| e.to_string())?;
                    let mut count: u64 = 0;
                    let mut samples = vec![0f32; 8192];
                    let mut bytes = vec![0u8; 8192 * 4];
                    loop {
                        let finishing = end.load(Ordering::Acquire);
                        let n = consumer.pop_slice(&mut samples);
                        for i in 0..n {
                            bytes[i * 4..i * 4 + 4].copy_from_slice(&samples[i].to_le_bytes());
                        }
                        if n > 0 {
                            file.write_all(&bytes[..n * 4]).map_err(|e| e.to_string())?;
                            count += n as u64 * 4;
                        }
                        if finishing && n == 0 {
                            break;
                        }
                        if n == 0 {
                            std::thread::sleep(std::time::Duration::from_millis(2));
                        }
                        if count > u32::MAX as u64 - 36 {
                            return Err("WAV 超过 4 GB，请分段录制".into());
                        }
                    }
                    let size = count as u32;
                    let mut header = Vec::with_capacity(44);
                    header.extend_from_slice(b"RIFF");
                    header.extend_from_slice(&(size + 36).to_le_bytes());
                    header.extend_from_slice(b"WAVEfmt ");
                    header.extend_from_slice(&16u32.to_le_bytes());
                    header.extend_from_slice(&3u16.to_le_bytes());
                    header.extend_from_slice(&(channels as u16).to_le_bytes());
                    header.extend_from_slice(&rate.to_le_bytes());
                    header.extend_from_slice(&(rate * channels * 4).to_le_bytes());
                    header.extend_from_slice(&((channels * 4) as u16).to_le_bytes());
                    header.extend_from_slice(&32u16.to_le_bytes());
                    header.extend_from_slice(b"data");
                    header.extend_from_slice(&size.to_le_bytes());
                    file.seek(SeekFrom::Start(0)).map_err(|e| e.to_string())?;
                    file.write_all(&header).map_err(|e| e.to_string())?;
                    file.sync_all().map_err(|e| e.to_string())?;
                    Ok(())
                })();
                if result.is_err() {
                    error.store(true, Ordering::Release);
                }
                result
            })
            .map_err(|e| e.to_string())?;
        Ok(Self {
            producer,
            done,
            failed,
            writer: Some(writer),
        })
    }
    fn finish(mut self) -> Result<(), String> {
        self.done.store(true, Ordering::Release);
        let result = self
            .writer
            .take()
            .unwrap()
            .join()
            .map_err(|_| "录音写盘线程退出".to_string())?;
        result?;
        if self.failed.load(Ordering::Acquire) {
            return Err("录制队列溢出，片段不完整".into());
        }
        Ok(())
    }
}
impl Drop for RecordSink {
    fn drop(&mut self) {
        self.done.store(true, Ordering::Release);
    }
}

pub struct Mixer {
    controls: Arc<Controls>,
    actions: mpsc::Receiver<Action>,
    record: Option<RecordSink>,
    playback: Vec<f32>,
    playback_rate: u32,
    playback_channels: u32,
    cursor: u64,
    pub frame: u64,
    rate: u32,
    input_channels: usize,
    output_channels: usize,
    preview_input: bool,
    click_waves: [(Vec<f32>, Vec<f32>); 3],
    silence_origin: u64,
    silence_beat: Option<u64>,
    silent_streak: u32,
    silence_rng: u64,
    take_beat_epoch: Option<u64>,
    tempo_timeline: Vec<TempoStage>,
    tempo_loop: Option<TempoLoop>,
    training_end_frame: f64,
}
impl Mixer {
    pub fn new(
        rate: u32,
        input_channels: usize,
        output_channels: usize,
        preview_input: bool,
    ) -> Self {
        let (sender, actions) = mpsc::channel();
        *lock(&ACTIONS) = Some(sender);
        CONTROLS.stream_frame.store(0, Ordering::Relaxed);
        CONTROLS.origin.store(0, Ordering::Relaxed);
        CONTROLS.pending_seek.store(NO_SEEK, Ordering::Relaxed);
        CONTROLS.playing.store(false, Ordering::Relaxed);
        Self {
            controls: CONTROLS.clone(),
            actions,
            record: None,
            playback: vec![],
            playback_rate: rate,
            playback_channels: 1,
            cursor: 0,
            frame: 0,
            rate,
            input_channels,
            output_channels,
            preview_input,
            click_waves: [
                (click_wave(rate, 1000.0), click_wave(rate, 1600.0)),
                (
                    colored_click(rate, 670.0, 2.7, 360.0),
                    colored_click(rate, 930.0, 2.7, 360.0),
                ),
                (
                    colored_click(rate, 560.0, 1.48, 125.0),
                    colored_click(rate, 805.0, 1.48, 125.0),
                ),
            ],
            silence_origin: 0,
            silence_beat: None,
            silent_streak: 0,
            silence_rng: (std::time::SystemTime::now()
                .duration_since(std::time::UNIX_EPOCH)
                .unwrap_or_default()
                .as_nanos() as u64)
                .max(1),
            take_beat_epoch: None,
            tempo_timeline: Vec::new(),
            tempo_loop: None,
            training_end_frame: 0.0,
        }
    }
    pub fn apply_actions(&mut self, analysis: &mut AnalysisInput, status: &AtomicU8) {
        for _ in 0..8 {
            let Ok(action) = self.actions.try_recv() else {
                break;
            };
            match action {
                Action::Anchor(reply) => {
                    let _ = reply.send(self.begin_take(analysis, status));
                }
                Action::Record(sink, reply) => {
                    let result = self.begin_take(analysis, status);
                    if result.is_ok() {
                        self.record = Some(sink);
                    }
                    let _ = reply.send(result);
                }
                Action::Finish(reply) => {
                    self.take_beat_epoch = None;
                    let end = self
                        .training_end()
                        .map_or(self.frame, |end| self.frame.min(end));
                    analysis.end(end);
                    RECORD_END.store(end, Ordering::Relaxed);
                    let record = self.record.take();
                    if let Some(sink) = &record {
                        sink.done.store(true, Ordering::Release);
                    }
                    let _ = reply.send((end, record));
                }
                Action::Load(samples, rate, channels, reply) => {
                    let previous = std::mem::replace(&mut self.playback, samples);
                    self.playback_rate = rate;
                    self.playback_channels = channels;
                    self.cursor = 0;
                    self.controls.position.store(0, Ordering::Relaxed);
                    let _ = reply.send(previous);
                }
                Action::TempoTimeline(stages, end, tempo_loop, reply) => {
                    let previous = std::mem::replace(&mut self.tempo_timeline, stages);
                    self.training_end_frame = end;
                    self.tempo_loop = tempo_loop;
                    let _ = reply.send(previous);
                }
            }
        }
        let seek = self.controls.pending_seek.swap(NO_SEEK, Ordering::Relaxed);
        if seek != NO_SEEK {
            self.cursor = seek.min(self.duration_frames());
        }
    }

    pub fn beat_enabled(&self) -> bool {
        self.controls.click.load(Ordering::Relaxed)
            && self.training_end().is_none_or(|end| self.frame < end)
    }

    fn training_end(&self) -> Option<u64> {
        (self.training_end_frame > 0.0
            && self.controls.tempo_timeline_enabled.load(Ordering::Relaxed))
        .then(|| {
            self.controls
                .origin
                .load(Ordering::Relaxed)
                .saturating_add(self.training_end_frame.ceil() as u64)
        })
    }

    pub fn take_input<'a>(&self, input: &'a [f32]) -> &'a [f32] {
        let Some(end) = self.training_end() else {
            return input;
        };
        let frames = end.saturating_sub(self.frame);
        let frames = frames.min((input.len() / self.input_channels) as u64);
        &input[..frames as usize * self.input_channels]
    }

    fn begin_take(
        &mut self,
        analysis: &mut AnalysisInput,
        status: &AtomicU8,
    ) -> Result<u64, &'static str> {
        if !analysis.begin(self.frame) {
            return Err("音头分析尚未就绪，无法开始练习");
        }
        self.controls.take_beat_count.store(0, Ordering::Release);
        self.take_beat_epoch =
            Some(self.controls.take_beat_epoch.fetch_add(1, Ordering::AcqRel) + 1);
        reset_take_status(status);
        RECORD_FAILED.store(false, Ordering::Relaxed);
        self.controls.origin.store(self.frame, Ordering::Relaxed);
        Ok(self.frame)
    }

    #[cfg(windows)]
    pub fn monitors_input(&self) -> bool {
        self.controls.monitor.load(Ordering::Relaxed) || self.preview_input
    }

    pub fn process(&mut self, input: &[f32], output: &mut [f32], wet: Option<[&[f32]; 2]>) {
        let record_input = self.take_input(input);
        if let Some(sink) = self.record.as_mut() {
            if !sink.failed.load(Ordering::Acquire)
                && sink.producer.push_slice(record_input) < record_input.len()
            {
                sink.failed.store(true, Ordering::Release);
            }
            if sink.failed.load(Ordering::Acquire) {
                RECORD_FAILED.store(true, Ordering::Relaxed);
            }
        }
        let monitor = self.controls.monitor.load(Ordering::Relaxed);
        let mg = if monitor {
            f32::from_bits(self.controls.monitor_gain.load(Ordering::Relaxed))
        } else if self.preview_input {
            1.0
        } else {
            0.0
        };
        let cg = f32::from_bits(self.controls.click_gain.load(Ordering::Relaxed));
        let sound = self.controls.click_sound.load(Ordering::Relaxed) as usize;
        let sound = sound.min(self.click_waves.len() - 1);
        let pan = f32::from_bits(self.controls.click_pan.load(Ordering::Relaxed));
        let divisions = self.controls.click_divisions.load(Ordering::Relaxed).max(1) as u64;
        let left_click_gain = 1.0 - pan.max(0.0);
        let right_click_gain = 1.0 + pan.min(0.0);
        let pg = f32::from_bits(self.controls.playback_gain.load(Ordering::Relaxed));
        let beat = f64::from_bits(self.controls.beat_frames.load(Ordering::Relaxed));
        let bar = self.controls.beats_per_bar.load(Ordering::Relaxed).max(1) as u64;
        let valid_beat = beat.is_finite() && beat >= 1.0;
        let click = valid_beat && self.controls.click.load(Ordering::Relaxed);
        let origin = self.controls.origin.load(Ordering::Relaxed);
        let timeline_enabled = self.controls.tempo_timeline_enabled.load(Ordering::Relaxed);
        let silence_limit = if valid_beat {
            self.controls.max_silent_beats.load(Ordering::Relaxed)
        } else {
            0
        };
        if silence_limit == 0 || self.silence_origin != origin {
            self.silence_origin = origin;
            self.silence_beat = None;
            self.silent_streak = 0;
        }
        let fixed_len = self.controls.fixed_len.load(Ordering::Acquire) as u64;
        let fixed_start = self.controls.fixed_start.load(Ordering::Relaxed);
        let fixed_bits: [u64; 8] =
            std::array::from_fn(|i| self.controls.fixed_bits[i].load(Ordering::Relaxed));
        let mut peak = 0f32;
        let frames = input.len() / self.input_channels;
        for i in 0..frames {
            let playing = self.controls.playing.load(Ordering::Relaxed);
            let time = if playing {
                self.cursor
            } else {
                (self.frame + i as u64).saturating_sub(origin)
            };
            let training_ended = timeline_enabled
                && !playing
                && self.training_end_frame > 0.0
                && time as f64 >= self.training_end_frame;
            let pulse = if !training_ended && (click || (silence_limit > 0 && !playing)) {
                let (beat_index, offset) = if timeline_enabled {
                    self.timeline_click_position(time, beat)
                } else {
                    click_position(time, beat)
                };
                let silent = if fixed_len > 0 && !playing && beat_index >= fixed_start {
                    let index = (beat_index - fixed_start) % fixed_len;
                    fixed_bits[(index / 52) as usize] & (1 << (index % 52)) != 0
                } else {
                    silence_limit > 0 && !playing && self.skip_beat(beat_index, silence_limit)
                };
                if click && cg > 0.0 && !playing && offset == 0 {
                    if let Some(epoch) = self.take_beat_epoch {
                        if let Some(slot) = self.controls.take_beats.get(beat_index as usize) {
                            slot.store(epoch * 4 + if silent { 2 } else { 1 }, Ordering::Release);
                            self.controls
                                .take_beat_count
                                .store(beat_index as u32 + 1, Ordering::Release);
                        }
                    }
                }
                if click && !silent {
                    let (normal, accent) = &self.click_waves[sound];
                    let (offset, subdivision) = if divisions > 1 && !timeline_enabled {
                        let (pulse_index, pulse_offset) =
                            click_position(time, beat / divisions as f64);
                        (pulse_offset, !pulse_index.is_multiple_of(divisions))
                    } else {
                        (offset, false)
                    };
                    let wave = if !subdivision && beat_index.is_multiple_of(bar) {
                        accent
                    } else {
                        normal
                    };
                    let gain = if subdivision { cg * 0.45 } else { cg };
                    wave.get(offset).copied().unwrap_or(0.0) * gain
                } else {
                    0.0
                }
            } else {
                0.0
            };
            for channel in 0..self.output_channels {
                let monitored = if monitor || self.preview_input {
                    let sample = match wet {
                        Some([left, right]) if self.output_channels == 1 => {
                            left[i] * 0.5 + right[i] * 0.5
                        }
                        Some(channels) => channels[channel.min(1)][i],
                        None => {
                            input[i * self.input_channels + channel.min(self.input_channels - 1)]
                        }
                    };
                    sample * mg
                } else {
                    0.0
                };
                let play = if playing {
                    self.play_sample(channel) * pg
                } else {
                    0.0
                };
                let pan_gain = match (self.output_channels, channel) {
                    (2.., 0) => left_click_gain,
                    (2.., 1) => right_click_gain,
                    _ => 1.0,
                };
                let sample = (monitored + play + pulse * pan_gain).clamp(-1.0, 1.0);
                if i * self.output_channels + channel < output.len() {
                    output[i * self.output_channels + channel] = sample;
                }
                peak = peak.max(sample.abs());
            }
            if playing {
                self.cursor += 1;
                if self.cursor >= self.duration_frames() {
                    self.controls.playing.store(false, Ordering::Relaxed);
                }
            }
        }
        self.frame += frames as u64;
        let silent_beat_number = if self.silent_streak > 0 {
            self.silence_beat.map_or(0, |beat| beat + 1)
        } else {
            0
        };
        self.controls
            .silent_beat_number
            .store(silent_beat_number, Ordering::Relaxed);
        self.controls.position.store(self.cursor, Ordering::Relaxed);
        self.controls
            .stream_frame
            .store(self.frame, Ordering::Relaxed);
        self.controls
            .output_peak
            .store(peak.to_bits(), Ordering::Relaxed);
    }
    fn timeline_click_position(&self, time: u64, initial_beat: f64) -> (u64, usize) {
        if let Some(tempo_loop) = &self.tempo_loop {
            return self.loop_click_position(time, initial_beat, tempo_loop);
        }
        let frame = time as f64;
        let index = self
            .tempo_timeline
            .partition_point(|stage| stage.frame <= frame);
        if index == 0 {
            return click_position(time, initial_beat);
        }
        let stage = &self.tempo_timeline[index - 1];
        let beat = (stage.beat + (frame - stage.frame) / stage.beat_frames).floor();
        // A mid-beat tempo change must preserve the pulse that already started.
        let pulse_stage = if beat >= stage.beat {
            index
        } else {
            self.tempo_timeline[..index].partition_point(|stage| stage.beat <= beat)
        };
        let start = if pulse_stage == 0 {
            beat * initial_beat
        } else {
            let stage = &self.tempo_timeline[pulse_stage - 1];
            stage.frame + (beat - stage.beat) * stage.beat_frames
        }
        .round() as u64;
        (beat as u64, time.saturating_sub(start) as usize)
    }

    fn loop_click_position(
        &self,
        time: u64,
        initial_beat: f64,
        tempo_loop: &TempoLoop,
    ) -> (u64, usize) {
        let frame = time as f64;
        let cycle = ((frame - tempo_loop.start_frame) / tempo_loop.frames)
            .floor()
            .max(0.0);
        let local_frame = frame - cycle * tempo_loop.frames;
        let index = self
            .tempo_timeline
            .partition_point(|stage| stage.frame <= local_frame);
        let local_beat = if index == 0 {
            local_frame / initial_beat
        } else {
            let stage = &self.tempo_timeline[index - 1];
            stage.beat + (local_frame - stage.frame) / stage.beat_frames
        };
        let beat = (local_beat + cycle * tempo_loop.beats).floor();
        // A loop boundary can fall in the middle of an already sounding beat.
        let pulse_cycle = ((beat - tempo_loop.start_beat) / tempo_loop.beats)
            .floor()
            .max(0.0);
        let local_pulse = beat - pulse_cycle * tempo_loop.beats;
        let pulse_stage = self
            .tempo_timeline
            .partition_point(|stage| stage.beat <= local_pulse);
        let local_start = if pulse_stage == 0 {
            local_pulse * initial_beat
        } else {
            let stage = &self.tempo_timeline[pulse_stage - 1];
            stage.frame + (local_pulse - stage.beat) * stage.beat_frames
        };
        let start = (local_start + pulse_cycle * tempo_loop.frames).round() as u64;
        (beat as u64, time.saturating_sub(start) as usize)
    }
    fn skip_beat(&mut self, beat: u64, limit: u32) -> bool {
        if self.silence_beat != Some(beat) {
            // Keep the first beat audible, including when enabling mid-beat.
            let follows_previous = beat.checked_sub(1) == self.silence_beat && beat > 0;
            self.silence_beat = Some(beat);
            self.silence_rng ^= self.silence_rng << 13;
            self.silence_rng ^= self.silence_rng >> 7;
            self.silence_rng ^= self.silence_rng << 17;
            let bar = self.controls.beats_per_bar.load(Ordering::Relaxed).max(1) as u64;
            let position = beat % bar;
            let audible_mask = self.controls.audible_beat_mask.load(Ordering::Relaxed);
            let fixed_audible = position < 32 && audible_mask & (1 << position) != 0;
            let needs_audible = !self.controls.allow_silent_bar.load(Ordering::Relaxed)
                && position == bar - 1
                && self.silent_streak as u64 >= bar - 1;
            let probability = self.controls.silence_probability.load(Ordering::Relaxed) as u64;
            if follows_previous
                && self.silent_streak < limit
                && !fixed_audible
                && !needs_audible
                && self.silence_rng % 100 < probability
            {
                self.silent_streak += 1;
            } else {
                self.silent_streak = 0;
            }
        }
        self.silent_streak > 0
    }
    fn duration_frames(&self) -> u64 {
        (self.playback.len() as u64 / self.playback_channels as u64) * self.rate as u64
            / self.playback_rate as u64
    }
    fn play_sample(&self, channel: usize) -> f32 {
        let position = self.cursor as f64 * self.playback_rate as f64 / self.rate as f64;
        let index = position.floor() as usize;
        let ch = channel.min(self.playback_channels as usize - 1);
        let a = self
            .playback
            .get(index * self.playback_channels as usize + ch)
            .copied()
            .unwrap_or(0.0);
        let b = self
            .playback
            .get((index + 1) * self.playback_channels as usize + ch)
            .copied()
            .unwrap_or(a);
        a + (b - a) * (position.fract() as f32)
    }
}
fn click_position(frame: u64, beat: f64) -> (u64, usize) {
    let index = (frame as f64 / beat).floor() as u64;
    let start = (index as f64 * beat).round() as u64;
    (index, frame.saturating_sub(start) as usize)
}

pub(crate) fn click_wave(rate: u32, frequency: f64) -> Vec<f32> {
    (0..rate.div_ceil(40))
        .map(|frame| {
            let elapsed = frame as f64 / rate as f64;
            ((elapsed * frequency * std::f64::consts::TAU).sin() * (-elapsed * 180.0).exp()) as f32
        })
        .collect()
}

fn colored_click(rate: u32, frequency: f64, overtone: f64, decay: f64) -> Vec<f32> {
    (0..rate.div_ceil(25))
        .map(|frame| {
            let elapsed = frame as f64 / rate as f64;
            let phase = elapsed * frequency * std::f64::consts::TAU;
            ((phase.sin() * 0.65 + (phase * overtone).sin() * 0.35) * (-elapsed * decay).exp())
                as f32
        })
        .collect()
}

fn send(action: Action) -> Result<(), String> {
    lock(&ACTIONS)
        .as_ref()
        .ok_or("请先打开声卡")?
        .send(action)
        .map_err(|_| "音频流已关闭".into())
}
fn receive<T>(receiver: mpsc::Receiver<T>) -> Result<T, String> {
    receiver
        .recv_timeout(std::time::Duration::from_secs(3))
        .map_err(|_| "音频设备未响应，请重新打开声卡".into())
}
fn end_take(recording: &mut Recording) -> Result<u64, String> {
    let (tx, rx) = mpsc::channel();
    send(Action::Finish(tx))?;
    let (frame, sink) = receive(rx)?;
    recording.active = false;
    if let Some(sink) = sink {
        recording.detached = Some(sink);
    }
    Ok(frame)
}

pub fn finish_recording() -> Result<(), String> {
    let sink = {
        let mut recording = lock(&RECORDING);
        if recording.active {
            end_take(&mut recording)?;
        }
        recording.detached.take()
    };
    if let Some(sink) = sink {
        sink.finish()?;
    }
    Ok(())
}

pub fn reset_recording() {
    *lock(&RECORDING) = Recording::default();
}
#[no_mangle]
pub unsafe extern "C" fn ac_record_begin(
    path: *const u8,
    length: usize,
    rate: u32,
    channels: u32,
) -> i64 {
    let result: Result<u64, (i64, String)> = (|| {
        if path.is_null() || length == 0 {
            return Err((-2, "录音路径为空".into()));
        }
        let mut recording = lock(&RECORDING);
        if recording.active || recording.detached.is_some() {
            return Err((-1, "上一段录音尚未结束".into()));
        }
        let path = std::str::from_utf8(std::slice::from_raw_parts(path, length))
            .map_err(|e| (-2, e.to_string()))?;
        let sink = RecordSink::new(path, rate, channels).map_err(|e| (-2, e))?;
        let (tx, rx) = mpsc::channel();
        send(Action::Record(sink, tx)).map_err(|e| (-1, e))?;
        let frame = receive(rx)
            .map_err(|e| (-1, e))?
            .map_err(|e| (-1, e.into()))?;
        recording.active = true;
        Ok(frame)
    })();
    match result {
        Ok(frame) => {
            clear_error();
            frame as i64
        }
        Err((code, e)) => {
            set_error(e);
            code
        }
    }
}
/// End detection and detach the writer at the same exclusive audio frame.
/// The caller can finalize the file independently with ac_record_end.
#[no_mangle]
pub extern "C" fn ac_end_take() -> i64 {
    match end_take(&mut lock(&RECORDING)) {
        Ok(frame) => {
            clear_error();
            frame as i64
        }
        Err(e) => {
            set_error(e);
            -1
        }
    }
}
#[no_mangle]
pub extern "C" fn ac_record_end() -> bool {
    match finish_recording() {
        Ok(()) => {
            clear_error();
            true
        }
        Err(e) => {
            set_error(e);
            false
        }
    }
}
#[no_mangle]
pub unsafe extern "C" fn ac_play_load(path: *const u8, length: usize) -> bool {
    let result = (|| {
        if path.is_null() {
            return Err("路径为空".into());
        }
        let path = std::str::from_utf8(std::slice::from_raw_parts(path, length))
            .map_err(|e| e.to_string())?;
        let (samples, rate, channels) = crate::file_audio::decode_all(path)?;
        let (tx, rx) = mpsc::channel();
        send(Action::Load(samples, rate, channels, tx))?;
        receive(rx).map(drop)
    })();
    match result {
        Ok(()) => {
            clear_error();
            true
        }
        Err(e) => {
            set_error(e);
            false
        }
    }
}
/// Controls contain only atomic values, safe to update without callback locks.
#[no_mangle]
pub extern "C" fn ac_control(key: u32, value: f64) {
    if !value.is_finite() {
        return;
    }
    let c = &CONTROLS;
    match key {
        0 => c.monitor.store(value != 0.0, Ordering::Relaxed),
        1 => c
            .monitor_gain
            .store((value.clamp(0.0, 2.0) as f32).to_bits(), Ordering::Relaxed),
        2 => c.click.store(value != 0.0, Ordering::Relaxed),
        3 => c
            .click_gain
            .store((value.clamp(0.0, 1.0) as f32).to_bits(), Ordering::Relaxed),
        4 => c
            .beat_frames
            .store(value.max(1.0).to_bits(), Ordering::Relaxed),
        5 => c
            .beats_per_bar
            .store(value.max(1.0) as u32, Ordering::Relaxed),
        6 => c.playing.store(value != 0.0, Ordering::Relaxed),
        7 => c
            .pending_seek
            .store((value.max(0.0) as u64).min(NO_SEEK - 1), Ordering::Relaxed),
        8 => c
            .playback_gain
            .store((value.clamp(0.0, 2.0) as f32).to_bits(), Ordering::Relaxed),
        9 => c.origin.store(value.max(0.0) as u64, Ordering::Relaxed),
        10 => c
            .max_silent_beats
            .store(value.clamp(0.0, 16.0) as u32, Ordering::Relaxed),
        11 => c
            .tempo_timeline_enabled
            .store(value != 0.0, Ordering::Relaxed),
        12 => c
            .click_sound
            .store(value.clamp(0.0, 2.0) as u32, Ordering::Relaxed),
        13 => c
            .click_pan
            .store((value.clamp(-1.0, 1.0) as f32).to_bits(), Ordering::Relaxed),
        14 => c
            .click_divisions
            .store(value.round().clamp(1.0, 6.0) as u32, Ordering::Relaxed),
        15 => c
            .fixed_len
            .store(value.clamp(0.0, 416.0) as u32, Ordering::Release),
        16 => c
            .fixed_start
            .store(value.max(0.0) as u64, Ordering::Relaxed),
        17..=24 => c.fixed_bits[(key - 17) as usize].store(value as u64, Ordering::Relaxed),
        25 => c
            .silence_probability
            .store(value.round().clamp(0.0, 100.0) as u32, Ordering::Relaxed),
        26 => c
            .audible_beat_mask
            .store(value.clamp(0.0, u32::MAX as f64) as u32, Ordering::Relaxed),
        27 => c.allow_silent_bar.store(value != 0.0, Ordering::Relaxed),
        _ => (),
    }
}

/// Installs capture-relative tempo stages as triples of frame, beat, and beat length.
#[no_mangle]
pub unsafe extern "C" fn ac_tempo_timeline(
    values: *const f64,
    count: usize,
    end_frame: f64,
) -> bool {
    install_tempo_timeline(values, count, end_frame, None)
}

/// Installs one pass of a tempo map and repeats it at the specified boundary.
#[no_mangle]
pub unsafe extern "C" fn ac_tempo_loop(
    values: *const f64,
    count: usize,
    end_frame: f64,
    start_frame: f64,
    start_beat: f64,
    frames: f64,
    beats: f64,
) -> bool {
    install_tempo_timeline(
        values,
        count,
        end_frame,
        Some(TempoLoop {
            start_frame,
            start_beat,
            frames,
            beats,
        }),
    )
}

unsafe fn install_tempo_timeline(
    values: *const f64,
    count: usize,
    end_frame: f64,
    tempo_loop: Option<TempoLoop>,
) -> bool {
    let result = (|| {
        if count > 100_000
            || (count != 0 && values.is_null())
            || !end_frame.is_finite()
            || end_frame < 0.0
            || tempo_loop.as_ref().is_some_and(|cycle| {
                !cycle.start_frame.is_finite()
                    || cycle.start_frame < 0.0
                    || !cycle.start_beat.is_finite()
                    || cycle.start_beat < 0.0
                    || !cycle.frames.is_finite()
                    || cycle.frames < 1.0
                    || !cycle.beats.is_finite()
                    || cycle.beats <= 0.0
            })
        {
            return Err("节拍器速度计划无效".into());
        }
        let mut stages = Vec::with_capacity(count);
        if count != 0 {
            let values = std::slice::from_raw_parts(values, count * 3);
            for stage in values.chunks_exact(3) {
                let [frame, beat, beat_frames] = [stage[0], stage[1], stage[2]];
                if !frame.is_finite()
                    || frame <= 0.0
                    || !beat.is_finite()
                    || beat <= 0.0
                    || !beat_frames.is_finite()
                    || beat_frames < 1.0
                    || stages
                        .last()
                        .is_some_and(|prev: &TempoStage| frame <= prev.frame || beat <= prev.beat)
                {
                    return Err("节拍器速度计划无效".into());
                }
                stages.push(TempoStage {
                    frame,
                    beat,
                    beat_frames,
                });
            }
        }
        let (tx, rx) = mpsc::channel();
        send(Action::TempoTimeline(stages, end_frame, tempo_loop, tx))?;
        receive(rx).map(drop)
    })();
    match result {
        Ok(()) => {
            clear_error();
            true
        }
        Err(e) => {
            set_error(e);
            false
        }
    }
}
#[no_mangle]
pub extern "C" fn ac_position(key: u32) -> f64 {
    let c = &CONTROLS;
    match key {
        0 => c.stream_frame.load(Ordering::Relaxed) as f64,
        1 => c.position.load(Ordering::Relaxed) as f64,
        2 => {
            if c.playing.load(Ordering::Relaxed) {
                1.0
            } else {
                0.0
            }
        }
        3 => f32::from_bits(c.output_peak.load(Ordering::Relaxed)) as f64,
        4 => RECORD_END.load(Ordering::Relaxed) as f64,
        5 => {
            if RECORD_FAILED.load(Ordering::Relaxed) {
                1.0
            } else {
                0.0
            }
        }
        6 => c.silent_beat_number.load(Ordering::Relaxed) as f64,
        7 => c.take_beat_count.load(Ordering::Acquire) as f64,
        8.. => c.take_beats.get((key - 8) as usize).map_or(0.0, |slot| {
            let value = slot.load(Ordering::Acquire);
            let epoch = c.take_beat_epoch.load(Ordering::Acquire);
            if value / 4 == epoch {
                (value % 4) as f64
            } else {
                0.0
            }
        }),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn standalone_click_uses_tone_pan_and_subdivision() {
        let mut mixer = Mixer::new(48000, 1, 2, false);
        mixer.controls = Arc::new(Controls::default());
        mixer.controls.click.store(true, Ordering::Relaxed);
        mixer
            .controls
            .click_pan
            .store(1f32.to_bits(), Ordering::Relaxed);
        mixer.controls.click_sound.store(2, Ordering::Relaxed);
        mixer.controls.click_divisions.store(2, Ordering::Relaxed);
        let mut output = [0f32; 32];
        mixer.process(&[0.0; 16], &mut output, None);
        assert!(output.chunks_exact(2).all(|sample| sample[0] == 0.0));
        assert_eq!(output[3], mixer.click_waves[2].1[1] * 0.25);
        mixer.frame = 14400;
        mixer.process(&[0.0; 16], &mut output, None);
        assert_eq!(output[3], mixer.click_waves[2].0[1] * (0.25 * 0.45));
        mixer.controls.click_divisions.store(1, Ordering::Relaxed);
        mixer.frame = 14400;
        mixer.process(&[0.0; 16], &mut output, None);
        assert_eq!(output, [0.0; 32]);
    }

    #[test]
    fn click_has_no_subdivisions_and_no_long_term_drift() {
        let normal = click_wave(48000, 1000.0);
        let accent = click_wave(48000, 1600.0);
        let click_sample = |frame, beat, bar| {
            let (index, offset) = click_position(frame, beat);
            let wave = if index.is_multiple_of(bar) {
                &accent
            } else {
                &normal
            };
            wave.get(offset).copied().unwrap_or(0.0)
        };
        let beat = 48000.0 * 60.0 / 137.0;
        for n in [0, 1, 32, 1000000] {
            let start = (n as f64 * beat).round() as u64;
            assert!(click_sample(start + 10, beat, 4).abs() > 0.01);
            assert_eq!(click_sample(start + 3000, beat, 4), 0.0);
        }
    }
    #[test]
    fn random_silence_mutes_whole_beats_and_caps_the_streak() {
        let mut mixer = Mixer::new(48000, 1, 1, false);
        mixer.controls = Arc::new(Controls::default());
        mixer.controls.click.store(true, Ordering::Relaxed);
        mixer
            .controls
            .beat_frames
            .store(64f64.to_bits(), Ordering::Relaxed);
        mixer.silence_rng = 1;
        let mut output = [0f32; 32];

        for limit in [1, 3, 0] {
            mixer
                .controls
                .max_silent_beats
                .store(limit, Ordering::Relaxed);
            mixer.controls.origin.store(mixer.frame, Ordering::Relaxed);
            let epoch = mixer
                .controls
                .take_beat_epoch
                .fetch_add(1, Ordering::AcqRel)
                + 1;
            mixer.take_beat_epoch = Some(epoch);
            let mut longest = 0;
            let mut streak = 0;
            for beat in 0..512 {
                mixer.process(&[0.0; 32], &mut output, None);
                let silent = output.iter().all(|&sample| sample == 0.0);
                let reported = mixer.controls.silent_beat_number.load(Ordering::Relaxed);
                assert_eq!(reported, if silent { beat + 1 } else { 0 });
                let saved = mixer.controls.take_beats[beat as usize].load(Ordering::Acquire);
                assert_eq!(saved, epoch * 4 + if silent { 2 } else { 1 });
                if beat == 0 {
                    assert!(!silent);
                }
                mixer.process(&[0.0; 32], &mut output, None);
                assert_eq!(silent, output.iter().all(|&sample| sample == 0.0));
                streak = if silent { streak + 1 } else { 0 };
                longest = longest.max(streak);
            }
            assert_eq!(longest, limit);
        }
    }

    #[test]
    fn random_silence_respects_probability_fixed_beats_and_whole_bars() {
        let mut mixer = Mixer::new(48000, 1, 1, false);
        mixer.controls = Arc::new(Controls::default());
        for (probability, mask, allow_bar, expected) in [
            (0, 0, true, [false; 4]),
            (100, 0b0101, true, [false, true, false, true]),
            (100, 0, false, [true, true, true, false]),
            (100, 0, true, [true; 4]),
        ] {
            mixer
                .controls
                .silence_probability
                .store(probability, Ordering::Relaxed);
            mixer
                .controls
                .audible_beat_mask
                .store(mask, Ordering::Relaxed);
            mixer
                .controls
                .allow_silent_bar
                .store(allow_bar, Ordering::Relaxed);
            mixer.silence_beat = None;
            mixer.silent_streak = 0;
            for beat in 0..4 {
                mixer.skip_beat(beat, 16);
            }
            for beat in 4..8 {
                assert_eq!(mixer.skip_beat(beat, 16), expected[(beat - 4) as usize]);
                assert_eq!(mixer.skip_beat(beat, 16), expected[(beat - 4) as usize]);
            }
        }
    }

    #[test]
    fn tempo_timeline_preserves_beat_numbers_and_stops_at_the_cutoff() {
        let mut mixer = Mixer::new(48000, 1, 1, false);
        mixer.controls = Arc::new(Controls::default());
        mixer.controls.click.store(true, Ordering::Relaxed);
        mixer
            .controls
            .beat_frames
            .store(24000f64.to_bits(), Ordering::Relaxed);
        mixer
            .controls
            .tempo_timeline_enabled
            .store(true, Ordering::Relaxed);
        mixer.tempo_timeline.push(TempoStage {
            frame: 96000.0,
            beat: 4.0,
            beat_frames: 19200.0,
        });
        mixer.training_end_frame = 172800.0;
        assert_eq!(mixer.timeline_click_position(95999, 24000.0).0, 3);
        assert_eq!(mixer.timeline_click_position(96000, 24000.0), (4, 0));
        assert_eq!(mixer.timeline_click_position(115210, 24000.0), (5, 10));
        mixer.frame = 172790;
        assert_eq!(mixer.take_input(&[0.0; 32]).len(), 10);
        let mut output = [0.0; 32];
        mixer.process(&[0.0; 32], &mut output, None);
        assert_eq!(output, [0.0; 32]);
        assert!(mixer.take_input(&[0.0; 32]).is_empty());
    }

    #[test]
    fn midbeat_tempo_change_keeps_the_metronome_on_integer_beats() {
        let mut mixer = Mixer::new(48000, 1, 1, false);
        mixer.tempo_timeline.push(TempoStage {
            frame: 108000.0,
            beat: 4.5,
            beat_frames: 48000.0,
        });
        assert_eq!(mixer.timeline_click_position(108000, 24000.0), (4, 12000));
        assert_eq!(mixer.timeline_click_position(131999, 24000.0), (4, 35999));
        assert_eq!(mixer.timeline_click_position(132000, 24000.0), (5, 0));
    }

    #[test]
    fn score_loop_repeats_tempo_without_resetting_beat_numbers() {
        let mut mixer = Mixer::new(48000, 1, 1, false);
        mixer.tempo_timeline.push(TempoStage {
            frame: 120000.0,
            beat: 5.0,
            beat_frames: 48000.0,
        });
        mixer.tempo_loop = Some(TempoLoop {
            start_frame: 96000.0,
            start_beat: 4.0,
            frames: 48000.0,
            beats: 1.5,
        });
        assert_eq!(mixer.timeline_click_position(96000, 24000.0), (4, 0));
        assert_eq!(mixer.timeline_click_position(120000, 24000.0), (5, 0));
        assert_eq!(mixer.timeline_click_position(144000, 24000.0), (5, 24000));
        assert_eq!(mixer.timeline_click_position(156000, 24000.0), (6, 0));
        assert_eq!(mixer.timeline_click_position(192000, 24000.0), (7, 0));
        assert_eq!(mixer.timeline_click_position(216010, 24000.0), (8, 10));
    }

    #[test]
    fn mixer_separates_monitor_dry_recording_and_playback_transport() {
        let mut mixer = Mixer::new(48000, 1, 2, false);
        mixer.controls = Arc::new(Controls::default());
        mixer.controls.click.store(false, Ordering::Relaxed);
        mixer.controls.monitor.store(true, Ordering::Relaxed);
        mixer
            .controls
            .monitor_gain
            .store(0.5f32.to_bits(), Ordering::Relaxed);
        let mut output = [0f32; 8];
        mixer.process(&[0.2, -0.4, 0.8, 0.0], &mut output, None);
        assert_eq!(output, [0.1, 0.1, -0.2, -0.2, 0.4, 0.4, 0.0, 0.0]);

        let path =
            std::env::temp_dir().join(format!("rhythm-wet-monitor-{}.wav", std::process::id()));
        let path_str = path.to_str().unwrap();
        mixer.record = Some(RecordSink::new(path_str, 48000, 1).unwrap());
        mixer.process(
            &[0.8, -0.8],
            &mut output[..4],
            Some([&[0.2, -0.2], &[0.4, -0.4]]),
        );
        assert_eq!(&output[..4], &[0.1, 0.2, -0.1, -0.2]);
        mixer.record.take().unwrap().finish().unwrap();
        let recorded = crate::file_audio::decode_all(path_str);
        std::fs::remove_file(path).unwrap();
        assert_eq!(recorded.unwrap(), (vec![0.8, -0.8], 48000, 1));

        mixer.controls.monitor.store(false, Ordering::Relaxed);
        mixer.playback = vec![0.3, 0.6, 0.9];
        mixer.playback_channels = 1;
        mixer
            .controls
            .playback_gain
            .store(1.0f32.to_bits(), Ordering::Relaxed);
        mixer.controls.playing.store(true, Ordering::Relaxed);
        mixer.process(&[0.8; 2], &mut output[..4], None);
        assert_eq!(&output[..4], &[0.3, 0.3, 0.6, 0.6]);
        assert_eq!(mixer.controls.position.load(Ordering::Relaxed), 2);
        mixer.controls.playing.store(false, Ordering::Relaxed);
        mixer.process(&[0.8; 2], &mut output[..4], None);
        assert_eq!(&output[..4], &[0.0; 4]);
        assert_eq!(mixer.controls.position.load(Ordering::Relaxed), 2);
        mixer.controls.playing.store(true, Ordering::Relaxed);
        mixer.process(&[0.8; 2], &mut output[..4], None);
        assert!(!mixer.controls.playing.load(Ordering::Relaxed));
        assert_eq!(mixer.controls.position.load(Ordering::Relaxed), 3);
    }
    #[test]
    fn wav_writer_preserves_raw_samples() {
        let path = std::env::temp_dir().join(format!("rhythm-writer-{}.wav", std::process::id()));
        let mut sink = RecordSink::new(path.to_str().unwrap(), 48000, 1).unwrap();
        sink.producer.push_slice(&[0.0, 0.4, -0.6]);
        sink.finish().unwrap();
        let (samples, rate, channels) =
            crate::file_audio::decode_all(path.to_str().unwrap()).unwrap();
        assert_eq!(samples, vec![0.0, 0.4, -0.6]);
        assert_eq!((rate, channels), (48000, 1));
        std::fs::remove_file(path).unwrap();
    }

    #[test]
    fn wav_creation_failure_is_reported_by_the_writer() {
        let path = std::env::temp_dir();
        let sink = RecordSink::new(path.to_str().unwrap(), 48000, 1).unwrap();
        assert!(sink.finish().is_err());
    }
}

#[no_mangle]
pub extern "C" fn ac_anchor() -> i64 {
    let (tx, rx) = mpsc::channel();
    let result = send(Action::Anchor(tx))
        .and_then(|_| receive(rx))
        .and_then(|frame| frame.map_err(str::to_owned));
    match result {
        Ok(frame) => {
            clear_error();
            frame as i64
        }
        Err(e) => {
            set_error(e);
            -1
        }
    }
}
