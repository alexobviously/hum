import 'dart:async';
import 'dart:typed_data';

import 'package:hum/hum.dart';

import '../../midi/midi_event_queue.dart';

part 'voice_bank/voice_allocator.dart';
part 'voice_bank/voice_bank_processor.dart';
part 'voice_bank/voice_input.dart';

/// Build-time voice wiring context passed to [VoiceBank.mono] /
/// [VoiceBank.stereo]'s `buildVoice` callback.
///
/// Only used on the main isolate while constructing the voice template graph;
/// never crosses isolate boundaries.
class VoiceContext._({
  required final _VoiceInputNode inputNode,
  required final List<int> ccs,
  required final Map<String, int> inputIndices,
}) {
  /// Per-voice pitch in Hz (with pitch bend already applied in MIDI mode, or
  /// latched from [VoiceBank.frequency] in CV mode).
  Outlet get frequency => Outlet(node: inputNode, index: 0);

  /// Per-voice gate (`1.0` while held/sustained, `0.0` when released).
  Outlet get gate => Outlet(node: inputNode, index: 1);

  /// Per-voice 1-sample `1.0` impulse on note-on or CV trigger.
  Outlet get trigger => Outlet(node: inputNode, index: 2);

  /// Per-voice normalized velocity in `[0.0, 1.0]`.
  Outlet get velocity => Outlet(node: inputNode, index: 3);

  /// Shared normalized pitch bend in `[-1.0, 1.0]`.
  Outlet get pitchBend => Outlet(node: inputNode, index: 4);

  /// Per-voice aftertouch in `[0.0, 1.0]` (polyphonic pressure if received for
  /// this voice's note, otherwise channel pressure).
  Outlet get aftertouch => Outlet(node: inputNode, index: 5);

  /// Constant zero-based voice index (`0.0 .. (voices - 1)`), useful for
  /// per-voice detuning or stereo spread.
  Outlet get voiceIndex => Outlet(node: inputNode, index: 6);

  /// Normalized `[0.0, 1.0]` outlet for MIDI CC [controller].
  ///
  /// Throws [ArgumentError] if [controller] was not declared in
  /// `VoiceBank(ccs: ...)`.
  Outlet cc(int controller) {
    final int idx = ccs.indexOf(controller);
    if (idx < 0) {
      throw ArgumentError.value(
        controller,
        'controller',
        'CC $controller was not declared in VoiceBank(ccs: $ccs)',
      );
    }
    return Outlet(node: inputNode, index: _VoiceInputNode.ccOffset + idx);
  }

  /// Shared audio-rate modulation outlet forwarded from `VoiceBank(inputs: ...)`
  /// under [name].
  ///
  /// Resolved to a fixed integer index at build time (zero map lookups on the
  /// audio thread). Throws [ArgumentError] if [name] was not declared in
  /// `inputs`.
  Outlet input(String name) {
    final int? idx = inputIndices[name];
    if (idx == null) {
      throw ArgumentError.value(
        name,
        'name',
        'Input "$name" was not declared in VoiceBank(inputs: ...)',
      );
    }
    return Outlet(
      node: inputNode,
      index: _VoiceInputNode.ccOffset + ccs.length + idx,
    );
  }
}

/// Telemetry snapshot emitted by [VoiceBank] reporting active and releasing
/// voice counts for UI indicators.
class const VoiceBankReading({
  /// Number of voices currently held (gate high).
  required final int activeVoices,

  /// Number of voices currently decaying in their release tail (gate low).
  required final int releasingVoices,

  /// Total voice capacity configured on the [VoiceBank].
  required final int totalVoices,
}) {
  /// Total number of awake voices (`activeVoices + releasingVoices`).
  int get busyVoices => activeVoices + releasingVoices;

  /// Number of sleeping voices (`totalVoices - busyVoices`).
  int get idleVoices => totalVoices - busyVoices;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is VoiceBankReading &&
          activeVoices == other.activeVoices &&
          releasingVoices == other.releasingVoices &&
          totalVoices == other.totalVoices;

  @override
  int get hashCode => Object.hash(activeVoices, releasingVoices, totalVoices);

  @override
  String toString() =>
      'VoiceBankReading(active: $activeVoices, releasing: $releasingVoices, '
      'total: $totalVoices)';
}

