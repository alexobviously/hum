use std::sync::{
    Arc, Mutex,
    atomic::{AtomicBool, AtomicU32, AtomicU64, Ordering},
};

use cpal::traits::{DeviceTrait, HostTrait, StreamTrait};
use cpal::{BufferSize, SampleFormat, StreamConfig, SupportedBufferSize};

use crate::ffi::{NOTICE_DEVICE_CHANGED, NOTICE_REALTIME_DENIED};

/// Active playback stream and lock-free ring buffer producer handle.
pub struct HumPlaybackHandle {
    producer: rtrb::Producer<f32>,
    stream: cpal::Stream,
    channels: usize,
    stopped: Arc<AtomicBool>,
    last_error: Arc<Mutex<Option<String>>>,
    underruns: Arc<AtomicU64>,
    last_callback_frames: Arc<AtomicU32>,
    notices: Arc<AtomicU32>,
}

fn find_output_device(
    host: &cpal::Host,
    device_id: Option<&str>,
) -> Result<cpal::Device, String> {
    match device_id {
        Some(target_id) => {
            let devices = host.devices().map_err(|e| {
                format!("Failed to enumerate audio devices: {e}")
            })?;
            for device in devices {
                if device
                    .id()
                    .ok()
                    .is_some_and(|id| id.to_string() == target_id)
                {
                    return Ok(device);
                }
            }
            Err(format!("Audio output device '{target_id}' was not found"))
        }
        None => host.default_output_device().ok_or_else(|| {
            String::from("No default audio output device available")
        }),
    }
}

fn buffer_size_supported(
    supported: &SupportedBufferSize,
    hardware_buffer_frames: u32,
) -> bool {
    if hardware_buffer_frames == 0 {
        return true;
    }
    match supported {
        SupportedBufferSize::Range { min, max } => {
            *min <= hardware_buffer_frames && hardware_buffer_frames <= *max
        }
        SupportedBufferSize::Unknown => true,
    }
}

fn validate_output_config(
    device: &cpal::Device,
    sample_rate: u32,
    channels: u16,
    hardware_buffer_frames: u32,
) -> Result<(), String> {
    let device_name = device
        .description()
        .map(|d| d.name().to_owned())
        .unwrap_or_else(|_| String::from("Unknown Device"));

    let config_ranges = device.supported_output_configs().map_err(|e| {
        format!("Failed to query output configs for '{device_name}': {e}")
    })?;

    for range in config_ranges {
        if range.sample_format() == SampleFormat::F32
            && range.channels() == channels
            && range.min_sample_rate() <= sample_rate
            && sample_rate <= range.max_sample_rate()
            && buffer_size_supported(
                range.buffer_size(),
                hardware_buffer_frames,
            )
        {
            return Ok(());
        }
    }

    if hardware_buffer_frames > 0 {
        Err(format!(
            "Device '{device_name}' does not support f32 {channels}ch audio at {sample_rate}Hz with hardwareBufferFrames={hardware_buffer_frames}"
        ))
    } else {
        Err(format!(
            "Device '{device_name}' does not support f32 {channels}ch audio at {sample_rate}Hz"
        ))
    }
}

