part of '../voice_bank.dart';

/// Internal source node placed inside a [VoiceBank] template graph to expose
/// per-voice CV and shared outer inputs to the voice subgraph.
class _VoiceInputNode({
  required final List<int> ccs,
  required final int sharedInputCount,
}) extends AudioNode<_VoiceInputProcessor> {
  static const int frequencyOutlet = 0;
  static const int gateOutlet = 1;
  static const int triggerOutlet = 2;
  static const int velocityOutlet = 3;
  static const int pitchBendOutlet = 4;
  static const int aftertouchOutlet = 5;
  static const int voiceIndexOutlet = 6;
  static const int ccOffset = 7;

  @override
  List<Inlet> get inlets => const [];

  @override
  late final List<Outlet> outlets = List.generate(
    ccOffset + ccs.length + sharedInputCount,
    (i) => Outlet(node: this, index: i),
    growable: false,
  );

  @override
  _VoiceInputProcessor createProcessor() => _VoiceInputProcessor(
    ccCount: ccs.length,
    sharedInputCount: sharedInputCount,
  );

  @override
  Object get params => ();

  @override
  List<Object?> get fixedProps => [ccs, sharedInputCount];

  @override
  List<Object?> get dynamicProps => const [];
}

class _VoiceInputProcessor({
  required final int ccCount,
  required final int sharedInputCount,
}) implements AudioProcessor {
  VoiceBankProcessor? _bank;
  _VoiceSlot? _slot;

  void attach(VoiceBankProcessor bank, _VoiceSlot slot) {
    _bank = bank;
    _slot = slot;
  }

  @override
  void update(Object params) {}

  @override
  void process(
    ProcessContext context,
    List<Float32List> inputs,
    List<Float32List> outputs,
  ) {
    final int size = context.vectorSize;
    final VoiceBankProcessor bank = _bank!;
    final _VoiceSlot slot = _slot!;

    if (bank._blockUsedSampleScan) {
      outputs[_VoiceInputNode.frequencyOutlet].setRange(0, size, slot.freqBuf);
      outputs[_VoiceInputNode.gateOutlet].setRange(0, size, slot.gateBuf);
      outputs[_VoiceInputNode.triggerOutlet].setRange(0, size, slot.trigBuf);
      outputs[_VoiceInputNode.velocityOutlet].setRange(0, size, slot.velBuf);
      outputs[_VoiceInputNode.pitchBendOutlet].setRange(
        0,
        size,
        bank._pitchBendBuf,
      );
      outputs[_VoiceInputNode.aftertouchOutlet].setRange(
        0,
        size,
        slot.aftertouchBuf,
      );
      for (int c = 0; c < ccCount; c++) {
        outputs[_VoiceInputNode.ccOffset + c].setRange(
          0,
          size,
          bank._ccBufs[c],
        );
      }
    } else {
      outputs[_VoiceInputNode.frequencyOutlet].fillRange(
        0,
        size,
        slot.frequency,
      );
      outputs[_VoiceInputNode.gateOutlet].fillRange(
        0,
        size,
        slot.isGateHigh ? 1.0 : 0.0,
      );
      outputs[_VoiceInputNode.triggerOutlet].fillRange(0, size, 0.0);
      outputs[_VoiceInputNode.velocityOutlet].fillRange(0, size, slot.velocity);
      outputs[_VoiceInputNode.pitchBendOutlet].fillRange(
        0,
        size,
        bank._pitchBend,
      );
      outputs[_VoiceInputNode.aftertouchOutlet].fillRange(
        0,
        size,
        slot.aftertouch,
      );
      for (int c = 0; c < ccCount; c++) {
        outputs[_VoiceInputNode.ccOffset + c].fillRange(
          0,
          size,
          bank._ccValues[c],
        );
      }
    }

    outputs[_VoiceInputNode.voiceIndexOutlet].fillRange(
      0,
      size,
      slot.voiceIndexDouble,
    );

    if (sharedInputCount > 0) {
      final List<Float32List> outer = bank._blockOuterInputs;
      final int dstBase = _VoiceInputNode.ccOffset + ccCount;
      for (int k = 0; k < sharedInputCount; k++) {
        outputs[dstBase + k].setRange(
          0,
          size,
          outer[bank.sharedInputsOffset + k],
        );
      }
    }
  }
}
