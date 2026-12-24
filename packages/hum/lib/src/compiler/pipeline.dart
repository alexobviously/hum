import 'dart:typed_data';

import 'package:hum/hum.dart';

/// A single step in the linear execution schedule.
class RenderStep {
  final AudioNode node;
  final AudioProcessor processor;
  final List<Float32List> inputs;
  final List<Float32List> outputs;

  const RenderStep({
    required this.node,
    required this.processor,
    required this.inputs,
    required this.outputs,
  });

  /// Executes this processor synchronously using its pre-mapped buffers.
  @pragma('vm:prefer-inline')
  void process(ProcessContext context) {
    processor.process(context, inputs, outputs);
  }
}

/// A compiled, linear audio rendering pipeline.
class AudioPipeline {
  final ProcessContext context;
  final List<RenderStep> steps;

  /// The output buffers of the pipeline (one [Float32List] per output channel).
  final List<Float32List> outputs;

  /// Double-buffered feedback buses swapped at the end of each [process] call.
  final List<FeedbackBufferPair> feedbackBuses;

  AudioPipeline({
    required this.context,
    required this.steps,
    required this.outputs,
    this.feedbackBuses = const [],
  });

  /// The number of output channels.
  int get numChannels => outputs.length;

  /// Processes one block of audio across all scheduled nodes.
  ///
  /// Zero heap allocations occur during this call.
  @pragma('vm:prefer-inline')
  void process() {
    for (int i = 0; i < steps.length; i++) {
      steps[i].process(context);
    }

    final buses = feedbackBuses;
    if (buses.isNotEmpty) {
      for (int i = 0; i < buses.length; i++) {
        buses[i].swap();
      }
    }
  }

  /// Retrieves the runtime [AudioProcessor] created for [node].
  T processorOf<T extends AudioProcessor>(AudioNode<T> node) {
    for (final step in steps) {
      if (identical(step.node, node)) {
        return step.processor as T;
      }
    }
    throw StateError('Node $node is not present in this pipeline.');
  }

  /// Updates the processor corresponding to [target] using [newSpec].
  void update<T extends AudioProcessor>(
    AudioNode<T> target,
    AudioNode<T> newSpec,
  ) {
    final processor = processorOf(target);
    processor.update(newSpec.params);
  }

  /// Disposes all active processors in the pipeline.
  Future<void> dispose() async {
    for (final step in steps) {
      if (step.processor case final DisposableAudioProcessor p) {
        await p.dispose();
      }
    }
  }
}
