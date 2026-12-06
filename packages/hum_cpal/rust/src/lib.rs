use std::ffi::c_char;
use std::panic::{AssertUnwindSafe, catch_unwind};
use std::ptr;

use crate::capture::HumCaptureHandle;
use crate::playback::HumPlaybackHandle;

mod capture;
mod devices;
mod ffi;
mod playback;

#[cfg(target_os = "android")]
mod android {
    use std::ffi::c_void;
    use std::ptr;
    use std::sync::Once;

    use jni::sys::{JNIEnv, JavaVM, jclass, jobject};

    static INIT: Once = Once::new();

    /// Initializes `ndk-context` with the Android `JavaVM` and global
    /// `Application` context so `cpal` can query `AudioManager` and open
    /// AAudio streams.
    ///
    /// Called automatically by `HumFlutterPlugin` on engine attach. Safe to
    /// call multiple times; only the first call registers the context.
    ///
    /// # Safety
    /// Must be invoked by the Android JVM with a valid `JNIEnv` and non-null
    /// `android.content.Context` object reference.
    #[unsafe(no_mangle)]
    pub unsafe extern "system" fn Java_xyz_alxbkr_hum_1flutter_HumFlutterPlugin_nativeInitAndroidContext(
        env: *mut JNIEnv,
        _class: jclass,
        context: jobject,
    ) {
        if env.is_null() || context.is_null() {
            return;
        }

        INIT.call_once(|| {
            let mut vm: *mut JavaVM = ptr::null_mut();
            let vtable = unsafe { *env };
            if vtable.is_null() {
                return;
            }
            let get_vm = unsafe { (*vtable).v1_2.GetJavaVM };
            let rc = unsafe { get_vm(env, &mut vm) };
            if rc != 0 || vm.is_null() {
                return;
            }
            let new_global_ref = unsafe { (*vtable).v1_2.NewGlobalRef };
            let global_ctx = unsafe { new_global_ref(env, context) };
            if global_ctx.is_null() {
                return;
            }
            unsafe {
                ndk_context::initialize_android_context(
                    vm.cast::<c_void>(),
                    global_ctx.cast::<c_void>(),
                );
            }
        });
    }
}

/// Probes the default cpal host and returns a newly allocated UTF-8 JSON string.
///
/// The returned pointer must be freed with [hum_cpal_free_string]. Returns null
/// on serialization failure or panic.
#[unsafe(no_mangle)]
pub extern "C" fn hum_cpal_probe_devices_json() -> *mut c_char {
    ffi::run_string_ffi(devices::probe_devices_json)
}

/// Frees a C string allocated by Rust (such as [hum_cpal_probe_devices_json]).
///
/// # Safety
/// `ptr` must be null or a live pointer returned by `hum_cpal_*`.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn hum_cpal_free_string(ptr: *mut c_char) {
    unsafe { ffi::free_c_string(ptr) };
}

/// Hints the OS scheduler priority of the calling thread (e.g. the Dart audio
/// worker isolate).
///
/// Uses a `thread_local!` cache so repeated calls on an already-promoted thread
/// return in ~2 ns with zero OS syscalls (safe to call on every block to handle
/// Dart's shared isolate thread pool).
///
/// `level`:
/// - `0`: normal / default (`QOS_CLASS_DEFAULT` on macOS/iOS,
///   `THREAD_PRIORITY_NORMAL` on Windows, nice `0` on Android)
/// - `1`: user-interactive (`QOS_CLASS_USER_INTERACTIVE` on macOS/iOS,
///   `THREAD_PRIORITY_HIGHEST` on Windows, `THREAD_PRIORITY_AUDIO` (-16) on
///   Android)
///
/// Returns `0` on success (or on platforms without QoS hints), non-zero on error.
#[unsafe(no_mangle)]
pub extern "C" fn hum_cpal_set_thread_priority(level: u32) -> i32 {
    use std::cell::Cell;

    thread_local! {
        static CURRENT_LEVEL: Cell<u32> = const { Cell::new(0) };
    }

    if CURRENT_LEVEL.with(|c| c.get()) == level {
        return 0;
    }

    let rc = apply_thread_priority(level);
    if rc == 0 {
        CURRENT_LEVEL.with(|c| c.set(level));
    }
    rc
}

