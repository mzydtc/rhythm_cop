#![allow(clippy::missing_safety_doc)]

mod analysis;
mod file_audio;
mod pcm_queue;
mod transport;
#[cfg(windows)]
mod vst_effect;

use once_cell::sync::Lazy;
use rtaudio::{
    Api, Buffers, DeviceInfo, DeviceParams, Host, SampleFormat, StreamHandle, StreamOptions,
    StreamStatus,
};
use std::collections::HashMap;
use std::ffi::CString;
use std::sync::atomic::{AtomicBool, AtomicU32, AtomicU8, Ordering};
use std::sync::{mpsc, Arc, Mutex, MutexGuard};
use std::time::{Duration, Instant};

#[repr(C)]
pub struct AcDeviceInfo {
    pub id: u32,
    pub name: *const u8,
    pub name_len: usize,
}

#[repr(C)]
pub struct AcAudioBuffer {
    pub frames: *const f32,
    pub frame_count: u32,
    pub channels: u32,
    pub sample_rate: u32,
    pub timestamp_ms: f64,
}

struct Capture {
    consumer: pcm_queue::PcmReader,
    analysis: Arc<analysis::AnalysisResults>,
    channels: u32,
    sample_rate: u32,
    buffer_frames: usize,
    status: Arc<AtomicU8>,
    error: Arc<Mutex<Option<String>>>,
    effect_error: Option<String>,
    simulated_hits: Option<Arc<AtomicU32>>,
}

const SIMULATED_INPUT_ID: u32 = 0;
const DRIVER_INPUT_GAP: u8 = 1;
const WAVEFORM_QUEUE_FULL: u8 = 2;
const ANALYSIS_QUEUE_FULL: u8 = 4;
const DEVICE_FAILED: u8 = 8;
const BEAT_OUTPUT_GAP: u8 = 16;
const EFFECT_FAILED: u8 = 32;

struct SimulatedInput {
    hits: Arc<AtomicU32>,
    pulse: Vec<f32>,
    offset: usize,
    samples: Vec<f32>,
}

impl SimulatedInput {
    fn new(rate: u32, buffer_frames: usize, hits: Arc<AtomicU32>) -> Self {
        let pulse = transport::click_wave(rate, 540.0)
            .into_iter()
            .map(|sample| sample * 0.65)
            .collect::<Vec<_>>();
        Self {
            hits,
            offset: pulse.len(),
            pulse,
            samples: vec![0.0; buffer_frames.max(1)],
        }
    }

    fn render(&mut self, frames: usize) -> &[f32] {
        if self.offset == self.pulse.len()
            && self
                .hits
                .fetch_update(Ordering::Relaxed, Ordering::Relaxed, |hits| {
                    hits.checked_sub(1)
                })
                .is_ok()
        {
            self.offset = 0;
        }
        let count = frames.min(self.pulse.len() - self.offset);
        self.samples[..count].copy_from_slice(&self.pulse[self.offset..self.offset + count]);
        self.samples[count..frames].fill(0.0);
        self.offset += count;
        &self.samples[..frames]
    }
}

fn input_discontinuity(stream_status: StreamStatus, first_frame: u64) -> bool {
    // A driver can mark the first packet discontinuous when its stream starts.
    // There is no earlier sample in our timeline for that packet to follow.
    first_frame != 0 && stream_status.contains(StreamStatus::INPUT_OVERFLOW)
}

fn reset_take_status(status: &AtomicU8) {
    status.fetch_and(DEVICE_FAILED | EFFECT_FAILED, Ordering::Relaxed);
}

impl Capture {
    fn read(&mut self, output: &mut [f32]) -> (u32, f64) {
        let Some(pcm_queue::Packet::Samples {
            first_frame, len, ..
        }) = self.consumer.read(output)
        else {
            return (0, 0.0);
        };
        let frames = len as u32 / self.channels;
        let last_frame = (first_frame + u64::from(frames)).saturating_sub(1);
        let timestamp = last_frame as f64 * 1000.0 / f64::from(self.sample_rate);
        (frames, timestamp)
    }
}

#[derive(Clone)]
struct DeviceDescription {
    id: u32,
    name: CString,
}

struct Client {
    commands: mpsc::Sender<Command>,
    pending_stop: Option<mpsc::Receiver<()>>,
    devices: Vec<DeviceDescription>,
    capture: Option<Capture>,
    outputs: Vec<DeviceDescription>,
}

static INPUT_CHANNEL: AtomicU32 = AtomicU32::new(0);
static OUTPUT_CHANNEL: AtomicU32 = AtomicU32::new(0);
static OUTPUT_DEVICE: AtomicU32 = AtomicU32::new(u32::MAX);
static OUTPUT_COUNT: AtomicU32 = AtomicU32::new(2);

#[cfg_attr(not(windows), allow(dead_code))]
struct EffectConfig {
    path: String,
    state: Vec<u8>,
}

#[cfg(windows)]
impl EffectConfig {
    fn open(
        &self,
        rate: u32,
        frames: usize,
        offline: bool,
    ) -> Result<vst_effect::VstEffect, String> {
        let state = vst_effect::PluginState::decode(&self.state)?;
        vst_effect::VstEffect::open(
            std::path::Path::new(&self.path),
            rate,
            frames,
            offline,
            &state,
        )
    }
}

#[cfg(windows)]
struct EditorSession {
    request: u64,
    editor: vst_effect::Editor,
    reply: mpsc::Sender<Result<Vec<u8>, String>>,
}

#[cfg(windows)]
impl EditorSession {
    fn finish(self) {
        let _ = self.reply.send(self.editor.finish());
    }
}

enum Command {
    OutputCaps(u32, u32, mpsc::Sender<Result<Vec<u32>, String>>),
    Describe(u32, mpsc::Sender<Result<Vec<u32>, String>>),
    Outputs(u32, mpsc::Sender<Result<Vec<DeviceDescription>, String>>),
    Refresh(mpsc::Sender<Result<Vec<DeviceDescription>, String>>),
    Start {
        id: u32,
        sample_rate: u32,
        channels: u32,
        frames: u32,
        effect: Option<EffectConfig>,
        reply: mpsc::Sender<Result<Capture, String>>,
    },
    #[cfg(windows)]
    ProbeEffect(EffectConfig, u32, usize, mpsc::Sender<Result<(), String>>),
    #[cfg(windows)]
    RenderEffect(
        EffectConfig,
        String,
        String,
        mpsc::Sender<Result<(), String>>,
    ),
    #[cfg(windows)]
    EditEffect(
        u64,
        EffectConfig,
        u32,
        usize,
        mpsc::Sender<Result<Vec<u8>, String>>,
    ),
    #[cfg(windows)]
    CloseEffectEditor(u64),
    Stop(mpsc::Sender<()>),
}

