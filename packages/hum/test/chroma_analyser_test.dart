import 'package:hum/dsl.dart';
import 'package:hum/hum.dart';
import 'package:hum/io.dart';
import 'package:test/test.dart';

ChromaReading _analyseChord(
  List<Note> notes, {
  bool sawtooth = false,
  int sampleRate = 48000,
  int fftSize = 4096,
}) {
  final host = SyncAudioHost(
    context: ProcessContext(sampleRate: sampleRate, vectorSize: 256),
    telemetryInterval: const Duration(milliseconds: 10),
  );

  final voices = <Outlet>[
    for (final note in notes)
      sawtooth
          ? SawtoothOscillator(frequency: .value(note.hz)).outlet
          : SineOscillator(frequency: .value(note.hz)).outlet,
  ];
  final sum = Sum(inputs: voices);
  final scaled = Mult.mono(
    input: sum.outlet,
    value: .value(1.0 / notes.length),
  );
  final analyser = scaled.outlet.chromaAnalyser(
    fftSize: fftSize,
    hopSize: 512,
  );
  expect(host.setGraph(root: Out.mono(analyser.outlet)), isEmpty);

  final channel = analyser.telemetry(host)!;
  for (int i = 0; i < 24; i++) {
    host.process();
  }
  return channel.latest!;
}

