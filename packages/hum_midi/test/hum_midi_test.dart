@TestOn('vm')
library;

import 'dart:async';
import 'dart:io' show File, Platform;

import 'package:hum/hum.dart';
import 'package:hum/io.dart';
import 'package:hum_midi/hum_midi.dart';
import 'package:test/test.dart';

void main() {
  final hasMidiBackend =
      !Platform.isLinux || File('/dev/snd/seq').existsSync();
  final midiSkip = hasMidiBackend
      ? false
      : 'No ALSA sequencer device (/dev/snd/seq) on this Linux host';

  test(
    'lists MIDI inputs and outputs without error',
    () async {
      final inputs = await HumMidi.listInputs();
      final outputs = await HumMidi.listOutputs();
      expect(inputs, isA<List<MidiPort>>());
      expect(outputs, isA<List<MidiPort>>());
    },
    skip: midiSkip,
  );

  test(
    'virtual port loopback delivers timestamped MIDI messages to Dart and Hum',
    () async {
      const portName = 'hum_midi_loopback_test';
      final virtualIn = await HumMidi.openVirtualInput(portName);

      // Give CoreMIDI / ALSA a brief moment to advertise the virtual endpoint.
      MidiPort? targetOut;
      for (int attempt = 0; attempt < 20; attempt++) {
        final outs = await HumMidi.listOutputs();
        for (final p in outs) {
          if (p.name.contains(portName)) {
            targetOut = p;
            break;
          }
        }
        if (targetOut != null) break;
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
      expect(
        targetOut,
        isNotNull,
        reason: 'Virtual input "$portName" should appear as a MIDI output port',
      );

      final output = await HumMidi.openOutput(targetOut!);

      final host = await IsolateAudioHost.spawn(
        context: const ProcessContext(sampleRate: 48000, vectorSize: 64),
      );
      final midiNode = MidiReceiver();
      expect(
        host.setGraph(
          root: Out(channels: [midiNode.frequency, midiNode.gate]),
        ),
        isEmpty,
      );
      final channel = midiNode.events(host)!;

      final receivedEvents = <MidiInputEvent>[];
      final receivedMessages = <MidiMessage>[];
      final done = Completer<void>();

      final eventSub = virtualIn.events.listen(receivedEvents.add);
      final msgSub = virtualIn.messages.listen((msg) {
        receivedMessages.add(msg);
        channel.send(msg);
        if (receivedMessages.length >= 3 && !done.isCompleted) {
          done.complete();
        }
      });

      try {
        output.send(const NoteOn(note: 69, velocity: 110, channel: 1));
        output.send(
          const ControlChange(
            controller: ControlChange.modWheel,
            value: 64,
            channel: 1,
          ),
        );
        output.send(const PitchBend(value: 0, channel: 1));

        await done.future.timeout(const Duration(seconds: 3));

        expect(receivedEvents.length, greaterThanOrEqualTo(3));
        expect(
          receivedMessages.take(3).toList(),
          equals(const [
            NoteOn(note: 69, velocity: 110, channel: 1),
            ControlChange(
              controller: ControlChange.modWheel,
              value: 64,
              channel: 1,
            ),
            PitchBend(value: 0, channel: 1),
          ]),
        );

        // Verify the NoteOn reached Hum's MidiReceiver across the isolate.
        final blocks = await host.renderBlocks(1);
        expect(blocks[0][0], closeTo(440.0, 1e-2));
        expect(blocks[1][0], equals(1.0));
      } finally {
        await msgSub.cancel();
        await eventSub.cancel();
        await output.close();
        await virtualIn.close();
        await host.dispose();
      }
    },
    skip: !(Platform.isMacOS || Platform.isLinux)
        ? 'Virtual MIDI ports are only supported on macOS and Linux'
        : midiSkip,
  );
}
