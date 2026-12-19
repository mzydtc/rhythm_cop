use std::cell::RefCell;
use std::collections::HashMap;
use std::ffi::{c_char, c_void};
use std::os::windows::ffi::OsStrExt;
use std::path::{Path, PathBuf};
use std::ptr::null_mut;
use std::rc::{Rc, Weak};
use vst3::Steinberg::{Vst::*, *};
use vst3::{ComPtr, ComWrapper};

mod editor;
mod host;
mod state;

pub use editor::Editor;
use host::HostApplication;
pub use state::{PluginState, MAX_STATE_BYTES};

#[link(name = "kernel32")]
extern "system" {
    fn LoadLibraryExW(path: *const u16, file: *mut c_void, flags: u32) -> *mut c_void;
    fn GetProcAddress(module: *mut c_void, name: *const c_char) -> *mut c_void;
    fn FreeLibrary(module: *mut c_void) -> i32;
}

const LOAD_LIBRARY_SEARCH_DLL_LOAD_DIR: u32 = 0x100;
const LOAD_LIBRARY_SEARCH_DEFAULT_DIRS: u32 = 0x1000;
type DllHook = unsafe extern "system" fn() -> bool;

struct Module {
    handle: *mut c_void,
    exit: Option<DllHook>,
}

thread_local! {
    static MODULES: RefCell<HashMap<PathBuf, Weak<Module>>> = RefCell::new(HashMap::new());
}

impl Module {
    fn open(path: &Path) -> Result<Rc<Self>, String> {
        let binary = plugin_binary(path)?
            .canonicalize()
            .map_err(|e| e.to_string())?;
        if let Some(module) =
            MODULES.with(|modules| modules.borrow().get(&binary).and_then(Weak::upgrade))
        {
            return Ok(module);
        }
        let wide: Vec<_> = binary.as_os_str().encode_wide().chain([0]).collect();
        let handle = unsafe {
            LoadLibraryExW(
                wide.as_ptr(),
                null_mut(),
                LOAD_LIBRARY_SEARCH_DLL_LOAD_DIR | LOAD_LIBRARY_SEARCH_DEFAULT_DIRS,
            )
        };
        if handle.is_null() {
            return Err(format!(
                "无法加载插件模块：{}",
                std::io::Error::last_os_error()
            ));
        }
        let mut module = Self { handle, exit: None };
        unsafe {
            let init = GetProcAddress(handle, c"InitDll".as_ptr());
            if !init.is_null() && !std::mem::transmute::<_, DllHook>(init)() {
                return Err("VST3 插件模块初始化失败。".into());
            }
            let exit = GetProcAddress(handle, c"ExitDll".as_ptr());
            if !exit.is_null() {
                module.exit = Some(std::mem::transmute::<_, DllHook>(exit));
            }
        }
        let module = Rc::new(module);
        MODULES.with(|modules| {
            let mut modules = modules.borrow_mut();
            modules.retain(|_, module| module.strong_count() > 0);
            modules.insert(binary, Rc::downgrade(&module));
        });
        Ok(module)
    }

    fn factory(&self) -> Result<ComPtr<IPluginFactory>, String> {
        unsafe {
            let export = GetProcAddress(self.handle, c"GetPluginFactory".as_ptr());
            if export.is_null() {
                return Err("所选模块没有 VST3 插件工厂。".into());
            }
            let factory = std::mem::transmute::<
                _,
                unsafe extern "system" fn() -> *mut IPluginFactory,
            >(export);
            ComPtr::from_raw(factory()).ok_or_else(|| "VST3 插件工厂不可用。".into())
        }
    }
}

impl Drop for Module {
    fn drop(&mut self) {
        unsafe {
            if let Some(exit) = self.exit {
                exit();
            }
            FreeLibrary(self.handle);
        }
    }
}

fn plugin_binary(path: &Path) -> Result<PathBuf, String> {
    let is_vst3 = path
        .extension()
        .is_some_and(|ext| ext.eq_ignore_ascii_case("vst3"));
    if !path.is_absolute() || !is_vst3 {
        return Err("请选择 .vst3 文件或插件文件夹。".into());
    }
    let binary = if path.is_dir() {
        let architecture = if cfg!(target_arch = "aarch64") {
            "arm64-win"
        } else {
            "x86_64-win"
        };
        let bundle = path.canonicalize().map_err(|e| e.to_string())?;
        bundle
            .join("Contents")
            .join(architecture)
            .join(bundle.file_name().ok_or("无效的 VST3 插件文件夹。")?)
    } else {
        path.to_owned()
    };
    if !binary.is_file() {
        return Err("未找到与当前应用架构匹配的 VST3 模块。".into());
    }
    Ok(binary)
}

