part of '../voice_bank.dart';

/// Voice allocation, MIDI/CV event scanning, stealing, and sustain logic for
/// [VoiceBankProcessor].
extension _VoiceBankAllocator on VoiceBankProcessor {
  void _recomputeMidiFrequencies() {
    final double bendOffset = _pitchBend * _params.bendSemitones;
    final double a4 = _params.a4;
    for (int v = 0; v < _voices.length; v++) {
      final _VoiceSlot slot = _voices[v];
      if (slot.note >= 0) {
        slot.frequency = midiToHz(slot.note + bendOffset, a4);
      }
    }
  }

  _VoiceSlot _selectVoice({int? midiNote}) {
    // Retrigger existing voice playing the same MIDI note.
    if (midiNote != null && _params.retrigger) {
      for (int v = 0; v < _voices.length; v++) {
        final _VoiceSlot slot = _voices[v];
        if (slot.state != .idle && slot.note == midiNote) {
          return slot;
        }
      }
    }

    // Pick any idle (sleeping) voice first.
    for (int v = 0; v < _voices.length; v++) {
      final _VoiceSlot slot = _voices[v];
      if (slot.state == .idle) return slot;
    }

    // Pick a releasing voice (preferring quietest, tie-breaking by oldest).
    _VoiceSlot? releasingBest;
    for (int v = 0; v < _voices.length; v++) {
      final _VoiceSlot slot = _voices[v];
      if (slot.state == .releasing) {
        if (releasingBest == null ||
            slot.lastPeak < releasingBest.lastPeak ||
            (slot.lastPeak == releasingBest.lastPeak &&
                slot.order < releasingBest.order)) {
          releasingBest = slot;
        }
      }
    }
    if (releasingBest != null) return releasingBest;

    // All voices active -> steal according to stealMode.
    _VoiceSlot victim = _voices[0];
    for (int v = 1; v < _voices.length; v++) {
      final _VoiceSlot slot = _voices[v];
      final bool steal = switch (_params.stealMode) {
        .quietest =>
          slot.lastPeak < victim.lastPeak ||
              (slot.lastPeak == victim.lastPeak && slot.order < victim.order),
        .oldest => slot.order < victim.order,
        .lowest =>
          slot.frequency < victim.frequency ||
              (slot.frequency == victim.frequency && slot.order < victim.order),
        .highest =>
          slot.frequency > victim.frequency ||
              (slot.frequency == victim.frequency && slot.order < victim.order),
      };
      if (steal) victim = slot;
    }
    return victim;
  }

  void _engageVoice(
    _VoiceSlot slot, {
    required int note,
    required double frequency,
    required double velocity,
    required bool gateHigh,
    required int stealFadeSamples,
    required int sampleIndex,
  }) {
    final bool wasSounding = slot.state != .idle;
    if (!wasSounding && sampleIndex > 0) {
      slot.freqBuf.fillRange(0, sampleIndex, frequency);
      slot.gateBuf.fillRange(0, sampleIndex, 0.0);
      slot.trigBuf.fillRange(0, sampleIndex, 0.0);
      slot.velBuf.fillRange(0, sampleIndex, 0.0);
      slot.aftertouchBuf.fillRange(0, sampleIndex, 0.0);
    }
    if (wasSounding && stealFadeSamples > 0) {
      for (int ch = 0; ch < numChannels; ch++) {
        slot.stealLastSample[ch] = slot.lastSample[ch];
      }
      slot.stealFadeTotal = stealFadeSamples;
      slot.stealFadeRemaining = stealFadeSamples;
    } else {
      slot.stealFadeRemaining = 0;
    }

    if (slot.isGateHigh && gateHigh) {
      // Emit a 1-sample 0.0 dip so gate-driven envelopes (like Adsr) re-attack.
      slot.pendingGateDrop = true;
    }

    slot.note = note;
    slot.frequency = frequency;
    slot.velocity = velocity;
    slot.aftertouch = _channelAftertouch;
    slot.hasPolyPressure = false;
    slot.isGateHigh = gateHigh;
    slot.isSustained = false;
    slot.pendingTrigger = true;
    slot.state = gateHigh ? .active : .releasing;
    slot.silentSamples = 0;
    slot.order = ++_noteOrderCounter;
  }