fn apply_thread_priority(level: u32) -> i32 {
    #[cfg(any(target_os = "macos", target_os = "ios"))]
    {
        // Apple libSystem QoS classes from <sys/qos.h>:
        // QOS_CLASS_USER_INTERACTIVE = 0x21, QOS_CLASS_DEFAULT = 0x15.
        unsafe extern "C" {
            fn pthread_set_qos_class_self_np(qos_class: u32, relative_priority: i32) -> i32;
        }
        let qos = match level {
            1 => 0x21,
            _ => 0x15,
        };
        unsafe { pthread_set_qos_class_self_np(qos, 0) }
    }
    #[cfg(target_os = "windows")]
    {
        // Win32 kernel32 thread priority constants:
        // THREAD_PRIORITY_HIGHEST = 2, THREAD_PRIORITY_NORMAL = 0.
        #[link(name = "kernel32")]
        unsafe extern "system" {
            fn GetCurrentThread() -> *mut std::ffi::c_void;
            fn SetThreadPriority(h_thread: *mut std::ffi::c_void, n_priority: i32) -> i32;
        }
        let prio = match level {
            1 => 2,
            _ => 0,
        };
        let ok = unsafe { SetThreadPriority(GetCurrentThread(), prio) };
        if ok != 0 { 0 } else { -1 }
    }
    #[cfg(target_os = "android")]
    {
        // Android bionic libc setpriority(PRIO_PROCESS = 0, tid = 0, prio):
        // THREAD_PRIORITY_AUDIO = -16, THREAD_PRIORITY_DEFAULT = 0.
        unsafe extern "C" {
            fn setpriority(which: i32, who: u32, prio: i32) -> i32;
        }
        let prio = match level {
            1 => -16,
            _ => 0,
        };
        unsafe { setpriority(0, 0, prio) }
    }
    #[cfg(not(any(
        target_os = "macos",
        target_os = "ios",
        target_os = "windows",
        target_os = "android"
    )))]
    {
        let _ = level;
        0
    }
}

/// Creates and starts a playback stream for [device_id], or the default output
/// device when `device_id` is null.
///
/// # Safety
/// - `device_id` must be null or point to a valid NUL-terminated UTF-8 C string.
/// - `out_error` must be null or point to writable aligned `*mut c_char` storage.
///   Any non-null string written to `*out_error` must be freed via
///   [hum_cpal_free_string].
#[unsafe(no_mangle)]
pub unsafe extern "C" fn hum_cpal_playback_create(
    device_id: *const c_char,
    sample_rate: u32,
    channels: u32,
    buffer_frames: u32,
    hardware_buffer_frames: u32,
    out_error: *mut *mut c_char,
) -> *mut HumPlaybackHandle {
    unsafe { ffi::clear_out_error(out_error) };

    let device_id = match unsafe { ffi::c_str_opt(device_id) } {
        Ok(id) => id,
        Err(msg) => {
            unsafe { ffi::write_out_error(out_error, &msg) };
            return ptr::null_mut();
        }
    };

    match catch_unwind(AssertUnwindSafe(|| {
        HumPlaybackHandle::create(
            device_id,
            sample_rate,
            channels,
            buffer_frames,
            hardware_buffer_frames,
        )
    })) {
        Ok(Ok(handle)) => Box::into_raw(Box::new(handle)),
        Ok(Err(msg)) => {
            unsafe { ffi::write_out_error(out_error, &msg) };
            ptr::null_mut()
        }
        Err(_) => {
            unsafe {
                ffi::write_out_error(
                    out_error,
                    "Unexpected panic creating cpal playback",
                )
            };
            ptr::null_mut()
        }
    }
}

/// Returns how many whole frames can be written without blocking.
///
/// # Safety
/// `handle` must be null or a live pointer returned by [hum_cpal_playback_create].
#[unsafe(no_mangle)]
pub unsafe extern "C" fn hum_cpal_playback_available_write(
    handle: *const HumPlaybackHandle,
) -> u32 {
    let Some(handle) = (unsafe { handle.as_ref() }) else {
        return 0;
    };
    handle.available_write_frames()
}

