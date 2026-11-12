use super::state::{load_chunk, save_chunk, PluginState};
use super::{check, VstEffect};
use std::cell::RefCell;
use std::collections::BTreeMap;
use std::path::Path;
use std::ptr::{null, null_mut};
use std::rc::Rc;
use vst3::Steinberg::{Vst::*, *};
use vst3::{ComPtr, ComRef, ComWrapper};
use windows_sys::core::w;
use windows_sys::Win32::Foundation::*;
use windows_sys::Win32::System::LibraryLoader::GetModuleHandleW;
use windows_sys::Win32::UI::HiDpi::{AdjustWindowRectExForDpi, GetDpiForWindow};
use windows_sys::Win32::UI::WindowsAndMessaging::*;

type Parameters = BTreeMap<ParamID, ParamValue>;

struct EditHandler(Rc<RefCell<Parameters>>);

impl vst3::Class for EditHandler {
    type Interfaces = (IComponentHandler,);
}

impl IComponentHandlerTrait for EditHandler {
    unsafe fn beginEdit(&self, _: ParamID) -> tresult {
        kResultOk
    }
    unsafe fn performEdit(&self, id: ParamID, value: ParamValue) -> tresult {
        if !(0.0..=1.0).contains(&value) {
            return kInvalidArgument;
        }
        self.0.borrow_mut().insert(id, value);
        kResultOk
    }
    unsafe fn endEdit(&self, _: ParamID) -> tresult {
        kResultOk
    }
    unsafe fn restartComponent(&self, _: i32) -> tresult {
        kResultOk
    }
}

struct EditController {
    interface: ComPtr<IEditController>,
    handler: Option<ComPtr<IComponentHandler>>,
    separate: bool,
    connection: Option<(ComPtr<IConnectionPoint>, ComPtr<IConnectionPoint>)>,
}

impl EditController {
    unsafe fn open(effect: &VstEffect) -> Result<Self, String> {
        if let Some(interface) = effect.component.cast::<IEditController>() {
            return Ok(Self {
                interface,
                handler: None,
                separate: false,
                connection: None,
            });
        }
        let mut id = [0; 16];
        check(
            effect.component.getControllerClassId(&mut id),
            "查找插件界面",
        )?;
        let factory = effect.module.factory()?;
        let mut raw = null_mut();
        check(
            factory.createInstance(id.as_ptr(), IEditController_iid.as_ptr(), &mut raw),
            "创建插件控制器",
        )?;
        let interface =
            ComPtr::<IEditController>::from_raw(raw.cast()).ok_or("插件未提供界面控制器。")?;
        check(
            interface.initialize(effect.host.as_ptr().cast()),
            "初始化插件控制器",
        )?;
        let mut controller = Self {
            interface,
            handler: None,
            separate: true,
            connection: None,
        };
        if let (Some(component), Some(edit)) = (
            effect.component.cast::<IConnectionPoint>(),
            controller.interface.cast::<IConnectionPoint>(),
        ) {
            if component.connect(edit.as_ptr()) == kResultOk {
                if edit.connect(component.as_ptr()) == kResultOk {
                    controller.connection = Some((component, edit));
                } else {
                    component.disconnect(edit.as_ptr());
                }
            }
        }
        Ok(controller)
    }
}

impl Drop for EditController {
    fn drop(&mut self) {
        unsafe {
            self.interface.setComponentHandler(null_mut());
            if let Some((component, edit)) = self.connection.take() {
                edit.disconnect(component.as_ptr());
                component.disconnect(edit.as_ptr());
            }
            if self.separate {
                self.interface.terminate();
            }
        }
    }
}