struct Backend {
    host: Option<Host>,
}
struct Device {
    id: u32,
    backend: usize,
    info: DeviceInfo,
    description: DeviceDescription,
    incompatible_asio_output: bool,
}

// Every RtAudio object is created, operated and destroyed on one STA thread.
// No unsafe Send implementation is needed for Host or StreamHandle.
struct AudioWorker {
    backends: Vec<Backend>,
    devices: Vec<Device>,
    stream: Option<(usize, StreamHandle)>,
    ids: HashMap<(i32, String, u32), u32>,
    next_id: u32,
    simulated_backend: Option<usize>,
}

impl AudioWorker {
    fn new() -> Self {
        Self {
            backends: Vec::new(),
            devices: Vec::new(),
            stream: None,
            ids: HashMap::new(),
            next_id: 1,
            simulated_backend: None,
        }
    }

    fn refresh(&mut self) -> Result<Vec<DeviceDescription>, String> {
        if self.stream.is_some() {
            return Err("请先停止录音，再刷新输入设备。".into());
        }
        self.backends.clear();
        self.devices.clear();
        self.simulated_backend = None;
        let mut errors = Vec::new();
        for (api, label) in input_apis() {
            let host = match Host::new(api) {
                Ok(host) => host,
                Err(error) => {
                    errors.push(format!("{label}: {error}"));
                    continue;
                }
            };
            host.show_warnings(false);
            let mut infos: Vec<_> = host.iter_input_devices().collect();
            infos.sort_by_key(|info| !info.is_default_input);
            let backend = self.backends.len();
            let mut occurrences = HashMap::<String, u32>::new();
            for info in infos {
                let ordinal = occurrences.entry(info.name.clone()).or_default();
                *ordinal += 1;
                let key = (api as i32, info.name.clone(), *ordinal);
                let id = *self.ids.entry(key).or_insert_with(|| {
                    let id = self.next_id;
                    self.next_id += 1;
                    id
                });
                let suffix = if *ordinal > 1 {
                    format!(" ({ordinal})")
                } else {
                    String::new()
                };
                let name =
                    CString::new(format!("[{label}] {}{suffix}", info.name).replace('\0', "�"))
                        .map_err(|error| error.to_string())?;
                let description = DeviceDescription { id, name };
                // Realtek ASIO has reported 32-bit output while allocating only
                // 24 bits per sample. RtAudio copies according to the reported format.
                let incompatible_asio_output =
                    api == Api::WindowsASIO && info.name.eq_ignore_ascii_case("Realtek ASIO");
                self.devices.push(Device {
                    id,
                    backend,
                    info,
                    description,
                    incompatible_asio_output,
                });
            }
            if api != Api::WindowsASIO && host.iter_output_devices().next().is_some() {
                self.simulated_backend = Some(backend);
            }
            self.backends.push(Backend { host: Some(host) });
        }
        if self.backends.is_empty() {
            return Err(format!("无法初始化音频后端：{}", errors.join("；")));
        }
        // Keep the device visible with a specific error on stream open, but let
        // compatible hardware take priority when the app picks its first input.
        self.devices
            .sort_by_key(|device| device.incompatible_asio_output);
        let mut devices: Vec<_> = self
            .devices
            .iter()
            .map(|device| device.description.clone())
            .collect();
        if self.simulated_backend.is_some() {
            devices.push(DeviceDescription {
                id: SIMULATED_INPUT_ID,
                name: c"[测试] 模拟声卡（鼠标）".into(),
            });
        }
        Ok(devices)
    }

    fn simulated_backend(&self) -> Result<usize, String> {
        self.simulated_backend
            .ok_or_else(|| "模拟声卡需要可用的音频输出设备。".into())
    }

    fn output_host(&self, input: u32) -> Result<&Host, String> {
        let backend = if input == SIMULATED_INPUT_ID {
            self.simulated_backend()?
        } else {
            self.devices
                .iter()
                .find(|d| d.id == input)
                .ok_or("输入不存在")?
                .backend
        };
        self.backends[backend]
            .host
            .as_ref()
            .ok_or_else(|| "请先关闭音频流".into())
    }

