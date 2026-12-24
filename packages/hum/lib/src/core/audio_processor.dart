import 'dart:async';
import 'dart:typed_data';

import 'package:hum/hum.dart';

abstract class AudioProcessor {
  void update(Object params);

  void process(
    ProcessContext context,
    List<Float32List> inputs,
    List<Float32List> outputs,
  );
}

/// An interface for [AudioProcessor]s that hold external resources
/// (such as file handles or child subprocesses) requiring explicit cleanup
/// upon node removal or host disposal.
abstract interface class DisposableAudioProcessor extends AudioProcessor {
  FutureOr<void> dispose();
}

/// An interface for [AudioProcessor]s that read directly from the engine's
/// hardware/host input buffers (such as [InProcessor]).
abstract interface class InputAwareProcessor extends AudioProcessor {
  /// Binds the engine's pre-allocated input channel buffers to this processor.
  void bindInputs(List<Float32List> engineInputs);
}

/// Callback that resolves a [BufferId] to its [AudioBuffer] inside the engine.
typedef BufferLookup = AudioBuffer? Function(BufferId id);

/// An interface for [AudioProcessor]s that read from host-loaded [AudioBuffer]s
/// stored in [AudioEngine] (such as [SamplePlayerProcessor]).
abstract interface class BufferAwareProcessor extends AudioProcessor {
  /// Binds [lookup] to this processor so it can resolve and cache its
  /// [AudioBuffer] reference(s).
  ///
  /// Called when the processor is installed and whenever buffers are loaded
  /// or unloaded in the engine.
  void bindBuffers(BufferLookup lookup);
}

/// Double-buffered channel storage owned by [AudioEngine] or [AudioPipeline]
/// for an explicit feedback bus.
///
/// [FeedbackReceiveProcessor] reads from [read] while one or more
/// [FeedbackSendProcessor]s sum into [write]. Swapping at the end of each block
/// and clearing the new [write] buffer guarantees a deterministic 1-block
/// (`vectorSize`-sample) delay regardless of scheduling order, with zero heap
/// allocations.
class FeedbackBufferPair({
  required final int channels,
  required final int vectorSize,
}) {
  /// Buffer holding the previous block's summed output (read by receivers).
  List<Float32List> read = List.generate(
    channels,
    (_) => Float32List(vectorSize),
    growable: false,
  );

  /// Buffer accumulating the current block's output (summed by senders).
  List<Float32List> write = List.generate(
    channels,
    (_) => Float32List(vectorSize),
    growable: false,
  );

  /// Exchanges [read] and [write] and clears the new [write] buffer for the
  /// next block's senders, with zero heap allocations.
  @pragma('vm:prefer-inline')
  void swap() {
    final tmp = read;
    read = write;
    write = tmp;

    for (int c = 0; c < channels; c++) {
      write[c].fillRange(0, vectorSize, 0.0);
    }
  }

  /// Zeroes both [read] and [write] buffers.
  void clear() {
    for (int c = 0; c < channels; c++) {
      read[c].fillRange(0, vectorSize, 0.0);
      write[c].fillRange(0, vectorSize, 0.0);
    }
  }
}

/// An interface for [AudioProcessor]s that participate in explicit 1-block
/// feedback loops (such as [FeedbackSendProcessor] and
/// [FeedbackReceiveProcessor]).
abstract interface class FeedbackAwareProcessor extends AudioProcessor {
  /// Unique identifier of the feedback bus this processor accesses.
  String get feedbackBusId;

  /// Number of audio channels on the feedback bus.
  int get feedbackChannels;

  /// Binds the engine- or pipeline-owned [FeedbackBufferPair] to this processor.
  void bindFeedbackBuffer(FeedbackBufferPair buffer);
}