pub struct VstEffect {
    processor: ComPtr<IAudioProcessor>,
    component: ComPtr<IComponent>,
    host: ComPtr<IHostApplication>,
    // Release all COM references before unloading their code.
    module: Rc<Module>,
    active: bool,
    processing: bool,
    failed: bool,
    input: Vec<Vec<f32>>,
    output: Vec<Vec<f32>>,
    max_frames: usize,
    mode: i32,
}

// The worker owns the callback and drops it after stopping the stream.
// The driver only calls process on its audio thread, with exclusive access.
unsafe impl Send for VstEffect {}

impl VstEffect {
    pub fn open(
        path: &Path,
        rate: u32,
        max_frames: usize,
        offline: bool,
        state: &PluginState,
    ) -> Result<Self, String> {
        let module = Module::open(path)?;
        let factory = module.factory()?;
        let component = unsafe {
            (0..factory.countClasses()).find_map(|index| {
                let mut info: PClassInfo = std::mem::zeroed();
                if factory.getClassInfo(index, &mut info) != kResultOk
                    || !info
                        .category
                        .iter()
                        .copied()
                        .map(|c| c as u8)
                        .take_while(|c| *c != 0)
                        .eq(b"Audio Module Class".iter().copied())
                {
                    return None;
                }
                let mut instance = null_mut();
                let result = factory.createInstance(
                    info.cid.as_ptr(),
                    IComponent_iid.as_ptr(),
                    &mut instance,
                );
                (result == kResultOk)
                    .then(|| ComPtr::<IComponent>::from_raw(instance.cast()))
                    .flatten()
            })
        }
        .ok_or("插件中没有可加载的 VST3 音频效果。")?;
        drop(factory);
        let processor = component
            .cast::<IAudioProcessor>()
            .ok_or("插件不提供音频处理接口。")?;
        let host = ComWrapper::new(HostApplication)
            .to_com_ptr::<IHostApplication>()
            .unwrap();
        unsafe {
            check(component.initialize(host.as_ptr().cast()), "初始化插件")?;
        }
        let mut effect = Self {
            processor,
            component,
            host,
            module,
            active: false,
            processing: false,
            failed: false,
            input: Vec::new(),
            output: Vec::new(),
            max_frames,
            mode: if offline {
                ProcessModes_::kOffline
            } else {
                ProcessModes_::kRealtime
            } as i32,
        };
        unsafe {
            if !state.component.is_empty() {
                check(
                    state::load_chunk(&state.component, |stream| effect.component.setState(stream)),
                    "恢复插件参数",
                )?;
            }
            effect.prepare(rate)?;
        }
        effect.apply_parameters(&state.parameters)?;
        Ok(effect)
    }

    unsafe fn prepare(&mut self, rate: u32) -> Result<(), String> {
        use BusDirections_::{kInput, kOutput};
        use MediaTypes_::kAudio;
        use SymbolicSampleSizes_::kSample32;

        let mut input = self.main_arrangement(kInput)?;
        let mut output = self.main_arrangement(kOutput)?;
        check(
            self.processor.canProcessSampleSize(kSample32 as i32),
            "使用 32 位浮点音频",
        )?;
        // A plugin can reject an arrangement and retain its original layout.
        self.processor
            .setBusArrangements(&mut input, 1, &mut output, 1);
        input = self.main_arrangement(kInput)?;
        output = self.main_arrangement(kOutput)?;
        check(
            self.component
                .activateBus(kAudio as i32, kInput as i32, 0, 1),
            "激活插件输入",
        )?;
        check(
            self.component
                .activateBus(kAudio as i32, kOutput as i32, 0, 1),
            "激活插件输出",
        )?;
        let mut setup = ProcessSetup {
            processMode: self.mode,
            symbolicSampleSize: kSample32 as i32,
            maxSamplesPerBlock: i32::try_from(self.max_frames).map_err(|_| "插件缓冲区太大。")?,
            sampleRate: f64::from(rate),
        };
        check(
            self.processor.setupProcessing(&mut setup),
            "配置插件采样率和缓冲",
        )?;
        self.input = vec![vec![0.0; self.max_frames]; input.count_ones() as usize];
        self.output = vec![vec![0.0; self.max_frames]; output.count_ones() as usize];
        check(self.component.setActive(1), "激活插件")?;
        self.active = true;
        let result = self.processor.setProcessing(1);
        if result != kNotImplemented {
            check(result, "启动插件处理")?;
        }
        self.processing = true;
        Ok(())
    }

