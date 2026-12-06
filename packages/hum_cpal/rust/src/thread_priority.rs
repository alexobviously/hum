use std::cell::Cell;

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
            fn pthread_set_qos_class_self_np(
                qos_class: u32,
                relative_priority: i32,
            ) -> i32;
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
            fn SetThreadPriority(
                h_thread: *mut std::ffi::c_void,
                n_priority: i32,
            ) -> i32;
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