void main() {
  group('ChromaAnalyser validation', () {
    test('reports errors for invalid parameters', () {
      final osc = SineOscillator(frequency: const .value(440));
      expect(ChromaAnalyser(inputs: const []).errors, isNotEmpty);
      expect(
        ChromaAnalyser.mono(input: osc.outlet, fftSize: 1000).errors,
        isNotEmpty,
      );
      expect(
        ChromaAnalyser.mono(input: osc.outlet, hopSize: 0).errors,
        isNotEmpty,
      );
      expect(
        ChromaAnalyser.mono(input: osc.outlet, minFrequency: 0).errors,
        isNotEmpty,
      );
      expect(
        ChromaAnalyser.mono(
          input: osc.outlet,
          minFrequency: 500,
          maxFrequency: 200,
        ).errors,
        isNotEmpty,
      );
      expect(
        ChromaAnalyser.mono(input: osc.outlet, a4: 0).errors,
        isNotEmpty,
      );
      expect(
        ChromaAnalyser.mono(input: osc.outlet, minRms: -0.1).errors,
        isNotEmpty,
      );
      expect(ChromaAnalyser.mono(input: osc.outlet).errors, isEmpty);
    });
  });

  group('ChromaAnalyser pitch class folding & chord matching', () {
    test('folds octaves of the same note into the same pitch class', () {
      for (final name in ['A2', 'A3', 'A4', 'A5']) {
        final reading = _analyseChord([Note.parse(name)]);
        expect(reading.isSilent, isFalse);
        expect(reading.dominantPitchClass, equals(9), reason: name);
        expect(reading.dominantPitchClassName, equals('A'));
        expect(reading[9], closeTo(1.0, 1e-6));
      }
    });

    test('identifies triads and 7th chords accurately', () {
      final cases = <Chord>[
        .major(.parse('C4')),
        .minor(.parse('A3')),
        .diminished(.parse('F#4')),
        .sus4(.parse('G3')),
        .dom7(.parse('G3')),
        .maj7(.parse('C4')),
        .min7(.parse('D4')),
      ];

      final matcher = ChromaChordMatcher();
      for (final expected in cases) {
        final reading = _analyseChord(expected.notes);
        final match = matcher.match(reading, detectInversion: false);
        expect(match, isNotNull, reason: expected.name);
        expect(
          match!.chord.root.midi % 12,
          equals(expected.root.midi % 12),
          reason: 'root of ${expected.name} (got ${match.chord.name})',
        );
        expect(
          match.chord.pattern,
          equals(expected.pattern),
          reason: 'pattern of ${expected.name} (got ${match.chord.name})',
        );
        expect(match.confidence, greaterThan(0.9));
      }
    });

    test('identifies harmonic-rich sawtooth chords', () {
      final chord = Chord.minor(.parse('A3'));
      final reading = _analyseChord(chord.notes, sawtooth: true);
      final match = reading.identifyChord(detectInversion: false);

      expect(match, isNotNull);
      expect(match!.chord.root.midi % 12, equals(9)); // A
      expect(match.chord.pattern, equals(ChordPattern.minor));
      expect(match.confidence, greaterThan(0.8));
    });

    test('detects chord inversions via bass register pitch class', () {
      // C major 1st inversion: E3, G4, C5 -> bass is E (pc 4) -> inversion 1.
      final firstInv = _analyseChord(Note.sequence('E3 G4 C5'));
      expect(firstInv.bassPitchClass, equals(4));
      final match1 = firstInv.identifyChord();
      expect(match1, isNotNull);
      expect(match1!.chord.root.midi % 12, equals(0)); // C
      expect(match1.chord.pattern, equals(ChordPattern.major));
      expect(match1.chord.inversion, equals(1));

      // C major 2nd inversion: G3, C5, E5 -> bass is G (pc 7) -> inversion 2.
      final secondInv = _analyseChord(Note.sequence('G3 C5 E5'));
      expect(secondInv.bassPitchClass, equals(7));
      final match2 = secondInv.identifyChord();
      expect(match2, isNotNull);
      expect(match2!.chord.root.midi % 12, equals(0)); // C
      expect(match2.chord.pattern, equals(ChordPattern.major));
      expect(match2.chord.inversion, equals(2));
    });

    test('gates silence cleanly', () {
      final host = SyncAudioHost(
        context: const ProcessContext(sampleRate: 48000, vectorSize: 256),
        telemetryInterval: const Duration(milliseconds: 10),
      );

      final silent = Mult.mono(
        input: SineOscillator(frequency: const .value(440)).outlet,
        value: const .value(0.0),
      );
      final analyser = silent.outlet.chromaAnalyser(
        fftSize: 1024,
        hopSize: 256,
      );
      expect(host.setGraph(root: Out.mono(analyser.outlet)), isEmpty);
      final channel = analyser.telemetry(host)!;

      for (int i = 0; i < 8; i++) {
        host.process();
      }

      final reading = channel.latest!;
      expect(reading.isSilent, isTrue);
      expect(reading.bassPitchClass, isNull);
      expect(reading.identifyChord(), isNull);
      expect(ChromaChordMatcher().topMatches(reading), isEmpty);
      for (int i = 0; i < 12; i++) {
        expect(reading[i], equals(0.0));
      }
    });

    test('topMatches returns ranked candidates', () {
      final reading = _analyseChord(Chord.major(.parse('C4')).notes);
      final top = ChromaChordMatcher().topMatches(
        reading,
        limit: 3,
        detectInversion: false,
      );
      expect(top, isNotEmpty);
      expect(top.first.chord.root.midi % 12, equals(0));
      expect(top.first.chord.pattern, equals(ChordPattern.major));
      for (int i = 1; i < top.length; i++) {
        expect(top[i - 1].confidence, greaterThanOrEqualTo(top[i].confidence));
      }
    });
  });

  group('ChromaAnalyser DSL & IsolateAudioHost', () {
    test('works inline in a stereo DSL pipe with tap<ChromaAnalyser>', () {
      final host = SyncAudioHost(
        context: const ProcessContext(sampleRate: 48000, vectorSize: 256),
        telemetryInterval: const Duration(milliseconds: 10),
      );

      ChromaAnalyser? tapped;
      final graph =
          (sine(Note.parse('C4').hz) +
                  sine(Note.parse('E4').hz) +
                  sine(Note.parse('G4').hz)) *
              0.3 >>
          pan(0.0) >>
          chroma(fftSize: 4096, hopSize: 512) >>
          tap<ChromaAnalyser>((n) => tapped = n) >>>
          out;

      expect(host.setGraph(root: graph), isEmpty);
      expect(tapped, isNotNull);
      expect(tapped!.numChannels, equals(2));

      final channel = tapped!.telemetry(host)!;
      for (int i = 0; i < 24; i++) {
        host.process();
      }

      final match = channel.latest!.identifyChord(detectInversion: false);
      expect(match, isNotNull);
      expect(match!.chord.root.midi % 12, equals(0));
      expect(match.chord.pattern, equals(ChordPattern.major));
    });

    test('delivers ChromaReading across isolate boundary', () async {
      final host = await IsolateAudioHost.spawn(
        context: const ProcessContext(sampleRate: 48000, vectorSize: 256),
        telemetryInterval: const Duration(milliseconds: 10),
      );
      addTearDown(host.dispose);

      final chord = Chord.minor(.parse('E4'));
      final sum = Sum(
        inputs: [
          for (final n in chord.notes)
            SineOscillator(frequency: .value(n.hz)).outlet,
        ],
      );
      final analyser = sum.outlet.chromaAnalyser(fftSize: 4096, hopSize: 512);
      expect(host.setGraph(root: Out.mono(analyser.outlet)), isEmpty);

      final channel = analyser.telemetry(host)!;
      final firstReading = channel.stream.first;

      await host.renderBlocks(20);
      final reading = await firstReading.timeout(const Duration(seconds: 2));

      final match = reading.identifyChord(detectInversion: false);
      expect(match, isNotNull);
      expect(match!.chord.root.midi % 12, equals(4)); // E
      expect(match.chord.pattern, equals(ChordPattern.minor));
    });
  });
}
