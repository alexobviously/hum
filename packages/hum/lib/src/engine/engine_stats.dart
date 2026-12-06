/// Periodic real-time DSP load and block-timing snapshot emitted by
/// [AudioEngine] and exposed on [AudioHost.stats].
///
/// Load values are expressed relative to the real-time block deadline
/// ([budgetMicros] = `vectorSize / sampleRate * 1e6`): `0.0` is idle, `1.0`
/// means 100% of the real-time audio budget was consumed.
class const EngineStats({
  /// Average DSP load over the reporting window (`avgBlockMicros / budgetMicros`).
  required final double avgLoad,

  /// Peak single-block DSP load observed during the reporting window.
  required final double peakLoad,

  /// Mean time spent inside `AudioEngine.process()` per block, in microseconds.
  required final double avgBlockMicros,

  /// Worst-case single-block `process()` time in this window, in microseconds.
  required final double peakBlockMicros,

  /// Real-time block deadline (`vectorSize / sampleRate * 1e6`), in microseconds.
  required final double budgetMicros,

  /// Number of audio blocks processed during this reporting window.
  required final int blockCount,

  /// Number of blocks in this window whose duration exceeded [budgetMicros].
  required final int overruns,
}) {
  /// Average DSP load as a percentage (`0.0`..`100.0+`).
  double get avgPercent => avgLoad * 100.0;

  /// Peak DSP load as a percentage (`0.0`..`100.0+`).
  double get peakPercent => peakLoad * 100.0;

  @override
  String toString() =>
      'EngineStats(avg: ${avgPercent.toStringAsFixed(1)}%, '
      'peak: ${peakPercent.toStringAsFixed(1)}%, '
      '${avgBlockMicros.toStringAsFixed(0)}/${budgetMicros.toStringAsFixed(0)} us, '
      'overruns: $overruns)';
}

/// Callback invoked by [AudioEngine] when a throttled [EngineStats] window is
/// ready.
typedef EngineStatsCallback = void Function(EngineStats stats);