struct PluginFrame(HWND);
impl vst3::Class for PluginFrame {
    type Interfaces = (IPlugFrame,);
}
impl IPlugFrameTrait for PluginFrame {
    unsafe fn resizeView(&self, view: *mut IPlugView, size: *mut ViewRect) -> tresult {
        let (Some(view), Some(size)) = (ComRef::from_raw(view), size.as_mut()) else {
            return kInvalidArgument;
        };
        let mut client = std::mem::zeroed::<RECT>();
        if GetClientRect(self.0, &mut client) != 0
            && Some(client.right) == size.right.checked_sub(size.left)
            && Some(client.bottom) == size.bottom.checked_sub(size.top)
        {
            return kResultOk;
        }
        if !resize_window(self.0, size) {
            return kResultFalse;
        }
        view.onSize(size)
    }
}

const STYLE: WINDOW_STYLE = WS_OVERLAPPED | WS_CAPTION | WS_SYSMENU;
const EX_STYLE: WINDOW_EX_STYLE = WS_EX_APPWINDOW;

unsafe fn resize_window(window: HWND, size: &ViewRect) -> bool {
    let width = i64::from(size.right) - i64::from(size.left);
    let height = i64::from(size.bottom) - i64::from(size.top);
    if !(1..=16384).contains(&width) || !(1..=16384).contains(&height) {
        return false;
    }
    let mut rect = RECT {
        left: 0,
        top: 0,
        right: width as i32,
        bottom: height as i32,
    };
    if AdjustWindowRectExForDpi(&mut rect, STYLE, 0, EX_STYLE, GetDpiForWindow(window)) == 0 {
        return false;
    }
    SetWindowPos(
        window,
        null_mut(),
        0,
        0,
        rect.right - rect.left,
        rect.bottom - rect.top,
        SWP_NOMOVE | SWP_NOZORDER | SWP_NOACTIVATE,
    ) != 0
}

unsafe extern "system" fn window_proc(
    window: HWND,
    msg: u32,
    wparam: WPARAM,
    lparam: LPARAM,
) -> LRESULT {
    if msg == WM_CLOSE {
        // The editor must detach its view before Windows destroys the parent.
        ShowWindow(window, SW_HIDE);
        return 0;
    }
    DefWindowProcW(window, msg, wparam, lparam)
}

struct EditorWindow {
    window: HWND,
    view: ComPtr<IPlugView>,
    _frame: ComPtr<IPlugFrame>,
    attached: bool,
}

impl EditorWindow {
    unsafe fn open(view: ComPtr<IPlugView>, path: &Path) -> Result<Self, String> {
        check(
            view.isPlatformTypeSupported(kPlatformTypeHWND),
            "在 Windows 中显示插件界面",
        )?;
        let instance = GetModuleHandleW(null());
        let class_name = w!("RhythmCopVst3Editor");
        RegisterClassW(&WNDCLASSW {
            lpfnWndProc: Some(window_proc),
            hInstance: instance,
            hCursor: LoadCursorW(null_mut(), IDC_ARROW),
            lpszClassName: class_name,
            ..std::mem::zeroed()
        });
        let title: Vec<_> = format!(
            "{} · Rhythm Cop",
            path.file_stem().unwrap_or_default().to_string_lossy()
        )
        .encode_utf16()
        .chain([0])
        .collect();
        let window = CreateWindowExW(
            EX_STYLE,
            class_name,
            title.as_ptr(),
            STYLE,
            CW_USEDEFAULT,
            CW_USEDEFAULT,
            640,
            480,
            null_mut(),
            null_mut(),
            instance,
            null(),
        );
        if window.is_null() {
            return Err(format!(
                "无法创建插件窗口：{}",
                std::io::Error::last_os_error()
            ));
        }
        let frame = ComWrapper::new(PluginFrame(window))
            .to_com_ptr::<IPlugFrame>()
            .unwrap();
        let mut editor = Self {
            window,
            view,
            _frame: frame,
            attached: false,
        };
        check(editor.view.setFrame(editor._frame.as_ptr()), "连接插件窗口")?;
        if let Some(scale) = editor.view.cast::<IPlugViewContentScaleSupport>() {
            scale.setContentScaleFactor(GetDpiForWindow(window) as f32 / 96.0);
        }
        check(
            editor.view.attached(window.cast(), kPlatformTypeHWND),
            "打开插件界面",
        )?;
        editor.attached = true;
        let mut size = std::mem::zeroed();
        check(editor.view.getSize(&mut size), "读取插件窗口大小")?;
        if !resize_window(window, &size) {
            return Err("插件返回了无效的窗口大小。".into());
        }
        ShowWindow(window, SW_SHOWNORMAL);
        Ok(editor)
    }

