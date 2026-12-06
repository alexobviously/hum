import 'dart:typed_data';

import 'package:hum/hum.dart';

/// Note selection priority used by [MidiReceiver] in monophonic mode
/// (`voiceCount == 1`) when multiple keys are held simultaneously.
enum NotePriority {
  /// Most recently pressed key wins (standard modern synth behavior).
  last,

  /// Lowest MIDI note wins (classic Minimoog / bass synth behavior).
  low,

  /// Highest MIDI note wins (classic lead synth behavior).
  high,
}

/// Voice stealing policy used by [MidiReceiver] in polyphonic mode
/// (`voiceCount > 1`) when all voices are active and a new note arrives.
enum VoiceStealMode {
  /// Steal the voice that has been sounding the longest.
  oldest,

  /// Steal the voice playing the lowest note.
  lowest,

  /// Steal the voice playing the highest note.
  highest,
}

/// A lightweight 4-outlet CV bundle representing a single voice of a
/// [MidiReceiver].
class const MidiVoice({
  required final Outlet frequency,
  required final Outlet gate,
  required final Outlet trigger,
  required final Outlet velocity,
});

typedef MidiReceiverParams = ({
  int? channel,
  double bendSemitones,
  double a4,
  NotePriority notePriority,
  VoiceStealMode stealMode,
  bool retrigger,
});

