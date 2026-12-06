use std::collections::VecDeque;
use std::ffi::{c_char, c_void};
use std::panic::{AssertUnwindSafe, catch_unwind};
use std::ptr;
use std::sync::{Arc, Mutex};

use midir::{MidiInput, MidiInputConnection};

#[cfg(unix)]
use midir::os::unix::VirtualInput;

use crate::ffi::{HumMidiOpenResult, HumMidiPacket, from_c_str, open_err};

pub type WakeupCallback = extern "C" fn();

type PacketQueue = Arc<Mutex<VecDeque<(u64, Vec<u8>)>>>;

struct HumMidiInputHandle {
    _connection: MidiInputConnection<()>,
    queue: PacketQueue,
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
        result
            .unwrap_or_else(|_| open_err("Unexpected panic in hum_midi_open_virtual_input".into()))
    }
    #[cfg(not(unix))]
    {
        let _ = (client_name, port_name, wakeup);
        open_err(
            "Virtual MIDI ports are only supported on Unix platforms (macOS, Linux, iOS).".into(),
        )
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
