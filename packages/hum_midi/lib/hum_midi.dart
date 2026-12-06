import 'src/midi_stub.dart'
    if (dart.library.ffi) 'src/midi_native.dart'
    if (dart.library.js_interop) 'src/midi_web.dart'
    as platform;
import 'src/midi_types.dart';

export 'src/midi_types.dart';

/// Cross-platform entry point for enumerating and opening hardware or virtual
/// MIDI ports.
abstract final class HumMidi {
  /// Lists all currently available MIDI input ports.
  static Future<List<MidiPort>> listInputs() => platform.listInputsImpl();

  /// Lists all currently available MIDI output ports.
  static Future<List<MidiPort>> listOutputs() => platform.listOutputsImpl();

  /// Opens a hardware MIDI input [port].
  static Future<MidiInputConnection> openInput(
    MidiPort port, {
    String clientName = 'hum_midi',
    String portName = 'hum_midi_in',
  }) => platform.openInputImpl(
    port,
    clientName: clientName,
    portName: portName,
  );

  /// Creates a virtual MIDI input port visible to other apps/DAWs (macOS,
  /// Linux, iOS).
  static Future<MidiInputConnection> openVirtualInput(
    String portName, {
    String clientName = 'hum_midi',
  }) => platform.openVirtualInputImpl(portName, clientName: clientName);

  /// Opens a hardware MIDI output [port].
  static Future<MidiOutputConnection> openOutput(
    MidiPort port, {
    String clientName = 'hum_midi',
    String portName = 'hum_midi_out',
  }) => platform.openOutputImpl(
    port,
    clientName: clientName,
    portName: portName,
  );

  /// Creates a virtual MIDI output port visible to other apps/DAWs (macOS,
  /// Linux, iOS).
  static Future<MidiOutputConnection> openVirtualOutput(
    String portName, {
    String clientName = 'hum_midi',
  }) => platform.openVirtualOutputImpl(portName, clientName: clientName);
}
