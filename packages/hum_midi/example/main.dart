import 'dart:async';
import 'dart:io'
    show Platform, Process, ProcessSignal, exit, stderr, stdin, stdout;

import 'package:hum/hum.dart';
import 'package:hum/io.dart';
import 'package:hum_midi/hum_midi.dart';

/// Interactive monophonic legato MIDI synth CLI example.
///
/// Run from `packages/hum_midi`:
///   dart run example/mono_synth.dart
Future<void> main() async {
  final inputs = await HumMidi.listInputs();
  if (inputs.isEmpty) {
    stdout.writeln(
      'No MIDI input devices found. Connect a MIDI controller and try again.',
    );
    exit(0);
  }

  stdout.writeln('Available MIDI input devices:');
  for (int i = 0; i < inputs.length; i++) {
    stdout.writeln('  [$i] ${inputs[i].name}');
  }

  final selected = _promptDevice(inputs);
  if (selected == null) {
    stdout.writeln('Cancelled.');
    exit(0);
  }

  const sr = 44100;
  const vs = 64;
  final output = await _resolveOutput(sampleRate: sr, vectorSize: vs);
  if (output == null) {
    stderr.writeln(
      'No supported audio player found on PATH (checked "play" [SoX] and "ffplay").\n'
      'Install sox or ffmpeg to hear audio output.',
    );
    exit(1);
  }

  final midiConn = await HumMidi.openInput(selected);
  final host = await IsolateAudioHost.spawn(
    context: const ProcessContext(sampleRate: sr, vectorSize: vs),
  );

  // TODO: polyphony once we have voicebank in hum core

  // Monophonic legato synth voice:
  //   - retrigger: false -> overlapping notes slur without re-attacking
  //   - CC 1 (mod wheel) -> opens the low-pass filter cutoff
  final midi = MidiReceiver(
    notePriority: .last,
    retrigger: false,
    bendSemitones: 2.0,
    ccs: const [ControlChange.modWheel],
  );

  final pitch = midi.frequency;
  final mainOsc = SawtoothOscillator(frequency: .signal(pitch)).outlet;
  final subOsc = SineOscillator(
    frequency: .signal(pitch.mult(0.5).outlet),
  ).outlet.mult(0.45).outlet;

  final rawVoice = (mainOsc + subOsc).clip(1.0);

  // Filter cutoff: 400 Hz base up to 4400 Hz from mod wheel (CC 1).
  final modWheel = midi.cc(ControlChange.modWheel);
  final cutoff = modWheel
      .mapRange(400.0, 4400.0, inLow: 0.0, inHigh: 1.0)
      .outlet;

  final filter = SvfFilter(
    input: rawVoice,
    cutoff: .signal(cutoff),
    resonance: const .value(1.8),
  );

  final env = Adsr(
    gate: midi.gate,
    attack: const .value(0.01),
    decay: const .value(0.18),
    sustain: const .value(0.65),
    release: const .value(0.25),
    curve: .exponential,
  );

  // Scale amplitude by envelope and note velocity.
  final amp = Mult.mono(
    input: env.outlet,
    value: .signal(midi.velocity),
  ).outlet;

  final voiced = Mult.mono(
    input: filter.lowpass,
    value: .signal(amp),
  ).outlet.mult(0.4).outlet;

  final reverb = Freeverb.mono(input: voiced, roomSize: const .value(0.55));
  final diagnostics = host.setGraph(root: Out(channels: reverb.outlets));
  if (diagnostics.isNotEmpty) {
    for (final d in diagnostics) {
      stderr.writeln(d);
    }
    await midiConn.close();
    await host.dispose();
    exit(1);
  }

  final midiChannel = midi.events(host)!;
  await host.startPlayback(output: output);

  final backend = output.executable == 'play' ? 'sox' : output.executable;
  stdout.writeln('');
  stdout.writeln(
    'Listening on "${selected.name}" [$backend] — Ctrl+C to quit.',
  );
  stdout.writeln(
    '------------------------------------------------------------',
  );

  final sub = midiConn.events.listen((event) {
    final msg = event.message;
    if (msg != null) {
      midiChannel.send(msg);
      stdout.writeln('[${event.timestampMicros} us] $msg');
    } else {
      stdout.writeln('[${event.timestampMicros} us] raw: ${event.rawBytes}');
    }
  });

  final done = Completer<void>();
  final sigSub = ProcessSignal.sigint.watch().listen((_) {
    if (!done.isCompleted) done.complete();
  });

  try {
    await done.future;
  } finally {
    stdout.writeln('\nShutting down...');
    await sigSub.cancel();
    await sub.cancel();
    await midiConn.close();
    await host.stopPlayback();
    await host.dispose();
  }
}

MidiPort? _promptDevice(List<MidiPort> ports) {
  while (true) {
    stdout.write('Select device [0-${ports.length - 1}] (default 0): ');
    final line = stdin.readLineSync();
    if (line == null) return null;
    final trimmed = line.trim();
    if (trimmed.isEmpty) return ports.first;
    final idx = int.tryParse(trimmed);
    if (idx != null && idx >= 0 && idx < ports.length) {
      return ports[idx];
    }
    stdout.writeln('Invalid selection "$trimmed".');
  }
}

Future<PipedAudioOutput?> _resolveOutput({
  required int sampleRate,
  required int vectorSize,
}) async {
  if (await _hasExecutable('play')) {
    return PipedAudioOutput.sox(
      numChannels: 2,
      vectorSize: vectorSize,
      sampleRate: sampleRate,
    );
  }
  if (await _hasExecutable('ffplay')) {
    return PipedAudioOutput.ffplay(
      numChannels: 2,
      vectorSize: vectorSize,
      sampleRate: sampleRate,
    );
  }
  return null;
}

Future<bool> _hasExecutable(String executable) async {
  try {
    final cmd = Platform.isWindows ? 'where' : 'which';
    final result = await Process.run(cmd, [executable]);
    return result.exitCode == 0;
  } catch (_) {
    return false;
  }
}
