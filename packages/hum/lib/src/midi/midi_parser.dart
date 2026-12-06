part of 'midi_message.dart';

MidiMessage? _parse(
  List<int> bytes, {
  bool normalizeZeroVelocityNoteOn = true,
}) {
  if (bytes.isEmpty) return null;
  final status = bytes[0] & 0xFF;

  // System Real-Time (single byte, 0xF8..0xFF)
  switch (status) {
    case 0xF8:
      return const MidiClock();
    case 0xFA:
      return const MidiStart();
    case 0xFB:
      return const MidiContinue();
    case 0xFC:
      return const MidiStop();
    case 0xFE:
      return const MidiActiveSensing();
    case 0xFF:
      return const MidiSystemReset();
  }

  // SysEx (0xF0 ... 0xF7)
  if (status == 0xF0) {
    final end = (bytes.length > 1 && (bytes.last & 0xFF) == 0xF7)
        ? bytes.length - 1
        : bytes.length;
    final payload = Uint8List(end - 1);

    for (int i = 1; i < end; i++) {
      payload[i - 1] = bytes[i] & 0x7F;
    }

    return MidiSysEx(payload);
  }

  // Channel Voice Messages (0x80..0xEF)
  final opcode = status & 0xF0;
  final channel = (status & 0x0F) + 1;

  switch (opcode) {
    case 0x80: // Note Off
      if (bytes.length < 3) return null;
      return NoteOff(
        note: bytes[1] & 0x7F,
        velocity: bytes[2] & 0x7F,
        channel: channel,
      );
    case 0x90: // Note On
      if (bytes.length < 3) return null;
      final note = bytes[1] & 0x7F;
      final velocity = bytes[2] & 0x7F;
      if (normalizeZeroVelocityNoteOn && velocity == 0) {
        return NoteOff(note: note, velocity: 0, channel: channel);
      }
      return NoteOn(note: note, velocity: velocity, channel: channel);
    case 0xA0: // Polyphonic Key Pressure (Aftertouch)
      if (bytes.length < 3) return null;
      return PolyPressure(
        note: bytes[1] & 0x7F,
        pressure: bytes[2] & 0x7F,
        channel: channel,
      );
    case 0xB0: // Control Change
      if (bytes.length < 3) return null;
      return ControlChange(
        controller: bytes[1] & 0x7F,
        value: bytes[2] & 0x7F,
        channel: channel,
      );
    case 0xC0: // Program Change
      if (bytes.length < 2) return null;
      return ProgramChange(program: bytes[1] & 0x7F, channel: channel);
    case 0xD0: // Channel Pressure (Aftertouch)
      if (bytes.length < 2) return null;
      return ChannelPressure(pressure: bytes[1] & 0x7F, channel: channel);
    case 0xE0: // Pitch Bend
      if (bytes.length < 3) return null;
      final lsb = bytes[1] & 0x7F;
      final msb = bytes[2] & 0x7F;
      final raw14 = (msb << 7) | lsb;
      return PitchBend(value: raw14 - 8192, channel: channel);
    default:
      return RawMidiMessage(Uint8List.fromList(bytes));
  }
}