    fn detach(&mut self) {
        unsafe {
            if self.attached {
                self.view.removed();
                self.attached = false;
            }
        }
    }
}

impl Drop for EditorWindow {
    fn drop(&mut self) {
        self.detach();
        unsafe {
            self.view.setFrame(null_mut());
            DestroyWindow(self.window);
        }
    }
}

pub struct Editor {
    // Drop the view and controller before releasing the component and DLL.
    window: EditorWindow,
    controller: EditController,
    effect: VstEffect,
    pending: Rc<RefCell<Parameters>>,
    parameters: Parameters,
}

impl Editor {
    pub fn open(path: &Path, rate: u32, frames: usize, state: PluginState) -> Result<Self, String> {
        let effect = VstEffect::open(path, rate, frames, false, &state)?;
        unsafe {
            let mut controller = EditController::open(&effect)?;
            let pending = Rc::new(RefCell::new(BTreeMap::new()));
            let handler = ComWrapper::new(EditHandler(pending.clone()))
                .to_com_ptr::<IComponentHandler>()
                .unwrap();
            check(
                controller.interface.setComponentHandler(handler.as_ptr()),
                "连接插件参数",
            )?;
            controller.handler = Some(handler);
            let component = save_chunk(|stream| effect.component.getState(stream))?;
            if !component.is_empty() {
                let result = load_chunk(&component, |stream| {
                    controller.interface.setComponentState(stream)
                });
                if result != kNotImplemented && result != kResultFalse {
                    check(result, "同步插件界面")?;
                }
            }
            if !state.controller.is_empty() {
                check(
                    load_chunk(&state.controller, |stream| {
                        controller.interface.setState(stream)
                    }),
                    "恢复插件界面",
                )?;
            }
            for (&id, &value) in &state.parameters {
                controller.interface.setParamNormalized(id, value);
            }
            let view = ComPtr::from_raw(controller.interface.createView(c"editor".as_ptr()))
                .ok_or("此 VST3 插件没有可打开的界面。")?;
            let window = EditorWindow::open(view, path)?;
            Ok(Self {
                window,
                controller,
                effect,
                pending,
                parameters: state.parameters,
            })
        }
    }

    fn flush_parameters(&mut self) -> Result<(), String> {
        let changes = std::mem::take(&mut *self.pending.borrow_mut());
        self.effect.apply_parameters(&changes)?;
        self.parameters.extend(changes);
        Ok(())
    }

    pub fn pump(&mut self) -> Result<bool, String> {
        unsafe {
            let mut message = std::mem::zeroed();
            for _ in 0..128 {
                if PeekMessageW(&mut message, null_mut(), 0, 0, PM_REMOVE) == 0 {
                    break;
                }
                if message.message == WM_QUIT {
                    return Ok(false);
                }
                TranslateMessage(&message);
                DispatchMessageW(&message);
                self.flush_parameters()?;
            }
            Ok(IsWindowVisible(self.window.window) != 0)
        }
    }

    pub fn finish(mut self) -> Result<Vec<u8>, String> {
        self.window.detach();
        self.flush_parameters()?;
        let component = save_chunk(|stream| unsafe { self.effect.component.getState(stream) })?;
        let controller =
            save_chunk(|stream| unsafe { self.controller.interface.getState(stream) })?;
        let parameters = if component.is_empty() {
            std::mem::take(&mut self.parameters)
        } else {
            BTreeMap::new()
        };
        PluginState {
            component,
            controller,
            parameters,
        }
        .encode()
    }
}
