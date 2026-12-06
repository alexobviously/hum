import 'dart:async';
import 'dart:ffi';
import 'dart:io' show Platform;
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:hum/hum.dart';

import 'midi_bindings.dart';
import 'midi_types.dart';

void _guardPlatform() {
  if (Platform.isAndroid) {
    throw UnsupportedError(
      'Android MIDI is not yet supported by hum_midi '
      '(midir supports macOS, Linux, Windows, and iOS).',
    );
  }
}

List<MidiPort> _readPortList(HumMidiPortList list, String prefix) {
  try {
    if (list.error != nullptr) {
      throw MidiException(list.error.toDartString());
    }

    return [
      for (int i = 0; i < list.count; i++)
        MidiPort(
          id: '$prefix:$i',
          name: list.names[i] == nullptr
              ? '$prefix $i'
              : list.names[i].toDartString(),
          index: i,
        ),
    ];
  } finally {
    humMidiFreePortList(list);
  }
}

Future<List<MidiPort>> listInputsImpl() async {
  _guardPlatform();
  return _readPortList(humMidiListInputs(), 'in');
}

Future<List<MidiPort>> listOutputsImpl() async {
  _guardPlatform();
  return _readPortList(humMidiListOutputs(), 'out');
}

Future<MidiInputConnection> openInputImpl(
  MidiPort port, {
  String clientName = 'hum_midi',
  String portName = 'hum_midi_in',
}) async {
  _guardPlatform();
  final index = port.index;
  if (index == null) {
    throw MidiException('MidiPort "${port.name}" has no native port index.');
  }

  final conn = _NativeMidiInputConnection(port: port);
  final clientPtr = clientName.toNativeUtf8();
  final portPtr = portName.toNativeUtf8();
  try {
    final res = humMidiOpenInput(
      index,
      clientPtr,
      portPtr,
      conn._wakeup.nativeFunction,
    );
    if (res.error != nullptr) {
      final msg = res.error.toDartString();
      humMidiFreeString(res.error);
      await conn._abort();
      throw MidiException(msg);
    }
    conn._attach(res.handle);
    return conn;
  } finally {
    malloc.free(clientPtr);
    malloc.free(portPtr);
  }
}

Future<MidiInputConnection> openVirtualInputImpl(
  String portName, {
  String clientName = 'hum_midi',
}) async {
  _guardPlatform();
  final port = MidiPort(id: 'virtual-in:$portName', name: portName);
  final conn = _NativeMidiInputConnection(port: port);
  final clientPtr = clientName.toNativeUtf8();
  final portPtr = portName.toNativeUtf8();
  try {
    final res = humMidiOpenVirtualInput(
      clientPtr,
      portPtr,
      conn._wakeup.nativeFunction,
    );

    if (res.error != nullptr) {
      final msg = res.error.toDartString();
      humMidiFreeString(res.error);
      await conn._abort();
      throw MidiException(msg);
    }

    conn._attach(res.handle);
    return conn;
  } finally {
    malloc.free(clientPtr);
    malloc.free(portPtr);
  }
}

Future<MidiOutputConnection> openOutputImpl(
  MidiPort port, {
  String clientName = 'hum_midi',
  String portName = 'hum_midi_out',
}) async {
  _guardPlatform();
  final index = port.index;
  if (index == null) {
    throw MidiException('MidiPort "${port.name}" has no native port index.');
  }

  final clientPtr = clientName.toNativeUtf8();
  final portPtr = portName.toNativeUtf8();
  try {
    final res = humMidiOpenOutput(index, clientPtr, portPtr);
    if (res.error != nullptr) {
      final msg = res.error.toDartString();
      humMidiFreeString(res.error);
      throw MidiException(msg);
    }

    return _NativeMidiOutputConnection(port: port, handle: res.handle);
  } finally {
    malloc.free(clientPtr);
    malloc.free(portPtr);
  }
}

