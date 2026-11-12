use crate::lock;
use std::collections::HashMap;
use std::ffi::{c_void, CStr, CString};
use std::ptr::{null, null_mut};
use std::sync::Mutex;
use vst3::Steinberg::{Vst::IAttributeList_::AttrID, Vst::*, *};
use vst3::{ComPtr, ComWrapper};

pub(super) struct HostApplication;

impl vst3::Class for HostApplication {
    type Interfaces = (IHostApplication,);
}

impl IHostApplicationTrait for HostApplication {
    unsafe fn getName(&self, name: *mut String128) -> tresult {
        let Some(name) = name.as_mut() else {
            return kInvalidArgument;
        };
        *name = [0; 128];
        for (slot, unit) in name.iter_mut().zip("Rhythm Cop".encode_utf16()) {
            *slot = unit;
        }
        kResultOk
    }

    unsafe fn createInstance(
        &self,
        class: *mut TUID,
        interface: *mut TUID,
        object: *mut *mut c_void,
    ) -> tresult {
        let Some(object) = object.as_mut() else {
            return kInvalidArgument;
        };
        *object = null_mut();
        let (Some(class), Some(interface)) = (class.as_ref(), interface.as_ref()) else {
            return kInvalidArgument;
        };
        if *class == IMessage_iid && *interface == IMessage_iid {
            *object = ComWrapper::new(Message {
                id: Mutex::new(None),
                attributes: attributes(),
            })
            .to_com_ptr::<IMessage>()
            .unwrap()
            .into_raw()
            .cast();
        } else if *class == IAttributeList_iid && *interface == IAttributeList_iid {
            *object = attributes().into_raw().cast();
        } else {
            return kNoInterface;
        }
        kResultOk
    }
}

struct Message {
    id: Mutex<Option<CString>>,
    attributes: ComPtr<IAttributeList>,
}

impl vst3::Class for Message {
    type Interfaces = (IMessage,);
}

impl IMessageTrait for Message {
    unsafe fn getMessageID(&self) -> FIDString {
        lock(&self.id).as_ref().map_or(null(), |id| id.as_ptr())
    }

    unsafe fn setMessageID(&self, id: FIDString) {
        *lock(&self.id) = (!id.is_null()).then(|| CStr::from_ptr(id).to_owned());
    }

    unsafe fn getAttributes(&self) -> *mut IAttributeList {
        self.attributes.as_ptr()
    }
}

enum Attribute {
    Integer(i64),
    Float(f64),
    String(Vec<TChar>),
    Binary(Vec<u8>),
}

#[derive(Default)]
struct Attributes(Mutex<HashMap<Vec<u8>, Attribute>>);

fn attributes() -> ComPtr<IAttributeList> {
    ComWrapper::new(Attributes::default())
        .to_com_ptr::<IAttributeList>()
        .unwrap()
}

impl vst3::Class for Attributes {
    type Interfaces = (IAttributeList,);
}

impl Attributes {
    unsafe fn set(&self, id: AttrID, attribute: Attribute) -> tresult {
        if id.is_null() {
            return kInvalidArgument;
        }
        lock(&self.0).insert(CStr::from_ptr(id).to_bytes().to_vec(), attribute);
        kResultOk
    }

    unsafe fn get(&self, id: AttrID, read: impl FnOnce(&Attribute) -> tresult) -> tresult {
        if id.is_null() {
            return kInvalidArgument;
        }
        lock(&self.0)
            .get(CStr::from_ptr(id).to_bytes())
            .map_or(kResultFalse, read)
    }
}

impl IAttributeListTrait for Attributes {
    unsafe fn setInt(&self, id: AttrID, value: i64) -> tresult {
        self.set(id, Attribute::Integer(value))
    }

    unsafe fn getInt(&self, id: AttrID, value: *mut i64) -> tresult {
        let Some(value) = value.as_mut() else {
            return kInvalidArgument;
        };
        self.get(id, |attribute| {
            let Attribute::Integer(number) = attribute else {
                return kResultFalse;
            };
            *value = *number;
            kResultOk
        })
    }

    unsafe fn setFloat(&self, id: AttrID, value: f64) -> tresult {
        self.set(id, Attribute::Float(value))
    }

    unsafe fn getFloat(&self, id: AttrID, value: *mut f64) -> tresult {
        let Some(value) = value.as_mut() else {
            return kInvalidArgument;
        };
        self.get(id, |attribute| {
            let Attribute::Float(number) = attribute else {
                return kResultFalse;
            };
            *value = *number;
            kResultOk
        })
    }

    unsafe fn setString(&self, id: AttrID, value: *const TChar) -> tresult {
        if value.is_null() {
            return kInvalidArgument;
        }
        let mut length = 0;
        while *value.add(length) != 0 {
            length += 1;
        }
        self.set(
            id,
            Attribute::String(std::slice::from_raw_parts(value, length).to_vec()),
        )
    }

    unsafe fn getString(&self, id: AttrID, value: *mut TChar, size: u32) -> tresult {
        let capacity = size as usize / std::mem::size_of::<TChar>();
        if value.is_null() || capacity == 0 {
            return kInvalidArgument;
        }
        self.get(id, |attribute| {
            let Attribute::String(string) = attribute else {
                return kResultFalse;
            };
            let length = string.len().min(capacity - 1);
            std::ptr::copy_nonoverlapping(string.as_ptr(), value, length);
            *value.add(length) = 0;
            kResultOk
        })
    }

    unsafe fn setBinary(&self, id: AttrID, data: *const c_void, size: u32) -> tresult {
        let data = if size == 0 {
            Vec::new()
        } else if data.is_null() {
            return kInvalidArgument;
        } else {
            std::slice::from_raw_parts(data.cast(), size as usize).to_vec()
        };
        self.set(id, Attribute::Binary(data))
    }

    unsafe fn getBinary(&self, id: AttrID, data: *mut *const c_void, size: *mut u32) -> tresult {
        let (Some(data), Some(size)) = (data.as_mut(), size.as_mut()) else {
            return kInvalidArgument;
        };
        self.get(id, |attribute| {
            let Attribute::Binary(bytes) = attribute else {
                return kResultFalse;
            };
            *data = bytes.as_ptr().cast();
            *size = bytes.len() as u32;
            kResultOk
        })
    }
}
