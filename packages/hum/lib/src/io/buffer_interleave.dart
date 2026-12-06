import 'dart:typed_data';

// TODO: look at doing SIMD for all this stuff

/// Sanitizes a single audio sample for hardware output: replaces non-finite
/// values (`NaN`, `±Infinity`) with `0.0` and clamps finite samples to `[-1.0, 1.0]`.
///
/// Samples already within `[-1.0, 1.0]` are returned bit-for-bit unchanged.
@pragma('vm:prefer-inline')
double sanitizeAudioSample(double sample) {
  if (!sample.isFinite) return 0.0;
  if (sample < -1.0) return -1.0;
  if (sample > 1.0) return 1.0;
  return sample;
}

/// Sanitizes [channels] in-place for safe hardware playback.
///
/// Replaces non-finite values (`NaN`, `±Infinity`) with `0.0` and clamps finite
/// samples to `[-1.0, 1.0]`. Samples already within `[-1.0, 1.0]` are left
/// untouched. Zero heap allocations.
@pragma('vm:prefer-inline')
void sanitizeAudioOutputs(List<Float32List> channels, [int? vectorSize]) {
  for (int c = 0; c < channels.length; c++) {
    final buf = channels[c];
    final size = vectorSize ?? buf.length;
    for (int i = 0; i < size; i++) {
      final s = buf[i];
      if (!s.isFinite) {
        buf[i] = 0.0;
      } else if (s < -1.0) {
        buf[i] = -1.0;
      } else if (s > 1.0) {
        buf[i] = 1.0;
      }
    }
  }
}

/// Interleaves multi-channel audio from [channels] into the pre-allocated [target] buffer.
///
/// If [vectorSize] is omitted, it defaults to the length of the first channel.
/// Fast paths are provided for mono (single channel) and stereo (two channels).
@pragma('vm:prefer-inline')
void interleaveFloats(
  List<Float32List> channels,
  Float32List target, {
  int? vectorSize,
}) {
  if (channels.isEmpty) return;
  final numChannels = channels.length;
  final size = vectorSize ?? channels[0].length;

  if (numChannels == 1) {
    target.setRange(0, size, channels[0]);
    return;
  }

  if (numChannels == 2) {
    final left = channels[0];
    final right = channels[1];
    int writeIdx = 0;
    for (int s = 0; s < size; s++) {
      target[writeIdx++] = left[s];
      target[writeIdx++] = right[s];
    }
    return;
  }

  int writeIdx = 0;
  for (int s = 0; s < size; s++) {
    for (int c = 0; c < numChannels; c++) {
      target[writeIdx++] = channels[c][s];
    }
  }
}

/// Interleaves multi-channel float audio from [channels] into 16-bit integer PCM in [target].
///
/// Non-finite values (`NaN`, `±Infinity`) are replaced with `0.0`, finite values
/// are clamped to `[-1.0, 1.0]`, and scaled to `[-32767, 32767]`.
/// Fast paths are provided for mono and stereo channels.
@pragma('vm:prefer-inline')
void interleavePcm16(
  List<Float32List> channels,
  Int16List target, {
  int? vectorSize,
}) {
  if (channels.isEmpty) return;
  final numChannels = channels.length;
  final size = vectorSize ?? channels[0].length;

  if (numChannels == 1) {
    final ch = channels[0];
    for (int s = 0; s < size; s++) {
      final sample = sanitizeAudioSample(ch[s]);
      target[s] = (sample * 32767.0).round();
    }
    return;
  }

  if (numChannels == 2) {
    final left = channels[0];
    final right = channels[1];
    int writeIdx = 0;
    for (int s = 0; s < size; s++) {
      final sampleL = sanitizeAudioSample(left[s]);
      final sampleR = sanitizeAudioSample(right[s]);
      target[writeIdx++] = (sampleL * 32767.0).round();
      target[writeIdx++] = (sampleR * 32767.0).round();
    }
    return;
  }

  int writeIdx = 0;
  for (int s = 0; s < size; s++) {
    for (int c = 0; c < numChannels; c++) {
      final sample = sanitizeAudioSample(channels[c][s]);
      target[writeIdx++] = (sample * 32767.0).round();
    }
  }
}

