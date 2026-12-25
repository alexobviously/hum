import 'dart:async';
import 'dart:io' show stdout;

import 'package:hum_cpal/hum_cpal.dart';

/// Looks up a CPAL device by its opaque [id], or returns `null` if not found.
CpalDeviceInfo? findDeviceById(CpalHostSnapshot snapshot, String id) {
  for (final d in snapshot.devices) {
    if (d.id == id) return d;
  }
  return null;
}

/// Prints all probed CPAL input and output devices to [stdout].
void printDevices(CpalHostSnapshot snapshot) {
  for (final d in snapshot.devices) {
    final flags = [
      if (d.isDefaultInput) 'default-in',
      if (d.isDefaultOutput) 'default-out',
    ];
    final tag = flags.isEmpty ? '' : ' [${flags.join(', ')}]';
    stdout.writeln('- ${d.name}$tag (id: ${d.id})');
    if (d.defaultInput case final cfg?) stdout.writeln('    in:  $cfg');
    if (d.defaultOutput case final cfg?) stdout.writeln('    out: $cfg');
  }
}

/// Interactive terminal picker for selecting a CPAL audio input device.
///
/// Expects raw mode / alternate screen to be active and receives a broadcast
/// [input] stream of raw key bytes. Returns `null` if cancelled.
Future<CpalDeviceInfo?> pickInputDevice(
  List<CpalDeviceInfo> devices, {
  required Stream<List<int>> input,
}) async {
  int selected = devices.indexWhere((d) => d.isDefaultInput);
  if (selected < 0) selected = 0;

  void render() {
    final buf = StringBuffer();
    buf.write('\x1b[H');
    void line(String text) => buf.writeln('$text\x1b[K');

    line(
      '  \x1b[1m\x1b[36m♫ Guitar Synth\x1b[0m  —  Select Audio Input Device',
    );
    line('');
    for (int i = 0; i < devices.length; i++) {
      final d = devices[i];
      final cfg = d.defaultInput!;
      final meta = '\x1b[2m(${cfg.sampleRate} Hz, ${cfg.channels} ch)\x1b[0m';
      final defaultTag = d.isDefaultInput ? ' \x1b[32m[default]\x1b[0m' : '';
      if (i == selected) {
        line('  \x1b[1m\x1b[36m▸ ${i + 1}. ${d.name}\x1b[0m$defaultTag $meta');
      } else {
        line('    \x1b[2m${i + 1}.\x1b[0m ${d.name}$defaultTag $meta');
      }
    }
    line('');
    line(
      '  \x1b[36m[↑/↓]\x1b[0m Move  '
      '\x1b[36m[1-${devices.length}]\x1b[0m Quick pick  '
      '\x1b[36m[Enter]\x1b[0m Select  '
      '\x1b[36m[Esc/q]\x1b[0m Quit',
    );
    buf.write('\x1b[J');
    stdout.write(buf.toString());
  }

  final completer = Completer<CpalDeviceInfo?>();
  render();

  final sub = input.listen((bytes) {
    if (completer.isCompleted) return;
    switch (bytes) {
      case [3] || [27] || [113] || [81]:
        completer.complete(null);
      case [13] || [10]:
        completer.complete(devices[selected]);
      case [27, 91, 65] || [107] || [75]:
        selected = (selected - 1 + devices.length) % devices.length;
        render();
      case [27, 91, 66] || [106] || [74]:
        selected = (selected + 1) % devices.length;
        render();
      case [final n] when n >= 49 && n <= 57:
        final idx = n - 49;
        if (idx < devices.length) {
          completer.complete(devices[idx]);
        }
    }
  });

  try {
    return await completer.future;
  } finally {
    await sub.cancel();
  }
}
