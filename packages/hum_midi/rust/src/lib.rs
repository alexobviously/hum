use std::collections::VecDeque;
use std::ffi::{CStr, CString, c_char, c_void};
use std::panic::{AssertUnwindSafe, catch_unwind};
use std::ptr;
use std::slice;
use std::sync::{Arc, Mutex};

use midir::{MidiInput, MidiInputConnection, MidiOutput, MidiOutputConnection};

#[cfg(unix)]
use midir::os::unix::{VirtualInput, VirtualOutput};

pub type WakeupCallback = extern "C" fn();

type PacketQueue = Arc<Mutex<VecDeque<(u64, Vec<u8>)>>>;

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

struct HumMidiInputHandle {
    _connection: MidiInputConnection<()>,
    queue: PacketQueue,
}

struct HumMidiOutputHandle {
    connection: MidiOutputConnection,
}

fn to_c_string(s: &str) -> *mut c_char {
    CString::new(s)
        .unwrap_or_else(|_| CString::new(s.replace('\0', " ")).unwrap())
        .into_raw()
}

unsafe fn from_c_str(ptr: *const c_char, fallback: &str) -> &str {
    if ptr.is_null() {
        return fallback;
    }
    unsafe { CStr::from_ptr(ptr) }.to_str().unwrap_or(fallback)
}

fn port_list_err(msg: String) -> HumMidiPortList {
    HumMidiPortList {
        names: ptr::null_mut(),
        count: 0,
        error: to_c_string(&msg),
    }
}

fn open_err(msg: String) -> HumMidiOpenResult {
    HumMidiOpenResult {
        handle: ptr::null_mut(),
        error: to_c_string(&msg),
    }
}

fn build_port_list(names: Vec<String>) -> HumMidiPortList {
    if names.is_empty() {
        return HumMidiPortList {
            names: ptr::null_mut(),
            count: 0,
            error: ptr::null_mut(),
        };
    }
    let mut ptrs: Vec<*mut c_char> = names.iter().map(|n| to_c_string(n)).collect();
    let count = ptrs.len();
    let raw = ptrs.as_mut_ptr();
    std::mem::forget(ptrs);
    HumMidiPortList {
        names: raw,
        count,
        error: ptr::null_mut(),
    }
}

/// Lists all available MIDI input port names.
#[unsafe(no_mangle)]
pub extern "C" fn hum_midi_list_inputs() -> HumMidiPortList {
    let result = catch_unwind(|| {
        let midi_in = match MidiInput::new("hum_midi_enum") {
            Ok(m) => m,
            Err(e) => return port_list_err(format!("Failed to initialize MIDI input: {e}")),
        };
        let ports = midi_in.ports();
        let names = ports
            .iter()
            .enumerate()
            .map(|(i, p)| midi_in.port_name(p).unwrap_or_else(|_| format!("Input {i}")))
            .collect();
        build_port_list(names)
    });
    result.unwrap_or_else(|_| port_list_err("Unexpected panic in hum_midi_list_inputs".into()))
}

/// Lists all available MIDI output port names.
#[unsafe(no_mangle)]
pub extern "C" fn hum_midi_list_outputs() -> HumMidiPortList {
    let result = catch_unwind(|| {
        let midi_out = match MidiOutput::new("hum_midi_enum") {
            Ok(m) => m,
            Err(e) => return port_list_err(format!("Failed to initialize MIDI output: {e}")),
        };
        let ports = midi_out.ports();
        let names = ports
            .iter()
            .enumerate()
            .map(|(i, p)| {
                midi_out
                    .port_name(p)
                    .unwrap_or_else(|_| format!("Output {i}"))
            })
            .collect();
        build_port_list(names)
    });
    result.unwrap_or_else(|_| port_list_err("Unexpected panic in hum_midi_list_outputs".into()))
}

/// Frees a [HumMidiPortList] returned by `hum_midi_list_inputs` or `hum_midi_list_outputs`.
///
/// # Safety
/// `list` must have been returned by `hum_midi_list_inputs` or `hum_midi_list_outputs`
/// and must not be freed more than once.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn hum_midi_free_port_list(list: HumMidiPortList) {
    if !list.names.is_null() && list.count > 0 {
        let ptrs = unsafe { Vec::from_raw_parts(list.names, list.count, list.count) };
        for p in ptrs {
            if !p.is_null() {
                drop(unsafe { CString::from_raw(p) });
            }
        }
    }
    if !list.error.is_null() {
        drop(unsafe { CString::from_raw(list.error) });
    }
}

