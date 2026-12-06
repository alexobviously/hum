use std::ffi::{c_char, c_void};
use std::panic::{AssertUnwindSafe, catch_unwind};
use std::ptr;
use std::slice;

use midir::{MidiOutput, MidiOutputConnection};

#[cfg(unix)]
use midir::os::unix::VirtualOutput;

use crate::ffi::{HumMidiOpenResult, from_c_str, open_err, to_c_string};

struct HumMidiOutputHandle {
    connection: MidiOutputConnection,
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
        open_err(
            "Virtual MIDI ports are only supported on Unix platforms (macOS, Linux, iOS).".into(),
        )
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
