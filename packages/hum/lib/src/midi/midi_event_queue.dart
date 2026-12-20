import 'dart:typed_data';

import 'midi_message.dart';

/// Builds a 128-entry MIDI CC number -> slot index lookup table (`-1` = unused).
Int32List buildMidiCcLookup(List<int> ccs) {
  final Int32List table = Int32List(128)..fillRange(0, 128, -1);
  for (int i = 0; i < ccs.length; i++) {
    final int cc = ccs[i];
    if (cc >= 0 && cc < 128 && table[cc] == -1) {
      table[cc] = i;
    }
  }
  return table;
}

/// Zero-allocation (steady-state) struct-of-arrays queue for sample-accurate
/// [MidiMessage]s arriving before the next audio block.
class MidiEventQueue {
  final List<int> _offsets = [];
  final List<MidiMessage?> _messages = [];
  int _count = 0;

  /// Number of events currently queued for the upcoming block.
  int get length => _count;

  /// Whether at least one event is queued.
  bool get isNotEmpty => _count > 0;

  /// Sample offset of the queued event at [index].
  @pragma('vm:prefer-inline')
  int offsetAt(int index) => _offsets[index];

  /// Queued [MidiMessage] at [index].
  @pragma('vm:prefer-inline')
  MidiMessage messageAt(int index) => _messages[index]!;

  /// Appends [event] at [sampleOffset], reusing backing slots up to the
  /// high-water mark.
  void add(MidiMessage event, [int sampleOffset = 0]) {
    if (_count < _offsets.length) {
      _offsets[_count] = sampleOffset;
      _messages[_count] = event;
    } else {
      _offsets.add(sampleOffset);
      _messages.add(event);
    }
    _count++;
  }

  /// Stably sorts queued events by ascending sample offset (insertion sort,
  /// zero allocations).
  void sortByOffset() {
    for (int i = 1; i < _count; i++) {
      final int offset = _offsets[i];
      final MidiMessage? msg = _messages[i];
      int j = i - 1;
      while (j >= 0 && _offsets[j] > offset) {
        _offsets[j + 1] = _offsets[j];
        _messages[j + 1] = _messages[j];
        j--;
      }
      _offsets[j + 1] = offset;
      _messages[j + 1] = msg;
    }
  }

  /// Clears message references and resets [length] to `0` without shrinking
  /// backing storage.
  void clear() {
    for (int i = 0; i < _count; i++) {
      _messages[i] = null;
    }
    _count = 0;
  }
}