impl HumPlaybackHandle {
    /// Opens and starts a cpal float32 playback stream backed by an `rtrb`
    /// ring buffer.
    ///
    /// Pass `hardware_buffer_frames == 0` to use the OS default period size
    /// (`BufferSize::Default`), or a positive frame count for
    /// `BufferSize::Fixed(n)`.
    pub fn create(
        device_id: Option<&str>,
        sample_rate: u32,
        channels: u32,
        buffer_frames: u32,
        hardware_buffer_frames: u32,
    ) -> Result<Self, String> {
        if sample_rate == 0 {
            return Err(String::from("sampleRate must be positive"));
        }
        let channels_u16 = u16::try_from(channels)
            .ok()
            .filter(|&c| c > 0)
            .ok_or_else(|| format!("Invalid channel count: {channels}"))?;
        if buffer_frames == 0 {
            return Err(String::from("bufferFrames must be positive"));
        }

        let channels_usize = usize::from(channels_u16);
        let ring_capacity = (buffer_frames as usize)
            .checked_mul(channels_usize)
            .ok_or_else(|| String::from("Ring buffer capacity overflow"))?;

        let host = cpal::default_host();
        let device = find_output_device(&host, device_id)?;
        validate_output_config(
            &device,
            sample_rate,
            channels_u16,
            hardware_buffer_frames,
        )?;

        let (producer, mut consumer) =
            rtrb::RingBuffer::<f32>::new(ring_capacity);
        let stopped = Arc::new(AtomicBool::new(false));
        let last_error = Arc::new(Mutex::new(None));
        let underruns = Arc::new(AtomicU64::new(0));
        let last_callback_frames = Arc::new(AtomicU32::new(0));
        let notices = Arc::new(AtomicU32::new(0));

        let data_underruns = Arc::clone(&underruns);
        let data_callback_frames = Arc::clone(&last_callback_frames);
        let error_underruns = Arc::clone(&underruns);
        let error_stopped = Arc::clone(&stopped);
        let error_message = Arc::clone(&last_error);
        let error_notices = Arc::clone(&notices);

        let config = StreamConfig {
            channels: channels_u16,
            sample_rate,
            buffer_size: if hardware_buffer_frames == 0 {
                BufferSize::Default
            } else {
                BufferSize::Fixed(hardware_buffer_frames)
            },
        };

        let stream = device
            .build_output_stream(
                config,
                move |output: &mut [f32], _| {
                    data_callback_frames.store(
                        (output.len() / channels_usize) as u32,
                        Ordering::Relaxed,
                    );
                    let available = consumer.slots().min(output.len());
                    if available > 0
                        && let Ok(chunk) = consumer.read_chunk(available)
                    {
                        let (first, second) = chunk.as_slices();
                        output[..first.len()].copy_from_slice(first);
                        output[first.len()..available].copy_from_slice(second);
                        chunk.commit_all();
                    }

                    if available < output.len() {
                        output[available..].fill(0.0);
                        data_underruns.fetch_add(1, Ordering::Relaxed);
                    }
                },
                move |err| match err.kind() {
                    cpal::ErrorKind::Xrun => {
                        error_underruns.fetch_add(1, Ordering::Relaxed);
                    }
                    cpal::ErrorKind::DeviceChanged => {
                        error_notices
                            .fetch_or(NOTICE_DEVICE_CHANGED, Ordering::Release);
                    }
                    cpal::ErrorKind::RealtimeDenied => {
                        error_notices.fetch_or(
                            NOTICE_REALTIME_DENIED,
                            Ordering::Release,
                        );
                    }
                    _ => {
                        if let Ok(mut guard) = error_message.lock() {
                            *guard = Some(err.to_string());
                        }
                        error_stopped.store(true, Ordering::Release);
                    }
                },
                None,
            )
            .map_err(|e| format!("Failed to build output stream: {e}"))?;

        stream
            .play()
            .map_err(|e| format!("Failed to start output stream: {e}"))?;

        Ok(Self {
            producer,
            stream,
            channels: channels_usize,
            stopped,
            last_error,
            underruns,
            last_callback_frames,
            notices,
        })
    }

    pub fn channels(&self) -> usize {
        self.channels
    }

    /// Number of interleaved float32 frames currently free to write.
    pub fn available_write_frames(&self) -> u32 {
        (self.producer.slots() / self.channels) as u32
    }

    /// Pushes as many complete interleaved float32 frames as fit into the ring
    /// buffer and returns the number of frames written.
    pub fn write_frames(&mut self, interleaved_samples: &[f32]) -> u32 {
        if self.is_stopped() {
            return 0;
        }

        let requested_frames = interleaved_samples.len() / self.channels;
        let writable_frames =
            requested_frames.min(self.producer.slots() / self.channels);
        if writable_frames == 0 {
            return 0;
        }

        let sample_count = writable_frames * self.channels;
        let Ok(mut chunk) = self.producer.write_chunk(sample_count) else {
            return 0;
        };

        let (first, second) = chunk.as_mut_slices();
        let split = first.len();
        first.copy_from_slice(&interleaved_samples[..split]);
        second.copy_from_slice(&interleaved_samples[split..sample_count]);
        chunk.commit_all();

        writable_frames as u32
    }

