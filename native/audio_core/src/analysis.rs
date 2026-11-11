//! Shared sample-domain attack detector for live input and decoded files.
use crate::{
    live_analysis_results, lock,
    pcm_queue::{pcm_queue, Packet, PcmReader, PcmWriter},
};
use once_cell::sync::Lazy;
use std::collections::VecDeque;
use std::sync::{
    atomic::{AtomicBool, AtomicU64, Ordering},
    mpsc, Arc, Mutex,
};
use std::thread::JoinHandle;

#[derive(Default)]
struct Detector {
    minimum_peak: f64,
    rate: u32,
    channels: u32,
    count: u32,
    energy: f64,
    peak: f64,
    peak_reference: f64,
    audible: Option<f64>,
    fast: f64,
    reference: f64,
    last: Option<f64>,
    armed: bool,
}
impl Detector {
    fn process(&mut self, samples: &[f32], rate: u32, channels: u32, first_frame: u64) -> Vec<f64> {
        if self.rate != rate || self.channels != channels {
            *self = Self {
                minimum_peak: self.minimum_peak,
                rate,
                channels,
                armed: true,
                ..Default::default()
            };
        }
        let window = (rate as f64 / 1000.0).round().max(1.0) as u32;
        let mut events = Vec::new();
        for (frame, values) in samples.chunks_exact(channels as usize).enumerate() {
            let amplitude = values
                .iter()
                .filter(|v| v.is_finite())
                .map(|v| v.abs().min(1.0) as f64)
                .fold(0.0, f64::max);
            self.energy += amplitude * amplitude;
            self.peak = self.peak.max(amplitude);
            if self.audible.is_none() && amplitude >= self.minimum_peak.max(0.01) {
                self.audible = Some((first_frame + frame as u64) as f64 * 1000.0 / rate as f64);
            }
            self.count += 1;
            if self.count < window {
                continue;
            }
            events.extend(self.finish_window());
        }
        events
    }

    fn finish_window(&mut self) -> Option<f64> {
        if self.count == 0 {
            return None;
        }
        let mut event = None;
        let rms = (self.energy / self.count as f64).sqrt();
        let ms = self.count as f64 * 1000.0 / self.rate as f64;
        let fast_time = if rms > self.fast { 0.5 } else { 12.0 };
        self.fast = rms + (-ms / fast_time).exp() * (self.fast - rms);
        if self.fast < (0.005f64).max(self.reference * 1.15) {
            self.armed = true;
        }
        let rising = self.fast >= self.reference * 1.6 && self.fast - self.reference >= 0.005;
        let peak_rising =
            self.peak >= self.peak_reference * 1.35 && self.peak - self.peak_reference >= 0.01;
        if let Some(time) = self.audible {
            if self.fast >= 0.01
                && ((self.armed && rising) || peak_rising)
                && self.last.is_none_or(|last| time - last >= 20.0)
            {
                event = Some(time);
                self.last = Some(time);
                self.armed = false;
            }
        }
        self.reference = self.fast + (-ms / 35.0).exp() * (self.reference - self.fast);
        if self.peak > self.peak_reference {
            self.peak_reference = self.peak + (self.peak_reference - self.peak) * (-ms / 3.0).exp();
        } else {
            self.peak_reference *= (-ms / 50.0).exp();
        }
        self.count = 0;
        self.energy = 0.0;
        self.peak = 0.0;
        self.audible = None;
        event
    }
}
#[derive(Default)]
struct FileAnalysis {
    detector: Detector,
    events: VecDeque<f64>,
}
static FILE: Lazy<Mutex<FileAnalysis>> = Lazy::new(|| Mutex::new(FileAnalysis::default()));
static FILE_MODE: AtomicBool = AtomicBool::new(false);
static MINIMUM_PEAK: AtomicU64 = AtomicU64::new(0);

#[no_mangle]
pub extern "C" fn ac_set_detection_gate(db: f64) {
    let peak = if db.is_finite() {
        10.0f64.powf(db.clamp(-90.0, 0.0) / 20.0)
    } else {
        0.0
    };
    MINIMUM_PEAK.store(peak.to_bits(), Ordering::Relaxed);
}

