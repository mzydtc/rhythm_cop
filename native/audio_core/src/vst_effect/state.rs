use super::{check, VstEffect};
use std::cell::RefCell;
use std::collections::BTreeMap;
use std::io::{Cursor, Read, Write};
use std::ptr::null_mut;
use vst3::Steinberg::{Vst::*, *};
use vst3::{ComPtr, ComWrapper};

pub const MAX_STATE_BYTES: usize = 32 * 1024 * 1024;
const HEADER: &[u8] = b"RCVST3\x01";

#[derive(Default)]
pub struct PluginState {
    pub component: Vec<u8>,
    pub controller: Vec<u8>,
    pub parameters: BTreeMap<ParamID, ParamValue>,
}

impl PluginState {
    pub fn decode(bytes: &[u8]) -> Result<Self, String> {
        if bytes.is_empty() {
            return Ok(Self::default());
        }
        let invalid = "VST3 参数文件损坏或版本不受支持。";
        let mut input = bytes.strip_prefix(HEADER).ok_or(invalid)?;
        let mut read_chunk = || {
            let (size, rest) = input.split_at_checked(4)?;
            let (chunk, rest) =
                rest.split_at_checked(u32::from_le_bytes(size.try_into().ok()?) as usize)?;
            input = rest;
            Some(chunk.to_vec())
        };
        let component = read_chunk().ok_or(invalid)?;
        let controller = read_chunk().ok_or(invalid)?;
        if input.len() % 12 != 0 {
            return Err(invalid.into());
        }
        let mut parameters = BTreeMap::new();
        for bytes in input.chunks_exact(12) {
            let id = u32::from_le_bytes(bytes[..4].try_into().unwrap());
            let value = f64::from_le_bytes(bytes[4..].try_into().unwrap());
            if !(0.0..=1.0).contains(&value) {
                return Err(invalid.into());
            }
            parameters.insert(id, value);
        }
        Ok(Self {
            component,
            controller,
            parameters,
        })
    }

    pub fn encode(&self) -> Result<Vec<u8>, String> {
        let size = HEADER.len()
            + 8
            + self.component.len()
            + self.controller.len()
            + self.parameters.len() * 12;
        if size > MAX_STATE_BYTES {
            return Err("VST3 参数文件过大。".into());
        }
        let mut bytes = Vec::with_capacity(size);
        bytes.extend_from_slice(HEADER);
        for state in [&self.component, &self.controller] {
            bytes.extend_from_slice(&(state.len() as u32).to_le_bytes());
            bytes.extend_from_slice(state);
        }
        for (id, value) in &self.parameters {
            bytes.extend_from_slice(&id.to_le_bytes());
            bytes.extend_from_slice(&value.to_le_bytes());
        }
        Ok(bytes)
    }
}

struct MemoryStream(RefCell<Cursor<Vec<u8>>>);

impl vst3::Class for MemoryStream {
    type Interfaces = (IBStream,);
}

impl IBStreamTrait for MemoryStream {
    unsafe fn read(&self, buffer: *mut std::ffi::c_void, len: i32, count: *mut i32) -> tresult {
        if len < 0 || (buffer.is_null() && len > 0) {
            return kInvalidArgument;
        }
        let bytes = if len == 0 {
            &mut []
        } else {
            std::slice::from_raw_parts_mut(buffer.cast(), len as usize)
        };
        let read = self.0.borrow_mut().read(bytes).unwrap_or(0) as i32;
        if let Some(count) = count.as_mut() {
            *count = read;
        }
        if read == 0 && len > 0 {
            kResultFalse
        } else {
            kResultOk
        }
    }

    unsafe fn write(&self, buffer: *mut std::ffi::c_void, len: i32, count: *mut i32) -> tresult {
        if let Some(count) = count.as_mut() {
            *count = 0;
        }
        if len < 0 || (buffer.is_null() && len > 0) {
            return kInvalidArgument;
        }
        if len == 0 {
            return kResultOk;
        }
        let mut cursor = self.0.borrow_mut();
        if cursor.position() + len as u64 > MAX_STATE_BYTES as u64 {
            return kOutOfMemory;
        }
        if cursor
            .write_all(std::slice::from_raw_parts(buffer.cast(), len as usize))
            .is_err()
        {
            return kResultFalse;
        }
        if let Some(count) = count.as_mut() {
            *count = len;
        }
        kResultOk
    }

    unsafe fn seek(&self, position: i64, mode: i32, result: *mut i64) -> tresult {
        let mut cursor = self.0.borrow_mut();
        let origin = match mode {
            0 => 0,
            1 => cursor.position() as i64,
            2 => cursor.get_ref().len() as i64,
            _ => return kInvalidArgument,
        };
        let Some(target) = origin
            .checked_add(position)
            .filter(|p| (0..=MAX_STATE_BYTES as i64).contains(p))
        else {
            return kInvalidArgument;
        };
        cursor.set_position(target as u64);
        if let Some(result) = result.as_mut() {
            *result = target;
        }
        kResultOk
    }

