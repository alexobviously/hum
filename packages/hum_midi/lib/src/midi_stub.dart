import 'midi_types.dart';

Future<List<MidiPort>> listInputsImpl() =>
    throw UnsupportedError('MIDI I/O is not supported on this platform.');

Future<List<MidiPort>> listOutputsImpl() =>
    throw UnsupportedError('MIDI I/O is not supported on this platform.');

Future<MidiInputConnection> openInputImpl(
  MidiPort port, {
  String clientName = 'hum_midi',
  String portName = 'hum_midi_in',
}) => throw UnsupportedError('MIDI I/O is not supported on this platform.');

Future<MidiInputConnection> openVirtualInputImpl(
  String portName, {
  String clientName = 'hum_midi',
}) => throw UnsupportedError('MIDI I/O is not supported on this platform.');

Future<MidiOutputConnection> openOutputImpl(
  MidiPort port, {
  String clientName = 'hum_midi',
  String portName = 'hum_midi_out',
}) => throw UnsupportedError('MIDI I/O is not supported on this platform.');

Future<MidiOutputConnection> openVirtualOutputImpl(
  String portName, {
  String clientName = 'hum_midi',
}) => throw UnsupportedError('MIDI I/O is not supported on this platform.');
