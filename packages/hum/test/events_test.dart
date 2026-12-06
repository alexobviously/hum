import 'dart:typed_data';

import 'package:hum/hum.dart';
import 'package:hum/io.dart';
import 'package:test/test.dart';

/// Minimal test event payload (sendable across isolates).
class const _TestEvent(final double value);

/// Minimal [EventNode] that outputs its latest event value starting at
/// [sampleOffset] within the block.
class _EventValueNode({final double initialValue = 0.0})
    extends AudioNode<_EventValueProcessor>
    with EventNode<_TestEvent, _EventValueProcessor> {
  @override
  List<Inlet> get inlets => const [];

  @override
  List<Outlet> get outlets => [Outlet(node: this, index: 0)];

  Outlet get outlet => outlets.first;

  @override
  _EventValueProcessor createProcessor() =>
      _EventValueProcessor(initialValue: initialValue);

  @override
  Object get params => initialValue;

  @override
  List<Object?> get fixedProps => const [];

  @override
  List<Object?> get dynamicProps => [initialValue];
}

class _EventValueProcessor({double initialValue = 0.0})
    implements EventReceiver<_TestEvent> {
  double _current = initialValue;
  final List<(int offset, double value)> _pending = [];

  @override
  void update(Object params) {}

  @override
  void onEvent(_TestEvent event, [int sampleOffset = 0]) {
    _pending.add((sampleOffset, event.value));
  }

  @override
  void process(
    ProcessContext context,
    List<Float32List> inputs,
    List<Float32List> outputs,
  ) {
    final out = outputs[0];
    int p = 0;
    for (int i = 0; i < out.length; i++) {
      while (p < _pending.length && _pending[p].$1 <= i) {
        _current = _pending[p].$2;
        p++;
      }
      out[i] = _current;
    }
    _pending.clear();
  }
}

void main() {
  const context = ProcessContext(sampleRate: 48000, vectorSize: 64);

  group('EventReceiver & EventChannel (SyncAudioHost)', () {
    test('delivers events via sendEvent and respects sampleOffset', () {
      final host = SyncAudioHost(context: context);
      final src = _EventValueNode();
      expect(host.setGraph(root: Out.mono(src.outlet)), isEmpty);

      expect(
        host.sendEvent(src, const _TestEvent(0.5), sampleOffset: 10),
        isTrue,
      );
      host.process();

      final out = host.outputs[0];
      for (int i = 0; i < 10; i++) {
        expect(out[i], equals(0.0));
      }
      for (int i = 10; i < 64; i++) {
        expect(out[i], equals(0.5));
      }
    });

    test('clamps out-of-range sampleOffset into [0, vectorSize - 1]', () {
      final host = SyncAudioHost(context: context);
      final src = _EventValueNode();
      host.setGraph(root: Out.mono(src.outlet));

      src.sendEvent(host, const _TestEvent(0.25), sampleOffset: -5);
      src.sendEvent(host, const _TestEvent(0.75), sampleOffset: 999);
      host.process();

      final out = host.outputs[0];
      expect(out[0], equals(0.25));
      expect(out[62], equals(0.25));
      expect(out[63], equals(0.75));
    });

    test('EventChannel survives setGraph rebuilds and closes on removal', () {
      final host = SyncAudioHost(context: context);
      final src1 = _EventValueNode(initialValue: 0.0);
      host.setGraph(root: Out.mono(src1.outlet));

      final channel = src1.events(host)!;
      expect(channel.isClosed, isFalse);

      // Rebuild graph keeping the same node type/position (GraphDiff retains ID).
      final src2 = _EventValueNode(initialValue: 1.0);
      host.setGraph(root: Out.mono(src2.outlet));
      expect(channel.isClosed, isFalse);

      channel.send(const _TestEvent(0.9));
      host.process();
      expect(host.outputs[0][0], closeTo(0.9, 1e-6));

      // Remove node from graph -> channel closes and send becomes a safe no-op.
      final osc = SineOscillator(frequency: const .value(440));
      host.setGraph(root: Out.mono(osc.outlet));
      expect(channel.isClosed, isTrue);
      expect(() => channel.send(const _TestEvent(0.1)), returnsNormally);
    });

    test('returns null/false for nodes not in active graph', () {
      final host = SyncAudioHost(context: context);
      final orphan = _EventValueNode();

      expect(host.eventsFor(orphan), isNull);
      expect(host.sendEvent(orphan, const _TestEvent(1.0)), isFalse);
    });

    test('dispose closes active EventChannels', () async {
      final host = SyncAudioHost(context: context);
      final src = _EventValueNode();
      host.setGraph(root: Out.mono(src.outlet));

      final channel = host.eventsFor(src)!;
      await host.dispose();
      expect(channel.isClosed, isTrue);
    });
  });

  group('EventReceiver & EventChannel (IsolateAudioHost)', () {
    test('delivers events across isolate boundary in FIFO order', () async {
      final host = await IsolateAudioHost.spawn(context: context);
      try {
        final src = _EventValueNode();
        expect(host.setGraph(root: Out.mono(src.outlet)), isEmpty);

        final channel = host.eventsFor(src)!;
        channel.send(const _TestEvent(0.6), sampleOffset: 16);

        final blocks = await host.renderBlocks(1);
        expect(blocks[0][0], equals(0.0));
        expect(blocks[0][15], equals(0.0));
        expect(blocks[0][16], closeTo(0.6, 1e-6));
        expect(blocks[0][63], closeTo(0.6, 1e-6));
      } finally {
        await host.dispose();
      }
    });
  });
}
