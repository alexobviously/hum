import 'package:hum/hum.dart';

/// An interface for [AudioProcessor]s that accept discrete, asynchronous
/// events pushed from the host / UI isolate (e.g. MIDI messages, one-shot
/// triggers, transport or recording commands).
///
/// Events are delivered on the audio thread at block boundaries (before
/// [process] runs), optionally carrying a [sampleOffset] within the upcoming
/// block (`0` for immediate / block-start delivery).
abstract interface class EventReceiver<T extends Object>
    extends AudioProcessor {
  /// Handles a single [event] targeted at this processor.
  ///
  /// [sampleOffset] is the intended frame index within the next audio block
  /// (`0 <= sampleOffset < vectorSize`), defaulting to `0` for immediate
  /// delivery. Processors that don't need sub-block timing may ignore it.
  void onEvent(T event, [int sampleOffset = 0]);
}

/// A mixin for [AudioNode]s whose runtime processor implements
/// [EventReceiver<T>].
///
/// Marks the node's event payload type [T] at compile time so [AudioHost] can
/// expose typed [EventChannel<T>] handles and [AudioHost.sendEvent] calls.
/// Payloads sent across an [IsolateAudioHost] must be isolate-sendable
/// (primitives, immutable value objects, records, typed data).
mixin EventNode<T extends Object, P extends EventReceiver<T>> on AudioNode<P> {
  /// Returns the persistent [EventChannel] for this node on [host], or `null`
  /// if this node is not part of [host]'s currently compiled graph.
  EventChannel<T>? events(AudioHost host) => host.eventsFor<T>(this);

  /// Sends [event] directly to this node on [host], returning `true` if the
  /// node is active in [host]'s current graph and the event was dispatched.
  bool sendEvent(AudioHost host, T event, {int sampleOffset = 0}) =>
      host.sendEvent<T>(this, event, sampleOffset: sampleOffset);
}

/// Callback used internally by [EventChannel] to dispatch an event to a
/// compiled `nodeId` on the owning [AudioHost].
typedef EventDispatchCallback = void Function(
  int nodeId,
  Object event, {
  int sampleOffset,
});

/// A typed host-to-engine event handle owned by an [AudioHost] and keyed by
/// compiled `nodeId`.
///
/// Survives declarative [AudioHost.setGraph] rebuilds as long as `GraphDiff`
/// preserves the underlying `nodeId`, making it ideal for wiring persistent
/// sources such as hardware MIDI streams (`midiStream.listen(channel.send)`).
///
/// Automatically closes when the node is removed from the graph or the host is
/// disposed; calls to [send] after closure are safely ignored.
class EventChannel<T extends Object>({
  required final int nodeId,
  required final EventDispatchCallback dispatch,
}) {
  bool _isClosed = false;

  /// Whether this channel has been closed (because the node was removed from
  /// the graph or the host was disposed).
  bool get isClosed => _isClosed;

  /// Sends [event] to the underlying [EventReceiver] processor.
  ///
  /// [sampleOffset] specifies the target frame within the next audio block
  /// (clamped to `[0, vectorSize - 1]` by the engine). No-op if [isClosed].
  void send(T event, {int sampleOffset = 0}) {
    if (_isClosed) return;
    dispatch(nodeId, event, sampleOffset: sampleOffset);
  }

  void _close() {
    _isClosed = true;
  }
}

/// Host-side registry mapping compiled `nodeId`s to active [EventChannel]s.
///
/// Shared by both [SyncAudioHost] and [IsolateAudioHost].
class EventRegistry(final EventDispatchCallback _dispatch) {
  final Map<int, EventChannel<dynamic>> _channels = {};

  /// Returns (creating if needed) the [EventChannel] for [node] in [snapshot],
  /// or `null` if [node] is not in [snapshot].
  EventChannel<T>? channelFor<T extends Object>(
    GraphSnapshot snapshot,
    EventNode<T, EventReceiver<T>> node,
  ) {
    final nodeId = snapshot.nodeIds[node];
    if (nodeId == null) return null;

    final existing = _channels[nodeId];
    if (existing != null) {
      return existing as EventChannel<T>;
    }

    final channel = EventChannel<T>(nodeId: nodeId, dispatch: _dispatch);
    _channels[nodeId] = channel;
    return channel;
  }

  /// Closes channels for any `nodeId`s removed by [diff].
  ///
  /// Surviving channels remain open and continue targeting their `nodeId`.
  void onGraphDiff(GraphDiff diff) {
    for (final id in diff.removedNodeIds) {
      _channels.remove(id)?._close();
    }
  }

  /// Closes all active event channels and clears the registry.
  void dispose() {
    for (final channel in _channels.values) {
      channel._close();
    }
    _channels.clear();
  }
}