/// Interleaves multi-channel float audio from [channels] into packed
/// little-endian 24-bit signed integer PCM in [target].
///
/// Non-finite values (`NaN`, `±Infinity`) are replaced with `0.0`, finite values
/// are clamped to `[-1.0, 1.0]`, and scaled to `[-8388607, 8388607]`.
/// Fast paths are provided for mono and stereo channels.
@pragma('vm:prefer-inline')
void interleavePcm24(
  List<Float32List> channels,
  Uint8List target, {
  int? vectorSize,
}) {
  if (channels.isEmpty) return;
  final numChannels = channels.length;
  final size = vectorSize ?? channels[0].length;
  const double scale = 8388607.0;

  if (numChannels == 1) {
    final ch = channels[0];
    int byteIdx = 0;
    for (int s = 0; s < size; s++) {
      final v = (sanitizeAudioSample(ch[s]) * scale).round();
      target[byteIdx++] = v & 0xFF;
      target[byteIdx++] = (v >> 8) & 0xFF;
      target[byteIdx++] = (v >> 16) & 0xFF;
    }
    return;
  }

  if (numChannels == 2) {
    final left = channels[0];
    final right = channels[1];
    int byteIdx = 0;
    for (int s = 0; s < size; s++) {
      final vl = (sanitizeAudioSample(left[s]) * scale).round();
      target[byteIdx++] = vl & 0xFF;
      target[byteIdx++] = (vl >> 8) & 0xFF;
      target[byteIdx++] = (vl >> 16) & 0xFF;
      final vr = (sanitizeAudioSample(right[s]) * scale).round();
      target[byteIdx++] = vr & 0xFF;
      target[byteIdx++] = (vr >> 8) & 0xFF;
      target[byteIdx++] = (vr >> 16) & 0xFF;
    }
    return;
  }

  int byteIdx = 0;
  for (int s = 0; s < size; s++) {
    for (int c = 0; c < numChannels; c++) {
      final v = (sanitizeAudioSample(channels[c][s]) * scale).round();
      target[byteIdx++] = v & 0xFF;
      target[byteIdx++] = (v >> 8) & 0xFF;
      target[byteIdx++] = (v >> 16) & 0xFF;
    }
  }
}

/// De-interleaves [interleaved] audio into the pre-allocated [targetChannels] buffers.
///
/// Fast paths are provided for mono and stereo channels.
@pragma('vm:prefer-inline')
void deinterleaveFloats(
  Float32List interleaved,
  List<Float32List> targetChannels, {
  int? vectorSize,
}) {
  if (targetChannels.isEmpty) return;
  final numChannels = targetChannels.length;
  final size = vectorSize ?? targetChannels[0].length;

  if (numChannels == 1) {
    targetChannels[0].setRange(0, size, interleaved);
    return;
  }

  if (numChannels == 2) {
    final left = targetChannels[0];
    final right = targetChannels[1];
    int readIdx = 0;
    for (int s = 0; s < size; s++) {
      left[s] = interleaved[readIdx++];
      right[s] = interleaved[readIdx++];
    }
    return;
  }

  int readIdx = 0;
  for (int s = 0; s < size; s++) {
    for (int c = 0; c < numChannels; c++) {
      targetChannels[c][s] = interleaved[readIdx++];
    }
  }
}

/// De-interleaves 16-bit integer PCM from [interleaved] into float audio in [targetChannels].
///
/// Input integer PCM values in `[-32768, 32767]` are converted to float in `[-1.0, 1.0]`.
/// Fast paths are provided for mono and stereo channels.
@pragma('vm:prefer-inline')
void deinterleavePcm16(
  Int16List interleaved,
  List<Float32List> targetChannels, {
  int? vectorSize,
}) {
  if (targetChannels.isEmpty) return;
  final numChannels = targetChannels.length;
  final size = vectorSize ?? targetChannels[0].length;
  const double invScale = 1.0 / 32768.0;

  if (numChannels == 1) {
    final target = targetChannels[0];
    for (int s = 0; s < size; s++) {
      target[s] = interleaved[s] * invScale;
    }
    return;
  }

  if (numChannels == 2) {
    final left = targetChannels[0];
    final right = targetChannels[1];
    int readIdx = 0;
    for (int s = 0; s < size; s++) {
      left[s] = interleaved[readIdx++] * invScale;
      right[s] = interleaved[readIdx++] * invScale;
    }
    return;
  }

  int readIdx = 0;
  for (int s = 0; s < size; s++) {
    for (int c = 0; c < numChannels; c++) {
      targetChannels[c][s] = interleaved[readIdx++] * invScale;
    }
  }
}

