import 'package:code_assets/code_assets.dart';
import 'package:hooks/hooks.dart';
import 'package:native_toolchain_rust/native_toolchain_rust.dart';

void main(List<String> args) async {
  await build(args, (input, output) async {
    // Skip cargo compilation on Web builds (which use Web MIDI).
    if (!input.config.buildCodeAssets) return;

    // `midir` does not support Android; Dart throws UnsupportedError at runtime
    // until an Android NDK AMidi / MidiManager backend is added.
    if (input.config.code.targetOS == OS.android) return;

    await const RustBuilder(
      assetName: 'src/midi_bindings.dart',
    ).run(input: input, output: output);
  });
}
