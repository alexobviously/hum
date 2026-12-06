mod ffi;
mod input;
mod output;
mod ports;

pub use ffi::{HumMidiOpenResult, HumMidiPacket, HumMidiPortList, hum_midi_free_string};
pub use input::{
    WakeupCallback, hum_midi_close_input, hum_midi_free_packet_data, hum_midi_open_input,
    hum_midi_open_virtual_input, hum_midi_poll_input,
};
pub use output::{
    hum_midi_close_output, hum_midi_open_output, hum_midi_open_virtual_output,
    hum_midi_send_output,
};
pub use ports::{hum_midi_free_port_list, hum_midi_list_inputs, hum_midi_list_outputs};

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn list_ports_does_not_panic() {
        let inputs = hum_midi_list_inputs();
        #[cfg(not(target_os = "linux"))]
        assert!(inputs.error.is_null());
        unsafe { hum_midi_free_port_list(inputs) };

        let outputs = hum_midi_list_outputs();
        #[cfg(not(target_os = "linux"))]
        assert!(outputs.error.is_null());
        unsafe { hum_midi_free_port_list(outputs) };
    }
}