    pub fn output_channels(&self) -> usize {
        self.output.len()
    }

    pub fn latency(&self) -> usize {
        unsafe { self.processor.getLatencySamples() as usize }
    }

    unsafe fn main_arrangement(&self, direction: i32) -> Result<SpeakerArrangement, String> {
        let audio = MediaTypes_::kAudio as i32;
        let unsupported = "插件需要各有一组单声道或立体声主输入和主输出。";
        if self.component.getBusCount(audio, direction) != 1 {
            return Err(unsupported.into());
        }
        let mut info = std::mem::zeroed::<BusInfo>();
        let mut arrangement = 0;
        check(
            self.component.getBusInfo(audio, direction, 0, &mut info),
            "读取插件总线",
        )?;
        check(
            self.processor
                .getBusArrangement(direction, 0, &mut arrangement),
            "读取插件声道",
        )?;
        if info.busType != BusTypes_::kMain as i32
            || !matches!(arrangement, SpeakerArr::kMono | SpeakerArr::kStereo)
            || info.channelCount != arrangement.count_ones() as i32
        {
            return Err(unsupported.into());
        }
        Ok(arrangement)
    }

    pub fn process(&mut self, input: &[f32], channels: usize) -> Result<[&[f32]; 2], ()> {
        let frames = input.len() / channels;
        if self.failed || frames > self.max_frames {
            self.failed = true;
            return Err(());
        }
        let mut input_ptrs = [null_mut(); 2];
        let mut silence = 0;
        for (channel, buffer) in self.input.iter_mut().enumerate() {
            let mut silent = true;
            for (dst, frame) in buffer.iter_mut().zip(input.chunks_exact(channels)) {
                let sample = frame[channel.min(channels - 1)];
                *dst = if sample.is_finite() { sample } else { 0.0 };
                silent &= *dst == 0.0;
            }
            silence |= u64::from(silent) << channel;
            input_ptrs[channel] = buffer.as_mut_ptr();
        }
        let mut output_ptrs = [null_mut(); 2];
        for (ptr, buffer) in output_ptrs.iter_mut().zip(&mut self.output) {
            buffer[..frames].fill(0.0);
            *ptr = buffer.as_mut_ptr();
        }
        let mut input_bus = AudioBusBuffers {
            numChannels: self.input.len() as i32,
            silenceFlags: silence,
            __field0: AudioBusBuffers__type0 {
                channelBuffers32: input_ptrs.as_mut_ptr(),
            },
        };
        let mut output_bus = AudioBusBuffers {
            numChannels: self.output.len() as i32,
            silenceFlags: 0,
            __field0: AudioBusBuffers__type0 {
                channelBuffers32: output_ptrs.as_mut_ptr(),
            },
        };
        let mut data = ProcessData {
            processMode: self.mode,
            symbolicSampleSize: SymbolicSampleSizes_::kSample32 as i32,
            numSamples: frames as i32,
            numInputs: 1,
            numOutputs: 1,
            inputs: &mut input_bus,
            outputs: &mut output_bus,
            inputParameterChanges: null_mut(),
            outputParameterChanges: null_mut(),
            inputEvents: null_mut(),
            outputEvents: null_mut(),
            processContext: null_mut(),
        };
        if unsafe { self.processor.process(&mut data) } != kResultOk {
            self.failed = true;
            return Err(());
        }
        for (channel, buffer) in self.output.iter_mut().enumerate() {
            let samples = &mut buffer[..frames];
            if output_bus.silenceFlags & (1 << channel) != 0 {
                samples.fill(0.0);
            } else if samples.iter().any(|sample| !sample.is_finite()) {
                self.failed = true;
                return Err(());
            }
        }
        Ok([
            &self.output[0][..frames],
            &self.output[self.output.len() - 1][..frames],
        ])
    }
}

impl Drop for VstEffect {
    fn drop(&mut self) {
        unsafe {
            if self.processing {
                self.processor.setProcessing(0);
            }
            if self.active {
                self.component.setActive(0);
            }
            self.component.terminate();
        }
    }
}

fn check(result: tresult, action: &str) -> Result<(), String> {
    if result == kResultOk {
        Ok(())
    } else {
        Err(format!("无法{action}（VST3 返回 {result}）。"))
    }
}
