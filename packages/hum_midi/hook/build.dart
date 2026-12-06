import 'dart:io';

import 'package:code_assets/code_assets.dart';
import 'package:hooks/hooks.dart';
import 'package:hum_midi/src/hook/prebuilt.dart';
import 'package:hum_midi/src/hook/prebuilt_hashes.dart';
import 'package:native_toolchain_rust/native_toolchain_rust.dart';

const _assetName = 'src/midi_bindings.dart';

void main(List<String> args) async {
  await build(args, (input, output) async {
    // Skip native build on Web (which uses Web MIDI).
    if (!input.config.buildCodeAssets) return;

    final codeConfig = input.config.code;
    final targetOS = codeConfig.targetOS;

    // `midir` does not support Android; Dart throws UnsupportedError at runtime
    // until an Android NDK AMidi / MidiManager backend is added.
    if (targetOS == OS.android) return;

    final localBuild = input.userDefines['local_build'] == true;
    final targetIOSSdk = targetOS == OS.iOS ? codeConfig.iOS.targetSdk : null;

    final fileName = prebuiltArtifactName(
      packageName: input.packageName,
      targetOS: targetOS,
      targetArchitecture: codeConfig.targetArchitecture,
      targetIOSSdk: targetIOSSdk,
    );
    final expectedHash = fileName == null
        ? null
        : prebuiltAssetHashes[fileName];

    if (localBuild || fileName == null || expectedHash == null) {
      await const RustBuilder(
        assetName: _assetName,
      ).run(input: input, output: output);
      return;
    }

    final cacheFile = File.fromUri(
      input.outputDirectoryShared.resolve('prebuilt/$prebuiltVersion/$fileName'),
    );
    final file = await ensurePrebuiltBinary(
      downloadUri: githubReleaseAssetUri(
        packageName: input.packageName,
        version: prebuiltVersion,
        fileName: fileName,
      ),
      expectedSha256: expectedHash,
      cacheFile: cacheFile,
      packageName: input.packageName,
    );

    output.assets.code.add(
      CodeAsset(
        package: input.packageName,
        name: _assetName,
        linkMode: DynamicLoadingBundled(),
        file: file.uri,
      ),
    );
  });
}
