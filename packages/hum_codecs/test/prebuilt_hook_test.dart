@TestOn('vm')
library;

import 'dart:convert';
import 'dart:io';

import 'package:code_assets/code_assets.dart';
import 'package:crypto/crypto.dart';
import 'package:hum_codecs/src/hook/prebuilt.dart';
import 'package:test/test.dart';

void main() {
  group('prebuiltArtifactName', () {
    test('maps supported desktop and mobile targets', () {
      expect(
        prebuiltArtifactName(
          packageName: 'hum_codecs',
          targetOS: OS.macOS,
          targetArchitecture: Architecture.arm64,
        ),
        'libhum_codecs_macos_arm64.dylib',
      );
      expect(
        prebuiltArtifactName(
          packageName: 'hum_codecs',
          targetOS: OS.iOS,
          targetArchitecture: Architecture.arm64,
          targetIOSSdk: IOSSdk.iPhoneOS,
        ),
        'libhum_codecs_ios_arm64.dylib',
      );
      expect(
        prebuiltArtifactName(
          packageName: 'hum_codecs',
          targetOS: OS.iOS,
          targetArchitecture: Architecture.arm64,
          targetIOSSdk: IOSSdk.iPhoneSimulator,
        ),
        'libhum_codecs_ios_sim_arm64.dylib',
      );
      expect(
        prebuiltArtifactName(
          packageName: 'hum_codecs',
          targetOS: OS.linux,
          targetArchitecture: Architecture.x64,
        ),
        'libhum_codecs_linux_x64.so',
      );
      expect(
        prebuiltArtifactName(
          packageName: 'hum_codecs',
          targetOS: OS.windows,
          targetArchitecture: Architecture.x64,
        ),
        'hum_codecs_windows_x64.dll',
      );
      expect(
        prebuiltArtifactName(
          packageName: 'hum_codecs',
          targetOS: OS.android,
          targetArchitecture: Architecture.arm64,
        ),
        'libhum_codecs_android_arm64.so',
      );
    });

    test('returns null for unsupported targets', () {
      expect(
        prebuiltArtifactName(
          packageName: 'hum_codecs',
          targetOS: OS.linux,
          targetArchitecture: Architecture.riscv64,
        ),
        isNull,
      );
    });
  });

  group('ensurePrebuiltBinary', () {
    late Directory tempDir;
    late HttpServer server;
    var requestCount = 0;
    final payload = utf8.encode('fake-native-binary-bytes');
    final expectedHash = sha256.convert(payload).toString();

    setUp(() async {
      requestCount = 0;
      tempDir = await Directory.systemTemp.createTemp('hum_prebuilt_test_');
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((req) async {
        requestCount++;
        if (req.uri.path == '/ok') {
          req.response.statusCode = HttpStatus.ok;
          req.response.add(payload);
        } else if (req.uri.path == '/tampered') {
          req.response.statusCode = HttpStatus.ok;
          req.response.add(utf8.encode('corrupted-bytes'));
        } else {
          req.response.statusCode = HttpStatus.notFound;
        }
        await req.response.close();
      });
    });

    tearDown(() async {
      await server.close(force: true);
      if (tempDir.existsSync()) {
        await tempDir.delete(recursive: true);
      }
    });

    Uri url(String path) => Uri.parse('http://127.0.0.1:${server.port}$path');

    test('downloads, verifies SHA-256, and reuses cached binary', () async {
      final cacheFile = File('${tempDir.path}/prebuilt/0.1.0/lib.dylib');

      final first = await ensurePrebuiltBinary(
        downloadUri: url('/ok'),
        expectedSha256: expectedHash,
        cacheFile: cacheFile,
        packageName: 'hum_codecs',
      );
      expect(first.path, cacheFile.path);
      expect(first.readAsBytesSync(), payload);
      expect(requestCount, 1);

      // Second call hits the verified cache without making an HTTP request.
      final second = await ensurePrebuiltBinary(
        downloadUri: url('/ok'),
        expectedSha256: expectedHash,
        cacheFile: cacheFile,
        packageName: 'hum_codecs',
      );
      expect(second.path, cacheFile.path);
      expect(requestCount, 1);
    });

    test('throws PrebuiltIntegrityException on SHA-256 mismatch', () async {
      final cacheFile = File('${tempDir.path}/lib.dylib');

      await expectLater(
        ensurePrebuiltBinary(
          downloadUri: url('/tampered'),
          expectedSha256: expectedHash,
          cacheFile: cacheFile,
          packageName: 'hum_codecs',
        ),
        throwsA(isA<PrebuiltIntegrityException>()),
      );
      expect(cacheFile.existsSync(), isFalse);
    });

    test('throws PrebuiltDownloadException on HTTP error', () async {
      final cacheFile = File('${tempDir.path}/lib.dylib');

      await expectLater(
        ensurePrebuiltBinary(
          downloadUri: url('/missing'),
          expectedSha256: expectedHash,
          cacheFile: cacheFile,
          packageName: 'hum_codecs',
        ),
        throwsA(
          isA<PrebuiltDownloadException>().having(
            (e) => e.message,
            'message',
            contains('local_build: true'),
          ),
        ),
      );
      expect(cacheFile.existsSync(), isFalse);
    });
  });
}
