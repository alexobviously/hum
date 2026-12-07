@DefaultAsset('package:hum_cpal/src/cpal_bindings.dart')
library;

import 'dart:ffi';

import 'package:ffi/ffi.dart';

/// Opaque handle representing an active Rust cpal playback stream.
final class HumPlaybackHandle extends Opaque;

/// Opaque handle representing an active Rust cpal input capture stream.
final class HumCaptureHandle extends Opaque;

/// Probes the default cpal host and returns a UTF-8 JSON string pointer.
///
/// Callers must free non-null pointers with [humCpalFreeString].
@Native<Pointer<Utf8> Function()>(symbol: 'hum_cpal_probe_devices_json')
external Pointer<Utf8> humCpalProbeDevicesJson();

/// Frees a Rust-allocated UTF-8 string returned by native `hum_cpal` calls.
@Native<Void Function(Pointer<Utf8>)>(symbol: 'hum_cpal_free_string')
external void humCpalFreeString(Pointer<Utf8> ptr);

/// Hints the OS scheduling priority of the calling thread.
///
/// `level`: `0` = normal/default, `1` = user-interactive (`QOS_CLASS_USER_INTERACTIVE`
/// on macOS/iOS, pinning the audio worker isolate to a Performance core).
/// Returns `0` on success (or no-op on platforms without QoS hints).
@Native<Int32 Function(Uint32)>(
  isLeaf: true,
  symbol: 'hum_cpal_set_thread_priority',
)
external int humCpalSetThreadPriority(int level);

/// Opens and starts a float32 cpal output stream backed by an `rtrb` buffer.
///
/// Passing `nullptr` for [deviceId] selects the host's default output device.
/// Passing `0` for [hardwareBufferFrames] uses the OS default period size
/// (`BufferSize::Default`); a positive value requests `BufferSize::Fixed(n)`.
/// On failure returns `nullptr` and writes an error string to [outError]
/// (which callers must free via [humCpalFreeString]).
@Native<
  Pointer<HumPlaybackHandle> Function(
    Pointer<Utf8>,
    Uint32,
    Uint32,
    Uint32,
    Uint32,
    Pointer<Pointer<Utf8>>,
  )
>(symbol: 'hum_cpal_playback_create')
external Pointer<HumPlaybackHandle> humCpalPlaybackCreate(
  Pointer<Utf8> deviceId,
  int sampleRate,
  int channels,
  int bufferFrames,
  int hardwareBufferFrames,
  Pointer<Pointer<Utf8>> outError,
);

/// Returns the number frames available to write.
/// A frame is 1 sample per channel, e.g. in stereo it is [L, R].
/// Frames are interleaved float32.
@Native<Uint32 Function(Pointer<HumPlaybackHandle>)>(
  isLeaf: true,
  symbol: 'hum_cpal_playback_available_write',
)
external int humCpalPlaybackAvailableWrite(Pointer<HumPlaybackHandle> handle);

/// Writes up to [frames] interleaved float32 frames into the ring buffer.
@Native<Uint32 Function(Pointer<HumPlaybackHandle>, Pointer<Float>, Uint32)>(
  isLeaf: true,
  symbol: 'hum_cpal_playback_write',
)
external int humCpalPlaybackWrite(
  Pointer<HumPlaybackHandle> handle,
  Pointer<Float> data,
  int frames,
);

/// Returns whether the stream has stopped due to a device error or null handle.
@Native<Bool Function(Pointer<HumPlaybackHandle>)>(
  isLeaf: true,
  symbol: 'hum_cpal_playback_is_stopped',
)
external bool humCpalPlaybackIsStopped(Pointer<HumPlaybackHandle> handle);

/// Takes and clears the last stream error message, if any.
///
/// Callers must free non-null pointers with [humCpalFreeString].
@Native<Pointer<Utf8> Function(Pointer<HumPlaybackHandle>)>(
  symbol: 'hum_cpal_playback_take_error',
)
external Pointer<Utf8> humCpalPlaybackTakeError(
  Pointer<HumPlaybackHandle> handle,
);

/// Returns the total hardware callback underrun count observed so far.
@Native<Uint64 Function(Pointer<HumPlaybackHandle>)>(
  isLeaf: true,
  symbol: 'hum_cpal_playback_underruns',
)
external int humCpalPlaybackUnderruns(Pointer<HumPlaybackHandle> handle);

/// Returns the active hardware buffer period in frames, or `0` if unknown.
@Native<Uint32 Function(Pointer<HumPlaybackHandle>)>(
  isLeaf: true,
  symbol: 'hum_cpal_playback_buffer_size',
)
external int humCpalPlaybackBufferSize(Pointer<HumPlaybackHandle> handle);

/// Returns the frame count observed in the most recent hardware callback, or
/// `0` before the first callback has fired.
@Native<Uint32 Function(Pointer<HumPlaybackHandle>)>(
  isLeaf: true,
  symbol: 'hum_cpal_playback_last_callback_frames',
)
external int humCpalPlaybackLastCallbackFrames(
  Pointer<HumPlaybackHandle> handle,
);

