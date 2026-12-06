@TestOn('browser')
library;

import 'package:hum_midi/hum_midi.dart';
import 'package:test/test.dart';

void main() {
  test('virtual MIDI ports throw UnsupportedError on Web', () {
    expect(
      () => HumMidi.openVirtualInput('test'),
      throwsUnsupportedError,
    );
    expect(
      () => HumMidi.openVirtualOutput('test'),
      throwsUnsupportedError,
    );
  });
}