Future<MidiOutputConnection> openVirtualOutputImpl(
  String portName, {
  String clientName = 'hum_midi',
}) async {
  _guardPlatform();
  final port = MidiPort(id: 'virtual-out:$portName', name: portName);
  final clientPtr = clientName.toNativeUtf8();
  final portPtr = portName.toNativeUtf8();
  try {
    final res = humMidiOpenVirtualOutput(clientPtr, portPtr);
    if (res.error != nullptr) {
      final msg = res.error.toDartString();
      humMidiFreeString(res.error);
      throw MidiException(msg);
    }

    return _NativeMidiOutputConnection(port: port, handle: res.handle);
  } finally {
    malloc.free(clientPtr);
    malloc.free(portPtr);
  }
}

class _NativeMidiInputConnection extends MidiInputConnection {
  _NativeMidiInputConnection({required this.port}) {
    _wakeup = NativeCallable<WakeupCallbackNative>.listener(_drainQueue);
  }

  @override
  final MidiPort port;

  final StreamController<MidiInputEvent> _controller =
      StreamController<MidiInputEvent>.broadcast();
  final Pointer<HumMidiPacket> _packetBuf = calloc<HumMidiPacket>();

  // Rust side can call back into dart side, we live in the future.
  late final NativeCallable<WakeupCallbackNative> _wakeup;

  Pointer<Void> _handle = nullptr;
  bool _isClosed = false;

  void _attach(Pointer<Void> handle) {
    _handle = handle;
    // Drain any packets that arrived between connect() and _attach().
    _drainQueue();
  }

  Future<void> _abort() async {
    _isClosed = true;
    _wakeup.close();
    calloc.free(_packetBuf);
    await _controller.close();
  }

  void _drainQueue() {
    if (_isClosed || _handle == nullptr) return;

    while (humMidiPollInput(_handle, _packetBuf) == 1) {
      final pkt = _packetBuf.ref;
      final ts = pkt.timestampUs;
      final len = pkt.len;
      final dataPtr = pkt.data;
      final Uint8List rawBytes;

      if (dataPtr != nullptr && len > 0) {
        rawBytes = Uint8List.fromList(dataPtr.asTypedList(len));
        humMidiFreePacketData(dataPtr, len);
      } else {
        rawBytes = Uint8List(0);
      }

      if (!_isClosed && _controller.hasListener) {
        _controller.add(
          MidiInputEvent(
            timestampMicros: ts,
            rawBytes: rawBytes,
            message: MidiMessage.parse(rawBytes),
          ),
        );
      }
    }
  }

  @override
  Stream<MidiInputEvent> get events => _controller.stream;

  @override
  bool get isClosed => _isClosed;

  @override
  Future<void> close() async {
    if (_isClosed) return;
    _isClosed = true;
    // Close midir connection first so OS MIDI callbacks stop before closing
    // the NativeCallable listener.
    if (_handle != nullptr) {
      humMidiCloseInput(_handle);
      _handle = nullptr;
    }
    _wakeup.close();
    calloc.free(_packetBuf);
    await _controller.close();
  }
}

class _NativeMidiOutputConnection({
  @override required final MidiPort port,
  required var Pointer<Void> handle,
}) extends MidiOutputConnection {
  bool _isClosed = false;

  @override
  bool get isClosed => _isClosed;

  @override
  void sendRaw(Uint8List bytes) {
    if (_isClosed || handle == nullptr) {
      throw StateError('Cannot send on a closed MidiOutputConnection.');
    }
    if (bytes.isEmpty) return;

    final dataPtr = malloc<Uint8>(bytes.length);
    final errOut = calloc<Pointer<Utf8>>();

    try {
      dataPtr.asTypedList(bytes.length).setAll(0, bytes);
      final rc = humMidiSendOutput(handle, dataPtr, bytes.length, errOut);
      if (rc != 0) {
        final errPtr = errOut.value;
        final msg = errPtr != nullptr
            ? errPtr.toDartString()
            : 'Failed to send MIDI message';
        if (errPtr != nullptr) humMidiFreeString(errPtr);
        throw MidiException(msg);
      }
    } finally {
      malloc.free(dataPtr);
      calloc.free(errOut);
    }
  }

  @override
  Future<void> close() async {
    if (_isClosed) return;
    _isClosed = true;
    if (handle != nullptr) {
      humMidiCloseOutput(handle);
      handle = nullptr;
    }
  }
}