/// Opens a hardware MIDI input port by index.
///
/// # Safety
/// `client_name` and `port_name` must be valid null-terminated UTF-8 strings or null.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn hum_midi_open_input(
    port_index: usize,
    client_name: *const c_char,
    port_name: *const c_char,
    wakeup: Option<WakeupCallback>,
) -> HumMidiOpenResult {
    let result = catch_unwind(AssertUnwindSafe(|| {
        let client = unsafe { from_c_str(client_name, "hum_midi") };
        let pname = unsafe { from_c_str(port_name, "hum_midi_in") };

        let midi_in = match MidiInput::new(client) {
            Ok(m) => m,
            Err(e) => return open_err(format!("Failed to create MIDI input: {e}")),
        };
        let ports = midi_in.ports();
        let Some(port) = ports.get(port_index) else {
            return open_err(format!(
                "MIDI input port index {port_index} out of range (found {})",
                ports.len()
            ));
        };

        let queue: PacketQueue = Arc::new(Mutex::new(VecDeque::new()));
        let queue_cb = Arc::clone(&queue);

        let conn = match midi_in.connect(
            port,
            pname,
            move |stamp, message, _| {
                if let Ok(mut q) = queue_cb.lock() {
                    q.push_back((stamp, message.to_vec()));
                }
                if let Some(cb) = wakeup {
                    cb();
                }
            },
            (),
        ) {
            Ok(c) => c,
            Err(e) => return open_err(format!("Failed to connect MIDI input: {e}")),
        };

        let handle = Box::new(HumMidiInputHandle {
            _connection: conn,
            queue,
        });
        HumMidiOpenResult {
            handle: Box::into_raw(handle) as *mut c_void,
            error: ptr::null_mut(),
        }
    }));
    result.unwrap_or_else(|_| open_err("Unexpected panic in hum_midi_open_input".into()))
}

/// Opens a virtual MIDI input port (macOS / Linux / iOS).
///
/// # Safety
/// `client_name` and `port_name` must be valid null-terminated UTF-8 strings or null.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn hum_midi_open_virtual_input(
    client_name: *const c_char,
    port_name: *const c_char,
    wakeup: Option<WakeupCallback>,
) -> HumMidiOpenResult {
    #[cfg(unix)]
    {
        let result = catch_unwind(AssertUnwindSafe(|| {
            let client = unsafe { from_c_str(client_name, "hum_midi") };
            let pname = unsafe { from_c_str(port_name, "hum_midi_virtual_in") };

            let midi_in = match MidiInput::new(client) {
                Ok(m) => m,
                Err(e) => return open_err(format!("Failed to create MIDI input: {e}")),
            };

            let queue: PacketQueue = Arc::new(Mutex::new(VecDeque::new()));
            let queue_cb = Arc::clone(&queue);

            let conn = match midi_in.create_virtual(
                pname,
                move |stamp, message, _| {
                    if let Ok(mut q) = queue_cb.lock() {
                        q.push_back((stamp, message.to_vec()));
                    }
                    if let Some(cb) = wakeup {
                        cb();
                    }
                },
                (),
            ) {
                Ok(c) => c,
                Err(e) => return open_err(format!("Failed to create virtual MIDI input: {e}")),
            };

            let handle = Box::new(HumMidiInputHandle {
                _connection: conn,
                queue,
            });
            HumMidiOpenResult {
                handle: Box::into_raw(handle) as *mut c_void,
                error: ptr::null_mut(),
            }
        }));
        result.unwrap_or_else(|_| open_err("Unexpected panic in hum_midi_open_virtual_input".into()))
    }
    #[cfg(not(unix))]
    {
        let _ = (client_name, port_name, wakeup);
        open_err("Virtual MIDI ports are only supported on Unix platforms (macOS, Linux, iOS).".into())
    }
}

/// Pops the next queued MIDI packet from an open input handle.
///
/// Returns `1` if a packet was written to `out_packet`, `0` if the queue is
/// empty, or `-1` if `handle` or `out_packet` is null.
///
/// # Safety
/// `handle` must be a valid handle returned by `hum_midi_open_input` or
/// `hum_midi_open_virtual_input`. Caller must free `out_packet.data` with
/// `hum_midi_free_packet_data` when this returns `1`.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn hum_midi_poll_input(
    handle: *mut c_void,
    out_packet: *mut HumMidiPacket,
) -> i32 {
    if handle.is_null() || out_packet.is_null() {
        return -1;
    }
    let input = unsafe { &*(handle as *const HumMidiInputHandle) };
    let popped = match input.queue.lock() {
        Ok(mut q) => q.pop_front(),
        Err(_) => None,
    };

    let Some((timestamp_us, mut bytes)) = popped else {
        return 0;
    };

    bytes.shrink_to_fit();
    let len = bytes.len();
    let data = if len == 0 {
        ptr::null_mut()
    } else {
        let p = bytes.as_mut_ptr();
        std::mem::forget(bytes);
        p
    };

    unsafe {
        *out_packet = HumMidiPacket {
            timestamp_us,
            data,
            len,
        };
    }
    1
}

/// Frees the byte buffer of a [HumMidiPacket] returned by `hum_midi_poll_input`.
///
/// # Safety
/// `data` and `len` must come from a single `HumMidiPacket` and not be freed twice.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn hum_midi_free_packet_data(data: *mut u8, len: usize) {
    if !data.is_null() && len > 0 {
        drop(unsafe { Vec::from_raw_parts(data, len, len) });
    }
}