/// A host-driven MIDI-to-CV source node supporting both monophonic
/// (`voiceCount == 1`, default) and polyphonic (`voiceCount > 1`) patching.
///
/// Receives [MidiMessage] events via [EventNode] / [EventChannel<MidiMessage>]
/// and emits sample-accurate audio-rate control voltages:
///
/// - **Shared outlets:**
///   - [pitchBend]: normalized bend in `[-1.0, 1.0]`
///   - [aftertouch]: channel pressure in `[0.0, 1.0]`
///   - [cc]: opt-in normalized `[0.0, 1.0]` outlets for each controller in [ccs]
/// - **Per-voice outlets** (via [voices] / [voice], or top-level [frequency],
///   [gate], [trigger], [velocity] shortcuts for voice 0):
///   - `frequency`: pitch in Hz (with [bendSemitones] already applied)
///   - `gate`: `1.0` while held or sustained (CC 64), `0.0` when released
///   - `trigger`: 1-sample `1.0` impulse on note-on
///   - `velocity`: normalized `[0.0, 1.0]` velocity (held across release)
///
/// ## Example (Monophonic)
/// ```dart
/// final midi = MidiReceiver(ccs: const [ControlChange.modWheel]);
/// final osc = SawtoothOscillator(frequency: .signal(midi.frequency));
/// final env = Adsr(gate: midi.gate);
/// ```
///
/// ## Example (Polyphonic)
/// ```dart
/// final midi = MidiReceiver.poly(8);
/// final mix = Sum(inputs: [
///   for (final v in midi.voices)
///     Mult.mono(
///       input: SawtoothOscillator(frequency: .signal(v.frequency)).outlet,
///       value: .signal(v.gate),
///     ).outlet,
/// ]);
/// ```
class MidiReceiver({
  final int voiceCount = 1,
  final List<int> ccs = const [],
  final int? channel,
  final double bendSemitones = 2.0,
  final double a4 = 440.0,
  final NotePriority notePriority = .last,
  final VoiceStealMode stealMode = .oldest,
  final bool retrigger = false,
}) extends AudioNode<MidiReceiverProcessor>
    with EventNode<MidiMessage, MidiReceiverProcessor> {
  /// Convenience factory for a polyphonic [MidiReceiver] with [voices] voices.
  factory poly(
    int voices, {
    List<int> ccs = const [],
    int? channel,
    double bendSemitones = 2.0,
    double a4 = 440.0,
    VoiceStealMode stealMode = .oldest,
  }) => MidiReceiver(
    voiceCount: voices,
    ccs: ccs,
    channel: channel,
    bendSemitones: bendSemitones,
    a4: a4,
    stealMode: stealMode,
  );

  static const int pitchBendOutlet = 0;
  static const int aftertouchOutlet = 1;
  static const int ccOutletOffset = 2;
  static const int outletsPerVoice = 4;

  int get _voiceOutletOffset => ccOutletOffset + ccs.length;

  @override
  List<Inlet> get inlets => const [];

  @override
  List<Outlet> get outlets => List.generate(
    _voiceOutletOffset + voiceCount * outletsPerVoice,
    (i) => Outlet(node: this, index: i),
  );

  /// Normalized pitch bend outlet in `[-1.0, 1.0]`.
  Outlet get pitchBend => Outlet(node: this, index: pitchBendOutlet);

  /// Normalized channel pressure (aftertouch) outlet in `[0.0, 1.0]`.
  Outlet get aftertouch => Outlet(node: this, index: aftertouchOutlet);

  /// Returns the normalized `[0.0, 1.0]` outlet for MIDI CC [controller].
  ///
  /// Throws [ArgumentError] if [controller] was not declared in [ccs].
  Outlet cc(int controller) {
    final idx = ccs.indexOf(controller);
    if (idx < 0) {
      throw ArgumentError.value(
        controller,
        'controller',
        'CC $controller was not declared in MidiReceiver(ccs: $ccs)',
      );
    }
    return Outlet(node: this, index: ccOutletOffset + idx);
  }

  /// Returns the [MidiVoice] outlet bundle for voice [index] (`0 <= index < voiceCount`).
  MidiVoice voice(int index) {
    RangeError.checkValueInInterval(index, 0, voiceCount - 1, 'index');
    final slotOffset = _voiceOutletOffset + index * outletsPerVoice;
    return MidiVoice(
      frequency: Outlet(node: this, index: slotOffset),
      gate: Outlet(node: this, index: slotOffset + 1),
      trigger: Outlet(node: this, index: slotOffset + 2),
      velocity: Outlet(node: this, index: slotOffset + 3),
    );
  }

  /// All [MidiVoice] outlet bundles in index order (`0..voiceCount - 1`).
  List<MidiVoice> get voices => List.generate(voiceCount, voice);

  /// Shortcut for voice 0's pitch outlet in Hz (with pitch bend applied).
  Outlet get frequency => Outlet(node: this, index: _voiceOutletOffset);

  /// Shortcut for voice 0's gate outlet (`0.0` or `1.0`).
  Outlet get gate => Outlet(node: this, index: _voiceOutletOffset + 1);

  /// Shortcut for voice 0's 1-sample note-on trigger outlet (`0.0` or `1.0`).
  Outlet get trigger => Outlet(node: this, index: _voiceOutletOffset + 2);

  /// Shortcut for voice 0's normalized velocity outlet (`0.0..1.0`).
  Outlet get velocity => Outlet(node: this, index: _voiceOutletOffset + 3);

  @override
  MidiReceiverProcessor createProcessor() => MidiReceiverProcessor(
    voiceCount: voiceCount,
    ccs: ccs,
    channel: channel,
    bendSemitones: bendSemitones,
    a4: a4,
    notePriority: notePriority,
    stealMode: stealMode,
    retrigger: retrigger,
  );

  @override
  MidiReceiverParams get params => (
    channel: channel,
    bendSemitones: bendSemitones,
    a4: a4,
    notePriority: notePriority,
    stealMode: stealMode,
    retrigger: retrigger,
  );

  @override
  List<AudioNodeError> get errors => [
    if (voiceCount < 1)
      const AudioNodeParamError(
        param: 'voiceCount',
        error: 'must be at least 1',
      ),
    if (channel != null && (channel! < 1 || channel! > 16))
      const AudioNodeParamError(
        param: 'channel',
        error: 'must be between 1 and 16 (or null for omni)',
      ),
    if (bendSemitones < 0.0)
      const AudioNodeParamError(
        param: 'bendSemitones',
        error: 'must be non-negative',
      ),
    if (a4 <= 0.0)
      const AudioNodeParamError(param: 'a4', error: 'must be positive'),
    for (final c in ccs)
      if (c < 0 || c > 127)
        AudioNodeParamError(
          param: 'ccs',
          error: 'CC number $c must be between 0 and 127',
        ),
  ];

  @override
  List<Object?> get fixedProps => [voiceCount, ccs];

  @override
  List<Object?> get dynamicProps => [
    channel,
    bendSemitones,
    a4,
    notePriority,
    stealMode,
    retrigger,
  ];
}

/// Isolated per-voice runtime state inside [MidiReceiverProcessor].
class _VoiceSlot {
  int note = 60;
  double velocity = 0.0;
  double frequency = 261.6255653005986; // C4
  bool isGateHigh = false;
  bool isSustained = false;
  bool pendingTrigger = false;
  int order = 0;
}