pub fn process_file(samples: &[f32], rate: u32, channels: u32, first_frame: u64) {
    let mut file = lock(&FILE);
    let events = file.detector.process(samples, rate, channels, first_frame);
    file.events.extend(events);
}

pub fn finish_file() {
    let mut file = lock(&FILE);
    let last = file.detector.finish_window();
    file.events.extend(last);
}

pub struct AnalysisResults {
    events: Mutex<mpsc::Receiver<(u64, f64)>>,
    generation: AtomicU64,
    progress: Mutex<Option<(u64, u64)>>,
    finalized_generation: AtomicU64,
    finalized_frame: AtomicU64,
}

impl AnalysisResults {
    fn read(&self, output: &mut [f64]) -> usize {
        let generation = self.generation.load(Ordering::Acquire);
        let events = lock(&self.events);
        let mut written = 0;
        while written < output.len() {
            let Ok((session, time)) = events.try_recv() else {
                break;
            };
            if session == generation {
                output[written] = time;
                written += 1;
            }
        }
        written
    }

    fn processed_through(&self) -> Option<u64> {
        let progress = lock(&self.progress);
        let (generation, frame) = (*progress)?;
        (generation == self.generation.load(Ordering::Acquire)).then_some(frame)
    }

    fn wait(&self, frame: u64) -> bool {
        let generation = self.generation.load(Ordering::Acquire);
        let deadline = std::time::Instant::now() + std::time::Duration::from_secs(3);
        loop {
            if generation != 0
                && self.finalized_generation.load(Ordering::Acquire) == generation
                && self.finalized_frame.load(Ordering::Relaxed) == frame
            {
                return true;
            }
            if std::time::Instant::now() >= deadline {
                return false;
            }
            std::thread::sleep(std::time::Duration::from_millis(1));
        }
    }
}
pub struct AnalysisInput {
    producer: PcmWriter,
    results: Arc<AnalysisResults>,
    active: bool,
    stop: Arc<AtomicBool>,
    thread: Option<JoinHandle<()>>,
}
impl AnalysisInput {
    pub fn new(rate: u32, channels: u32) -> (Self, Arc<AnalysisResults>) {
        let (producer, consumer) = pcm_queue(rate as usize * 4, channels as usize);
        let (events, receiver) = mpsc::channel();
        let results = Arc::new(AnalysisResults {
            events: Mutex::new(receiver),
            generation: AtomicU64::new(0),
            progress: Mutex::new(None),
            finalized_generation: AtomicU64::new(0),
            finalized_frame: AtomicU64::new(0),
        });
        let stop = Arc::new(AtomicBool::new(false));
        let end = stop.clone();
        let worker_results = results.clone();
        let thread = std::thread::spawn(move || {
            run_worker(consumer, rate, channels, &events, &worker_results, &end);
        });
        (
            Self {
                producer,
                results: results.clone(),
                active: false,
                stop,
                thread: Some(thread),
            },
            results,
        )
    }

    pub fn begin(&mut self, frame: u64) -> bool {
        let generation = self.results.generation.load(Ordering::Relaxed) + 1;
        if self.active || !self.producer.start(frame, generation) {
            return false;
        }
        self.results.generation.store(generation, Ordering::Release);
        self.active = true;
        true
    }

    pub fn end(&mut self, frame: u64) {
        if self.active {
            self.producer.end(frame);
            self.active = false;
        }
    }

    pub fn is_active(&self) -> bool {
        self.active
    }

    pub fn push(&mut self, samples: &[f32], first_frame: u64, discontinuity: bool) -> bool {
        !self.active || self.producer.push(samples, first_frame, discontinuity)
    }
}

