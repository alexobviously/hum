part of '../voice_bank.dart';

enum _VoiceState { idle, active, releasing }

/// Per-voice runtime state and compiled subgraph runner inside
/// [VoiceBankProcessor].
class _VoiceSlot({
  required final int index,
  required final int numChannels,
}) {
  final double voiceIndexDouble = index.toDouble();
  final Map<int, AudioProcessor> processors = {};
  List<EngineStep> steps = const [];
  List<Float32List> outputs = const [];

  _VoiceState state = .idle;
  int note = -1; // MIDI note (0..127), or -1 if allocated via CV
  double frequency = 440.0;
  double velocity = 0.0;
  double aftertouch = 0.0;
  bool hasPolyPressure = false;
  bool isGateHigh = false;
  bool isSustained = false;
  bool pendingTrigger = false;
  bool pendingGateDrop = false;
  int order = 0;

  double lastPeak = 0.0;
  int silentSamples = 0;

  final Float32List lastSample = Float32List(numChannels);
  final Float32List stealLastSample = Float32List(numChannels);
  int stealFadeRemaining = 0;
  int stealFadeTotal = 0;

  Float32List freqBuf = Float32List(0);
  Float32List gateBuf = Float32List(0);
  Float32List trigBuf = Float32List(0);
  Float32List velBuf = Float32List(0);
  Float32List aftertouchBuf = Float32List(0);

  void ensureSampleBuffers(int vectorSize) {
    if (freqBuf.length == vectorSize) return;
    freqBuf = Float32List(vectorSize);
    gateBuf = Float32List(vectorSize);
    trigBuf = Float32List(vectorSize);
    velBuf = Float32List(vectorSize);
    aftertouchBuf = Float32List(vectorSize);
  }
}

