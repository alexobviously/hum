import 'dart:typed_data';

import 'package:hum/hum.dart';

part 'midi_parser.dart';

/// Standard MIDI 1.0 message hierarchy.
///
/// Channel numbers use the standard 1-indexed musician/DAW convention (`1..16`).
/// All subclasses are immutable and safe to send across Dart isolate boundaries
/// via [EventChannel<MidiMessage>].
sealed class const MidiMessage() {
  /// Encodes this message into raw MIDI 1.0 wire bytes.
  Uint8List toBytes();

  /// Parses raw MIDI 1.0 wire bytes into a typed [MidiMessage], or returns
  /// `null` if [bytes] is empty or truncated.
  ///
  /// When [normalizeZeroVelocityNoteOn] is `true` (the default), a `NoteOn`
  /// with `velocity == 0` is normalized to a [NoteOff] per the MIDI 1.0 spec.
  static MidiMessage? parse(
    List<int> bytes, {
    bool normalizeZeroVelocityNoteOn = true,
  }) => _parse(bytes, normalizeZeroVelocityNoteOn: normalizeZeroVelocityNoteOn);
}

/// Base class for MIDI channel voice messages (`channel` in `1..16`).
sealed class const ChannelMidiMessage({final int channel = 1})
    extends MidiMessage {
  int get _channelNibble => (channel - 1) & 0x0F;
}

/// MIDI Note On message (`0x9n`).
class const NoteOn({
  required final int note,
  final int velocity = 100,
  super.channel = 1,
}) extends ChannelMidiMessage {
  /// Normalized velocity in `[0.0, 1.0]`.
  double get velocityNorm => (velocity & 0x7F) / 127.0;

  /// Musical [Note] corresponding to [note].
  Note get pitch => Note(note);

  /// Frequency in Hz (12-TET, A4 = 440 Hz).
  double get hz => midiToHz(note);

  @override
  Uint8List toBytes() =>
      Uint8List.fromList([0x90 | _channelNibble, note & 0x7F, velocity & 0x7F]);

  @override
  bool operator ==(Object other) =>
      other is NoteOn &&
      other.note == note &&
      other.velocity == velocity &&
      other.channel == channel;

  @override
  int get hashCode => Object.hash(NoteOn, note, velocity, channel);

  @override
  String toString() => 'NoteOn(note: $note, velocity: $velocity, ch: $channel)';
}

/// MIDI Note Off message (`0x8n`).
class const NoteOff({
  required final int note,
  final int velocity = 0,
  super.channel = 1,
}) extends ChannelMidiMessage {
  /// Normalized release velocity in `[0.0, 1.0]`.
  double get velocityNorm => (velocity & 0x7F) / 127.0;

  /// Musical [Note] corresponding to [note].
  Note get pitch => Note(note);

  /// Frequency in Hz (12-TET, A4 = 440 Hz).
  double get hz => midiToHz(note);

  @override
  Uint8List toBytes() =>
      Uint8List.fromList([0x80 | _channelNibble, note & 0x7F, velocity & 0x7F]);

  @override
  bool operator ==(Object other) =>
      other is NoteOff &&
      other.note == note &&
      other.velocity == velocity &&
      other.channel == channel;

  @override
  int get hashCode => Object.hash(NoteOff, note, velocity, channel);

  @override
  String toString() =>
      'NoteOff(note: $note, velocity: $velocity, ch: $channel)';
}