    fn describe(&self, id: u32) -> Result<Vec<u32>, String> {
        if id == SIMULATED_INPUT_ID {
            let mut rates: Vec<_> = self
                .output_host(id)?
                .iter_output_devices()
                .flat_map(|info| info.sample_rates)
                .filter(|rate| (8_000..=384_000).contains(rate))
                .collect();
            rates.sort_unstable();
            rates.dedup();
            let mut values = vec![1, 0];
            values.extend(rates);
            return Ok(values);
        }
        let device = self
            .devices
            .iter()
            .find(|d| d.id == id)
            .ok_or("设备不存在")?;
        let mut values = vec![device.info.input_channels, device.info.output_channels];
        values.extend_from_slice(&device.info.sample_rates);
        Ok(values)
    }
    fn output_caps(&self, input: u32, output: u32) -> Result<Vec<u32>, String> {
        let host = self.output_host(input)?;
        let info = host
            .iter_output_devices()
            .find(|d| d.id.0 == output)
            .ok_or("输出不存在")?;
        let mut values = vec![info.output_channels];
        values.extend_from_slice(&info.sample_rates);
        Ok(values)
    }
    fn outputs(&self, id: u32) -> Result<Vec<DeviceDescription>, String> {
        let host = self.output_host(id)?;
        let mut outputs: Vec<_> = host.iter_output_devices().collect();
        if id == SIMULATED_INPUT_ID {
            outputs.sort_by_key(|info| !info.is_default_output);
        } else if cfg!(target_os = "macos") {
            let input = self
                .devices
                .iter()
                .find(|device| device.id == id)
                .map(|device| device.info.id);
            outputs.sort_by_key(|info| (Some(info.id) != input, !info.is_default_output));
        }
        outputs
            .into_iter()
            .map(|info| {
                Ok(DeviceDescription {
                    id: info.id.0,
                    name: CString::new(info.name.replace('\0', "�")).map_err(|e| e.to_string())?,
                })
            })
            .collect()
    }
    fn start(
        &mut self,
        id: u32,
        sample_rate: u32,
        channels: u32,
        frames: u32,
        _effect: Option<EffectConfig>,
    ) -> Result<Capture, String> {
        self.stop();
        validate_parameters(sample_rate, channels, frames)?;
        let simulated = id == SIMULATED_INPUT_ID;
        let first_channel = INPUT_CHANNEL.load(Ordering::Relaxed);
        let (backend, device) = if simulated {
            if channels != 1 || first_channel != 0 {
                return Err("模拟声卡仅支持一个输入通道。".into());
            }
            (self.simulated_backend()?, None)
        } else {
            let device = self
                .devices
                .iter()
                .find(|device| device.id == id)
                .ok_or("所选输入设备不存在或已断开，请刷新设备列表。")?;
            if device.incompatible_asio_output {
                return Err("Realtek ASIO 的输出缓冲区不兼容，无法安全打开双工流。请选择同一声卡的 WASAPI 输入和输出。".into());
            }
            if channels.saturating_add(first_channel) > device.info.input_channels {
                return Err(format!(
                    "所选设备仅支持 {} 个输入通道。",
                    device.info.input_channels
                ));
            }
            (device.backend, Some(&device.info))
        };
        let params = device.map(|info| DeviceParams {
            device_id: info.id,
            num_channels: channels,
            first_channel,
        });
        let host_ref = self.backends[backend]
            .host
            .as_ref()
            .ok_or("音频设备尚未就绪，请刷新设备列表。")?;
        let requested_output = OUTPUT_DEVICE.load(Ordering::Relaxed);
        let output_info = if requested_output == u32::MAX
            && device.is_some_and(|info| info.output_channels > 0)
        {
            device.cloned()
        } else if (simulated || cfg!(target_os = "macos")) && requested_output == u32::MAX {
            host_ref
                .iter_output_devices()
                .min_by_key(|info| !info.is_default_output)
        } else {
            host_ref.iter_output_devices().find(|info| {
                if requested_output == u32::MAX {
                    device.is_some_and(|device| info.name == device.name)
                } else {
                    info.id.0 == requested_output
                }
            })
        }
        .ok_or(if simulated || cfg!(target_os = "macos") {
            "请选择可用的音频输出设备。"
        } else {
            "请选择同一声卡的输出设备，建议使用 ASIO 驱动。"
        })?;
        let output_channels = OUTPUT_COUNT
            .load(Ordering::Relaxed)
            .min(output_info.output_channels);
        let output_first = OUTPUT_CHANNEL.load(Ordering::Relaxed);
        if output_channels == 0 || output_first + output_channels > output_info.output_channels {
            return Err("输出通道范围不受支持".into());
        }
        if device.is_some_and(|info| !info.sample_rates.contains(&sample_rate))
            || !output_info.sample_rates.contains(&sample_rate)
        {
            return Err("输入或输出设备不支持所选采样率".into());
        }
        let output_params = DeviceParams {
            device_id: output_info.id,
            num_channels: output_channels,
            first_channel: output_first,
        };
        let host = self.backends[backend].host.take().unwrap();
        let stream_error = Arc::new(Mutex::new(None));
        let error_callback = Arc::clone(&stream_error);
        let status = Arc::new(AtomicU8::new(0));
        let error_status = Arc::clone(&status);
        let options = StreamOptions::default();
        let mut stream = match host.open_stream(
            Some(output_params),
            params,
            SampleFormat::Float32,
            sample_rate,
            frames,
            options,
            move |error| {
                *lock(&error_callback) = Some(format!("录音设备发生错误：{error}"));
                error_status.fetch_or(DEVICE_FAILED, Ordering::Release);
            },
        ) {
            Ok(stream) => stream,
            Err((host, error)) => {
                self.backends[backend].host = Some(host);
                return Err(format!(
                    "无法打开输入设备，请检查设备占用、麦克风权限及采样率：{error}"
                ));
            }
        };
        let actual_sample_rate = stream.info().sample_rate;
        let buffer_frames = stream.info().max_frames;
        if !(8_000..=384_000).contains(&actual_sample_rate) || buffer_frames == 0 {
            self.backends[backend].host = Some(stream.close());
            return Err("声卡返回了无效的采样率或缓冲大小。".into());
        }
        #[cfg(windows)]
        let mut effect_error = None;
        #[cfg(windows)]
        let mut effect = _effect.and_then(|config| {
            match config.open(actual_sample_rate, buffer_frames, false) {
                Ok(effect) => Some(effect),
                Err(error) => {
                    effect_error = Some(format!("VST3 监听已旁通：{error}"));
                    status.fetch_or(EFFECT_FAILED, Ordering::Relaxed);
                    None
                }
            }
        });
        #[cfg(not(windows))]
        let effect_error = None;
        let (mut producer, consumer) =
            pcm_queue::pcm_queue(actual_sample_rate as usize * 4, channels as usize);
        let callback_status = Arc::clone(&status);
        let simulated_hits = simulated.then(|| Arc::new(AtomicU32::new(0)));
        let mut simulated_input = simulated_hits
            .as_ref()
            .map(|hits| SimulatedInput::new(actual_sample_rate, buffer_frames, hits.clone()));
        let output_ready = Arc::new(AtomicBool::new(false));
        let callback_ready = Arc::clone(&output_ready);
        let (mut analyzer, analysis) = analysis::AnalysisInput::new(actual_sample_rate, channels);
        let mut mixer = transport::Mixer::new(
            actual_sample_rate,
            channels as usize,
            output_channels as usize,
            simulated,
        );
        if let Err(error) = stream.start(move |buffers: Buffers<'_>, _, stream_status| {
            if let Buffers::Float32 { input, output } = buffers {
                let mut stream_status = stream_status;
                let mut process = |input: &[f32], output: &mut [f32]| {
                    mixer.apply_actions(&mut analyzer, &callback_status);
                    let first_frame = mixer.frame;
                    let gap = input_discontinuity(stream_status, first_frame);
                    if first_frame != 0
                        && analyzer.is_active()
                        && mixer.beat_enabled()
                        && stream_status.contains(StreamStatus::OUTPUT_UNDERFLOW)
                    {
                        callback_status.fetch_or(BEAT_OUTPUT_GAP, Ordering::Relaxed);
                    }
                    stream_status = StreamStatus::empty();
                    if gap && analyzer.is_active() {
                        callback_status.fetch_or(DRIVER_INPUT_GAP, Ordering::Relaxed);
                    }
                    let take_input = if analyzer.is_active() {
                        mixer.take_input(input)
                    } else {
                        input
                    };
                    if !take_input.is_empty() && !analyzer.push(take_input, first_frame, gap) {
                        callback_status.fetch_or(ANALYSIS_QUEUE_FULL, Ordering::Relaxed);
                    }
                    #[cfg(windows)]
                    let wet = if !input.is_empty() && mixer.monitors_input() {
                        effect.as_mut().and_then(|effect| {
                            match effect.process(input, channels as usize) {
                                Ok(samples) => Some(samples),
                                Err(()) => {
                                    callback_status.fetch_or(EFFECT_FAILED, Ordering::Relaxed);
                                    None
                                }
                            }
                        })
                    } else {
                        None
                    };
                    #[cfg(not(windows))]
                    let wet = None;
                    mixer.process(input, output, wet);
                    if !take_input.is_empty()
                        && !producer.push(take_input, first_frame, gap)
                        && analyzer.is_active()
                    {
                        callback_status.fetch_or(WAVEFORM_QUEUE_FULL, Ordering::Relaxed);
                    }
                };
                if let Some(source) = simulated_input.as_mut() {
                    let channels = output_channels as usize;
                    for output in output.chunks_mut(source.samples.len() * channels) {
                        process(source.render(output.len() / channels), output);
                    }
                    if !output.is_empty() {
                        callback_ready.store(true, Ordering::Release);
                    }
                } else {
                    process(input, output);
                    if !input.is_empty() && !output.is_empty() {
                        callback_ready.store(true, Ordering::Release);
                    }
                }
            }
        }) {
            self.backends[backend].host = Some(stream.close());
            return Err(format!("无法开始录音：{error}"));
        }
        let deadline = Instant::now() + Duration::from_secs(1);
        while !output_ready.load(Ordering::Acquire) {
            let error = lock(&stream_error).clone();
            if error.is_some() || Instant::now() >= deadline {
                let detail = error.unwrap_or_else(|| "未收到音频回调".into());
                self.backends[backend].host = Some(stream.close());
                return Err(format!(
                    "声卡未就绪（{detail}）。请检查输入和输出设备后重试。"
                ));
            }
            std::thread::sleep(Duration::from_millis(5));
        }
        self.stream = Some((backend, stream));
        Ok(Capture {
            consumer,
            analysis,
            channels,
            sample_rate: actual_sample_rate,
            buffer_frames,
            status,
            error: stream_error,
            effect_error,
            simulated_hits,
        })
    }

    fn stop(&mut self) {
        if let Some((backend, stream)) = self.stream.take() {
            self.backends[backend].host = Some(stream.close());
        }
    }
}

