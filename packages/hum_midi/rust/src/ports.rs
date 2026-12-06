use std::ffi::{CString, c_char};
use std::panic::catch_unwind;
use std::ptr;

use midir::{MidiInput, MidiOutput};

use crate::ffi::{HumMidiPortList, to_c_string};

fn port_list_err(msg: String) -> HumMidiPortList {
    HumMidiPortList {
        names: ptr::null_mut(),
        count: 0,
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
            .map(|(i, p)| {
                midi_in
                    .port_name(p)
                    .unwrap_or_else(|_| format!("Input {i}"))
            })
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