    pub fn is_stopped(&self) -> bool {
        self.stopped.load(Ordering::Acquire)
    }

    pub fn underruns(&self) -> u64 {
        self.underruns.load(Ordering::Relaxed)
    }

    /// Queries the host for the active hardware buffer period in frames, or
    /// returns `0` if unsupported by the backend.
    pub fn buffer_size(&self) -> u32 {
        self.stream.buffer_size().unwrap_or(0)
    }

    /// Frame count passed to the most recent hardware output callback, or `0`
    /// before the first callback has fired.
    pub fn last_callback_frames(&self) -> u32 {
        self.last_callback_frames.load(Ordering::Relaxed)
    }

    /// Returns and clears the bitmask of non-fatal stream notices observed so far.
    pub fn take_notices(&self) -> u32 {
        self.notices.swap(0, Ordering::AcqRel)
    }

    pub fn take_error(&self) -> Option<String> {
        self.last_error.lock().ok().and_then(|mut g| g.take())
    }
}

/// Creates and starts a playback stream for `device_id`, or the default output
/// device when `device_id` is null.
///
/// # Safety
/// - `device_id` must be null or point to a valid NUL-terminated UTF-8 C string.
/// - `out_error` must be null or point to writable aligned `*mut c_char` storage.
///   Any non-null string written to `*out_error` must be freed via
///   `hum_cpal_free_string`.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn hum_cpal_playback_create(
    device_id: *const std::ffi::c_char,
    sample_rate: u32,
    channels: u32,
    buffer_frames: u32,
    hardware_buffer_frames: u32,
    out_error: *mut *mut std::ffi::c_char,
) -> *mut HumPlaybackHandle {
    unsafe { crate::ffi::clear_out_error(out_error) };

    let device_id = match unsafe { crate::ffi::c_str_opt(device_id) } {
        Ok(id) => id,
        Err(msg) => {
            unsafe { crate::ffi::write_out_error(out_error, &msg) };
            return std::ptr::null_mut();
        }
    };

    match std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| {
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
            unsafe { crate::ffi::write_out_error(out_error, &msg) };
            std::ptr::null_mut()
        }
        Err(_) => {
            unsafe {
                crate::ffi::write_out_error(
                    out_error,
                    "Unexpected panic creating cpal playback",
                )
            };
            std::ptr::null_mut()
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
/// Non-null return values must be freed with `hum_cpal_free_string`.
///
/// # Safety
/// `handle` must be null or a live pointer returned by [hum_cpal_playback_create].
#[unsafe(no_mangle)]
pub unsafe extern "C" fn hum_cpal_playback_take_error(
    handle: *const HumPlaybackHandle,
) -> *mut std::ffi::c_char {
    let Some(handle) = (unsafe { handle.as_ref() }) else {
        return std::ptr::null_mut();
    };
    match handle.take_error() {
        Some(err) => crate::ffi::into_c_string(&err),
        None => std::ptr::null_mut(),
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

/// Returns the active hardware buffer size in frames, or `0` if unknown.
///
/// # Safety
/// `handle` must be null or a live pointer returned by [hum_cpal_playback_create].
#[unsafe(no_mangle)]
pub unsafe extern "C" fn hum_cpal_playback_buffer_size(
    handle: *const HumPlaybackHandle,
) -> u32 {
    let Some(handle) = (unsafe { handle.as_ref() }) else {
        return 0;
    };
    handle.buffer_size()
}

/// Returns the frame count observed in the most recent hardware callback, or
/// `0` before any callback has run.
///
/// # Safety
/// `handle` must be null or a live pointer returned by [hum_cpal_playback_create].
#[unsafe(no_mangle)]
pub unsafe extern "C" fn hum_cpal_playback_last_callback_frames(
    handle: *const HumPlaybackHandle,
) -> u32 {
    let Some(handle) = (unsafe { handle.as_ref() }) else {
        return 0;
    };
    handle.last_callback_frames()
}

/// Returns and clears the bitmask of non-fatal stream notices observed so far.
///
/// Bit 0 (`1`): `DeviceChanged`. Bit 1 (`2`): `RealtimeDenied`.
///
/// # Safety
/// `handle` must be null or a live pointer returned by [hum_cpal_playback_create].
#[unsafe(no_mangle)]
pub unsafe extern "C" fn hum_cpal_playback_take_notices(
    handle: *const HumPlaybackHandle,
) -> u32 {
    let Some(handle) = (unsafe { handle.as_ref() }) else {
        return 0;
    };
    handle.take_notices()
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

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn rejects_invalid_parameters() {
        assert!(HumPlaybackHandle::create(None, 0, 2, 1024, 0).is_err());
        assert!(HumPlaybackHandle::create(None, 48000, 0, 1024, 0).is_err());
        assert!(HumPlaybackHandle::create(None, 48000, 2, 0, 0).is_err());
        assert!(
            HumPlaybackHandle::create(
                Some("nonexistent-device-id"),
                48000,
                2,
                1024,
                0
            )
            .is_err()
        );
    }

    #[test]
    fn rejects_mismatched_channel_or_sample_rate() {
        let host = cpal::default_host();
        let Some(device) = host.default_output_device() else {
            return;
        };

        // Unlikely 99 channels should be explicitly rejected instead of
        // silently converted.
        assert!(HumPlaybackHandle::create(None, 48000, 99, 1024, 0).is_err());

        // Pick a sample rate outside every supported range on this device
        // (virtual backends like ALSA `null` or PipeWire can accept arbitrary
        // intermediate rates such as 12345 Hz).
        if let Ok(configs) = device.supported_output_configs() {
            let mut min_rate = u32::MAX;
            let mut max_rate = 0u32;
            let mut any = false;
            for range in configs {
                any = true;
                min_rate = min_rate.min(range.min_sample_rate());
                max_rate = max_rate.max(range.max_sample_rate());
            }
            if any {
                let unsupported_rate = max_rate
                    .checked_add(1)
                    .or_else(|| min_rate.checked_sub(1).filter(|&r| r > 0));
                if let Some(rate) = unsupported_rate {
                    assert!(
                        HumPlaybackHandle::create(None, rate, 2, 1024, 0)
                            .is_err()
                    );
                }
            }
        }
    }

    #[test]
    fn creates_writes_and_drops_stream_cleanly() {
        let host = cpal::default_host();
        let Some(device) = host.default_output_device() else {
            return;
        };
        let Ok(cfg) = device.default_output_config() else {
            return;
        };
        if cfg.sample_format() != SampleFormat::F32 {
            return;
        }

        let channels = u32::from(cfg.channels());
        let mut handle = HumPlaybackHandle::create(
            None,
            cfg.sample_rate(),
            channels,
            2048,
            0,
        )
        .expect("default output config should open");

        assert!(!handle.is_stopped());
        assert!(handle.available_write_frames() >= 512);

        let silent = vec![0.0_f32; 512 * channels as usize];
        let written = handle.write_frames(&silent);
        assert_eq!(written, 512);
        assert!(handle.take_error().is_none());
    }

    #[test]
    fn supports_fixed_hardware_buffer_frames_and_rejects_out_of_range() {
        let host = cpal::default_host();
        let Some(device) = host.default_output_device() else {
            return;
        };
        let Ok(cfg) = device.default_output_config() else {
            return;
        };
        if cfg.sample_format() != SampleFormat::F32 {
            return;
        }
        let SupportedBufferSize::Range { min, max } = *cfg.buffer_size() else {
            return;
        };

        let channels = u32::from(cfg.channels());
        let target = 64_u32.clamp(min, max);
        let handle = HumPlaybackHandle::create(
            None,
            cfg.sample_rate(),
            channels,
            512,
            target,
        )
        .expect("fixed hardwareBufferFrames within range should open");
        assert!(!handle.is_stopped());
        drop(handle);

        // Out-of-range hardware buffer size should be rejected cleanly.
        assert!(
            HumPlaybackHandle::create(
                None,
                cfg.sample_rate(),
                channels,
                512,
                max.saturating_add(1_000_000),
            )
            .is_err()
        );
    }
}