/// De-interleaves packed little-endian 24-bit signed integer PCM from
/// [interleaved] into float audio in [targetChannels].
///
/// Input integer PCM values in `[-8388608, 8388607]` are converted to float in
/// `[-1.0, 1.0]`. Fast paths are provided for mono and stereo channels.
@pragma('vm:prefer-inline')
void deinterleavePcm24(
  Uint8List interleaved,
  List<Float32List> targetChannels, {
  int? vectorSize,
}) {
  if (targetChannels.isEmpty) return;
  final numChannels = targetChannels.length;
  final size = vectorSize ?? targetChannels[0].length;
  const double invScale = 1.0 / 8388608.0;

  if (numChannels == 1) {
    final target = targetChannels[0];
    int byteIdx = 0;
    for (int s = 0; s < size; s++) {
      int sample =
          interleaved[byteIdx] |
          (interleaved[byteIdx + 1] << 8) |
          (interleaved[byteIdx + 2] << 16);
      if ((sample & 0x800000) != 0) sample |= ~0xFFFFFF;
      target[s] = sample * invScale;
      byteIdx += 3;
    }
    return;
  }

  if (numChannels == 2) {
    final left = targetChannels[0];
    final right = targetChannels[1];
    int byteIdx = 0;
    for (int s = 0; s < size; s++) {
      int sl =
          interleaved[byteIdx] |
          (interleaved[byteIdx + 1] << 8) |
          (interleaved[byteIdx + 2] << 16);
      if ((sl & 0x800000) != 0) sl |= ~0xFFFFFF;
      left[s] = sl * invScale;
      byteIdx += 3;

      int sr =
          interleaved[byteIdx] |
          (interleaved[byteIdx + 1] << 8) |
          (interleaved[byteIdx + 2] << 16);
      if ((sr & 0x800000) != 0) sr |= ~0xFFFFFF;
      right[s] = sr * invScale;
      byteIdx += 3;
    }
    return;
  }

  int byteIdx = 0;
  for (int s = 0; s < size; s++) {
    for (int c = 0; c < numChannels; c++) {
      int sample =
          interleaved[byteIdx] |
          (interleaved[byteIdx + 1] << 8) |
          (interleaved[byteIdx + 2] << 16);
      if ((sample & 0x800000) != 0) sample |= ~0xFFFFFF;
      targetChannels[c][s] = sample * invScale;
      byteIdx += 3;
    }
  }
}

/// A reusable, zero-allocation container that manages pre-allocated buffers and byte
/// views for interleaving multi-channel audio blocks.
class BufferInterleaver({
  required final int numChannels,
  required final int vectorSize,
}) {
  final int totalSamples = numChannels * vectorSize;

  Float32List? _floatBuffer;
  Uint8List? _floatByteView;

  Int16List? _pcm16Buffer;
  Uint8List? _pcm16ByteView;

  Uint8List? _pcm24ByteView;

  /// The pre-allocated interleaved [Float32List] buffer (lazily initialized).
  Float32List get floatBuffer => _floatBuffer ??= Float32List(totalSamples);

  /// A pre-cached [Uint8List] byte view over [floatBuffer].
  Uint8List get floatByteView =>
      _floatByteView ??= floatBuffer.buffer.asUint8List(
        floatBuffer.offsetInBytes,
        floatBuffer.lengthInBytes,
      );

  /// The pre-allocated interleaved [Int16List] buffer (lazily initialized).
  Int16List get pcm16Buffer => _pcm16Buffer ??= Int16List(totalSamples);

  /// A pre-cached [Uint8List] byte view over [pcm16Buffer].
  Uint8List get pcm16ByteView =>
      _pcm16ByteView ??= pcm16Buffer.buffer.asUint8List(
        pcm16Buffer.offsetInBytes,
        pcm16Buffer.lengthInBytes,
      );

  /// A pre-cached [Uint8List] buffer for packed 24-bit little-endian PCM.
  Uint8List get pcm24ByteView => _pcm24ByteView ??= Uint8List(totalSamples * 3);

  /// Interleaves [channels] into [floatBuffer] and returns [floatByteView].
  ///
  /// Zero heap allocations occur during this call.
  @pragma('vm:prefer-inline')
  Uint8List interleaveFloat32Bytes(List<Float32List> channels) {
    interleaveFloats(channels, floatBuffer, vectorSize: vectorSize);
    return floatByteView;
  }

  /// Interleaves [channels] into [pcm16Buffer] and returns [pcm16ByteView].
  ///
  /// Zero heap allocations occur during this call.
  @pragma('vm:prefer-inline')
  Uint8List interleavePcm16Bytes(List<Float32List> channels) {
    interleavePcm16(channels, pcm16Buffer, vectorSize: vectorSize);
    return pcm16ByteView;
  }

  /// Interleaves [channels] into [pcm24ByteView] and returns it.
  ///
  /// Zero heap allocations occur during this call.
  @pragma('vm:prefer-inline')
  Uint8List interleavePcm24Bytes(List<Float32List> channels) {
    interleavePcm24(channels, pcm24ByteView, vectorSize: vectorSize);
    return pcm24ByteView;
  }
}