/// Writes up to `frames` interleaved `f32` frames into the playback ring buffer.
///
/// # Safety
/// - `handle` must be null or a live pointer returned by [hum_cpal_playback_create]
///   and not mutated concurrently on another thread.
/// - If `handle` and `data` are non-null and `frames > 0`, `data` must point to at
///   least `frames * channels` readable `f32` elements.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn hum_cpal_playback_write(
    handle: *mut HumPlaybackHandle,
    data: *const f32,
    frames: u32,
) -> u32 {
    let Some(handle) = (unsafe { handle.as_mut() }) else {
        return 0;
    };
    if data.is_null() || frames == 0 {
        return 0;
    }
    let Some(sample_count) = (frames as usize).checked_mul(handle.channels())
    else {
        return 0;
    };
    let slice = unsafe { std::slice::from_raw_parts(data, sample_count) };
    handle.write_frames(slice)
}

/// Returns `true` if the handle is null or the stream stopped unexpectedly.
///
/// # Safety
/// `handle` must be null or a live pointer returned by [hum_cpal_playback_create].
#[unsafe(no_mangle)]
pub unsafe extern "C" fn hum_cpal_playback_is_stopped(
    handle: *const HumPlaybackHandle,
) -> bool {
    // https://www.youtube.com/watch?v=bLHL75H_VEM
    let Some(handle) = (unsafe { handle.as_ref() }) else {
        return true;
    };
    handle.is_stopped()
}

/// Returns the stream error message if one occurred and clears it.
///
/// Non-null return values must be freed with [hum_cpal_free_string].
///
/// # Safety
/// `handle` must be null or a live pointer returned by [hum_cpal_playback_create].
#[unsafe(no_mangle)]
pub unsafe extern "C" fn hum_cpal_playback_take_error(
    handle: *const HumPlaybackHandle,
) -> *mut c_char {
    let Some(handle) = (unsafe { handle.as_ref() }) else {
        return ptr::null_mut();
    };
    match handle.take_error() {
        Some(err) => ffi::into_c_string(&err),
        None => ptr::null_mut(),
    }
}

/// Returns the number of hardware callback underruns observed so far.
///
/// # Safety
/// `handle` must be null or a live pointer returned by [hum_cpal_playback_create].
#[unsafe(no_mangle)]
pub unsafe extern "C" fn hum_cpal_playback_underruns(
    handle: *const HumPlaybackHandle,
) -> u64 {
    let Some(handle) = (unsafe { handle.as_ref() }) else {
        return 0;
    };
    handle.underruns()
}

/// Stops and frees a playback handle. No-op when `handle` is null.
///
/// # Safety
/// `handle` must be null or a live pointer returned by [hum_cpal_playback_create]
/// that has not already been closed.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn hum_cpal_playback_close(
    handle: *mut HumPlaybackHandle,
) {
    if !handle.is_null() {
        unsafe { drop(Box::from_raw(handle)) };
    }
}

/// Creates and starts an input capture stream for `device_id`, or the default
/// input device when `device_id` is null.
///
/// # Safety
/// - `device_id` must be null or point to a valid NUL-terminated UTF-8 C string.
/// - `out_error` must be null or point to writable aligned `*mut c_char` storage.
///   Any non-null string written to `*out_error` must be freed via
///   [hum_cpal_free_string].
#[unsafe(no_mangle)]
pub unsafe extern "C" fn hum_cpal_capture_create(
    device_id: *const c_char,
    sample_rate: u32,
    channels: u32,
    buffer_frames: u32,
    hardware_buffer_frames: u32,
    out_error: *mut *mut c_char,
) -> *mut HumCaptureHandle {
    unsafe { ffi::clear_out_error(out_error) };

    let device_id = match unsafe { ffi::c_str_opt(device_id) } {
        Ok(id) => id,
        Err(msg) => {
            unsafe { ffi::write_out_error(out_error, &msg) };
            return ptr::null_mut();
        }
    };

    match catch_unwind(AssertUnwindSafe(|| {
        HumCaptureHandle::create(
            device_id,
            sample_rate,
            channels,
            buffer_frames,
            hardware_buffer_frames,
        )
    })) {
        Ok(Ok(handle)) => Box::into_raw(Box::new(handle)),
        Ok(Err(msg)) => {
            unsafe { ffi::write_out_error(out_error, &msg) };
            ptr::null_mut()
        }
        Err(_) => {
            unsafe {
                ffi::write_out_error(
                    out_error,
                    "Unexpected panic creating cpal capture",
                )
            };
            ptr::null_mut()
        }
    }
}

