import 'dart:async';
import 'dart:convert';
import 'dart:io' show stdout;

import 'package:hum_midi/hum_midi.dart';

import 'ansi.dart';

/// Prompts the user to pick a MIDI input device interactively when multiple
/// devices are available.
///
/// Expects the caller to manage raw mode and the alternate screen buffer (via
/// `TerminalSession`) and pass its broadcast [input] stream.
///
/// Returns `null` if the user cancels (presses `q`, `Esc`, or `Ctrl+C`).
Future<MidiPort?> pickMidiInput(
  List<MidiPort> ports, {
  required Stream<List<int>> input,
}) async {
  if (ports.isEmpty) return null;
  if (ports.length == 1) return ports.first;

  int selected = 0;

  void render() {
    final buf = StringBuffer()..write(ansiCursorHome);

    void line(String text) => buf.writeln('$text$ansiClearToEndOfLine');

    line(
      ' $ansiBold$ansiCyan♫ HUM SYNTH$ansiReset  $ansiGray─  Select MIDI Input Device$ansiReset',
    );
    line(' ${'─' * 64}');
    line('');

    for (int i = 0; i < ports.length; i++) {
      final p = ports[i];
      if (i == selected) {
        line(' $ansiCyan$ansiBold▸ ${i + 1}. ${p.name}$ansiReset');
      } else {
        line('   $ansiGray${i + 1}.$ansiReset ${p.name}');
      }
    }

    line('');
    line(' ${'─' * 64}');
    line(
      ' $ansiGray[↑/↓] or [j/k] Move   [1-${ports.length}] Quick pick   '
      '[Enter] Select   [q] Quit$ansiReset',
    );
    buf.write(ansiClearToEndOfScreen);
    stdout.write(buf.toString());
  }

  final completer = Completer<MidiPort?>();
  render();

  final sub = input.listen((bytes) {
    if (completer.isCompleted) return;
    final text = utf8.decode(bytes, allowMalformed: true);

    if (text == 'q' || text == 'Q' || text == '\x03' || text == '\x1b') {
      completer.complete(null);
      return;
    }

    if (text == '\r' || text == '\n') {
      completer.complete(ports[selected]);
      return;
    }

    if (text.contains('\x1b[A') || text == 'k' || text == 'K') {
      selected = (selected - 1 + ports.length) % ports.length;
      render();
      return;
    }

    if (text.contains('\x1b[B') || text == 'j' || text == 'J') {
      selected = (selected + 1) % ports.length;
      render();
      return;
    }

    if (text.length == 1) {
      final digit = int.tryParse(text);
      if (digit != null && digit >= 1 && digit <= ports.length) {
        completer.complete(ports[digit - 1]);
      }
    }
  });

  try {
    return await completer.future;
  } finally {
    await sub.cancel();
  }
}