/// Closes and frees a MIDI input handle, stopping all OS MIDI callbacks before returning.
///
/// # Safety
/// `handle` must be a valid handle returned by `hum_midi_open_input` or
/// `hum_midi_open_virtual_input` and must not be closed more than once.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn hum_midi_close_input(handle: *mut c_void) {
    if !handle.is_null() {
        drop(unsafe { Box::from_raw(handle as *mut HumMidiInputHandle) });
    }
}

/// Opens a hardware MIDI output port by index.
///
/// # Safety
/// `client_name` and `port_name` must be valid null-terminated UTF-8 strings or null.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn hum_midi_open_output(
    port_index: usize,
    client_name: *const c_char,
    port_name: *const c_char,
) -> HumMidiOpenResult {
    let result = catch_unwind(AssertUnwindSafe(|| {
        let client = unsafe { from_c_str(client_name, "hum_midi") };
        let pname = unsafe { from_c_str(port_name, "hum_midi_out") };

        let midi_out = match MidiOutput::new(client) {
            Ok(m) => m,
            Err(e) => return open_err(format!("Failed to create MIDI output: {e}")),
        };
        let ports = midi_out.ports();
        let Some(port) = ports.get(port_index) else {
            return open_err(format!(
                "MIDI output port index {port_index} out of range (found {})",
                ports.len()
            ));
        };

        let conn = match midi_out.connect(port, pname) {
            Ok(c) => c,
            Err(e) => return open_err(format!("Failed to connect MIDI output: {e}")),
        };

        let handle = Box::new(HumMidiOutputHandle { connection: conn });
        HumMidiOpenResult {
            handle: Box::into_raw(handle) as *mut c_void,
            error: ptr::null_mut(),
        }
    }));
    result.unwrap_or_else(|_| open_err("Unexpected panic in hum_midi_open_output".into()))
}

/// Opens a virtual MIDI output port (macOS / Linux / iOS).
///
/// # Safety
/// `client_name` and `port_name` must be valid null-terminated UTF-8 strings or null.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn hum_midi_open_virtual_output(
    client_name: *const c_char,
    port_name: *const c_char,
) -> HumMidiOpenResult {
    #[cfg(unix)]
    {
        let result = catch_unwind(AssertUnwindSafe(|| {
            let client = unsafe { from_c_str(client_name, "hum_midi") };
            let pname = unsafe { from_c_str(port_name, "hum_midi_virtual_out") };

            let midi_out = match MidiOutput::new(client) {
                Ok(m) => m,
                Err(e) => return open_err(format!("Failed to create MIDI output: {e}")),
            };

            let conn = match midi_out.create_virtual(pname) {
                Ok(c) => c,
                Err(e) => return open_err(format!("Failed to create virtual MIDI output: {e}")),
            };

            let handle = Box::new(HumMidiOutputHandle { connection: conn });
            HumMidiOpenResult {
                handle: Box::into_raw(handle) as *mut c_void,
                error: ptr::null_mut(),
            }
        }));
        result.unwrap_or_else(|_| {
            open_err("Unexpected panic in hum_midi_open_virtual_output".into())
        })
    }
    #[cfg(not(unix))]
    {
        let _ = (client_name, port_name);
        open_err("Virtual MIDI ports are only supported on Unix platforms (macOS, Linux, iOS).".into())
    }
}

/// Sends raw MIDI bytes to an open output handle.
///
/// Returns `0` on success or `-1` on error (writing an error string to `out_error`
/// if non-null; free with `hum_midi_free_string`).
///
/// # Safety
/// `handle` must be a valid output handle and `data` must point to `len` valid bytes.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn hum_midi_send_output(
    handle: *mut c_void,
    data: *const u8,
    len: usize,
    out_error: *mut *mut c_char,
) -> i32 {
    if handle.is_null() {
        if !out_error.is_null() {
            unsafe { *out_error = to_c_string("Null MIDI output handle") };
        }
        return -1;
    }
    if data.is_null() || len == 0 {
        return 0;
    }

    let output = unsafe { &mut *(handle as *mut HumMidiOutputHandle) };
    let bytes = unsafe { slice::from_raw_parts(data, len) };
    match output.connection.send(bytes) {
        Ok(()) => 0,
        Err(e) => {
            if !out_error.is_null() {
                unsafe { *out_error = to_c_string(&format!("Failed to send MIDI: {e}")) };
            }
            -1
        }
    }
}

/// Closes and frees a MIDI output handle.
///
/// # Safety
/// `handle` must be a valid output handle and must not be closed more than once.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn hum_midi_close_output(handle: *mut c_void) {
    if !handle.is_null() {
        drop(unsafe { Box::from_raw(handle as *mut HumMidiOutputHandle) });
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

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn list_ports_does_not_panic() {
        let inputs = hum_midi_list_inputs();
        assert!(inputs.error.is_null());
        unsafe { hum_midi_free_port_list(inputs) };

        let outputs = hum_midi_list_outputs();
        assert!(outputs.error.is_null());
        unsafe { hum_midi_free_port_list(outputs) };
    }
}