impl Drop for AudioWorker {
    fn drop(&mut self) {
        self.stop();
    }
}

#[cfg(windows)]
fn input_apis() -> Vec<(Api, &'static str)> {
    vec![(Api::WindowsASIO, "ASIO"), (Api::WindowsWASAPI, "WASAPI")]
}
#[cfg(target_os = "macos")]
fn input_apis() -> Vec<(Api, &'static str)> {
    vec![(Api::MacOSXCore, "CoreAudio")]
}
#[cfg(not(any(windows, target_os = "macos")))]
fn input_apis() -> Vec<(Api, &'static str)> {
    vec![(Api::Unspecified, "Audio")]
}

fn validate_parameters(sample_rate: u32, channels: u32, frames: u32) -> Result<(), String> {
    if !(8_000..=384_000).contains(&sample_rate) {
        return Err("采样率必须在 8000 到 384000 Hz 之间。".into());
    }
    if !(1..=2).contains(&channels) {
        return Err("录音通道数必须为 1 或 2。".into());
    }
    if !(16..=8192).contains(&frames) {
        return Err("音频缓冲帧数必须在 16 到 8192 之间。".into());
    }
    Ok(())
}

#[cfg(windows)]
struct Apartment;
#[cfg(windows)]
#[link(name = "ole32")]
extern "system" {
    fn CoInitializeEx(reserved: *mut std::ffi::c_void, concurrency: u32) -> i32;
    fn CoUninitialize();
}
#[cfg(windows)]
impl Apartment {
    fn new() -> Result<Self, String> {
        let result = unsafe { CoInitializeEx(std::ptr::null_mut(), 2) };
        if result < 0 {
            return Err(format!(
                "无法初始化音频 COM 线程（HRESULT 0x{:08X}）。",
                result as u32
            ));
        }
        Ok(Self)
    }
}
#[cfg(windows)]
impl Drop for Apartment {
    fn drop(&mut self) {
        unsafe {
            CoUninitialize();
        }
    }
}

