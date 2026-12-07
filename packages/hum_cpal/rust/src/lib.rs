#[cfg(target_os = "android")]
mod android;
mod capture;
mod devices;
mod ffi;
mod playback;
mod thread_priority;

pub use capture::{
    HumCaptureHandle, hum_cpal_capture_available_read,
    hum_cpal_capture_buffer_size, hum_cpal_capture_close,
    hum_cpal_capture_create, hum_cpal_capture_is_stopped,
    hum_cpal_capture_last_callback_frames, hum_cpal_capture_overruns,
    hum_cpal_capture_read, hum_cpal_capture_take_error,
    hum_cpal_capture_take_notices,
};
pub use devices::hum_cpal_probe_devices_json;
pub use ffi::hum_cpal_free_string;
pub use playback::{
    HumPlaybackHandle, hum_cpal_playback_available_write,
    hum_cpal_playback_buffer_size, hum_cpal_playback_close,
    hum_cpal_playback_create, hum_cpal_playback_is_stopped,
    hum_cpal_playback_last_callback_frames, hum_cpal_playback_take_error,
    hum_cpal_playback_take_notices, hum_cpal_playback_underruns,
    hum_cpal_playback_write,
};
pub use thread_priority::hum_cpal_set_thread_priority;

#[cfg(test)]
mod tests {
    use super::*;
    use std::ffi::{CStr, c_char};
    use std::ptr;

    #[test]
    fn probes_host_devices_over_ffi() {
        let raw = hum_cpal_probe_devices_json();
        assert!(!raw.is_null());

        unsafe {
            let json = CStr::from_ptr(raw).to_str().expect("valid UTF-8 JSON");
            assert!(json.contains("\"hostName\""));
            hum_cpal_free_string(raw);
        }
    }

    #[test]
    fn reports_error_over_ffi_and_cleans_up_nulls() {
        let mut out_err: *mut c_char = ptr::null_mut();
        unsafe {
            let handle = hum_cpal_playback_create(
                ptr::null(),
                0,
                2,
                1024,
                0,
                &mut out_err,
            );
            assert!(handle.is_null());
            assert!(!out_err.is_null());

            let msg = CStr::from_ptr(out_err).to_str().expect("valid UTF-8");
            assert!(msg.contains("sampleRate"));
            hum_cpal_free_string(out_err);

            assert_eq!(hum_cpal_playback_available_write(ptr::null()), 0);
            assert_eq!(
                hum_cpal_playback_write(ptr::null_mut(), ptr::null(), 64),
                0
            );
            assert!(hum_cpal_playback_is_stopped(ptr::null()));
            assert!(hum_cpal_playback_take_error(ptr::null()).is_null());
            assert_eq!(hum_cpal_playback_underruns(ptr::null()), 0);
            assert_eq!(hum_cpal_playback_buffer_size(ptr::null()), 0);
            assert_eq!(hum_cpal_playback_last_callback_frames(ptr::null()), 0);
            assert_eq!(hum_cpal_playback_take_notices(ptr::null()), 0);
            hum_cpal_playback_close(ptr::null_mut());
        }
    }

    #[test]
    fn reports_capture_error_over_ffi_and_cleans_up_nulls() {
        let mut out_err: *mut c_char = ptr::null_mut();
        unsafe {
            let handle = hum_cpal_capture_create(
                ptr::null(),
                0,
                1,
                1024,
                0,
                &mut out_err,
            );
            assert!(handle.is_null());
            assert!(!out_err.is_null());

            let msg = CStr::from_ptr(out_err).to_str().expect("valid UTF-8");
            assert!(msg.contains("sampleRate"));
            hum_cpal_free_string(out_err);

            assert_eq!(hum_cpal_capture_available_read(ptr::null()), 0);
            assert_eq!(
                hum_cpal_capture_read(ptr::null_mut(), ptr::null_mut(), 64),
                0
            );
            assert!(hum_cpal_capture_is_stopped(ptr::null()));
            assert!(hum_cpal_capture_take_error(ptr::null()).is_null());
            assert_eq!(hum_cpal_capture_overruns(ptr::null()), 0);
            assert_eq!(hum_cpal_capture_buffer_size(ptr::null()), 0);
            assert_eq!(hum_cpal_capture_last_callback_frames(ptr::null()), 0);
            assert_eq!(hum_cpal_capture_take_notices(ptr::null()), 0);
            hum_cpal_capture_close(ptr::null_mut());
        }
    }
}