/// Real-time processor for [VoiceBank].
class VoiceBankProcessor({
  required final int voiceCount,
  required final int numChannels,
  required VoiceBankParams initialParams,
  required final int gainInletIndex,
  required final int triggerInletIndex,
  required final int gateInletIndex,
  required final int frequencyInletIndex,
  required final int velocityInletIndex,
  required final int sharedInputsOffset,
  final List<int> ccs = const [],
}) implements
    EventReceiver<MidiMessage>,
    TelemetryProcessor,
    BufferAwareProcessor,
    InputAwareProcessor,
    DisposableAudioProcessor {
  final List<_VoiceSlot> _voices = List.generate(
    voiceCount < 1 ? 1 : voiceCount,
    (i) => _VoiceSlot(index: i, numChannels: numChannels),
    growable: false,
  );

  // Shared wire buffer pool across all voices (voices execute sequentially).
  final List<Float32List> _bufferPool = [];
  Float32List _emptyBuffer = Float32List(0);
  int _allocatedVectorSize = 0;

  GraphSnapshot _currentTemplate = .empty;
  RenderSchedulePlan? _currentSchedule;
  bool _scheduleDirty = false;
  int _templateEpoch = 1;

  ProcessContext? _lastOuterContext;
  ProcessContext? _voiceContext;
  int _voiceContextEpoch = -1;

  BufferLookup? _bufferLookup;
  List<Float32List> _engineInputs = const [];

  VoiceBankParams _params = initialParams;
  final SmoothedValue _gainSmoother = SmoothedValue(initialParams.gain ?? 1.0);
  double _cachedSampleRate = -1.0;
  double _cachedInterpTime = -1.0;

  late final Int32List _ccToSlot = buildMidiCcLookup(ccs);
  final Float64List _ccValues = Float64List(ccs.length);
  List<Float32List> _ccBufs = const [];
  Float32List _pitchBendBuf = Float32List(0);
  final MidiEventQueue _eventQueue = MidiEventQueue();

  double _pitchBend = 0.0;
  double _channelAftertouch = 0.0;
  bool _sustainDown = false;
  int _noteOrderCounter = 0;

  bool _prevCvTrig = false;
  bool _prevCvGate = false;
  _VoiceSlot? _cvGateVoice;

  bool _blockUsedSampleScan = false;
  List<Float32List> _blockOuterInputs = const [];

  int _lastReportedActive = -1;
  int _lastReportedReleasing = -1;

  this {
    _applyTemplate(initialParams.templateSnapshot);
  }

  /// Number of voices currently awake (`active` or `releasing`).
  int get activeVoiceCount {
    int count = 0;
    for (int v = 0; v < _voices.length; v++) {
      if (_voices[v].state != .idle) count++;
    }
    return count;
  }

  @override
  int get telemetryLength => 2;

  @override
  bool writeTelemetry(Float32List out, int offset) {
    int active = 0;
    int releasing = 0;
    for (int v = 0; v < _voices.length; v++) {
      switch (_voices[v].state) {
        case .active:
          active++;
        case .releasing:
          releasing++;
        case .idle:
          break;
      }
    }
    if (active == _lastReportedActive && releasing == _lastReportedReleasing) {
      return false;
    }
    _lastReportedActive = active;
    _lastReportedReleasing = releasing;
    out[offset] = active.toDouble();
    out[offset + 1] = releasing.toDouble();
    return true;
  }

  void _applyTemplate(GraphSnapshot newTemplate) {
    final GraphDiff diff = diffGraph(_currentTemplate, newTemplate);
    _currentTemplate = diff.snapshot;
    if (diff.isEmpty) return;

    for (int v = 0; v < _voices.length; v++) {
      final _VoiceSlot slot = _voices[v];
      for (final MapEntry(key: id, value: node) in diff.addedNodes.entries) {
        final AudioProcessor proc = node.createProcessor();
        if (proc case final _VoiceInputProcessor voiceIn) {
          voiceIn.attach(this, slot);
        }
        if (proc case final InputAwareProcessor p) {
          p.bindInputs(_engineInputs);
        }
        if (_bufferLookup case final lookup?) {
          if (proc case final BufferAwareProcessor p) {
            p.bindBuffers(lookup);
          }
        }
        slot.processors[id] = proc;
      }

      for (final MapEntry(key: id, value: params)
          in diff.updatedParams.entries) {
        slot.processors[id]?.update(params);
      }

      for (final int id in diff.removedNodeIds) {
        if (slot.processors.remove(id) case final DisposableAudioProcessor p) {
          p.dispose();
        }
      }
    }

    if (diff.newSchedule case final schedule?) {
      _currentSchedule = schedule;
      _templateEpoch++;
      _scheduleDirty = true;
    }
  }

  void _ensureBuffersAndSchedule(int vectorSize) {
    final bool sizeChanged = _allocatedVectorSize != vectorSize;
    if (!sizeChanged && !_scheduleDirty) return;

    if (sizeChanged) {
      _allocatedVectorSize = vectorSize;
      _emptyBuffer = Float32List(vectorSize);
      _bufferPool.clear();
      _pitchBendBuf = Float32List(vectorSize);
      _ccBufs = List.generate(
        ccs.length,
        (_) => Float32List(vectorSize),
        growable: false,
      );
      for (int v = 0; v < _voices.length; v++) {
        _voices[v].ensureSampleBuffers(vectorSize);
      }
    }

    final RenderSchedulePlan? schedule = _currentSchedule;
    if (schedule != null) {
      while (_bufferPool.length < schedule.totalSlotsRequired) {
        _bufferPool.add(Float32List(vectorSize));
      }
      for (int v = 0; v < _voices.length; v++) {
        final _VoiceSlot slot = _voices[v];
        slot.steps = [
          for (final RenderStepPlan step in schedule.steps)
            EngineStep(
              processor: slot.processors[step.nodeId]!,
              inputs: [
                for (final int slotIdx in step.inputSlots)
                  slotIdx >= 0 ? _bufferPool[slotIdx] : _emptyBuffer,
              ],
              outputs: [
                for (final int slotIdx in step.outputSlots)
                  _bufferPool[slotIdx],
              ],
            ),
        ];
        slot.outputs = [
          for (final int slotIdx in schedule.outputSlots) _bufferPool[slotIdx],
        ];
      }
    }
    _scheduleDirty = false;
  }

  @override
  void bindBuffers(BufferLookup lookup) {
    _bufferLookup = lookup;
    for (int v = 0; v < _voices.length; v++) {
      for (final AudioProcessor proc in _voices[v].processors.values) {
        if (proc case final BufferAwareProcessor p) {
          p.bindBuffers(lookup);
        }
      }
    }
  }

  @override
  void bindInputs(List<Float32List> engineInputs) {
    _engineInputs = engineInputs;
    for (int v = 0; v < _voices.length; v++) {
      for (final AudioProcessor proc in _voices[v].processors.values) {
        if (proc case final InputAwareProcessor p) {
          p.bindInputs(engineInputs);
        }
      }
    }
  }

  @override
  FutureOr<void> dispose() async {
    for (int v = 0; v < _voices.length; v++) {
      for (final AudioProcessor proc in _voices[v].processors.values) {
        if (proc case final DisposableAudioProcessor p) {
          await p.dispose();
        }
      }
      _voices[v].processors.clear();
      _voices[v].steps = const [];
      _voices[v].outputs = const [];
    }
  }

  @override
  void update(Object params) {
    if (params case final VoiceBankParams p) {
      final bool pitchChanged =
          _params.bendSemitones != p.bendSemitones || _params.a4 != p.a4;
      _params = p;

      if (p.gain case final double g) {
        if (p.interpTime <= 0.0) {
          _gainSmoother.snapTo(g);
        } else {
          _gainSmoother.setTarget(g);
        }
      }

      if (pitchChanged) {
        _recomputeMidiFrequencies();
      }
      _applyTemplate(p.templateSnapshot);
    }
  }

  @override
  void onEvent(MidiMessage event, [int sampleOffset = 0]) {
    _eventQueue.add(event, sampleOffset);
  }

  @override
  void process(
    ProcessContext context,
    List<Float32List> inputs,
    List<Float32List> outputs,
  ) {
    final int size = context.vectorSize;
    final double sr = context.sampleRate.toDouble();

    _ensureBuffersAndSchedule(size);

    if (!identical(_lastOuterContext, context) ||
        _voiceContextEpoch != _templateEpoch) {
      _lastOuterContext = context;
      _voiceContextEpoch = _templateEpoch;
      _voiceContext = context.withEpoch(_templateEpoch);
    }
    final ProcessContext voiceCtx = _voiceContext!;

    if (_cachedSampleRate != sr || _cachedInterpTime != _params.interpTime) {
      _cachedSampleRate = sr;
      _cachedInterpTime = _params.interpTime;
      _gainSmoother.configure(sampleRate: sr, rampTime: _params.interpTime);
    }

    final int sleepHoldSamples = (_params.sleepHoldSeconds * sr).round();
    final int stealFadeSamples = (_params.stealFadeSeconds * sr).round();
    final bool hasCvTrigger = triggerInletIndex >= 0;
    final bool hasCvGate = gateInletIndex >= 0;
    _blockUsedSampleScan = _eventQueue.isNotEmpty || hasCvTrigger || hasCvGate;
    _blockOuterInputs = inputs;

    if (_blockUsedSampleScan) {
      _scanBlockEventsAndCv(
        size: size,
        inputs: inputs,
        hasCvTrigger: hasCvTrigger,
        hasCvGate: hasCvGate,
        stealFadeSamples: stealFadeSamples,
      );
    }

    for (int ch = 0; ch < numChannels; ch++) {
      outputs[ch].fillRange(0, size, 0.0);
    }

    final int numVoices = _voices.length;
    final double sleepThresh = _params.sleepThreshold;

    for (int v = 0; v < numVoices; v++) {
      final _VoiceSlot slot = _voices[v];
      if (slot.state == .idle) continue;

      final List<EngineStep> steps = slot.steps;
      for (int s = 0; s < steps.length; s++) {
        steps[s].process(voiceCtx);
      }

      final double blockPeak = _accumulateVoice(slot, outputs, size);
      slot.lastPeak = blockPeak;
      _updateVoiceSleep(slot, blockPeak, sleepThresh, sleepHoldSamples, size);
    }

    _applyOutputGain(inputs, outputs, size);
  }

  double _accumulateVoice(
    _VoiceSlot slot,
    List<Float32List> outputs,
    int size,
  ) {
    double blockPeak = 0.0;
    final int fadeStart = slot.stealFadeRemaining;
    final double invFadeTotal = slot.stealFadeTotal > 0
        ? 1.0 / slot.stealFadeTotal
        : 0.0;

    for (int ch = 0; ch < numChannels; ch++) {
      final Float32List src = slot.outputs[ch];
      final Float32List dst = outputs[ch];
      int rem = fadeStart;
      final double fadeVal = slot.stealLastSample[ch];
      for (int i = 0; i < size; i++) {
        double s = src[i];
        if (rem > 0) {
          s += fadeVal * (rem * invFadeTotal);
          rem--;
        }
        final double a = s < 0.0 ? -s : s;
        if (a > blockPeak) blockPeak = a;
        dst[i] += s;
      }
      slot.lastSample[ch] = src[size - 1];
    }

    if (fadeStart > 0) {
      final int nextRem = fadeStart - size;
      slot.stealFadeRemaining = nextRem > 0 ? nextRem : 0;
    }
    return blockPeak;
  }

  void _updateVoiceSleep(
    _VoiceSlot slot,
    double blockPeak,
    double sleepThresh,
    int sleepHoldSamples,
    int size,
  ) {
    if (slot.isGateHigh || blockPeak >= sleepThresh) {
      slot.silentSamples = 0;
      return;
    }
    slot.silentSamples += size;
    if (slot.silentSamples >= sleepHoldSamples) {
      slot.state = .idle;
      slot.note = -1;
      slot.lastPeak = 0.0;
      slot.silentSamples = 0;
      for (int ch = 0; ch < numChannels; ch++) {
        slot.lastSample[ch] = 0.0;
      }
    }
  }

  void _applyOutputGain(
    List<Float32List> inputs,
    List<Float32List> outputs,
    int size,
  ) {
    if (gainInletIndex >= 0) {
      final Float32List gainBuf = inputs[gainInletIndex];
      for (int ch = 0; ch < numChannels; ch++) {
        final Float32List out = outputs[ch];
        for (int i = 0; i < size; i++) {
          out[i] *= gainBuf[i];
        }
      }
    } else if (!_gainSmoother.isSettled) {
      for (int i = 0; i < size; i++) {
        final double g = _gainSmoother.next();
        for (int ch = 0; ch < numChannels; ch++) {
          outputs[ch][i] *= g;
        }
      }
    } else {
      final double g = _gainSmoother.current;
      if (g != 1.0) {
        for (int ch = 0; ch < numChannels; ch++) {
          final Float32List out = outputs[ch];
          for (int i = 0; i < size; i++) {
            out[i] *= g;
          }
        }
      }
    }
  }
}