impl Client {
    fn new() -> Result<Self, String> {
        let (commands, receiver) = mpsc::channel();
        let (ready, initialized) = mpsc::channel::<Result<(), String>>();
        std::thread::Builder::new()
            .name("beatpeck-audio".into())
            .spawn(move || {
                #[cfg(windows)]
                let _apartment = match Apartment::new() {
                    Ok(apartment) => apartment,
                    Err(error) => {
                        let _ = ready.send(Err(error));
                        return;
                    }
                };
                let mut worker = AudioWorker::new();
                let _ = ready.send(Ok(()));
                #[cfg(windows)]
                let mut editor: Option<EditorSession> = None;
                #[cfg(windows)]
                let mut canceled_editor = None;
                loop {
                    #[cfg(windows)]
                    if let Some(session) = &mut editor {
                        match session.editor.pump() {
                            Ok(true) => {}
                            Ok(false) => editor.take().unwrap().finish(),
                            Err(error) => {
                                let _ = editor.take().unwrap().reply.send(Err(error));
                            }
                        }
                    }
                    #[cfg(windows)]
                    let command = if editor.is_some() {
                        match receiver.recv_timeout(Duration::from_millis(12)) {
                            Ok(command) => Ok(command),
                            Err(mpsc::RecvTimeoutError::Timeout) => continue,
                            Err(mpsc::RecvTimeoutError::Disconnected) => break,
                        }
                    } else {
                        receiver.recv()
                    };
                    #[cfg(not(windows))]
                    let command = receiver.recv();
                    let Ok(command) = command else { break };
                    match command {
                        Command::OutputCaps(input, output, reply) => {
                            let _ = reply.send(worker.output_caps(input, output));
                        }
                        Command::Describe(id, reply) => {
                            let _ = reply.send(worker.describe(id));
                        }
                        Command::Outputs(id, reply) => {
                            let _ = reply.send(worker.outputs(id));
                        }
                        Command::Refresh(reply) => {
                            let _ = reply.send(worker.refresh());
                        }
                        Command::Start {
                            id,
                            sample_rate,
                            channels,
                            frames,
                            effect,
                            reply,
                        } => {
                            let _ =
                                reply.send(worker.start(id, sample_rate, channels, frames, effect));
                        }
                        #[cfg(windows)]
                        Command::ProbeEffect(config, rate, frames, reply) => {
                            let _ = reply.send(config.open(rate, frames, false).map(drop));
                        }
                        #[cfg(windows)]
                        Command::RenderEffect(config, source, destination, reply) => {
                            let _ =
                                reply.send(file_audio::render_vst3(&config, &source, &destination));
                        }
                        #[cfg(windows)]
                        Command::EditEffect(request, config, rate, frames, reply) => {
                            if canceled_editor.take() == Some(request) {
                                let _ = reply.send(Err("插件窗口已关闭。".into()));
                                continue;
                            }
                            if editor.is_some() {
                                let _ = reply.send(Err("已有 VST3 插件窗口打开。".into()));
                                continue;
                            }
                            let result =
                                vst_effect::PluginState::decode(&config.state).and_then(|state| {
                                    vst_effect::Editor::open(
                                        std::path::Path::new(&config.path),
                                        rate,
                                        frames,
                                        state,
                                    )
                                });
                            match result {
                                Ok(window) => {
                                    editor = Some(EditorSession {
                                        request,
                                        editor: window,
                                        reply,
                                    })
                                }
                                Err(error) => {
                                    let _ = reply.send(Err(error));
                                }
                            }
                        }
                        #[cfg(windows)]
                        Command::CloseEffectEditor(request) => {
                            if editor
                                .as_ref()
                                .is_some_and(|session| session.request == request)
                            {
                                editor.take().unwrap().finish();
                            } else {
                                canceled_editor = Some(request);
                            }
                        }
                        Command::Stop(reply) => {
                            worker.stop();
                            let _ = reply.send(());
                        }
                    }
                }
            })
            .map_err(|error| format!("无法创建音频线程：{error}"))?;
        initialized
            .recv()
            .map_err(|_| "音频线程初始化中断。".to_string())??;
        let mut client = Self {
            commands,
            pending_stop: None,
            devices: Vec::new(),
            capture: None,
            outputs: Vec::new(),
        };
        client.refresh()?;
        Ok(client)
    }
    fn send(&mut self, command: Command) -> Result<(), String> {
        if let Some(stop) = &self.pending_stop {
            // ASIO can wait for a drain callback that a stalled driver never sends.
            // Keep the same worker and avoid queuing any commands until it returns.
            match stop.try_recv() {
                Ok(()) => self.pending_stop = None,
                Err(mpsc::TryRecvError::Empty) => {
                    return Err("声卡未响应停止请求，请关闭应用后重试。".into());
                }
                Err(mpsc::TryRecvError::Disconnected) => {
                    return Err("音频线程已退出。".into());
                }
            }
        }
        self.commands
            .send(command)
            .map_err(|_| "音频线程已退出。".into())
    }

    fn stop(&mut self, timeout: Duration) -> Result<(), String> {
        let (reply, result) = mpsc::channel();
        self.capture = None;
        self.send(Command::Stop(reply))?;
        match result.recv_timeout(timeout) {
            Ok(()) => Ok(()),
            Err(mpsc::RecvTimeoutError::Timeout) => {
                self.pending_stop = Some(result);
                Err("声卡未响应停止请求，请关闭应用后重试。".into())
            }
            Err(mpsc::RecvTimeoutError::Disconnected) => Err("音频线程已退出。".into()),
        }
    }

    fn start(
        &mut self,
        id: u32,
        sample_rate: u32,
        channels: u32,
        frames: u32,
        effect: Option<EffectConfig>,
        timeout: Duration,
    ) -> Result<(), String> {
        let (reply, result) = mpsc::channel();
        self.send(Command::Start {
            id,
            sample_rate,
            channels,
            frames,
            effect,
            reply,
        })?;
        self.capture = None;
        match result.recv_timeout(timeout) {
            Ok(result) => {
                self.capture = Some(result?);
                Ok(())
            }
            Err(mpsc::RecvTimeoutError::Timeout) => {
                // Close a late start before letting another request reach the driver.
                let (reply, stopped) = mpsc::channel();
                self.send(Command::Stop(reply))?;
                self.pending_stop = Some(stopped);
                Err("声卡启动超时，请检查输入和输出设备后重试。".into())
            }
            Err(mpsc::RecvTimeoutError::Disconnected) => {
                Err("录音启动中断，音频线程已退出。".into())
            }
        }
    }

    fn refresh(&mut self) -> Result<(), String> {
        let (reply, result) = mpsc::channel();
        self.send(Command::Refresh(reply))?;
        self.devices = result
            .recv()
            .map_err(|_| "音频设备刷新中断。".to_string())??;
        Ok(())
    }
}

static CLIENT: Lazy<Mutex<Option<Client>>> = Lazy::new(|| Mutex::new(None));

fn live_analysis_results() -> Option<Arc<analysis::AnalysisResults>> {
    lock(&CLIENT)
        .as_ref()
        .and_then(|client| client.capture.as_ref())
        .map(|capture| Arc::clone(&capture.analysis))
}
thread_local! { static LAST_ERROR: std::cell::RefCell<String> = const { std::cell::RefCell::new(String::new()) }; }
fn lock<T>(mutex: &Mutex<T>) -> MutexGuard<'_, T> {
    mutex.lock().unwrap_or_else(|poison| poison.into_inner())
}
fn set_error(error: impl Into<String>) {
    LAST_ERROR.with(|value| *value.borrow_mut() = error.into());
}
fn clear_error() {
    LAST_ERROR.with(|value| value.borrow_mut().clear());
}

