import 'dart:async';
import 'dart:js_interop';
import 'dart:typed_data';

import 'package:hum/hum.dart';
import 'package:web/web.dart' as web;

import 'midi_types.dart';

@JS('Array.from')
external JSArray<JSAny?> _arrayFrom(JSAny? iterable);

extension type _JsMapValues(JSObject _) implements JSObject {
  external JSObject values();
}

Future<web.MIDIAccess> _requestAccess({bool sysex = false}) async {
  try {
    final promise = web.window.navigator.requestMIDIAccess(
      web.MIDIOptions(sysex: sysex),
    );
    return await promise.toDart;
  } catch (e) {
    throw MidiException('Web MIDI access failed: $e');
  }
}

List<web.MIDIInput> _inputsList(web.MIDIAccess access) {
  final arr = _arrayFrom((access.inputs as _JsMapValues).values());
  return [for (final item in arr.toDart) item! as web.MIDIInput];
}

List<web.MIDIOutput> _outputsList(web.MIDIAccess access) {
  final arr = _arrayFrom((access.outputs as _JsMapValues).values());
  return [for (final item in arr.toDart) item! as web.MIDIOutput];
}

Future<List<MidiPort>> listInputsImpl() async {
  final access = await _requestAccess();
  final inputs = _inputsList(access);
  return [
    for (int i = 0; i < inputs.length; i++)
      MidiPort(
        id: inputs[i].id,
        name: inputs[i].name ?? 'MIDI Input $i',
        index: i,
      ),
  ];
}

Future<List<MidiPort>> listOutputsImpl() async {
  final access = await _requestAccess();
  final outputs = _outputsList(access);
  return [
    for (int i = 0; i < outputs.length; i++)
      MidiPort(
        id: outputs[i].id,
        name: outputs[i].name ?? 'MIDI Output $i',
        index: i,
      ),
  ];
}

Future<MidiInputConnection> openInputImpl(
  MidiPort port, {
  String clientName = 'hum_midi',
  String portName = 'hum_midi_in',
}) async {
  final access = await _requestAccess();
  final inputs = _inputsList(access);
  web.MIDIInput? target;
  for (final input in inputs) {
    if (input.id == port.id) {
      target = input;
      break;
    }
  }
  if (target == null && port.index != null && port.index! < inputs.length) {
    target = inputs[port.index!];
  }
  if (target == null) {
    throw MidiException('Web MIDI input port not found: ${port.name}');
  }

  await target.open().toDart;
  return _WebMidiInputConnection(port: port, input: target).._init();
}

Future<MidiInputConnection> openVirtualInputImpl(
  String portName, {
  String clientName = 'hum_midi',
}) => throw UnsupportedError('Virtual MIDI ports are not supported on Web.');

Future<MidiOutputConnection> openOutputImpl(
  MidiPort port, {
  String clientName = 'hum_midi',
  String portName = 'hum_midi_out',
}) async {
  final access = await _requestAccess();
  final outputs = _outputsList(access);
  web.MIDIOutput? target;
  for (final output in outputs) {
    if (output.id == port.id) {
      target = output;
      break;
    }
  }
  if (target == null && port.index != null && port.index! < outputs.length) {
    target = outputs[port.index!];
  }
  if (target == null) {
    throw MidiException('Web MIDI output port not found: ${port.name}');
  }

  await target.open().toDart;
  return _WebMidiOutputConnection(port: port, output: target);
}

Future<MidiOutputConnection> openVirtualOutputImpl(
  String portName, {
  String clientName = 'hum_midi',
}) => throw UnsupportedError('Virtual MIDI ports are not supported on Web.');

class _WebMidiInputConnection({
  @override required final MidiPort port,
  required final web.MIDIInput input,
}) extends MidiInputConnection {
  final StreamController<MidiInputEvent> _controller =
      StreamController<MidiInputEvent>.broadcast();
  bool _isClosed = false;

  void _init() {
    input.onmidimessage = _onMessage.toJS;
  }

  void _onMessage(web.MIDIMessageEvent event) {
    if (_isClosed || !_controller.hasListener) return;
    final data = event.data?.toDart;
    final rawBytes = data != null ? Uint8List.fromList(data) : Uint8List(0);
    final tsMicros = (event.timeStamp * 1000.0).round();
    _controller.add(
      MidiInputEvent(
        timestampMicros: tsMicros,
        rawBytes: rawBytes,
        message: MidiMessage.parse(rawBytes),
      ),
    );
  }

  @override
  Stream<MidiInputEvent> get events => _controller.stream;

  @override
  bool get isClosed => _isClosed;

  @override
  Future<void> close() async {
    if (_isClosed) return;
    _isClosed = true;
    input.onmidimessage = null;
    await input.close().toDart;
    await _controller.close();
  }
}

class _WebMidiOutputConnection({
  @override required final MidiPort port,
  required final web.MIDIOutput output,
}) extends MidiOutputConnection {
  bool _isClosed = false;

  @override
  bool get isClosed => _isClosed;

  @override
  void sendRaw(Uint8List bytes) {
    if (_isClosed) {
      throw StateError('Cannot send on a closed MidiOutputConnection.');
    }
    if (bytes.isEmpty) return;
    final jsArray = [for (final b in bytes) b.toJS].toJS;
    output.send(jsArray);
  }

  @override
  Future<void> close() async {
    if (_isClosed) return;
    _isClosed = true;
    await output.close().toDart;
  }
}