/// Returns and clears the bitmask of non-fatal stream notices observed so far.
///
/// Bit 0 (`1`): `DeviceChanged`. Bit 1 (`2`): `RealtimeDenied`.
@Native<Uint32 Function(Pointer<HumPlaybackHandle>)>(
  isLeaf: true,
  symbol: 'hum_cpal_playback_take_notices',
)
external int humCpalPlaybackTakeNotices(Pointer<HumPlaybackHandle> handle);

/// Stops the playback stream and frees all associated Rust resources.
@Native<Void Function(Pointer<HumPlaybackHandle>)>(
  symbol: 'hum_cpal_playback_close',
)
external void humCpalPlaybackClose(Pointer<HumPlaybackHandle> handle);

/// Opens and starts a cpal input capture stream backed by an `rtrb` buffer.
///
/// Passing `nullptr` for [deviceId] selects the host's default input device.
/// Passing `0` for [hardwareBufferFrames] uses the OS default period size
/// (`BufferSize::Default`); a positive value requests `BufferSize::Fixed(n)`.
/// Prefers `f32` native capture and falls back to `i32`/`i16`/`u16` -> `f32`
/// conversion when needed.
/// On failure returns `nullptr` and writes an error string to [outError]
/// (which callers must free via [humCpalFreeString]).
@Native<
  Pointer<HumCaptureHandle> Function(
    Pointer<Utf8>,
    Uint32,
    Uint32,
    Uint32,
    Uint32,
    Pointer<Pointer<Utf8>>,
  )
>(symbol: 'hum_cpal_capture_create')
external Pointer<HumCaptureHandle> humCpalCaptureCreate(
  Pointer<Utf8> deviceId,
  int sampleRate,
  int channels,
  int bufferFrames,
  int hardwareBufferFrames,
  Pointer<Pointer<Utf8>> outError,
);

/// Returns the number of complete interleaved float32 frames ready to read.
@Native<Uint32 Function(Pointer<HumCaptureHandle>)>(
  isLeaf: true,
  symbol: 'hum_cpal_capture_available_read',
)
external int humCpalCaptureAvailableRead(Pointer<HumCaptureHandle> handle);

/// Reads up to [frames] interleaved float32 frames from the ring buffer.
@Native<Uint32 Function(Pointer<HumCaptureHandle>, Pointer<Float>, Uint32)>(
  isLeaf: true,
  symbol: 'hum_cpal_capture_read',
)
external int humCpalCaptureRead(
  Pointer<HumCaptureHandle> handle,
  Pointer<Float> data,
  int frames,
);

/// Returns whether the capture stream has stopped due to an error or null handle.
@Native<Bool Function(Pointer<HumCaptureHandle>)>(
  isLeaf: true,
  symbol: 'hum_cpal_capture_is_stopped',
)
external bool humCpalCaptureIsStopped(Pointer<HumCaptureHandle> handle);

/// Takes and clears the last capture stream error message, if any.
///
/// Callers must free non-null pointers with [humCpalFreeString].
@Native<Pointer<Utf8> Function(Pointer<HumCaptureHandle>)>(
  symbol: 'hum_cpal_capture_take_error',
)
external Pointer<Utf8> humCpalCaptureTakeError(
  Pointer<HumCaptureHandle> handle,
);

/// Returns the total hardware callback overrun count observed so far.
@Native<Uint64 Function(Pointer<HumCaptureHandle>)>(
  isLeaf: true,
  symbol: 'hum_cpal_capture_overruns',
)
external int humCpalCaptureOverruns(Pointer<HumCaptureHandle> handle);

/// Returns the active hardware buffer period in frames, or `0` if unknown.
@Native<Uint32 Function(Pointer<HumCaptureHandle>)>(
  isLeaf: true,
  symbol: 'hum_cpal_capture_buffer_size',
)
external int humCpalCaptureBufferSize(Pointer<HumCaptureHandle> handle);

/// Returns the frame count observed in the most recent hardware callback, or
/// `0` before the first callback has fired.
@Native<Uint32 Function(Pointer<HumCaptureHandle>)>(
  isLeaf: true,
  symbol: 'hum_cpal_capture_last_callback_frames',
)
external int humCpalCaptureLastCallbackFrames(Pointer<HumCaptureHandle> handle);

/// Returns and clears the bitmask of non-fatal stream notices observed so far.
///
/// Bit 0 (`1`): `DeviceChanged`. Bit 1 (`2`): `RealtimeDenied`.
@Native<Uint32 Function(Pointer<HumCaptureHandle>)>(
  isLeaf: true,
  symbol: 'hum_cpal_capture_take_notices',
)
external int humCpalCaptureTakeNotices(Pointer<HumCaptureHandle> handle);

/// Stops the capture stream and frees all associated Rust resources.
@Native<Void Function(Pointer<HumCaptureHandle>)>(
  symbol: 'hum_cpal_capture_close',
)
external void humCpalCaptureClose(Pointer<HumCaptureHandle> handle);