  void _triggerCvVoice({
    required double frequency,
    required double velocity,
    required bool gateHigh,
    required int stealFadeSamples,
    required int sampleIndex,
  }) {
    final _VoiceSlot target = _selectVoice();
    _engageVoice(
      target,
      note: -1,
      frequency: frequency,
      velocity: velocity,
      gateHigh: gateHigh,
      stealFadeSamples: stealFadeSamples,
      sampleIndex: sampleIndex,
    );
    if (gateHigh) {
      _cvGateVoice = target;
    }
  }

  void _applyMidiMessage(
    MidiMessage msg,
    int stealFadeSamples,
    int sampleIndex,
  ) {
    if (msg case final ChannelMidiMessage chMsg) {
      if (_params.channel != null && chMsg.channel != _params.channel) return;
    }

    switch (msg) {
      case NoteOn(:final note, :final velocity, :final velocityNorm):
        if (velocity == 0) {
          _handleMidiNoteOff(note);
        } else {
          final _VoiceSlot target = _selectVoice(midiNote: note);
          _engageVoice(
            target,
            note: note,
            frequency: midiToHz(
              note + _pitchBend * _params.bendSemitones,
              _params.a4,
            ),
            velocity: velocityNorm,
            gateHigh: true,
            stealFadeSamples: stealFadeSamples,
            sampleIndex: sampleIndex,
          );
        }
      case NoteOff(:final note):
        _handleMidiNoteOff(note);
      case PitchBend(:final normalized):
        _pitchBend = normalized;
        _recomputeMidiFrequencies();
      case ChannelPressure(:final pressureNorm):
        _channelAftertouch = pressureNorm;
        for (int v = 0; v < _voices.length; v++) {
          final _VoiceSlot slot = _voices[v];
          if (!slot.hasPolyPressure) {
            slot.aftertouch = pressureNorm;
          }
        }
      case PolyPressure(:final note, :final pressureNorm):
        for (int v = 0; v < _voices.length; v++) {
          final _VoiceSlot slot = _voices[v];
          if (slot.state != .idle && slot.note == note) {
            slot.hasPolyPressure = true;
            slot.aftertouch = pressureNorm;
          }
        }
      case ControlChange(:final controller, :final value, :final valueNorm):
        final int ccIdx = (controller >= 0 && controller < 128)
            ? _ccToSlot[controller]
            : -1;
        if (ccIdx >= 0) {
          _ccValues[ccIdx] = valueNorm;
        }
        if (controller == ControlChange.sustain) {
          _handleSustain(value >= 64);
        } else if (controller == ControlChange.allNotesOff ||
            controller == ControlChange.allSoundOff) {
          _handleAllNotesOff();
        }
      case ProgramChange() ||
          MidiSysEx() ||
          MidiClock() ||
          MidiStart() ||
          MidiContinue() ||
          MidiStop() ||
          MidiActiveSensing() ||
          MidiSystemReset() ||
          RawMidiMessage():
        break;
    }
  }

  void _handleMidiNoteOff(int note) {
    for (int v = 0; v < _voices.length; v++) {
      final _VoiceSlot slot = _voices[v];
      if (slot.isGateHigh && slot.note == note) {
        if (_sustainDown) {
          slot.isSustained = true;
        } else {
          slot.isGateHigh = false;
          slot.state = .releasing;
        }
      }
    }
  }

  void _handleSustain(bool down) {
    if (_sustainDown == down) return;
    _sustainDown = down;
    if (!down) {
      for (int v = 0; v < _voices.length; v++) {
        final _VoiceSlot slot = _voices[v];
        if (slot.isSustained) {
          slot.isSustained = false;
          slot.isGateHigh = false;
          slot.state = .releasing;
        }
      }
    }
  }