/// Real-time processor for [MidiReceiver].
class MidiReceiverProcessor({
  required final int voiceCount,
  final List<int> ccs = const [],
  var int? channel,
  var double bendSemitones = 2.0,
  var double a4 = 440.0,
  var NotePriority notePriority = .last,
  var VoiceStealMode stealMode = .oldest,
  var bool retrigger = false,
}) implements EventReceiver<MidiMessage> {
  final List<_VoiceSlot> _voices = List.generate(
    voiceCount < 1 ? 1 : voiceCount,
    (_) => _VoiceSlot(),
    growable: false,
  );

  // Maps MIDI CC number (0..127) -> index into _ccValues, or -1 if unused.
  late final Int32List _ccToSlot = _buildCcLookup(ccs);
  final Float64List _ccValues = Float64List(ccs.length);

  // Struct-of-arrays emulating `List<({int note, double velocity})>` for the
  // monophonic held-key stack (at most 128 distinct MIDI notes). Pre-allocated
  // so mono NoteOn/NoteOff never boxes records or allocates closures.
  final Int32List _monoNotes = Int32List(128);
  final Float64List _monoVelocities = Float64List(128);
  int _monoDepth = 0;

  // Struct-of-arrays emulating `List<({int sampleOffset, MidiMessage message})>`
  // for events queued before the upcoming audio block. Slots are reused across
  // blocks up to the high-water mark so onEvent/process avoid boxing records.
  final List<int> _eventOffsets = [];
  final List<MidiMessage?> _eventMessages = [];
  int _eventCount = 0;

  double _pitchBend = 0.0;
  double _aftertouch = 0.0;
  bool _sustainDown = false;
  int _noteOrderCounter = 0;

  static Int32List _buildCcLookup(List<int> ccs) {
    final table = Int32List(128)..fillRange(0, 128, -1);
    for (int i = 0; i < ccs.length; i++) {
      final cc = ccs[i];
      if (cc >= 0 && cc < 128 && table[cc] == -1) {
        table[cc] = i;
      }
    }
    return table;
  }

  @override
  void update(Object params) {
    final p = params as MidiReceiverParams;
    final pitchChanged = bendSemitones != p.bendSemitones || a4 != p.a4;
    channel = p.channel;
    bendSemitones = p.bendSemitones;
    a4 = p.a4;
    notePriority = p.notePriority;
    stealMode = p.stealMode;
    retrigger = p.retrigger;
    if (pitchChanged) {
      _recomputeAllFrequencies();
    }
  }

  @override
  void onEvent(MidiMessage event, [int sampleOffset = 0]) {
    if (_eventCount < _eventOffsets.length) {
      _eventOffsets[_eventCount] = sampleOffset;
      _eventMessages[_eventCount] = event;
    } else {
      _eventOffsets.add(sampleOffset);
      _eventMessages.add(event);
    }
    _eventCount++;
  }

  void _recomputeAllFrequencies() {
    final bendOffset = _pitchBend * bendSemitones;
    for (int v = 0; v < _voices.length; v++) {
      final slot = _voices[v];
      slot.frequency = midiToHz(slot.note + bendOffset, a4);
    }
  }

  void _applyMessage(MidiMessage msg) {
    if (msg case final ChannelMidiMessage chMsg) {
      if (channel != null && chMsg.channel != channel) return;
    }

    switch (msg) {
      case NoteOn(:final note, :final velocity, :final velocityNorm):
        if (velocity == 0) {
          _handleNoteOff(note);
        } else {
          _handleNoteOn(note, velocityNorm);
        }
      case NoteOff(:final note):
        _handleNoteOff(note);
      case PitchBend(:final normalized):
        _pitchBend = normalized;
        _recomputeAllFrequencies();
      case ChannelPressure(:final pressureNorm):
        _aftertouch = pressureNorm;
      case ControlChange(:final controller, :final value, :final valueNorm):
        final ccIdx = (controller >= 0 && controller < 128)
            ? _ccToSlot[controller]
            : -1;
        if (ccIdx >= 0) {
          _ccValues[ccIdx] = valueNorm;
        }
        if (controller == ControlChange.sustain) {
          _handleSustain(value >= 64);
        } else if (controller == ControlChange.allNotesOff ||
            controller == ControlChange.allSoundOff) {
          _handleAllNotesOff();
        }
      case ProgramChange() ||
          PolyPressure() ||
          MidiSysEx() ||
          MidiClock() ||
          MidiStart() ||
          MidiContinue() ||
          MidiStop() ||
          MidiActiveSensing() ||
          MidiSystemReset() ||
          RawMidiMessage():
        break;
    }
  }

  void _handleNoteOn(int note, double velocityNorm) {
    if (_voices.length == 1) {
      _handleMonoNoteOn(note, velocityNorm);
    } else {
      _handlePolyNoteOn(note, velocityNorm);
    }
  }

  void _handleNoteOff(int note) {
    if (_voices.length == 1) {
      _handleMonoNoteOff(note);
    } else {
      _handlePolyNoteOff(note);
    }
  }

  void _removeMonoNote(int note) {
    int write = 0;
    for (int read = 0; read < _monoDepth; read++) {
      if (_monoNotes[read] != note) {
        if (write != read) {
          _monoNotes[write] = _monoNotes[read];
          _monoVelocities[write] = _monoVelocities[read];
        }
        write++;
      }
    }
    _monoDepth = write;
  }

  void _handleMonoNoteOn(int note, double velocityNorm) {
    // Remove any duplicate entry for the same note before pushing.
    _removeMonoNote(note);
    if (_monoDepth < _monoNotes.length) {
      _monoNotes[_monoDepth] = note;
      _monoVelocities[_monoDepth] = velocityNorm;
      _monoDepth++;
    }

    final slot = _voices[0];
    final wasGateHigh = slot.isGateHigh;
    final winnerIdx = _pickMonoNoteIndex();
    final winnerNote = _monoNotes[winnerIdx];
    final winnerVel = _monoVelocities[winnerIdx];
    final noteChanged = !wasGateHigh || slot.note != winnerNote;

    slot.note = winnerNote;
    slot.velocity = winnerVel;
    slot.frequency = midiToHz(slot.note + _pitchBend * bendSemitones, a4);
    slot.isGateHigh = true;
    slot.isSustained = false;
    slot.order = ++_noteOrderCounter;

    if (!wasGateHigh || (retrigger && noteChanged)) {
      slot.pendingTrigger = true;
    }
  }

  void _handleMonoNoteOff(int note) {
    _removeMonoNote(note);
    final slot = _voices[0];

    if (_monoDepth > 0) {
      final winnerIdx = _pickMonoNoteIndex();
      final winnerNote = _monoNotes[winnerIdx];
      final winnerVel = _monoVelocities[winnerIdx];
      final noteChanged = slot.note != winnerNote;
      slot.note = winnerNote;
      slot.velocity = winnerVel;
      slot.frequency = midiToHz(slot.note + _pitchBend * bendSemitones, a4);
      slot.isGateHigh = true;
      slot.isSustained = false;
      if (retrigger && noteChanged) {
        slot.pendingTrigger = true;
      }
    } else if (_sustainDown) {
      slot.isSustained = true;
    } else {
      slot.isGateHigh = false;
    }
  }

  int _pickMonoNoteIndex() {
    switch (notePriority) {
      case .last:
        return _monoDepth - 1;
      case .low:
        int bestIdx = 0;
        int bestNote = _monoNotes[0];
        for (int i = 1; i < _monoDepth; i++) {
          if (_monoNotes[i] < bestNote) {
            bestNote = _monoNotes[i];
            bestIdx = i;
          }
        }
        return bestIdx;
      case .high:
        int bestIdx = 0;
        int bestNote = _monoNotes[0];
        for (int i = 1; i < _monoDepth; i++) {
          if (_monoNotes[i] > bestNote) {
            bestNote = _monoNotes[i];
            bestIdx = i;
          }
        }
        return bestIdx;
    }
  }

  void _handlePolyNoteOn(int note, double velocityNorm) {
    // Retrigger if a voice is already holding this exact note.
    _VoiceSlot? target;
    for (int v = 0; v < _voices.length; v++) {
      final slot = _voices[v];
      if (slot.isGateHigh && slot.note == note) {
        target = slot;
        break;
      }
    }

    // Otherwise pick the oldest inactive voice (preserves recent release tails).
    if (target == null) {
      for (int v = 0; v < _voices.length; v++) {
        final slot = _voices[v];
        if (!slot.isGateHigh) {
          if (target == null || slot.order < target.order) {
            target = slot;
          }
        }
      }
    }

    // All voices busy -> steal according to stealMode.
    if (target == null) {
      target = _voices[0];
      for (int v = 1; v < _voices.length; v++) {
        final slot = _voices[v];
        final steal = switch (stealMode) {
          .oldest => slot.order < target!.order,
          .lowest => slot.note < target!.note,
          .highest => slot.note > target!.note,
        };
        if (steal) target = slot;
      }
    }

    target!.note = note;
    target.velocity = velocityNorm;
    target.frequency = midiToHz(note + _pitchBend * bendSemitones, a4);
    target.isGateHigh = true;
    target.isSustained = false;
    target.pendingTrigger = true;
    target.order = ++_noteOrderCounter;
  }

  void _handlePolyNoteOff(int note) {
    for (int v = 0; v < _voices.length; v++) {
      final slot = _voices[v];
      if (slot.isGateHigh && slot.note == note) {
        if (_sustainDown) {
          slot.isSustained = true;
        } else {
          slot.isGateHigh = false;
        }
      }
    }
  }

  void _handleSustain(bool down) {
    if (_sustainDown == down) return;
    _sustainDown = down;
    if (!down) {
      for (int v = 0; v < _voices.length; v++) {
        final slot = _voices[v];
        if (slot.isSustained) {
          slot.isSustained = false;
          slot.isGateHigh = false;
        }
      }
    }
  }

  void _handleAllNotesOff() {
    _monoDepth = 0;
    _sustainDown = false;
    for (int v = 0; v < _voices.length; v++) {
      final slot = _voices[v];
      slot.isGateHigh = false;
      slot.isSustained = false;
      slot.pendingTrigger = false;
    }
  }

  @override
  void process(
    ProcessContext context,
    List<Float32List> inputs,
    List<Float32List> outputs,
  ) {
    final length = context.vectorSize;
    final numCcs = _ccValues.length;
    final voiceOffset = MidiReceiver.ccOutletOffset + numCcs;
    final numVoices = _voices.length;

    // Fast path: no events queued this block -> fill constant buffers directly.
    if (_eventCount == 0) {
      outputs[MidiReceiver.pitchBendOutlet].fillRange(0, length, _pitchBend);
      outputs[MidiReceiver.aftertouchOutlet].fillRange(0, length, _aftertouch);
      for (int c = 0; c < numCcs; c++) {
        outputs[MidiReceiver.ccOutletOffset + c].fillRange(
          0,
          length,
          _ccValues[c],
        );
      }
      for (int v = 0; v < numVoices; v++) {
        final slot = _voices[v];
        final slotOffset = voiceOffset + v * MidiReceiver.outletsPerVoice;
        outputs[slotOffset].fillRange(0, length, slot.frequency);
        outputs[slotOffset + 1].fillRange(
          0,
          length,
          slot.isGateHigh ? 1.0 : 0.0,
        );
        outputs[slotOffset + 2].fillRange(0, length, 0.0);
        outputs[slotOffset + 3].fillRange(0, length, slot.velocity);
      }
      return;
    }

    // Sort queued events by sampleOffset (stable for small queues via insertion).
    final qLen = _eventCount;
    if (qLen > 1) {
      for (int i = 1; i < qLen; i++) {
        final offset = _eventOffsets[i];
        final msg = _eventMessages[i];
        int j = i - 1;
        while (j >= 0 && _eventOffsets[j] > offset) {
          _eventOffsets[j + 1] = _eventOffsets[j];
          _eventMessages[j + 1] = _eventMessages[j];
          j--;
        }
        _eventOffsets[j + 1] = offset;
        _eventMessages[j + 1] = msg;
      }
    }

    final bendOut = outputs[MidiReceiver.pitchBendOutlet];
    final aftertouchOut = outputs[MidiReceiver.aftertouchOutlet];

    int qIdx = 0;

    for (int i = 0; i < length; i++) {
      while (qIdx < qLen && _eventOffsets[qIdx] <= i) {
        _applyMessage(_eventMessages[qIdx]!);
        qIdx++;
      }

      bendOut[i] = _pitchBend;
      aftertouchOut[i] = _aftertouch;
      for (int c = 0; c < numCcs; c++) {
        outputs[MidiReceiver.ccOutletOffset + c][i] = _ccValues[c];
      }
      for (int v = 0; v < numVoices; v++) {
        final slot = _voices[v];
        final slotOffset = voiceOffset + v * MidiReceiver.outletsPerVoice;
        outputs[slotOffset][i] = slot.frequency;
        outputs[slotOffset + 1][i] = slot.isGateHigh ? 1.0 : 0.0;
        if (slot.pendingTrigger) {
          outputs[slotOffset + 2][i] = 1.0;
          slot.pendingTrigger = false;
        } else {
          outputs[slotOffset + 2][i] = 0.0;
        }
        outputs[slotOffset + 3][i] = slot.velocity;
      }
    }

    // Drain any events whose sampleOffset was >= length (defensive).
    while (qIdx < qLen) {
      _applyMessage(_eventMessages[qIdx]!);
      qIdx++;
    }
    for (int i = 0; i < qLen; i++) {
      _eventMessages[i] = null;
    }
    _eventCount = 0;
  }
}