/// MIDI Control Change message (`0xBn`).
class const ControlChange({
  required final int controller,
  required final int value,
  super.channel = 1,
}) extends ChannelMidiMessage {
  // Common standard MIDI CC numbers.
  static const int modWheel = 1;
  static const int breath = 2;
  static const int volume = 7;
  static const int pan = 10;
  static const int expression = 11;
  static const int sustain = 64;
  static const int portamento = 65;
  static const int sostenuto = 66;
  static const int softPedal = 67;
  static const int brightness = 74;
  static const int allSoundOff = 120;
  static const int resetAllControllers = 121;
  static const int allNotesOff = 123;

  /// Normalized controller value in `[0.0, 1.0]`.
  double get valueNorm => (value & 0x7F) / 127.0;

  @override
  Uint8List toBytes() => Uint8List.fromList([
    0xB0 | _channelNibble,
    controller & 0x7F,
    value & 0x7F,
  ]);

  @override
  bool operator ==(Object other) =>
      other is ControlChange &&
      other.controller == controller &&
      other.value == value &&
      other.channel == channel;

  @override
  int get hashCode => Object.hash(ControlChange, controller, value, channel);

  @override
  String toString() =>
      'ControlChange(cc: $controller, value: $value, ch: $channel)';
}

/// MIDI Pitch Bend message (`0xEn`).
///
/// [value] is signed in `[-8192, 8191]` with `0` as center (no bend).
class const PitchBend({
  required final int value,
  super.channel = 1,
}) extends ChannelMidiMessage {
  /// Normalized pitch bend in `[-1.0, 1.0]` with `0.0` at center.
  double get normalized {
    final clamped = value.clamp(-8192, 8191);
    return clamped >= 0 ? clamped / 8191.0 : clamped / 8192.0;
  }

  @override
  Uint8List toBytes() {
    final raw14 = (value + 8192).clamp(0, 16383);
    return Uint8List.fromList([
      0xE0 | _channelNibble,
      raw14 & 0x7F,
      (raw14 >> 7) & 0x7F,
    ]);
  }

  @override
  bool operator ==(Object other) =>
      other is PitchBend && other.value == value && other.channel == channel;

  @override
  int get hashCode => Object.hash(PitchBend, value, channel);

  @override
  String toString() => 'PitchBend(value: $value, ch: $channel)';
}

/// MIDI Program Change message (`0xCn`).
class const ProgramChange({
  required final int program,
  super.channel = 1,
}) extends ChannelMidiMessage {
  @override
  Uint8List toBytes() =>
      Uint8List.fromList([0xC0 | _channelNibble, program & 0x7F]);

  @override
  bool operator ==(Object other) =>
      other is ProgramChange &&
      other.program == program &&
      other.channel == channel;

  @override
  int get hashCode => Object.hash(ProgramChange, program, channel);

  @override
  String toString() => 'ProgramChange(program: $program, ch: $channel)';
}

/// MIDI Channel Pressure / Mono Aftertouch message (`0xDn`).
class const ChannelPressure({
  required final int pressure,
  super.channel = 1,
}) extends ChannelMidiMessage {
  /// Normalized pressure in `[0.0, 1.0]`.
  double get pressureNorm => (pressure & 0x7F) / 127.0;

  @override
  Uint8List toBytes() =>
      Uint8List.fromList([0xD0 | _channelNibble, pressure & 0x7F]);

  @override
  bool operator ==(Object other) =>
      other is ChannelPressure &&
      other.pressure == pressure &&
      other.channel == channel;

  @override
  int get hashCode => Object.hash(ChannelPressure, pressure, channel);

  @override
  String toString() => 'ChannelPressure(pressure: $pressure, ch: $channel)';
}

/// MIDI Polyphonic Key Pressure / Poly Aftertouch message (`0xAn`).
class const PolyPressure({
  required final int note,
  required final int pressure,
  super.channel = 1,
}) extends ChannelMidiMessage {
  /// Normalized pressure in `[0.0, 1.0]`.
  double get pressureNorm => (pressure & 0x7F) / 127.0;

  @override
  Uint8List toBytes() =>
      Uint8List.fromList([0xA0 | _channelNibble, note & 0x7F, pressure & 0x7F]);

  @override
  bool operator ==(Object other) =>
      other is PolyPressure &&
      other.note == note &&
      other.pressure == pressure &&
      other.channel == channel;

  @override
  int get hashCode => Object.hash(PolyPressure, note, pressure, channel);

  @override
  String toString() =>
      'PolyPressure(note: $note, pressure: $pressure, ch: $channel)';
}

