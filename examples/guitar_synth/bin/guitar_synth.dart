import 'dart:async';
import 'dart:io' show exit, stderr, stdin, stdout;

import 'package:args/args.dart';
import 'package:guitar_synth/src/cli_args.dart';
import 'package:guitar_synth/src/device_picker.dart';
import 'package:guitar_synth/src/guitar_synth_keys.dart';
import 'package:guitar_synth/src/guitar_synth_patch.dart';
import 'package:guitar_synth/src/guitar_synth_ui.dart';
import 'package:hum/hum.dart';
import 'package:hum/io.dart';
import 'package:hum_cpal/hum_cpal.dart';

Future<void> main(List<String> args) async {
  final parser = buildGuitarSynthArgParser();
  final ArgResults parsed;
  try {
    parsed = parser.parse(args);
  } on FormatException catch (e) {
    stderr.writeln('${e.message}\n');
    stderr.writeln(parser.usage);
    exit(64);
  }

  if (parsed.flag('help')) {
    stdout.writeln('Hum Guitar Chord Synth (CPAL full-duplex)');
    stdout.writeln(parser.usage);
    exit(0);
  }

  final snapshot = CpalHostSnapshot.probe();
  if (parsed.flag('devices')) {
    printDevices(snapshot);
    exit(0);
  }

  final bufferFrames = (int.tryParse(parsed.option('buffer') ?? '') ?? 2048)
      .clamp(128, 8192);
  final requestedInId = parsed.option('input');
  final requestedOutId = parsed.option('output');

  final outDevice = requestedOutId != null
      ? findDeviceById(snapshot, requestedOutId)
      : snapshot.defaultOutputDevice;
  if (outDevice == null || outDevice.defaultOutput == null) {
    stderr.writeln('No usable cpal output device found.');
    exit(1);
  }

  final inputDevices = [
    for (final d in snapshot.devices)
      if (d.defaultInput != null) d,
  ];
  if (inputDevices.isEmpty) {
    stderr.writeln('No usable cpal input device found.');
    exit(1);
  }

  final oldLineMode = stdin.lineMode;
  final oldEchoMode = stdin.echoMode;
  final inputStream = stdin.asBroadcastStream();
  bool enteredTerminal = false;

  void enterTerminal() {
    if (enteredTerminal) return;
    stdin.lineMode = false;
    stdin.echoMode = false;
    stdout.write('\x1b[?1049h\x1b[?25l');
    enteredTerminal = true;
  }

  void leaveTerminal() {
    if (!enteredTerminal) return;
    stdin.lineMode = oldLineMode;
    stdin.echoMode = oldEchoMode;
    stdout.write('\x1b[?25h\x1b[?1049l');
    enteredTerminal = false;
  }

  CpalDeviceInfo? inDevice;
  if (requestedInId != null) {
    inDevice = findDeviceById(snapshot, requestedInId);
  } else if (stdin.hasTerminal && inputDevices.length > 1) {
    enterTerminal();
    inDevice = await pickInputDevice(inputDevices, input: inputStream);
    if (inDevice == null) {
      leaveTerminal();
      exit(0);
    }
  } else {
    inDevice = snapshot.defaultInputDevice ?? inputDevices.first;
  }

  if (inDevice == null || inDevice.defaultInput == null) {
    leaveTerminal();
    stderr.writeln('Input device not found or has no input config.');
    exit(1);
  }

  final inCfg = inDevice.defaultInput!;
  final outCfg = outDevice.defaultOutput!;
  if (inCfg.sampleRate != outCfg.sampleRate) {
    leaveTerminal();
    stderr.writeln(
      'Input sample rate (${inCfg.sampleRate} Hz) does not match output sample '
      'rate (${outCfg.sampleRate} Hz). Pick matching devices with --input / --output.',
    );
    exit(1);
  }

  const vectorSize = 64;
  final context = ProcessContext(
    sampleRate: outCfg.sampleRate,
    vectorSize: vectorSize,
  );

  final host = await IsolateAudioHost.spawn(context: context);
  final patch = GuitarSynthPatch(
    inputChannels: inCfg.channels,
    outputChannels: outCfg.channels,
  );

  PitchReading? lastPitch;
  OnsetReading? lastOnset;
  DateTime? lastOnsetAt;
  VoiceBankReading? lastVoices;
  MeterReading? lastMeter;
  EngineStats? lastStats;

  StreamSubscription<PitchReading>? pitchSub;
  StreamSubscription<OnsetReading>? onsetSub;
  StreamSubscription<VoiceBankReading>? voiceSub;
  StreamSubscription<MeterReading>? meterSub;

  void rebuildGraph() {
    final built = patch.buildGraph();
    final diagnostics = host.setGraph(
      root: built.root,
      taps: [built.pitch, built.onset],
    );
    if (diagnostics.isNotEmpty) {
      leaveTerminal();
      stderr.writeln('Graph validation failed: $diagnostics');
      exit(1);
    }

    unawaited(pitchSub?.cancel());
    unawaited(onsetSub?.cancel());
    unawaited(voiceSub?.cancel());
    unawaited(meterSub?.cancel());

    pitchSub = host.telemetryOf(built.pitch)?.stream.listen((r) {
      if (r.hasPitch) lastPitch = r;
    });
    onsetSub = host.telemetryOf(built.onset)?.stream.listen((r) {
      lastOnset = r;
      lastOnsetAt = DateTime.now();
    });
    voiceSub = host.telemetryOf(built.voiceBank)?.stream.listen((r) {
      lastVoices = r;
    });
    meterSub = host.telemetryOf(built.meter)?.stream.listen((r) {
      lastMeter = r;
    });
  }

  rebuildGraph();

  final statsSub = host.stats.listen((s) => lastStats = s);
  final errorSub = host.playbackErrors.listen((e) {
    leaveTerminal();
    stderr.writeln('Audio stream error: ${e.error}');
  });

  final cpalIn = CpalAudioInput(
    numChannels: inCfg.channels,
    vectorSize: vectorSize,
    deviceId: inDevice.id,
    bufferFrames: bufferFrames,
  );
  final cpalOut = CpalAudioOutput(
    numChannels: outCfg.channels,
    vectorSize: vectorSize,
    deviceId: outDevice.id,
    bufferFrames: bufferFrames,
  );

  await host.startPlayback(output: cpalOut, input: cpalIn);
  enterTerminal();

  final completer = Completer<void>();

  void render() => stdout.write(
    renderGuitarSynth(
      patch: patch,
      inputDeviceName: inDevice!.name,
      outputDeviceName: outDevice.name,
      sampleRate: outCfg.sampleRate,
      inputChannels: inCfg.channels,
      lastPitch: lastPitch,
      lastOnset: lastOnset,
      lastOnsetAt: lastOnsetAt,
      lastVoices: lastVoices,
      lastMeter: lastMeter,
      lastStats: lastStats,
    ),
  );

  void handleInput(List<int> bytes) {
    if (completer.isCompleted) return;
    switch (handleGuitarSynthKey(bytes, patch, inputChannels: inCfg.channels)) {
      case .quit:
        completer.complete();
      case .rebuild:
        rebuildGraph();
        render();
      case .none:
        break;
    }
  }

  render();
  final keySub = inputStream.listen(handleInput);
  final timer = Timer.periodic(
    const Duration(milliseconds: 50),
    (_) => render(),
  );

  try {
    await completer.future;
  } finally {
    timer.cancel();
    leaveTerminal();
    await keySub.cancel();
    await pitchSub?.cancel();
    await onsetSub?.cancel();
    await voiceSub?.cancel();
    await meterSub?.cancel();
    await statsSub.cancel();
    await errorSub.cancel();
    await host.stopPlayback();
    await host.dispose();
    stdout.writeln('Bye!');
    exit(0);
  }
}
