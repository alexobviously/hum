import 'dart:typed_data';

import 'package:hum/hum.dart';

/// Describes an available hardware or virtual MIDI port.
class const MidiPort({
  required final String id,
  required final String name,
  final int? index,
}) {
  @override
  bool operator ==(Object other) =>
      other is MidiPort &&
      other.id == id &&
      other.name == name &&
      other.index == index;

  @override
  int get hashCode => Object.hash(MidiPort, id, name, index);

  @override
  String toString() => 'MidiPort(id: $id, name: $name)';
}

/// A single timestamped packet received from a [MidiInputConnection].
class const MidiInputEvent({
  /// Platform monotonic timestamp in microseconds.
  required final int timestampMicros,

  /// Raw MIDI 1.0 wire bytes as delivered by the OS or browser.
  required final Uint8List rawBytes,

  /// Parsed [MidiMessage], or `null` if [rawBytes] was empty or truncated.
  required final MidiMessage? message,
}) {
  @override
  String toString() =>
      'MidiInputEvent(ts: $timestampMicros us, message: $message)';
}

/// An open MIDI input connection streaming incoming events from a hardware or
/// virtual MIDI port.
abstract class MidiInputConnection {
  /// The port this connection is bound to.
  MidiPort get port;

  /// Broadcast stream of raw timestamped [MidiInputEvent]s.
  ///
  /// You probably want to use [messages] instead most of the time.
  Stream<MidiInputEvent> get events;

  /// Convenience stream of parsed [MidiMessage]s derived from [events].
  ///
  /// Plugs directly into `hum`'s [EventChannel<MidiMessage>]:
  /// ```dart
  /// input.messages.listen(midiChannel.send);
  /// ```
  Stream<MidiMessage> get messages =>
      events.map((e) => e.message).where((m) => m != null).cast<MidiMessage>();

  /// Whether this connection has been closed.
  bool get isClosed;

  /// Closes the underlying OS/browser MIDI port and completes [events].
  Future<void> close();
}

/// An open MIDI output connection for sending messages to a hardware or virtual
/// MIDI port.
abstract class MidiOutputConnection {
  /// The port this connection is bound to.
  MidiPort get port;

  /// Whether this connection has been closed.
  bool get isClosed;

  /// Encodes and sends [message] to the connected MIDI port.
  void send(MidiMessage message) => sendRaw(message.toBytes());

  /// Sends raw MIDI 1.0 wire [bytes] to the connected MIDI port.
  void sendRaw(Uint8List bytes);

  /// Closes the underlying OS/browser MIDI port.
  Future<void> close();
}

/// Exception thrown when a MIDI port cannot be enumerated, opened, or written.
class const MidiException(final String message) implements Exception {
  @override
  String toString() => 'MidiException: $message';
}