/// Returns how many whole frames are buffered and ready to read without blocking.
///
/// # Safety
/// `handle` must be null or a live pointer returned by [hum_cpal_capture_create].
#[unsafe(no_mangle)]
pub unsafe extern "C" fn hum_cpal_capture_available_read(
    handle: *const HumCaptureHandle,
) -> u32 {
    let Some(handle) = (unsafe { handle.as_ref() }) else {
        return 0;
    };

    handle.available_read_frames()
}

/// Reads up to `frames` interleaved `f32` frames from the capture ring buffer.
///
/// # Safety
/// - `handle` must be null or a live pointer returned by [hum_cpal_capture_create]
///   and not mutated concurrently on another thread.
/// - If `handle` and `data` are non-null and `frames > 0`, `data` must point to at
///   least `frames * channels` writable `f32` elements.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn hum_cpal_capture_read(
    handle: *mut HumCaptureHandle,
    data: *mut f32,
    frames: u32,
) -> u32 {
    let Some(handle) = (unsafe { handle.as_mut() }) else {
        return 0;
    };

    if data.is_null() || frames == 0 {
        return 0;
    }

    let Some(sample_count) = (frames as usize).checked_mul(handle.channels())
    else {
        return 0;
    };

    let slice = unsafe { std::slice::from_raw_parts_mut(data, sample_count) };
    handle.read_frames(slice)
}

/// Returns `true` if the handle is null or the capture stream stopped unexpectedly.
///
/// # Safety
/// `handle` must be null or a live pointer returned by [hum_cpal_capture_create].
#[unsafe(no_mangle)]
pub unsafe extern "C" fn hum_cpal_capture_is_stopped(
    handle: *const HumCaptureHandle,
) -> bool {
    let Some(handle) = (unsafe { handle.as_ref() }) else {
        return true;
    };

    handle.is_stopped()
}

/// Returns the capture stream error message if one occurred and clears it.
///
/// Non-null return values must be freed with [hum_cpal_free_string].
///
/// # Safety
/// `handle` must be null or a live pointer returned by [hum_cpal_capture_create].
#[unsafe(no_mangle)]
pub unsafe extern "C" fn hum_cpal_capture_take_error(
    handle: *const HumCaptureHandle,
) -> *mut c_char {
    let Some(handle) = (unsafe { handle.as_ref() }) else {
        return ptr::null_mut();
    };

    match handle.take_error() {
        Some(err) => ffi::into_c_string(&err),
        None => ptr::null_mut(),
    }
}

/// Returns the number of hardware callback overruns observed so far.
///
/// # Safety
/// `handle` must be null or a live pointer returned by [hum_cpal_capture_create].
#[unsafe(no_mangle)]
pub unsafe extern "C" fn hum_cpal_capture_overruns(
    handle: *const HumCaptureHandle,
) -> u64 {
    let Some(handle) = (unsafe { handle.as_ref() }) else {
        return 0;
    };
    handle.overruns()
}

/// Stops and frees a capture handle. No-op when `handle` is null.
///
/// # Safety
/// `handle` must be null or a live pointer returned by [hum_cpal_capture_create]
/// that has not already been closed.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn hum_cpal_capture_close(handle: *mut HumCaptureHandle) {
    if !handle.is_null() {
        unsafe { drop(Box::from_raw(handle)) };
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::ffi::CStr;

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
            hum_cpal_capture_close(ptr::null_mut());
        }
    }
}
