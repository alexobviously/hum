import 'dart:io';

import 'package:code_assets/code_assets.dart';
import 'package:crypto/crypto.dart';

/// Thrown when downloading a prebuilt native binary fails due to a network or
/// HTTP error.
final class PrebuiltDownloadException(final String message)
    implements Exception {
  @override
  String toString() => 'PrebuiltDownloadException: $message';
}

/// Thrown when a downloaded prebuilt native binary fails SHA-256 verification.
final class PrebuiltIntegrityException(final String message)
    implements Exception {
  @override
  String toString() => 'PrebuiltIntegrityException: $message';
}

/// Maps a target `(OS, Architecture, IOSSdk)` to its release asset filename, or
/// returns `null` if the target is not in the prebuilt naming scheme.
String? prebuiltArtifactName({
  required String packageName,
  required OS targetOS,
  required Architecture targetArchitecture,
  IOSSdk? targetIOSSdk,
}) {
  return switch ((targetOS, targetArchitecture, targetIOSSdk)) {
    (OS.macOS, Architecture.arm64, _) => 'lib${packageName}_macos_arm64.dylib',
    (OS.macOS, Architecture.x64, _) => 'lib${packageName}_macos_x64.dylib',
    (OS.iOS, Architecture.arm64, IOSSdk.iPhoneOS) =>
      'lib${packageName}_ios_arm64.dylib',
    (OS.iOS, Architecture.arm64, IOSSdk.iPhoneSimulator) =>
      'lib${packageName}_ios_sim_arm64.dylib',
    (OS.iOS, Architecture.x64, IOSSdk.iPhoneSimulator) =>
      'lib${packageName}_ios_sim_x64.dylib',
    (OS.linux, Architecture.x64, _) => 'lib${packageName}_linux_x64.so',
    (OS.linux, Architecture.arm64, _) => 'lib${packageName}_linux_arm64.so',
    (OS.windows, Architecture.x64, _) => '${packageName}_windows_x64.dll',
    (OS.android, Architecture.arm64, _) => 'lib${packageName}_android_arm64.so',
    (OS.android, Architecture.arm, _) => 'lib${packageName}_android_arm.so',
    (OS.android, Architecture.x64, _) => 'lib${packageName}_android_x64.so',
    _ => null,
  };
}

/// Builds the GitHub Release download URI for a package's prebuilt binary.
Uri githubReleaseAssetUri({
  required String packageName,
  required String version,
  required String fileName,
  String repository = 'alexobviously/hum',
}) => Uri.parse(
  'https://github.com/$repository/releases/download/'
  '$packageName-v$version/$fileName',
);

/// Computes the lowercase hex SHA-256 digest of [file].
Future<String> sha256File(File file) async {
  final digest = await sha256.bind(file.openRead()).first;
  return digest.toString();
}

/// Ensures [cacheFile] contains the prebuilt binary matching [expectedSha256],
/// downloading it from [downloadUri] if not already cached and verified.
///
/// Throws [PrebuiltDownloadException] on network/HTTP failure and
/// [PrebuiltIntegrityException] on SHA-256 mismatch.
Future<File> ensurePrebuiltBinary({
  required Uri downloadUri,
  required String expectedSha256,
  required File cacheFile,
  required String packageName,
}) async {
  final normalizedExpected = expectedSha256.toLowerCase();

  if (cacheFile.existsSync()) {
    final existingHash = await sha256File(cacheFile);
    if (existingHash == normalizedExpected) {
      return cacheFile;
    }
    await cacheFile.delete();
  }

  await cacheFile.parent.create(recursive: true);
  final tempFile = File('${cacheFile.path}.tmp');
  if (tempFile.existsSync()) {
    await tempFile.delete();
  }

  final client = HttpClient()..findProxy = HttpClient.findProxyFromEnvironment;
  try {
    final HttpClientRequest request;
    final HttpClientResponse response;
    try {
      request = await client.getUrl(downloadUri);
      response = await request.close();
    } on Object catch (error) {
      throw PrebuiltDownloadException(
        'Failed to download prebuilt binary from $downloadUri: $error\n'
        'If you are offline and have Rust installed, add:\n'
        '  hooks:\n'
        '    user_defines:\n'
        '      $packageName:\n'
        '        local_build: true\n'
        'to your pubspec.yaml to compile from source instead.',
      );
    }

    if (response.statusCode != HttpStatus.ok) {
      await response.drain<void>();
      throw PrebuiltDownloadException(
        'Failed to download prebuilt binary from $downloadUri '
        '(HTTP ${response.statusCode}).\n'
        'If you are offline and have Rust installed, add:\n'
        '  hooks:\n'
        '    user_defines:\n'
        '      $packageName:\n'
        '        local_build: true\n'
        'to your pubspec.yaml to compile from source instead.',
      );
    }

    final sink = tempFile.openWrite();
    try {
      await response.pipe(sink);
    } finally {
      await sink.close();
    }

    final actualHash = await sha256File(tempFile);
    if (actualHash != normalizedExpected) {
      await tempFile.delete();
      throw PrebuiltIntegrityException(
        'SHA-256 mismatch for $downloadUri.\n'
        '  Expected: $normalizedExpected\n'
        '  Actual:   $actualHash',
      );
    }

    if (cacheFile.existsSync()) {
      await cacheFile.delete();
    }
    return await tempFile.rename(cacheFile.path);
  } catch (_) {
    if (tempFile.existsSync()) {
      await tempFile.delete();
    }
    rethrow;
  } finally {
    client.close(force: true);
  }
}
