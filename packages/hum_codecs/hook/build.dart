import 'dart:io';

import 'package:code_assets/code_assets.dart';
import 'package:hooks/hooks.dart';
import 'package:hum_codecs/src/hook/prebuilt.dart';
import 'package:hum_codecs/src/hook/prebuilt_hashes.dart';
import 'package:native_toolchain_rust/native_toolchain_rust.dart';

const _assetName = 'src/codec_bindings.dart';

void main(List<String> args) async {
  await build(args, (input, output) async {
    // Skip native build on Web (which uses Web Audio decodeAudioData).
    if (!input.config.buildCodeAssets) return;

    final localBuild = input.userDefines['local_build'] == true;
    final codeConfig = input.config.code;
    final targetOS = codeConfig.targetOS;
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
      input.outputDirectoryShared.resolve(
        'prebuilt/$prebuiltVersion/$fileName',
      ),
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