    unsafe fn tell(&self, position: *mut i64) -> tresult {
        let Some(position) = position.as_mut() else {
            return kInvalidArgument;
        };
        *position = self.0.borrow().position() as i64;
        kResultOk
    }
}

pub fn load_chunk(bytes: &[u8], apply: impl FnOnce(*mut IBStream) -> tresult) -> tresult {
    let stream = ComWrapper::new(MemoryStream(RefCell::new(Cursor::new(bytes.to_vec()))));
    apply(stream.to_com_ptr::<IBStream>().unwrap().as_ptr())
}

pub fn save_chunk(read: impl FnOnce(*mut IBStream) -> tresult) -> Result<Vec<u8>, String> {
    let stream = ComWrapper::new(MemoryStream(RefCell::new(Cursor::new(Vec::new()))));
    let result = read(stream.to_com_ptr::<IBStream>().unwrap().as_ptr());
    if result == kNotImplemented || result == kResultFalse {
        return Ok(Vec::new());
    }
    check(result, "读取插件参数")?;
    let bytes = std::mem::take(stream.0.borrow_mut().get_mut());
    Ok(bytes)
}

struct ValueQueue(ParamID, ParamValue);
impl vst3::Class for ValueQueue {
    type Interfaces = (IParamValueQueue,);
}
impl IParamValueQueueTrait for ValueQueue {
    unsafe fn getParameterId(&self) -> ParamID {
        self.0
    }
    unsafe fn getPointCount(&self) -> i32 {
        1
    }
    unsafe fn getPoint(&self, index: i32, offset: *mut i32, value: *mut ParamValue) -> tresult {
        if index != 0 || offset.is_null() || value.is_null() {
            return kInvalidArgument;
        }
        *offset = 0;
        *value = self.1;
        kResultOk
    }
    unsafe fn addPoint(&self, _: i32, _: ParamValue, _: *mut i32) -> tresult {
        kNotImplemented
    }
}

struct ParameterChanges(Vec<ComPtr<IParamValueQueue>>);
impl vst3::Class for ParameterChanges {
    type Interfaces = (IParameterChanges,);
}
impl IParameterChangesTrait for ParameterChanges {
    unsafe fn getParameterCount(&self) -> i32 {
        self.0.len() as i32
    }
    unsafe fn getParameterData(&self, index: i32) -> *mut IParamValueQueue {
        self.0
            .get(index as usize)
            .map_or(null_mut(), ComPtr::as_ptr)
    }
    unsafe fn addParameterData(&self, _: *const ParamID, _: *mut i32) -> *mut IParamValueQueue {
        null_mut()
    }
}

impl VstEffect {
    pub(super) fn apply_parameters(
        &self,
        parameters: &BTreeMap<ParamID, ParamValue>,
    ) -> Result<(), String> {
        if parameters.is_empty() {
            return Ok(());
        }
        let queues = parameters
            .iter()
            .map(|(&id, &value)| {
                ComWrapper::new(ValueQueue(id, value))
                    .to_com_ptr::<IParamValueQueue>()
                    .unwrap()
            })
            .collect();
        let changes = ComWrapper::new(ParameterChanges(queues))
            .to_com_ptr::<IParameterChanges>()
            .unwrap();
        let mut data = ProcessData {
            processMode: self.mode,
            symbolicSampleSize: SymbolicSampleSizes_::kSample32 as i32,
            numSamples: 0,
            numInputs: 0,
            numOutputs: 0,
            inputs: null_mut(),
            outputs: null_mut(),
            inputParameterChanges: changes.as_ptr(),
            outputParameterChanges: null_mut(),
            inputEvents: null_mut(),
            outputEvents: null_mut(),
            processContext: null_mut(),
        };
        check(unsafe { self.processor.process(&mut data) }, "应用插件参数")
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn saved_state_round_trips_processor_controller_and_parameter_edits() {
        let state = PluginState {
            component: vec![0, 1, 255],
            controller: vec![1, 0],
            parameters: BTreeMap::from([(4, 0.75), (17, 0.0)]),
        };
        let snapshot = state.encode().unwrap();
        let restored = PluginState::decode(&snapshot).unwrap();
        assert_eq!(restored.component, state.component);
        assert_eq!(restored.controller, state.controller);
        assert_eq!(restored.parameters, state.parameters);
        assert!(PluginState::decode(&snapshot[..snapshot.len() - 1]).is_err());
    }
}