#[no_mangle]
pub extern "C" fn ac_init() -> bool {
    let mut guard = lock(&CLIENT);
    if guard.is_none() {
        match Client::new() {
            Ok(client) => *guard = Some(client),
            Err(error) => {
                set_error(error);
                return false;
            }
        }
    }
    clear_error();
    true
}

/// Device name pointers remain valid until the next successful device refresh.
#[no_mangle]
pub unsafe extern "C" fn ac_list_devices(out: *mut AcDeviceInfo, max: usize) -> usize {
    if max > 0 && out.is_null() {
        set_error("设备列表输出指针为空。");
        return 0;
    }
    let mut guard = lock(&CLIENT);
    let Some(client) = guard.as_mut() else {
        set_error("音频内核尚未初始化。");
        return 0;
    };
    if let Err(error) = client.refresh() {
        set_error(error);
        return 0;
    }
    for (index, device) in client.devices.iter().take(max).enumerate() {
        out.add(index).write(AcDeviceInfo {
            id: device.id,
            name: device.name.as_ptr().cast(),
            name_len: device.name.as_bytes().len(),
        });
    }
    clear_error();
    client.devices.len().min(max)
}

#[no_mangle]
pub extern "C" fn ac_start_capture(
    device_id: u32,
    sample_rate: u32,
    channels: u32,
    frames_per_buffer: u32,
) -> bool {
    start_capture(device_id, sample_rate, channels, frames_per_buffer, None)
}

#[cfg(windows)]
unsafe fn ffi_path<'a>(path: *const u8, len: usize) -> Result<&'a str, String> {
    if path.is_null() || len == 0 {
        return Err("路径为空。".into());
    }
    std::str::from_utf8(std::slice::from_raw_parts(path, len)).map_err(|e| e.to_string())
}

#[cfg(windows)]
#[repr(C)]
pub struct AcVst3Config {
    path: *const u8,
    path_len: usize,
    state: *const u8,
    state_len: usize,
}

#[cfg(windows)]
impl AcVst3Config {
    fn without_state(path: *const u8, path_len: usize) -> Self {
        Self {
            path,
            path_len,
            state: std::ptr::null(),
            state_len: 0,
        }
    }
}

#[cfg(windows)]
unsafe fn ffi_effect(config: *const AcVst3Config) -> Result<EffectConfig, String> {
    let config = config.as_ref().ok_or("未指定 VST3 插件。")?;
    let path = ffi_path(config.path, config.path_len)?.to_owned();
    let state = match config.state_len {
        0 => Vec::new(),
        len if !config.state.is_null() && len <= vst_effect::MAX_STATE_BYTES => {
            std::slice::from_raw_parts(config.state, len).to_vec()
        }
        _ => return Err("VST3 参数数据无效。".into()),
    };
    Ok(EffectConfig { path, state })
}

#[cfg(windows)]
fn effect_result(result: Result<(), String>) -> bool {
    match result {
        Ok(()) => {
            clear_error();
            true
        }
        Err(error) => {
            set_error(error);
            false
        }
    }
}

#[cfg(windows)]
fn run_effect_command<T>(
    command: impl FnOnce(mpsc::Sender<Result<T, String>>) -> Command,
) -> Result<T, String> {
    let (reply, result) = mpsc::channel();
    lock(&CLIENT)
        .as_mut()
        .ok_or("音频内核尚未初始化。")?
        .send(command(reply))?;
    result
        .recv()
        .map_err(|_| "VST3 音频线程已退出。".to_owned())?
}

#[cfg(windows)]
#[no_mangle]
pub unsafe extern "C" fn ac_start_capture_vst3(
    device_id: u32,
    sample_rate: u32,
    channels: u32,
    frames: u32,
    plugin: *const u8,
    plugin_len: usize,
) -> bool {
    ac_start_capture_vst3_with_state(
        device_id,
        sample_rate,
        channels,
        frames,
        &AcVst3Config::without_state(plugin, plugin_len),
    )
}

#[cfg(windows)]
#[no_mangle]
pub unsafe extern "C" fn ac_start_capture_vst3_with_state(
    device_id: u32,
    sample_rate: u32,
    channels: u32,
    frames: u32,
    plugin: *const AcVst3Config,
) -> bool {
    match ffi_effect(plugin) {
        Ok(effect) => start_capture(device_id, sample_rate, channels, frames, Some(effect)),
        Err(error) => effect_result(Err(error)),
    }
}

#[cfg(windows)]
#[no_mangle]
pub unsafe extern "C" fn ac_probe_vst3(
    plugin: *const u8,
    plugin_len: usize,
    rate: u32,
    frames: u32,
) -> bool {
    ac_probe_vst3_with_state(
        &AcVst3Config::without_state(plugin, plugin_len),
        rate,
        frames,
    )
}

#[cfg(windows)]
#[no_mangle]
pub unsafe extern "C" fn ac_probe_vst3_with_state(
    plugin: *const AcVst3Config,
    rate: u32,
    frames: u32,
) -> bool {
    effect_result((|| {
        validate_parameters(rate, 1, frames)?;
        let effect = ffi_effect(plugin)?;
        run_effect_command(|reply| Command::ProbeEffect(effect, rate, frames as usize, reply))
    })())
}

#[cfg(windows)]
#[no_mangle]
pub unsafe extern "C" fn ac_render_vst3(
    plugin: *const u8,
    plugin_len: usize,
    source: *const u8,
    source_len: usize,
    destination: *const u8,
    destination_len: usize,
) -> bool {
    ac_render_vst3_with_state(
        &AcVst3Config::without_state(plugin, plugin_len),
        source,
        source_len,
        destination,
        destination_len,
    )
}

#[cfg(windows)]
#[no_mangle]
pub unsafe extern "C" fn ac_render_vst3_with_state(
    plugin: *const AcVst3Config,
    source: *const u8,
    source_len: usize,
    destination: *const u8,
    destination_len: usize,
) -> bool {
    effect_result((|| {
        let effect = ffi_effect(plugin)?;
        let source = ffi_path(source, source_len)?.to_owned();
        let destination = ffi_path(destination, destination_len)?.to_owned();
        run_effect_command(|reply| Command::RenderEffect(effect, source, destination, reply))
    })())
}

