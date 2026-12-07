import 'dart:async';
import 'dart:typed_data';

import 'package:hum/hum.dart';
import 'package:hum/io.dart';
import 'package:test/test.dart';

class const _NoticeOutput({
  final int hardwareBufferFrames = 128,
  final List<AudioStreamNoticeKind> startupNotices = const [],
  final List<AudioStreamNoticeKind> firstWriteNotices = const [],
}) extends AudioOutput {
  @override
  int get numChannels => 1;

  @override
  int get vectorSize => 64;
  @override
  bool get isIsolateSendable => true;

  @override
  AudioOutputDriver createDriver() => _NoticeOutputDriver(
    numChannels: numChannels,
    vectorSize: vectorSize,
    reportedHardwareBufferFrames: hardwareBufferFrames,
    pendingStartup: List.of(startupNotices),
    pendingWrite: List.of(firstWriteNotices),
  );
}

class _NoticeOutputDriver({
  @override required final int numChannels,
  @override required final int vectorSize,
  required final int reportedHardwareBufferFrames,
  required final List<AudioStreamNoticeKind> pendingStartup,
  required final List<AudioStreamNoticeKind> pendingWrite,
}) extends AudioOutputDriver {
  final List<AudioStreamNoticeKind> _queued = [];
  bool _started = false;
  bool _wrote = false;

  @override
  void start(ProcessContext context) {
    _started = true;
    _queued.addAll(pendingStartup);
  }

  @override
  int? get hardwareBufferSizeFrames =>
      _started ? reportedHardwareBufferFrames : null;

  @override
  Iterable<AudioStreamNoticeKind> takeStreamNotices() {
    if (_queued.isEmpty) return const [];
    final copy = List<AudioStreamNoticeKind>.of(_queued);
    _queued.clear();
    return copy;
  }

  @override
  void write(List<Float32List> channels) {
    if (!_wrote) {
      _wrote = true;
      _queued.addAll(pendingWrite);
    }
  }

  @override
  Future<void> close({bool waitForExit = true}) async {
    _started = false;
  }
}

class const _NoticeInput({
  final int hardwareBufferFrames = 256,
  final List<AudioStreamNoticeKind> firstReadNotices = const [],
}) extends AudioInput {
  @override
  int get numChannels => 1;

  @override
  int get vectorSize => 64;
  @override
  bool get isIsolateSendable => true;

  @override
  AudioInputDriver createDriver() => _NoticeInputDriver(
    numChannels: numChannels,
    vectorSize: vectorSize,
    reportedHardwareBufferFrames: hardwareBufferFrames,
    pendingRead: List.of(firstReadNotices),
  );
}

class _NoticeInputDriver({
  @override required final int numChannels,
  @override required final int vectorSize,
  required final int reportedHardwareBufferFrames,
  required final List<AudioStreamNoticeKind> pendingRead,
}) extends AudioInputDriver {
  final List<AudioStreamNoticeKind> _queued = [];
  bool _started = false;
  bool _read = false;

  @override
  void start(ProcessContext context) {
    _started = true;
  }

  @override
  int? get hardwareBufferSizeFrames =>
      _started ? reportedHardwareBufferFrames : null;

  @override
  Iterable<AudioStreamNoticeKind> takeStreamNotices() {
    if (_queued.isEmpty) return const [];
    final copy = List<AudioStreamNoticeKind>.of(_queued);
    _queued.clear();
    return copy;
  }

  @override
  void read(List<Float32List> channels) {
    for (final ch in channels) {
      ch.fillRange(0, vectorSize, 0.0);
    }
    if (!_read) {
      _read = true;
      _queued.addAll(pendingRead);
    }
  }

  @override
  Future<void> close({bool waitForExit = true}) async {
    _started = false;
  }
}

void main() {
  const context = ProcessContext(sampleRate: 48000, vectorSize: 64);

  Future<void> verifyHost(AudioHost host) async {
    host.setGraph(
      root: Out.mono(SineOscillator(frequency: const .value(440)).outlet),
    );
    expect(host.outputHardwareBufferSizeFrames, isNull);
    expect(host.inputHardwareBufferSizeFrames, isNull);

    final received = <AudioStreamNotice>[];
    final allReceived = Completer<void>();
    final sub = host.streamNotices.listen((notice) {
      received.add(notice);
      if (received.length >= 3 && !allReceived.isCompleted) {
        allReceived.complete();
      }
    });
    addTearDown(sub.cancel);

    await host.startPlayback(
      output: const _NoticeOutput(
        hardwareBufferFrames: 128,
        startupNotices: [.realtimeDenied],
        firstWriteNotices: [.deviceChanged],
      ),
      input: const _NoticeInput(
        hardwareBufferFrames: 256,
        firstReadNotices: [.deviceChanged],
      ),
    );

    expect(host.outputHardwareBufferSizeFrames, equals(128));
    expect(host.inputHardwareBufferSizeFrames, equals(256));

    await allReceived.future.timeout(const Duration(seconds: 2));
    expect(
      received,
      containsAll([
        const AudioStreamNotice(direction: .output, kind: .realtimeDenied),
        const AudioStreamNotice(direction: .output, kind: .deviceChanged),
        const AudioStreamNotice(direction: .input, kind: .deviceChanged),
      ]),
    );

    await host.stopPlayback();
    expect(host.outputHardwareBufferSizeFrames, isNull);
    expect(host.inputHardwareBufferSizeFrames, isNull);
  }

  test(
    'SyncAudioHost surfaces hardwareBufferSizeFrames and streamNotices',
    () async {
      final host = SyncAudioHost(context: context);
      addTearDown(host.dispose);
      await verifyHost(host);
    },
  );

  test(
    'IsolateAudioHost surfaces hardwareBufferSizeFrames and streamNotices',
    () async {
      final host = await IsolateAudioHost.spawn(context: context);
      addTearDown(host.dispose);
      await verifyHost(host);
    },
  );
}
