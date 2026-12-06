use std::ffi::{CStr, CString, c_char, c_void};
use std::ptr;

#[repr(C)]
pub struct HumMidiPortList {
    pub names: *mut *mut c_char,
    pub count: usize,
    pub error: *mut c_char,
}

#[repr(C)]
pub struct HumMidiOpenResult {
    pub handle: *mut c_void,
    pub error: *mut c_char,
}

#[repr(C)]
pub struct HumMidiPacket {
    pub timestamp_us: u64,
    pub data: *mut u8,
    pub len: usize,
}

pub(crate) fn to_c_string(s: &str) -> *mut c_char {
    CString::new(s)
        .unwrap_or_else(|_| CString::new(s.replace('\0', " ")).unwrap())
        .into_raw()
}

pub(crate) unsafe fn from_c_str(ptr: *const c_char, fallback: &str) -> &str {
    if ptr.is_null() {
        return fallback;
    }
    unsafe { CStr::from_ptr(ptr) }.to_str().unwrap_or(fallback)
}

pub(crate) fn open_err(msg: String) -> HumMidiOpenResult {
    HumMidiOpenResult {
        handle: ptr::null_mut(),
        error: to_c_string(&msg),
    }
}

/// Frees a C string allocated by `hum_midi`.
///
/// # Safety
/// `ptr` must have been allocated by `hum_midi` and must not be freed twice.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn hum_midi_free_string(ptr: *mut c_char) {
    if !ptr.is_null() {
        drop(unsafe { CString::from_raw(ptr) });
    }
}