  void _handleAllNotesOff() {
    _sustainDown = false;
    _cvGateVoice = null;
    for (int v = 0; v < _voices.length; v++) {
      final _VoiceSlot slot = _voices[v];
      if (slot.state != .idle) {
        slot.isGateHigh = false;
        slot.isSustained = false;
        slot.pendingTrigger = false;
        slot.pendingGateDrop = false;
        slot.state = .releasing;
      }
    }
  }

  void _scanBlockEventsAndCv({
    required int size,
    required List<Float32List> inputs,
    required bool hasCvTrigger,
    required bool hasCvGate,
    required int stealFadeSamples,
  }) {
    _eventQueue.sortByOffset();
    final int qLen = _eventQueue.length;

    final Float32List? trigIn = hasCvTrigger ? inputs[triggerInletIndex] : null;
    final Float32List? gateIn = hasCvGate ? inputs[gateInletIndex] : null;
    final Float32List? freqIn = frequencyInletIndex >= 0
        ? inputs[frequencyInletIndex]
        : null;
    final Float32List? velIn = velocityInletIndex >= 0
        ? inputs[velocityInletIndex]
        : null;

    final int numVoices = _voices.length;
    final int numCcs = _ccValues.length;
    int qIdx = 0;

    for (int i = 0; i < size; i++) {
      while (qIdx < qLen && _eventQueue.offsetAt(qIdx) <= i) {
        _applyMidiMessage(_eventQueue.messageAt(qIdx), stealFadeSamples, i);
        qIdx++;
      }

      if (hasCvTrigger) {
        final bool curTrig = trigIn![i] > 0.5;
        if (curTrig && !_prevCvTrig) {
          _triggerCvVoice(
            frequency: freqIn != null ? freqIn[i] : 440.0,
            velocity: velIn != null ? velIn[i] : 1.0,
            gateHigh: hasCvGate && gateIn![i] > 0.5,
            stealFadeSamples: stealFadeSamples,
            sampleIndex: i,
          );
        }
        _prevCvTrig = curTrig;
      }

      if (hasCvGate) {
        final bool curGate = gateIn![i] > 0.5;
        if (curGate && !_prevCvGate && !hasCvTrigger) {
          _triggerCvVoice(
            frequency: freqIn != null ? freqIn[i] : 440.0,
            velocity: velIn != null ? velIn[i] : 1.0,
            gateHigh: true,
            stealFadeSamples: stealFadeSamples,
            sampleIndex: i,
          );
        } else if (!curGate && _prevCvGate) {
          final _VoiceSlot? held = _cvGateVoice;
          if (held != null && held.isGateHigh) {
            held.isGateHigh = false;
            held.state = .releasing;
          }
          _cvGateVoice = null;
        }
        _prevCvGate = curGate;
      }

      _pitchBendBuf[i] = _pitchBend;
      for (int c = 0; c < numCcs; c++) {
        _ccBufs[c][i] = _ccValues[c];
      }

      for (int v = 0; v < numVoices; v++) {
        final _VoiceSlot slot = _voices[v];
        if (slot.state == .idle) continue;

        slot.freqBuf[i] = slot.frequency;
        if (slot.pendingGateDrop) {
          slot.gateBuf[i] = 0.0;
          slot.pendingGateDrop = false;
        } else {
          slot.gateBuf[i] = slot.isGateHigh ? 1.0 : 0.0;
        }
        if (slot.pendingTrigger) {
          slot.trigBuf[i] = 1.0;
          slot.pendingTrigger = false;
        } else {
          slot.trigBuf[i] = 0.0;
        }
        slot.velBuf[i] = slot.velocity;
        slot.aftertouchBuf[i] = slot.aftertouch;
      }
    }

    while (qIdx < qLen) {
      _applyMidiMessage(_eventQueue.messageAt(qIdx), stealFadeSamples, size);
      qIdx++;
    }
    _eventQueue.clear();
  }
}