#[cfg(windows)]
#[no_mangle]
pub unsafe extern "C" fn ac_edit_vst3_state(
    request: u64,
    plugin: *const AcVst3Config,
    rate: u32,
    frames: u32,
    state: *mut *mut u8,
    state_len: *mut usize,
) -> bool {
    effect_result((|| {
        if state.is_null() || state_len.is_null() {
            return Err("插件参数缓冲区无效。".into());
        }
        validate_parameters(rate, 1, frames)?;
        let effect = ffi_effect(plugin)?;
        let bytes = run_effect_command(|reply| {
            Command::EditEffect(request, effect, rate, frames as usize, reply)
        })?;
        *state_len = bytes.len();
        *state = Box::into_raw(bytes.into_boxed_slice()) as *mut u8;
        Ok(())
    })())
}

#[cfg(windows)]
#[no_mangle]
pub unsafe extern "C" fn ac_free_vst3_state(state: *mut u8, state_len: usize) {
    if !state.is_null() {
        drop(Box::from_raw(std::ptr::slice_from_raw_parts_mut(
            state, state_len,
        )));
    }
}

#[cfg(windows)]
#[no_mangle]
pub extern "C" fn ac_close_vst3_editor(request: u64) {
    if let Some(client) = lock(&CLIENT).as_ref() {
        let _ = client.commands.send(Command::CloseEffectEditor(request));
    }
}

fn start_capture(
    device_id: u32,
    sample_rate: u32,
    channels: u32,
    frames_per_buffer: u32,
    effect: Option<EffectConfig>,
) -> bool {
    if let Err(error) = validate_parameters(sample_rate, channels, frames_per_buffer) {
        ac_stop_capture();
        set_error(error);
        return false;
    }
    let mut guard = lock(&CLIENT);
    let Some(client) = guard.as_mut() else {
        set_error("音频内核尚未初始化。");
        return false;
    };
    if let Err(error) = client.start(
        device_id,
        sample_rate,
        channels,
        frames_per_buffer,
        effect,
        Duration::from_secs(4),
    ) {
        set_error(error);
        return false;
    }
    clear_error();
    true
}

#[no_mangle]
pub extern "C" fn ac_stream_config() -> u64 {
    let guard = lock(&CLIENT);
    guard
        .as_ref()
        .and_then(|client| client.capture.as_ref())
        .map_or(0, |capture| {
            (u64::from(capture.sample_rate) << 32) | capture.buffer_frames as u64
        })
}

#[no_mangle]
pub extern "C" fn ac_simulate_hit() -> bool {
    let client = lock(&CLIENT);
    let Some(hits) = client
        .as_ref()
        .and_then(|client| client.capture.as_ref())
        .and_then(|capture| capture.simulated_hits.as_ref())
    else {
        return false;
    };
    hits.fetch_add(1, Ordering::Relaxed);
    true
}

#[no_mangle]
pub extern "C" fn ac_stop_capture() {
    let recording_error = transport::finish_recording().err();
    let mut guard = lock(&CLIENT);
    if let Some(client) = guard.as_mut() {
        if let Err(error) = client.stop(Duration::from_secs(2)) {
            set_error(error);
            return;
        }
    }
    transport::reset_recording();
    if let Some(error) = recording_error {
        set_error(error);
    } else {
        clear_error();
    }
}

/// Capture, analysis, and preview have independent status flags.
#[no_mangle]
pub extern "C" fn ac_capture_status() -> u32 {
    clear_error();
    let guard = lock(&CLIENT);
    let Some(capture) = guard.as_ref().and_then(|client| client.capture.as_ref()) else {
        return 0;
    };
    let status = capture.status.load(Ordering::Acquire);
    if status & DEVICE_FAILED != 0 {
        if let Some(error) = lock(&capture.error).clone() {
            set_error(error);
        }
    } else if status & EFFECT_FAILED != 0 {
        set_error(
            capture
                .effect_error
                .as_deref()
                .unwrap_or("VST3 处理失败，监听已恢复干声。"),
        );
    }
    u32::from(status)
}

#[no_mangle]
pub unsafe extern "C" fn ac_read_buffer(
    out: *mut f32,
    max_frames: u32,
    out_buf: *mut AcAudioBuffer,
) -> u32 {
    clear_error();
    if out.is_null() || out_buf.is_null() || max_frames == 0 {
        set_error("音频读取参数无效。");
        return 0;
    }
    let mut guard = lock(&CLIENT);
    let Some(capture) = guard.as_mut().and_then(|client| client.capture.as_mut()) else {
        return 0;
    };
    let output =
        std::slice::from_raw_parts_mut(out, max_frames as usize * capture.channels as usize);
    let (frames, timestamp_ms) = capture.read(output);
    if frames > 0 {
        out_buf.write(AcAudioBuffer {
            frames: out,
            frame_count: frames,
            channels: capture.channels,
            sample_rate: capture.sample_rate,
            timestamp_ms,
        });
    }
    frames
}