fn run_worker(
    mut consumer: PcmReader,
    rate: u32,
    channels: u32,
    events: &mpsc::Sender<(u64, f64)>,
    results: &AnalysisResults,
    stop: &AtomicBool,
) {
    let mut buffer = vec![0f32; 8192];
    let mut detector = Detector::default();
    let mut generation = 0;
    let mut next_frame = 0;
    let mut continuous = false;
    loop {
        let stopping = stop.load(Ordering::Acquire);
        match consumer.read(&mut buffer) {
            Some(Packet::Start {
                frame,
                generation: session,
            }) => {
                detector = Detector {
                    minimum_peak: f64::from_bits(MINIMUM_PEAK.load(Ordering::Relaxed)),
                    ..Default::default()
                };
                generation = session;
                next_frame = frame;
                continuous = true;
                *lock(&results.progress) = Some((generation, frame));
            }
            Some(Packet::Samples {
                first_frame,
                len,
                discontinuity,
            }) => {
                if discontinuity || next_frame != first_frame {
                    // The gap cannot be used to infer missed attacks.
                    continuous = false;
                    detector = Detector {
                        minimum_peak: detector.minimum_peak,
                        ..Default::default()
                    };
                }
                for time in detector.process(&buffer[..len], rate, channels, first_frame) {
                    let _ = events.send((generation, time));
                }
                next_frame = first_frame + (len / channels as usize) as u64;
                if continuous {
                    // Samples from the unfinished window can still produce an
                    // onset. Publish only complete windows, after sending events.
                    *lock(&results.progress) =
                        Some((generation, next_frame - u64::from(detector.count)));
                }
            }
            Some(Packet::End(frame)) => {
                if next_frame == frame {
                    if let Some(time) = detector.finish_window() {
                        let _ = events.send((generation, time));
                    }
                    if continuous {
                        *lock(&results.progress) = Some((generation, frame));
                    }
                }
                results.finalized_frame.store(frame, Ordering::Relaxed);
                results
                    .finalized_generation
                    .store(generation, Ordering::Release);
            }
            None if stopping => break,
            None => std::thread::sleep(std::time::Duration::from_millis(1)),
        }
    }
}
impl Drop for AnalysisInput {
    fn drop(&mut self) {
        self.stop.store(true, Ordering::Release);
        if let Some(thread) = self.thread.take() {
            let _ = thread.join();
        }
    }
}
#[no_mangle]
pub extern "C" fn ac_analysis_reset(enabled: bool) {
    *lock(&FILE) = FileAnalysis {
        detector: Detector {
            minimum_peak: f64::from_bits(MINIMUM_PEAK.load(Ordering::Relaxed)),
            ..Default::default()
        },
        ..Default::default()
    };
    FILE_MODE.store(enabled, Ordering::Release);
}
#[no_mangle]
pub extern "C" fn ac_analysis_wait(frame: u64) -> bool {
    live_analysis_results().is_some_and(|results| results.wait(frame))
}

