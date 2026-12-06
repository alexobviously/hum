import 'dart:io';
import 'dart:typed_data';

import 'package:hum/hum.dart';
import 'package:hum/io.dart';
import 'package:test/test.dart';

void main() {
  group('WavSink', () {
    test('WavSink.memory records audio and builds valid WAV in memory', () {
      final context = const ProcessContext(sampleRate: 44100, vectorSize: 64);
      final sine = SineOscillator(frequency: const .value(440));
      final pan = StereoPan(input: sine.outlet, pan: const .value(0.0));
      final sink = WavSink.memory(
        channels: [pan.left, pan.right],
        format: WavFormat.pcm16,
      );

      final pipeline = compilePipeline(root: sink, context: context).pipeline!;
      // Process 5 blocks
      for (int i = 0; i < 5; i++) {
        pipeline.process();
      }

      final proc = pipeline.processorOf(sink);
      final bytes = proc.close();

      expect(bytes, isNotNull);
      // 5 blocks * 64 samples * 2 channels * 2 bytes/sample (pcm16) = 1280 bytes + 44 header = 1324 bytes
      expect(bytes!.length, equals(1324));

      // Verify header magic
      final byteData = ByteData.sublistView(bytes);
      expect(String.fromCharCodes(bytes.sublist(0, 4)), equals('RIFF'));
      expect(String.fromCharCodes(bytes.sublist(8, 12)), equals('WAVE'));
      expect(String.fromCharCodes(bytes.sublist(12, 16)), equals('fmt '));
      expect(String.fromCharCodes(bytes.sublist(36, 40)), equals('data'));

      // Check channels (index 22) and sample rate (index 24)
      expect(byteData.getUint16(20, Endian.little), equals(1)); // PCM format
      expect(byteData.getUint16(22, Endian.little), equals(2)); // Stereo
      expect(
        byteData.getUint32(24, Endian.little),
        equals(44100),
      ); // Sample rate
      expect(
        byteData.getUint32(40, Endian.little),
        equals(1280),
      ); // Data length
    });

    test('WavSink.file streams audio directly to a file', () {
      final tempDir = Directory.systemTemp.createTempSync('hum_wav_sink_test_');
      addTearDown(() {
        if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
      });
      final tmpFile = File('${tempDir.path}/test_sink.wav');

      final context = const ProcessContext(sampleRate: 44100, vectorSize: 64);
      final sine = SineOscillator(frequency: const .value(440));
      final sink = WavSink.file(
        channels: [sine.outlet],
        path: tmpFile.path,
        format: WavFormat.float32,
      );

      final pipeline = compilePipeline(root: sink, context: context).pipeline!;
      // Process 10 blocks
      for (int i = 0; i < 10; i++) {
        pipeline.process();
      }

      final proc = pipeline.processorOf(sink);
      proc.close();

      expect(tmpFile.existsSync(), isTrue);
      final fileBytes = tmpFile.readAsBytesSync();

      // 10 blocks * 64 samples * 1 channel * 4 bytes/sample (float32) = 2560 bytes + 44 header = 2604 bytes
      expect(fileBytes.length, equals(2604));

      final byteData = ByteData.sublistView(fileBytes);
      expect(String.fromCharCodes(fileBytes.sublist(0, 4)), equals('RIFF'));
      expect(String.fromCharCodes(fileBytes.sublist(8, 12)), equals('WAVE'));
      expect(
        byteData.getUint16(20, Endian.little),
        equals(3),
      ); // float32 format
      expect(byteData.getUint16(22, Endian.little), equals(1)); // Mono
      expect(
        byteData.getUint32(40, Endian.little),
        equals(2560),
      ); // Data length
    });

    test('WavSink.memory records 24-bit PCM and round-trips via readWav', () {
      final context = const ProcessContext(sampleRate: 48000, vectorSize: 64);
      final sine = SineOscillator(frequency: const .value(440));
      final pan = StereoPan(input: sine.outlet, pan: const .value(0.25));
      final sink = WavSink.memory(
        channels: [pan.left, pan.right],
        format: .pcm24,
      );

      final pipeline = compilePipeline(root: sink, context: context).pipeline!;
      for (int i = 0; i < 4; i++) {
        pipeline.process();
      }

      final bytes = pipeline.processorOf(sink).close();
      expect(bytes, isNotNull);
      // 4 blocks * 64 frames * 2 channels * 3 bytes/sample = 1536 + 44 header
      expect(bytes!.length, equals(1580));

      final byteData = ByteData.sublistView(bytes);
      expect(byteData.getUint16(20, Endian.little), equals(1)); // PCM
      expect(byteData.getUint16(22, Endian.little), equals(2)); // Stereo
      expect(byteData.getUint32(24, Endian.little), equals(48000));
      expect(byteData.getUint16(32, Endian.little), equals(6)); // blockAlign
      expect(byteData.getUint16(34, Endian.little), equals(24)); // bitsPerSample
      expect(byteData.getUint32(40, Endian.little), equals(1536));

      final decoded = readWav(bytes);
      expect(decoded.numChannels, equals(2));
      expect(decoded.sampleRate, equals(48000));
      expect(decoded.length, equals(256));
    });

    test('writeWav and exportWav support pcm24 with sanitization', () async {
      final tempDir = Directory.systemTemp.createTempSync('hum_pcm24_test_');
      addTearDown(() {
        if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
      });
      final tmpFile = File('${tempDir.path}/pcm24.wav');

      final samples = Float32List.fromList([
        -1.0,
        -0.5,
        0.0,
        0.5,
        1.0,
        2.0, // clamped to 1.0
        -2.0, // clamped to -1.0
        double.nan, // sanitized to 0.0
      ]);
      writeWav(
        tmpFile.path,
        [samples],
        sampleRate: 48000,
        numChannels: 1,
        format: .pcm24,
      );

      final decoded = loadWavSync(tmpFile.path);
      expect(decoded.numChannels, equals(1));
      expect(decoded.sampleRate, equals(48000));
      expect(decoded.length, equals(samples.length));
      final ch = decoded.channels[0];
      expect(ch[0], closeTo(-1.0, 1e-6));
      expect(ch[1], closeTo(-0.5, 1e-6));
      expect(ch[2], closeTo(0.0, 1e-6));
      expect(ch[3], closeTo(0.5, 1e-6));
      expect(ch[4], closeTo(1.0, 1e-6));
      expect(ch[5], closeTo(1.0, 1e-6));
      expect(ch[6], closeTo(-1.0, 1e-6));
      expect(ch[7], equals(0.0));

      // Also verify AudioHost.exportWav with .pcm24
      final host = SyncAudioHost(
        context: const ProcessContext(sampleRate: 48000, vectorSize: 64),
      );
      addTearDown(host.dispose);
      host.setGraph(
        root: Out.mono(SineOscillator(frequency: const .value(440)).outlet),
      );
      final wavBytes = await host.exportWav(
        duration: const Duration(milliseconds: 10),
        format: .pcm24,
      );
      final exported = readWav(wavBytes);
      expect(exported.numChannels, equals(1));
      expect(exported.sampleRate, equals(48000));
      expect(exported.length, greaterThanOrEqualTo(480));
      expect(exported.channels[0].any((s) => s.abs() > 0.5), isTrue);
    });

    test('interleavePcm24 and deinterleavePcm24 round-trip 1/2/3 channels', () {
      for (final chCount in [1, 2, 3]) {
        const vectorSize = 8;
        final inputs = List.generate(
          chCount,
          (c) => Float32List.fromList([
            for (int i = 0; i < vectorSize; i++)
              ((i - 3.5) / 4.0) * (c.isEven ? 1.0 : -0.75),
          ]),
        );
        final interleaver = BufferInterleaver(
          numChannels: chCount,
          vectorSize: vectorSize,
        );
        final bytes = interleaver.interleavePcm24Bytes(inputs);
        expect(bytes.length, equals(chCount * vectorSize * 3));

        final outputs = List.generate(chCount, (_) => Float32List(vectorSize));
        deinterleavePcm24(bytes, outputs, vectorSize: vectorSize);
        for (int c = 0; c < chCount; c++) {
          for (int i = 0; i < vectorSize; i++) {
            expect(outputs[c][i], closeTo(inputs[c][i], 1e-6));
          }
        }
      }
    });
  });
}