/// Copy UTF-8 error bytes into caller-owned storage; no NUL is appended.
#[no_mangle]
pub unsafe extern "C" fn ac_last_error(out: *mut u8, capacity: usize) -> usize {
    if out.is_null() || capacity == 0 {
        return 0;
    }
    LAST_ERROR.with(|value| {
        let error = value.borrow();
        let length = error.len().min(capacity);
        std::ptr::copy_nonoverlapping(error.as_ptr(), out, length);
        length
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn startup_timeout_queues_cleanup_before_another_start() {
        let (commands, worker) = mpsc::channel();
        let mut client = Client {
            commands,
            pending_stop: None,
            devices: Vec::new(),
            capture: None,
            outputs: Vec::new(),
        };
        assert!(client
            .start(1, 48000, 1, 512, None, Duration::ZERO)
            .unwrap_err()
            .contains("启动超时"));
        assert!(matches!(worker.try_recv(), Ok(Command::Start { .. })));
        let Command::Stop(reply) = worker.try_recv().unwrap() else {
            panic!("expected cleanup after startup timeout");
        };
        assert!(client
            .start(1, 48000, 1, 512, None, Duration::ZERO)
            .is_err());
        assert!(matches!(worker.try_recv(), Err(mpsc::TryRecvError::Empty)));
        reply.send(()).unwrap();
        let (refresh, _) = mpsc::channel();
        client.send(Command::Refresh(refresh)).unwrap();
        assert!(matches!(worker.try_recv(), Ok(Command::Refresh(_))));
    }

    #[test]
    fn stalled_stop_rejects_commands_until_the_worker_finishes() {
        let (commands, worker) = mpsc::channel();
        let mut client = Client {
            commands,
            pending_stop: None,
            devices: Vec::new(),
            capture: None,
            outputs: Vec::new(),
        };
        assert!(client.stop(Duration::ZERO).unwrap_err().contains("未响应"));
        let Command::Stop(reply) = worker.try_recv().unwrap() else {
            panic!("expected a stop command");
        };
        let (refresh, _) = mpsc::channel();
        assert!(client.send(Command::Refresh(refresh.clone())).is_err());
        assert!(matches!(worker.try_recv(), Err(mpsc::TryRecvError::Empty)));
        reply.send(()).unwrap();
        client.send(Command::Refresh(refresh)).unwrap();
        assert!(matches!(worker.try_recv(), Ok(Command::Refresh(_))));
    }

    #[test]
    fn invalid_start_parameters_have_actionable_errors() {
        assert!(!ac_start_capture(0, 0, 1, 512));
        let mut message = [0u8; 512];
        let length = unsafe { ac_last_error(message.as_mut_ptr(), message.len()) };
        let error = std::str::from_utf8(&message[..length]).unwrap();
        assert!(error.contains("采样率"));
        ac_stop_capture();
        assert_eq!(
            unsafe { ac_last_error(message.as_mut_ptr(), message.len()) },
            0
        );
        assert!(validate_parameters(0, 1, 512)
            .unwrap_err()
            .contains("采样率"));
        assert!(validate_parameters(48000, 0, 512)
            .unwrap_err()
            .contains("通道"));
        assert!(validate_parameters(48000, 1, 0)
            .unwrap_err()
            .contains("缓冲"));
        assert!(validate_parameters(48000, 1, 512).is_ok());
    }
    #[test]
    fn initial_driver_discontinuity_does_not_poison_capture() {
        assert!(!input_discontinuity(StreamStatus::INPUT_OVERFLOW, 0));
        assert!(input_discontinuity(StreamStatus::INPUT_OVERFLOW, 16));
        let status = AtomicU8::new(
            DRIVER_INPUT_GAP | WAVEFORM_QUEUE_FULL | ANALYSIS_QUEUE_FULL | DEVICE_FAILED,
        );
        reset_take_status(&status);
        assert_eq!(status.load(Ordering::Relaxed), DEVICE_FAILED);
    }

    #[test]
    fn sample_positions_are_independent_of_polling_time() {
        let (mut producer, consumer) = pcm_queue::pcm_queue(32, 1);
        assert!(producer.push(&[0.1; 16], 0, false));
        let (_analysis_input, analysis) = analysis::AnalysisInput::new(8000, 1);
        let mut capture = Capture {
            consumer,
            analysis,
            channels: 1,
            sample_rate: 8000,
            buffer_frames: 512,
            status: Arc::new(AtomicU8::new(0)),
            effect_error: None,
            error: Arc::new(Mutex::new(None)),
            simulated_hits: None,
        };
        let mut output = [0.0; 8];
        assert_eq!(capture.read(&mut output), (8, 0.875));
        assert_eq!(capture.read(&mut output), (8, 1.875));
        assert_eq!(output, [0.1; 8]);
        assert_eq!(capture.read(&mut output).0, 0);
        assert!(producer.push(&[0.2; 8], 32, false));
        assert_eq!(capture.read(&mut output), (8, 4.875));
    }
}

#[no_mangle]
pub extern "C" fn ac_configure(
    input_first: u32,
    output_device: u32,
    output_first: u32,
    output_count: u32,
) {
    INPUT_CHANNEL.store(input_first, Ordering::Relaxed);
    OUTPUT_DEVICE.store(output_device, Ordering::Relaxed);
    OUTPUT_CHANNEL.store(output_first, Ordering::Relaxed);
    OUTPUT_COUNT.store(output_count.clamp(1, 2), Ordering::Relaxed);
}
#[no_mangle]
pub unsafe extern "C" fn ac_device_caps(id: u32, out: *mut u32, capacity: usize) -> usize {
    if out.is_null() {
        return 0;
    }
    let mut guard = lock(&CLIENT);
    let Some(client) = guard.as_mut() else {
        return 0;
    };
    let (tx, rx) = mpsc::channel();
    if let Err(error) = client.send(Command::Describe(id, tx)) {
        set_error(error);
        return 0;
    }
    match rx.recv() {
        Ok(Ok(values)) => {
            let n = values.len().min(capacity);
            std::ptr::copy_nonoverlapping(values.as_ptr(), out, n);
            n
        }
        _ => 0,
    }
}
#[no_mangle]
pub unsafe extern "C" fn ac_list_outputs(
    id: u32,
    out: *mut AcDeviceInfo,
    capacity: usize,
) -> usize {
    if out.is_null() {
        return 0;
    }
    let mut guard = lock(&CLIENT);
    let Some(client) = guard.as_mut() else {
        return 0;
    };
    let (tx, rx) = mpsc::channel();
    if let Err(error) = client.send(Command::Outputs(id, tx)) {
        set_error(error);
        return 0;
    }
    match rx.recv() {
        Ok(Ok(values)) => {
            client.outputs = values;
            clear_error();
            for (i, d) in client.outputs.iter().take(capacity).enumerate() {
                out.add(i).write(AcDeviceInfo {
                    id: d.id,
                    name: d.name.as_ptr().cast(),
                    name_len: d.name.as_bytes().len(),
                });
            }
            client.outputs.len().min(capacity)
        }
        Ok(Err(e)) => {
            set_error(e);
            0
        }
        Err(_) => {
            set_error("音频线程已退出");
            0
        }
    }
}

#[no_mangle]
pub unsafe extern "C" fn ac_output_caps(
    input: u32,
    output: u32,
    out: *mut u32,
    capacity: usize,
) -> usize {
    if out.is_null() {
        return 0;
    }
    let mut guard = lock(&CLIENT);
    let Some(client) = guard.as_mut() else {
        return 0;
    };
    let (tx, rx) = mpsc::channel();
    if let Err(error) = client.send(Command::OutputCaps(input, output, tx)) {
        set_error(error);
        return 0;
    }
    match rx.recv() {
        Ok(Ok(values)) => {
            let n = values.len().min(capacity);
            std::ptr::copy_nonoverlapping(values.as_ptr(), out, n);
            n
        }
        _ => 0,
    }
}