/// MIDI System Exclusive message (`0xF0 ... 0xF7`).
///
/// [data] contains the payload bytes *excluding* the leading `0xF0` and
/// trailing `0xF7` framing bytes.
class const MidiSysEx(final Uint8List data) extends MidiMessage {
  @override
  Uint8List toBytes() {
    final out = Uint8List(data.length + 2);
    out[0] = 0xF0;
    for (int i = 0; i < data.length; i++) {
      out[i + 1] = data[i] & 0x7F;
    }
    out[out.length - 1] = 0xF7;
    return out;
  }

  @override
  bool operator ==(Object other) {
    if (other is! MidiSysEx || other.data.length != data.length) return false;
    for (int i = 0; i < data.length; i++) {
      if (other.data[i] != data[i]) return false;
    }
    return true;
  }

  @override
  int get hashCode => Object.hashAll([MidiSysEx, ...data]);

  @override
  String toString() => 'MidiSysEx(${data.length} bytes)';
}

/// MIDI Timing Clock real-time message (`0xF8`, 24 PPQN).
class const MidiClock() extends MidiMessage {
  @override
  Uint8List toBytes() => Uint8List.fromList(const [0xF8]);

  @override
  bool operator ==(Object other) => other is MidiClock;

  @override
  int get hashCode => (MidiClock).hashCode;

  @override
  String toString() => 'MidiClock()';
}

/// MIDI Start real-time message (`0xFA`).
class const MidiStart() extends MidiMessage {
  @override
  Uint8List toBytes() => Uint8List.fromList(const [0xFA]);

  @override
  bool operator ==(Object other) => other is MidiStart;

  @override
  int get hashCode => (MidiStart).hashCode;

  @override
  String toString() => 'MidiStart()';
}

/// MIDI Continue real-time message (`0xFB`).
class const MidiContinue() extends MidiMessage {
  @override
  Uint8List toBytes() => Uint8List.fromList(const [0xFB]);

  @override
  bool operator ==(Object other) => other is MidiContinue;

  @override
  int get hashCode => (MidiContinue).hashCode;

  @override
  String toString() => 'MidiContinue()';
}

/// MIDI Stop real-time message (`0xFC`).
class const MidiStop() extends MidiMessage {
  @override
  Uint8List toBytes() => Uint8List.fromList(const [0xFC]);

  @override
  bool operator ==(Object other) => other is MidiStop;

  @override
  int get hashCode => (MidiStop).hashCode;

  @override
  String toString() => 'MidiStop()';
}

/// MIDI Active Sensing real-time message (`0xFE`).
class const MidiActiveSensing() extends MidiMessage {
  @override
  Uint8List toBytes() => Uint8List.fromList(const [0xFE]);

  @override
  bool operator ==(Object other) => other is MidiActiveSensing;

  @override
  int get hashCode => (MidiActiveSensing).hashCode;

  @override
  String toString() => 'MidiActiveSensing()';
}

/// MIDI System Reset real-time message (`0xFF`).
class const MidiSystemReset() extends MidiMessage {
  @override
  Uint8List toBytes() => Uint8List.fromList(const [0xFF]);

  @override
  bool operator ==(Object other) => other is MidiSystemReset;

  @override
  int get hashCode => (MidiSystemReset).hashCode;

  @override
  String toString() => 'MidiSystemReset()';
}

/// Fallback container for unrecognized or system-common MIDI bytes.
class const RawMidiMessage(final Uint8List bytes) extends MidiMessage {
  @override
  Uint8List toBytes() => Uint8List.fromList(bytes);

  @override
  bool operator ==(Object other) {
    if (other is! RawMidiMessage || other.bytes.length != bytes.length) {
      return false;
    }
    for (int i = 0; i < bytes.length; i++) {
      if (other.bytes[i] != bytes[i]) return false;
    }
    return true;
  }

  @override
  int get hashCode => Object.hashAll([RawMidiMessage, ...bytes]);

  @override
  String toString() => 'RawMidiMessage(${bytes.length} bytes)';
}