/// Parameter update payload for [VoiceBank].
class const VoiceBankParams({
  required final GraphSnapshot templateSnapshot,
  required final double? gain,
  required final int? channel,
  required final double bendSemitones,
  required final double a4,
  required final VoiceStealMode stealMode,
  required final bool retrigger,
  required final double sleepThreshold,
  required final double sleepHoldSeconds,
  required final double stealFadeSeconds,
  required final double interpTime,
});

/// A polyphonic voice-pool container node that instantiates [voices] copies of
/// a compiled voice subgraph, sleeping idle voices automatically (0% CPU when
/// silent), supporting envelope-aware stealing and clickless steal fades.
///
/// Works with **both** MIDI events (`EventNode<MidiMessage>`) and pure
/// graph-driven CV signals ([trigger], [gate], [frequency], [velocity]) for
/// autonomous / stochastic polyphony without MIDI.
class VoiceBank._({
  required final int voices,
  @override required final int numChannels,
  required final VoiceBankParams bankParams,
  required final List<AudioNodeError> templateErrors,
  required final ControlParam<double> gain,
  required final Outlet? trigger,
  required final Outlet? gate,
  required final Outlet? frequency,
  required final Outlet? velocity,
  required final List<String> inputNames,
  required final List<Outlet> inputOutlets,
  required final List<int> ccs,
}) extends AudioNode<VoiceBankProcessor>
    with
        EventNode<MidiMessage, VoiceBankProcessor>,
        TelemetryNode<VoiceBankReading>,
        MultiChannelOut {
  static VoiceBank _create({
    required int voices,
    required List<Outlet> Function(VoiceContext voice) buildOutputs,
    required ControlParam<double> gain,
    required Outlet? trigger,
    required Outlet? gate,
    required Outlet? frequency,
    required Outlet? velocity,
    required Map<String, Outlet> inputs,
    required List<int> ccs,
    required int? channel,
    required double bendSemitones,
    required double a4,
    required VoiceStealMode stealMode,
    required bool retrigger,
    required double sleepThreshold,
    required double sleepHoldSeconds,
    required double stealFadeSeconds,
    required double interpTime,
  }) {
    final List<String> inputNames = List<String>.unmodifiable(inputs.keys);
    final List<Outlet> inputOutlets = List<Outlet>.unmodifiable(inputs.values);
    final List<int> frozenCcs = List<int>.unmodifiable(ccs);
    final Map<String, int> inputIndices = {
      for (int i = 0; i < inputNames.length; i++) inputNames[i]: i,
    };
    final _VoiceInputNode inputNode = _VoiceInputNode(
      ccs: frozenCcs,
      sharedInputCount: inputNames.length,
    );
    final VoiceContext ctx = VoiceContext._(
      inputNode: inputNode,
      ccs: frozenCcs,
      inputIndices: inputIndices,
    );
    final List<Outlet> targetOutputs = buildOutputs(ctx);
    final CompileGraphResult compiled = compileGraph(
      targetOutputs: targetOutputs,
    );
    final GraphSnapshot template = compiled.snapshot ?? .empty;
    final List<AudioNodeError> templateErrors = compiled.diagnostics.isEmpty
        ? const []
        : List<AudioNodeError>.unmodifiable([
            for (final NodeDiagnostic d in compiled.diagnostics)
              for (final AudioNodeError e in d.errors)
                AudioNodeError(
                  message: 'voice ${d.node.runtimeType}: ${e.message}',
                ),
          ]);

    return VoiceBank._(
      voices: voices,
      numChannels: targetOutputs.length,
      bankParams: VoiceBankParams(
        templateSnapshot: template,
        gain: gain.valueOrNull,
        channel: channel,
        bendSemitones: bendSemitones,
        a4: a4,
        stealMode: stealMode,
        retrigger: retrigger,
        sleepThreshold: sleepThreshold,
        sleepHoldSeconds: sleepHoldSeconds,
        stealFadeSeconds: stealFadeSeconds,
        interpTime: interpTime,
      ),
      templateErrors: templateErrors,
      gain: gain,
      trigger: trigger,
      gate: gate,
      frequency: frequency,
      velocity: velocity,
      inputNames: inputNames,
      inputOutlets: inputOutlets,
      ccs: frozenCcs,
    );
  }

  /// Creates a mono polyphonic [VoiceBank] whose [buildVoice] returns a single
  /// [Outlet].
  ///
  /// [buildVoice] is invoked immediately on the calling isolate to compile an
  /// isolate-sendable voice template; the closure is not retained.
  factory mono({
    required int voices,
    required Outlet Function(VoiceContext voice) buildVoice,
    ControlParam<double> gain = const .value(1.0),
    Outlet? trigger,
    Outlet? gate,
    Outlet? frequency,
    Outlet? velocity,
    Map<String, Outlet> inputs = const {},
    List<int> ccs = const [],
    int? channel,
    double bendSemitones = 2.0,
    double a4 = 440.0,
    VoiceStealMode stealMode = .quietest,
    bool retrigger = true,
    double sleepThreshold = 1e-5,
    double sleepHoldSeconds = 0.02,
    double stealFadeSeconds = 0.002,
    double interpTime = 0.02,
  }) => _create(
    voices: voices,
    buildOutputs: (v) => [buildVoice(v)],
    gain: gain,
    trigger: trigger,
    gate: gate,
    frequency: frequency,
    velocity: velocity,
    inputs: inputs,
    ccs: ccs,
    channel: channel,
    bendSemitones: bendSemitones,
    a4: a4,
    stealMode: stealMode,
    retrigger: retrigger,
    sleepThreshold: sleepThreshold,
    sleepHoldSeconds: sleepHoldSeconds,
    stealFadeSeconds: stealFadeSeconds,
    interpTime: interpTime,
  );

  /// Creates a stereo polyphonic [VoiceBank] whose [buildVoice] returns a
  /// `(left, right)` [Outlet] pair.
  ///
  /// [buildVoice] is invoked immediately on the calling isolate to compile an
  /// isolate-sendable voice template; the closure is not retained.
  factory stereo({
    required int voices,
    required (Outlet left, Outlet right) Function(VoiceContext voice)
    buildVoice,
    ControlParam<double> gain = const .value(1.0),
    Outlet? trigger,
    Outlet? gate,
    Outlet? frequency,
    Outlet? velocity,
    Map<String, Outlet> inputs = const {},
    List<int> ccs = const [],
    int? channel,
    double bendSemitones = 2.0,
    double a4 = 440.0,
    VoiceStealMode stealMode = .quietest,
    bool retrigger = true,
    double sleepThreshold = 1e-5,
    double sleepHoldSeconds = 0.02,
    double stealFadeSeconds = 0.002,
    double interpTime = 0.02,
  }) => _create(
    voices: voices,
    buildOutputs: (v) {
      final (Outlet l, Outlet r) = buildVoice(v);
      return [l, r];
    },
    gain: gain,
    trigger: trigger,
    gate: gate,
    frequency: frequency,
    velocity: velocity,
    inputs: inputs,
    ccs: ccs,
    channel: channel,
    bendSemitones: bendSemitones,
    a4: a4,
    stealMode: stealMode,
    retrigger: retrigger,
    sleepThreshold: sleepThreshold,
    sleepHoldSeconds: sleepHoldSeconds,
    stealFadeSeconds: stealFadeSeconds,
    interpTime: interpTime,
  );

  /// Mono output outlet (when created via [VoiceBank.mono]).
  @override
  Outlet get outlet => outlets[0];

  /// Left stereo output outlet (when created via [VoiceBank.stereo]).
  @override
  Outlet get left => outlets[0];

  /// Right stereo output outlet (when created via [VoiceBank.stereo]).
  @override
  Outlet get right => outlets[1];

  int _gainInletIdx = -1;
  int _triggerInletIdx = -1;
  int _gateInletIdx = -1;
  int _frequencyInletIdx = -1;
  int _velocityInletIdx = -1;
  int _sharedInputsOffset = 0;

  @override
  late final List<Inlet> inlets = _buildInlets();

  List<Inlet> _buildInlets() {
    final List<Inlet> list = [];
    int addInlet(Outlet source) {
      final int idx = list.length;
      list.add(Inlet(node: this, index: idx, source: source));
      return idx;
    }

    if (gain case ControlParamSignal(:final outlet)) {
      _gainInletIdx = addInlet(outlet);
    }
    if (trigger case final trig?) _triggerInletIdx = addInlet(trig);
    if (gate case final g?) _gateInletIdx = addInlet(g);
    if (frequency case final f?) _frequencyInletIdx = addInlet(f);
    if (velocity case final vel?) _velocityInletIdx = addInlet(vel);
    _sharedInputsOffset = list.length;
    for (final Outlet src in inputOutlets) {
      addInlet(src);
    }
    return List<Inlet>.unmodifiable(list);
  }

  @override
  late final List<Outlet> outlets = List.generate(
    numChannels,
    (i) => Outlet(node: this, index: i),
    growable: false,
  );

  @override
  VoiceBankProcessor createProcessor() {
    inlets; // Ensure inlet indices are initialized.
    return VoiceBankProcessor(
      voiceCount: voices,
      numChannels: numChannels,
      initialParams: bankParams,
      gainInletIndex: _gainInletIdx,
      triggerInletIndex: _triggerInletIdx,
      gateInletIndex: _gateInletIdx,
      frequencyInletIndex: _frequencyInletIdx,
      velocityInletIndex: _velocityInletIdx,
      sharedInputsOffset: _sharedInputsOffset,
      ccs: ccs,
    );
  }

  @override
  VoiceBankReading decodeTelemetry(Float32List data) => VoiceBankReading(
    activeVoices: data[0].round(),
    releasingVoices: data[1].round(),
    totalVoices: voices,
  );

  @override
  VoiceBankParams get params => bankParams;

  @override
  List<AudioNodeError> get errors => [
    ...templateErrors,
    if (voices < 1)
      const AudioNodeParamError(param: 'voices', error: 'must be at least 1'),
    if (bankParams.channel != null &&
        (bankParams.channel! < 1 || bankParams.channel! > 16))
      const AudioNodeParamError(
        param: 'channel',
        error: 'must be between 1 and 16 (or null for omni)',
      ),
    if (!bankParams.bendSemitones.isFinite || bankParams.bendSemitones < 0.0)
      const AudioNodeParamError(
        param: 'bendSemitones',
        error: 'must be finite and non-negative',
      ),
    if (!bankParams.a4.isFinite || bankParams.a4 <= 0.0)
      const AudioNodeParamError(
        param: 'a4',
        error: 'must be finite and positive',
      ),
    if (!bankParams.sleepThreshold.isFinite || bankParams.sleepThreshold < 0.0)
      const AudioNodeParamError(
        param: 'sleepThreshold',
        error: 'must be finite and non-negative',
      ),
    if (!bankParams.sleepHoldSeconds.isFinite ||
        bankParams.sleepHoldSeconds < 0.0)
      const AudioNodeParamError(
        param: 'sleepHoldSeconds',
        error: 'must be finite and non-negative',
      ),
    if (!bankParams.stealFadeSeconds.isFinite ||
        bankParams.stealFadeSeconds < 0.0)
      const AudioNodeParamError(
        param: 'stealFadeSeconds',
        error: 'must be finite and non-negative',
      ),
    for (final int c in ccs)
      if (c < 0 || c > 127)
        AudioNodeParamError(
          param: 'ccs',
          error: 'CC number $c must be between 0 and 127',
        ),
  ];

  @override
  List<Object?> get fixedProps => [
    voices,
    numChannels,
    gain.isSignal,
    trigger != null,
    gate != null,
    frequency != null,
    velocity != null,
    inputNames,
    ccs,
  ];

  @override
  List<Object?> get dynamicProps => [
    bankParams.templateSnapshot,
    bankParams.gain,
    bankParams.channel,
    bankParams.bendSemitones,
    bankParams.a4,
    bankParams.stealMode,
    bankParams.retrigger,
    bankParams.sleepThreshold,
    bankParams.sleepHoldSeconds,
    bankParams.stealFadeSeconds,
    bankParams.interpTime,
  ];
}
