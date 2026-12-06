import 'dart:typed_data';

import 'package:hum/hum.dart';
import 'package:hum/io.dart';
import 'package:test/test.dart';

void main() {
  const context = ProcessContext(sampleRate: 48000, vectorSize: 64);

  group('MidiMessage codec', () {
    test('round-trips channel voice messages', () {
      const messages = <MidiMessage>[
        NoteOn(note: 69, velocity: 100, channel: 1),
        NoteOn(note: 60, velocity: 127, channel: 16),
        NoteOff(note: 60, velocity: 64, channel: 3),
        ControlChange(
          controller: ControlChange.modWheel,
          value: 80,
          channel: 2,
        ),
        PitchBend(value: 0, channel: 1),
        PitchBend(value: 8191, channel: 4),
        PitchBend(value: -8192, channel: 5),
        ProgramChange(program: 42, channel: 10),
        ChannelPressure(pressure: 90, channel: 7),
        PolyPressure(note: 64, pressure: 110, channel: 8),
      ];

      for (final msg in messages) {
        final bytes = msg.toBytes();
        final decoded = MidiMessage.parse(bytes);
        expect(decoded, equals(msg), reason: 'Round-trip failed for $msg');
      }
    });

    test('normalizes NoteOn with velocity 0 to NoteOff by default', () {
      const noteOnZero = [0x92, 60, 0]; // ch 3, C4, vel 0
      expect(
        MidiMessage.parse(noteOnZero),
        equals(const NoteOff(note: 60, velocity: 0, channel: 3)),
      );
      expect(
        MidiMessage.parse(noteOnZero, normalizeZeroVelocityNoteOn: false),
        equals(const NoteOn(note: 60, velocity: 0, channel: 3)),
      );
    });

    test('round-trips real-time and SysEx messages', () {
      final messages = <MidiMessage>[
        const MidiClock(),
        const MidiStart(),
        const MidiContinue(),
        const MidiStop(),
        const MidiActiveSensing(),
        const MidiSystemReset(),
        MidiSysEx(Uint8List.fromList([0x7E, 0x7F, 0x06, 0x01])),
      ];

      for (final msg in messages) {
        final bytes = msg.toBytes();
        expect(MidiMessage.parse(bytes), equals(msg));
      }
    });

    test('returns null on empty or truncated messages', () {
      expect(MidiMessage.parse(const []), isNull);
      expect(MidiMessage.parse(const [0x90, 60]), isNull);
      expect(MidiMessage.parse(const [0xC0]), isNull);
      expect(MidiMessage.parse(const [0xE0, 0]), isNull);
    });

    test('helper properties compute expected pitch and normalized values', () {
      const a4 = NoteOn(note: 69, velocity: 127);
      expect(a4.hz, closeTo(440.0, 1e-9));
      expect(a4.pitch.midi, equals(69));
      expect(a4.pitch.name, equals('A4'));
      expect(a4.velocityNorm, equals(1.0));

      expect(const PitchBend(value: 0).normalized, equals(0.0));
      expect(const PitchBend(value: 8191).normalized, equals(1.0));
      expect(const PitchBend(value: -8192).normalized, equals(-1.0));
    });
  });

  group('MidiReceiver (monophonic)', () {
    test('validates parameters and undeclared CCs', () {
      final bad = MidiReceiver(
        voiceCount: 0,
        channel: 17,
        bendSemitones: -1,
        a4: 0,
        ccs: const [200],
      );
      expect(bad.errors.length, equals(5));

      final midi = MidiReceiver(ccs: const [ControlChange.modWheel]);
      expect(midi.errors, isEmpty);
      expect(() => midi.cc(ControlChange.modWheel), returnsNormally);
      expect(() => midi.cc(74), throwsArgumentError);
    });

    test(
      'emits sample-accurate frequency, gate, 1-sample trigger, velocity',
      () {
        final host = SyncAudioHost(context: context);
        final midi = MidiReceiver();
        final out = Out(
          channels: [midi.frequency, midi.gate, midi.trigger, midi.velocity],
        );
        expect(host.setGraph(root: out), isEmpty);

        midi.sendEvent(
          host,
          const NoteOn(note: 69, velocity: 127),
          sampleOffset: 10,
        );
        midi.sendEvent(host, const NoteOff(note: 69), sampleOffset: 40);
        host.process();

        final freq = host.outputs[0];
        final gate = host.outputs[1];
        final trig = host.outputs[2];
        final vel = host.outputs[3];

        // Before offset 10: idle
        expect(gate[9], equals(0.0));
        expect(trig[9], equals(0.0));

        // At offset 10: note on, 1-sample trigger pulse
        expect(freq[10], closeTo(440.0, 1e-4));
        expect(gate[10], equals(1.0));
        expect(trig[10], equals(1.0));
        expect(trig[11], equals(0.0));
        expect(vel[10], closeTo(1.0, 1e-6));

        // At offset 40: note off, velocity and pitch held for release tail
        expect(gate[39], equals(1.0));
        expect(gate[40], equals(0.0));
        expect(freq[40], closeTo(440.0, 1e-4));
        expect(vel[40], closeTo(1.0, 1e-6));
      },
    );

    test('honors note priority stack (last, low, high) and retrigger', () {
      for (final (priority, expectedNote) in const [
        (NotePriority.last, 64),
        (NotePriority.low, 60),
        (NotePriority.high, 67),
      ]) {
        final host = SyncAudioHost(context: context);
        final midi = MidiReceiver(notePriority: priority, retrigger: true);
        host.setGraph(root: Out(channels: [midi.frequency, midi.trigger]));

        midi.sendEvent(host, const NoteOn(note: 60, velocity: 100));
        midi.sendEvent(host, const NoteOn(note: 67, velocity: 100));
        midi.sendEvent(host, const NoteOn(note: 64, velocity: 100));
        host.process();

        expect(
          host.outputs[0][0],
          closeTo(midiToHz(expectedNote), 1e-3),
          reason: 'priority=$priority',
        );
      }

      // Release top note returns to remaining held note (last priority).
      final host = SyncAudioHost(context: context);
      final midi = MidiReceiver(notePriority: .last, retrigger: false);
      host.setGraph(
        root: Out(channels: [midi.frequency, midi.gate, midi.trigger]),
      );

      midi.sendEvent(host, const NoteOn(note: 60, velocity: 100));
      host.process();
      expect(host.outputs[2][0], equals(1.0)); // initial trigger

      midi.sendEvent(host, const NoteOn(note: 64, velocity: 100));
      host.process();
      expect(host.outputs[0][0], closeTo(midiToHz(64), 1e-3));
      expect(host.outputs[2][0], equals(0.0)); // legato, retrigger == false

      midi.sendEvent(host, const NoteOff(note: 64));
      host.process();
      expect(host.outputs[0][0], closeTo(midiToHz(60), 1e-3));
      expect(host.outputs[1][0], equals(1.0)); // C4 still held
    });

    test('applies pitch bend, aftertouch, CC outlets, and channel filter', () {
      final host = SyncAudioHost(context: context);
      final midi = MidiReceiver(
        channel: 2,
        bendSemitones: 2.0,
        ccs: const [ControlChange.modWheel],
      );
      host.setGraph(
        root: Out(
          channels: [
            midi.frequency,
            midi.pitchBend,
            midi.aftertouch,
            midi.cc(ControlChange.modWheel),
          ],
        ),
      );

      // Channel 1 should be ignored.
      midi.sendEvent(host, const NoteOn(note: 69, velocity: 100, channel: 1));
      host.process();
      expect(host.outputs[0][0], closeTo(midiToHz(60), 1e-3)); // default C4

      // Channel 2: A4 + full upward pitch bend (+2 semitones -> B4 = 71).
      midi.sendEvent(host, const NoteOn(note: 69, velocity: 100, channel: 2));
      midi.sendEvent(host, const PitchBend(value: 8191, channel: 2));
      midi.sendEvent(host, const ChannelPressure(pressure: 127, channel: 2));
      midi.sendEvent(
        host,
        const ControlChange(
          controller: ControlChange.modWheel,
          value: 127,
          channel: 2,
        ),
      );
      host.process();

      expect(host.outputs[0][0], closeTo(midiToHz(71), 1e-2));
      expect(host.outputs[1][0], closeTo(1.0, 1e-6));
      expect(host.outputs[2][0], closeTo(1.0, 1e-6));
      expect(host.outputs[3][0], closeTo(1.0, 1e-6));
    });

    test('sustain pedal (CC 64) holds gate until released', () {
      final host = SyncAudioHost(context: context);
      final midi = MidiReceiver();
      host.setGraph(root: Out.mono(midi.gate));

      midi.sendEvent(host, const NoteOn(note: 60, velocity: 100));
      midi.sendEvent(
        host,
        const ControlChange(controller: ControlChange.sustain, value: 127),
      );
      midi.sendEvent(host, const NoteOff(note: 60));
      host.process();
      expect(host.outputs[0][0], equals(1.0)); // sustained

      midi.sendEvent(
        host,
        const ControlChange(controller: ControlChange.sustain, value: 0),
      );
      host.process();
      expect(host.outputs[0][0], equals(0.0)); // released
    });
  });

  group('MidiReceiver (polyphonic)', () {
    test('allocates concurrent notes across voices and steals oldest', () {
      final host = SyncAudioHost(context: context);
      final midi = MidiReceiver.poly(3, stealMode: .oldest);
      host.setGraph(
        root: Out(
          channels: [
            for (final v in midi.voices) ...[v.frequency, v.gate],
          ],
        ),
      );

      // Play C4, E4, G4 triad
      midi.sendEvent(host, const NoteOn(note: 60, velocity: 100));
      midi.sendEvent(host, const NoteOn(note: 64, velocity: 100));
      midi.sendEvent(host, const NoteOn(note: 67, velocity: 100));
      host.process();

      expect(host.outputs[0][0], closeTo(midiToHz(60), 1e-3));
      expect(host.outputs[1][0], equals(1.0));
      expect(host.outputs[2][0], closeTo(midiToHz(64), 1e-3));
      expect(host.outputs[3][0], equals(1.0));
      expect(host.outputs[4][0], closeTo(midiToHz(67), 1e-3));
      expect(host.outputs[5][0], equals(1.0));

      // 4th note (B4 = 71) steals oldest voice (voice 0, C4)
      midi.sendEvent(host, const NoteOn(note: 71, velocity: 100));
      host.process();
      expect(host.outputs[0][0], closeTo(midiToHz(71), 1e-3));
      expect(host.outputs[2][0], closeTo(midiToHz(64), 1e-3));
      expect(host.outputs[4][0], closeTo(midiToHz(67), 1e-3));

      // All Notes Off releases all 3 voices
      midi.sendEvent(
        host,
        const ControlChange(controller: ControlChange.allNotesOff, value: 0),
      );
      host.process();
      expect(host.outputs[1][0], equals(0.0));
      expect(host.outputs[3][0], equals(0.0));
      expect(host.outputs[5][0], equals(0.0));
    });

    test('drives a polyphonic synth across IsolateAudioHost', () async {
      final host = await IsolateAudioHost.spawn(context: context);
      try {
        final midi = MidiReceiver.poly(2);
        final mix = Sum(
          inputs: [
            for (final v in midi.voices)
              Mult.mono(
                input: SineOscillator(frequency: .signal(v.frequency)).outlet,
                value: .signal(v.gate),
              ).outlet,
          ],
        );
        expect(host.setGraph(root: Out.mono(mix.outlet)), isEmpty);

        final channel = midi.events(host)!;
        // Initially silent (gates are 0)
        final silent = await host.renderBlocks(1);
        expect(silent[0].every((s) => s == 0.0), isTrue);

        // Send a two-note chord across the isolate boundary
        channel.send(const NoteOn(note: 60, velocity: 100));
        channel.send(const NoteOn(note: 67, velocity: 100));
        final sounding = await host.renderBlocks(2);
        final peak = sounding[0].fold<double>(
          0.0,
          (m, s) => s.abs() > m ? s.abs() : m,
        );
        expect(peak, greaterThan(0.5));
      } finally {
        await host.dispose();
      }
    });
  });
}
