#![allow(clippy::missing_panics_doc)]

use once_cell::sync::Lazy;

#[repr(C)]
pub struct DeviceInfo {
    pub id: u32,
    pub name: *const u8,
}

#[repr(C)]
pub struct OnsetEvent {
    pub timestamp_ms: f32,
    pub delta_ms: f32,
    pub on_time: bool,
}

static INIT: Lazy<()> = Lazy::new(|| {
    // TODO: 初始化 miniaudio 上下文、设备枚举、后台线程等
});

#[no_mangle]
pub extern "C" fn ac_init() {
    Lazy::force(&INIT);
}

#[no_mangle]
pub extern "C" fn ac_list_devices(_out: *mut DeviceInfo, _max: usize) -> usize {
    // TODO: 填充设备信息，当前返回 0 作为占位
    0
}

#[no_mangle]
pub extern "C" fn ac_start_capture(_device_id: u32) -> bool {
    // TODO: 打开输入流
    true
}

#[no_mangle]
pub extern "C" fn ac_stop_capture() {
    // TODO: 关闭输入流
}

#[no_mangle]
pub extern "C" fn ac_start_file(_path: *const u8, _len: usize) -> bool {
    // TODO: 加载文件并开始解码
    true
}

#[no_mangle]
pub extern "C" fn ac_poll_onsets(_out: *mut OnsetEvent, _max: usize) -> usize {
    // TODO: 从队列取出音头事件
    0
}
