@DefaultAsset('package:hum_midi/src/midi_bindings.dart')
library;

import 'dart:ffi';

import 'package:ffi/ffi.dart';

typedef WakeupCallbackNative = Void Function();

final class HumMidiPortList extends Struct {
  external Pointer<Pointer<Utf8>> names;

  @Size()
  external int count;

  external Pointer<Utf8> error;
}

final class HumMidiOpenResult extends Struct {
  external Pointer<Void> handle;

  external Pointer<Utf8> error;
}

final class HumMidiPacket extends Struct {
  @Uint64()
  external int timestampUs;

  external Pointer<Uint8> data;

  @Size()
  external int len;
}

@Native<HumMidiPortList Function()>(symbol: 'hum_midi_list_inputs')
external HumMidiPortList humMidiListInputs();

@Native<HumMidiPortList Function()>(symbol: 'hum_midi_list_outputs')
external HumMidiPortList humMidiListOutputs();

@Native<Void Function(HumMidiPortList)>(symbol: 'hum_midi_free_port_list')
external void humMidiFreePortList(HumMidiPortList list);

@Native<
  HumMidiOpenResult Function(
    Size,
    Pointer<Utf8>,
    Pointer<Utf8>,
    Pointer<NativeFunction<WakeupCallbackNative>>,
  )
>(symbol: 'hum_midi_open_input')
external HumMidiOpenResult humMidiOpenInput(
  int portIndex,
  Pointer<Utf8> clientName,
  Pointer<Utf8> portName,
  Pointer<NativeFunction<WakeupCallbackNative>> wakeup,
);

@Native<
  HumMidiOpenResult Function(
    Pointer<Utf8>,
    Pointer<Utf8>,
    Pointer<NativeFunction<WakeupCallbackNative>>,
  )
>(symbol: 'hum_midi_open_virtual_input')
external HumMidiOpenResult humMidiOpenVirtualInput(
  Pointer<Utf8> clientName,
  Pointer<Utf8> portName,
  Pointer<NativeFunction<WakeupCallbackNative>> wakeup,
);

@Native<Int32 Function(Pointer<Void>, Pointer<HumMidiPacket>)>(
  symbol: 'hum_midi_poll_input',
)
external int humMidiPollInput(
  Pointer<Void> handle,
  Pointer<HumMidiPacket> outPacket,
);

@Native<Void Function(Pointer<Uint8>, Size)>(
  symbol: 'hum_midi_free_packet_data',
)
external void humMidiFreePacketData(Pointer<Uint8> data, int len);

@Native<Void Function(Pointer<Void>)>(symbol: 'hum_midi_close_input')
external void humMidiCloseInput(Pointer<Void> handle);

@Native<HumMidiOpenResult Function(Size, Pointer<Utf8>, Pointer<Utf8>)>(
  symbol: 'hum_midi_open_output',
)
external HumMidiOpenResult humMidiOpenOutput(
  int portIndex,
  Pointer<Utf8> clientName,
  Pointer<Utf8> portName,
);

@Native<HumMidiOpenResult Function(Pointer<Utf8>, Pointer<Utf8>)>(
  symbol: 'hum_midi_open_virtual_output',
)
external HumMidiOpenResult humMidiOpenVirtualOutput(
  Pointer<Utf8> clientName,
  Pointer<Utf8> portName,
);

@Native<
  Int32 Function(Pointer<Void>, Pointer<Uint8>, Size, Pointer<Pointer<Utf8>>)
>(symbol: 'hum_midi_send_output')
external int humMidiSendOutput(
  Pointer<Void> handle,
  Pointer<Uint8> data,
  int len,
  Pointer<Pointer<Utf8>> outError,
);

@Native<Void Function(Pointer<Void>)>(symbol: 'hum_midi_close_output')
external void humMidiCloseOutput(Pointer<Void> handle);

@Native<Void Function(Pointer<Utf8>)>(symbol: 'hum_midi_free_string')
external void humMidiFreeString(Pointer<Utf8> ptr);