#[no_mangle]
pub extern "C" fn ac_analysis_progress() -> i64 {
    live_analysis_results()
        .and_then(|results| results.processed_through())
        .and_then(|frame| i64::try_from(frame).ok())
        .unwrap_or(-1)
}
#[no_mangle]
pub unsafe extern "C" fn ac_read_onsets(out: *mut f64, capacity: usize) -> usize {
    if out.is_null() || capacity == 0 {
        return 0;
    }
    let output = std::slice::from_raw_parts_mut(out, capacity);
    if FILE_MODE.load(Ordering::Acquire) {
        let mut file = lock(&FILE);
        let n = file.events.len().min(capacity);
        for (slot, time) in output.iter_mut().zip(file.events.drain(..n)) {
            *slot = time;
        }
        n
    } else {
        live_analysis_results().map_or(0, |results| results.read(output))
    }
}
#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn gate_rejects_quiet_attack_and_preserves_loud_attack_time() {
        let mut samples = vec![0.0; 4800];
        samples[480..528].fill(0.05);
        samples[2880..2928].fill(0.5);
        assert_eq!(
            Detector::default().process(&samples, 48000, 1, 0),
            vec![10.0, 60.0]
        );
        let mut gated = Detector {
            minimum_peak: 0.1,
            ..Default::default()
        };
        assert_eq!(gated.process(&samples, 48000, 1, 0), vec![60.0]);
    }

    #[test]
    fn silence_sustain_and_chunk_boundaries_are_stable() {
        let mut samples = vec![0f32; 48000];
        for (i, s) in samples.iter_mut().enumerate().skip(4800) {
            *s = 0.5 * ((i as f64) * std::f64::consts::TAU * 110.0 / 48000.0).cos() as f32;
        }
        let mut whole = Detector::default();
        let expected = whole.process(&samples, 48000, 1, 0);
        assert_eq!(expected.len(), 1);
        assert!((expected[0] - 100.0).abs() < 2.0);
        let mut blocked = Detector::default();
        let mut actual = vec![];
        for (i, block) in samples.chunks(733).enumerate() {
            actual.extend(blocked.process(block, 48000, 1, (i * 733) as u64));
        }
        assert_eq!(actual, expected);
        assert!(Detector::default()
            .process(&[0.001; 9600], 48000, 1, 0)
            .is_empty());
    }

    fn analyze_queued(start: u64, end: u64, delay: std::time::Duration) -> Vec<f64> {
        let (mut producer, consumer) = pcm_queue(48000, 1);
        let (events, receiver) = mpsc::channel();
        let results = AnalysisResults {
            events: Mutex::new(receiver),
            generation: AtomicU64::new(1),
            progress: Mutex::new(None),
            finalized_generation: AtomicU64::new(0),
            finalized_frame: AtomicU64::new(0),
        };
        let mut samples = vec![0.0; (end - start) as usize];
        samples[4800..4816].fill(0.8);
        samples[9600..].fill(0.8);
        assert!(producer.start(start, 1));
        for (block, samples) in samples.chunks(512).enumerate() {
            assert!(producer.push(samples, start + (block * 512) as u64, false));
        }
        producer.end(end);
        // Hold the actual worker loop off the queue while the callback's PCM
        // and end frame are already available.
        std::thread::sleep(delay);
        run_worker(
            consumer,
            48000,
            1,
            &events,
            &results,
            &AtomicBool::new(true),
        );
        assert!(results.wait(end));
        assert_eq!(results.processed_through(), Some(end));
        let mut output = [0.0; 8];
        let count = results.read(&mut output);
        output[..count].to_vec()
    }

    #[test]
    fn one_hundred_ms_worker_delay_preserves_attack_frames_and_stop_tail() {
        use std::time::Duration;
        let start = 24000;
        let end = start + 9606;
        let immediate = analyze_queued(start, end, Duration::ZERO);
        let delayed = analyze_queued(start, end, Duration::from_millis(100));
        assert_eq!(immediate, vec![600.0, 700.0]);
        assert_eq!(delayed, immediate);
    }

    #[test]
    fn subsequent_attacks_keep_their_positions_across_a_missing_block() {
        let (mut producer, consumer) = pcm_queue(480, 1);
        let (events, receiver) = mpsc::channel();
        let results = AnalysisResults {
            events: Mutex::new(receiver),
            generation: AtomicU64::new(1),
            progress: Mutex::new(None),
            finalized_generation: AtomicU64::new(0),
            finalized_frame: AtomicU64::new(0),
        };
        assert!(producer.start(5000, 1));
        assert!(producer.push(&[0.0; 24], 5000, false));
        assert!(producer.push(&[0.8; 48], 5200, false));
        producer.end(5248);
        run_worker(
            consumer,
            48000,
            1,
            &events,
            &results,
            &AtomicBool::new(true),
        );
        let mut output = [0.0; 1];
        assert_eq!(results.read(&mut output), 1);
        assert_eq!(output[0], 5200.0 * 1000.0 / 48000.0);
        assert_eq!(results.processed_through(), Some(5000));
    }

    #[test]
    fn progress_waits_for_analysis_and_excludes_the_unfinished_window() {
        let (mut producer, consumer) = pcm_queue(480, 1);
        let (events, receiver) = mpsc::channel();
        let results = AnalysisResults {
            events: Mutex::new(receiver),
            generation: AtomicU64::new(1),
            progress: Mutex::new(None),
            finalized_generation: AtomicU64::new(0),
            finalized_frame: AtomicU64::new(0),
        };
        assert!(producer.start(48000, 1));
        assert!(producer.push(&[0.8; 60], 48000, false));
        assert_eq!(results.processed_through(), None);
        run_worker(
            consumer,
            48000,
            1,
            &events,
            &results,
            &AtomicBool::new(true),
        );
        assert_eq!(results.processed_through(), Some(48048));
        let mut output = [0.0; 2];
        assert_eq!(results.read(&mut output), 1);
        assert_eq!(output[0], 1000.0);
        results.generation.store(2, Ordering::Release);
        assert_eq!(results.processed_through(), None);
    }
}
