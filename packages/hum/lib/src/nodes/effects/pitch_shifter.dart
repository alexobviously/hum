import 'dart:math' as math;
import 'dart:typed_data';

import 'package:hum/hum.dart';

/// Parameter bag for updating a [PitchShifterProcessor] in-place.
typedef PitchShifterParams = ({
  double? semitones,
  double? windowSize,
  double? feedback,
  double? damp,
  double? mix,
  double maxWindowSize,
  double interpTime,
});

/// A multi-channel dual-delay granular pitch shifter effect.
///
/// Shifts pitch in real time by reading from a circular buffer through two
/// delay taps driven by 180°-offset sawtooth phasors and crossfaded with
/// complementary Hann windows. Because the algorithm is pitch-blind, it runs
/// with low latency, low CPU, and zero audio-thread allocations, and works on
/// polyphonic mixes, chords, drums, and shimmer feedback loops as well as
/// monophonic instruments.
///
/// Each channel shares the same phasor phase so stereo imaging remains
/// coherent. Fractional tap reads use 4-point cubic Hermite (Catmull-Rom)
/// interpolation to reduce high-frequency rolloff on upward shifts.
///
/// - **`semitones`**: Pitch shift amount in semitones (clamped to `[-36, 36]`,
///   where `+12` is one octave up and `-12` is one octave down).
/// - **`windowSize`**: Grain / crossfade window length in seconds (typical
///   range `0.02`–`0.10` s). Shorter windows tighten transients and reduce
///   latency at the cost of more modulation buzz; longer windows smooth bass
///   and pads at the cost of smear/slapback.
/// - **`feedback`**: Amount of pitch-shifted wet output fed back into the
///   delay line (`[-0.999, 0.999]`) for shimmer / ascending crystal effects.
/// - **`damp`**: 1-pole lowpass damping in the feedback path (`[0.0, 1.0]`).
/// - **`mix`**: Equal-power dry/wet balance (`0.0` = dry, `0.5` = harmonizer,
///   `1.0` = 100% shifted).
/// - **`maxWindowSize`**: Maximum allowed window size in seconds (determines
///   the pre-allocated ring-buffer length; changing it rebuilds the processor).
/// - **`interpTime`**: Smoothing time in seconds for clickless parameter
///   updates via [SmoothedValue].
///
/// See also:
/// - Miller Puckette, *The Theory and Technique of Electronic Music*, §7.4 "Pitch shifting":
///   https://msp.ucsd.edu/techniques/latest/book-html/node115.html
/// - Katja Vetter, "Pitch Shifting" (delay-line crossfade & windowing visuals):
///   http://www.katjaas.nl/pitchshift/pitchshift.html
class PitchShifter({
  required final List<Outlet> channels,
  final ControlParam<double> semitones = const .value(0.0),
  final ControlParam<double> windowSize = const .value(0.05),
  final ControlParam<double> feedback = const .value(0.0),
  final ControlParam<double> damp = const .value(0.0),
  final ControlParam<double> mix = const .value(1.0),
  final double maxWindowSize = 0.2,
  final double interpTime = 0.02,
}) extends AudioNode<PitchShifterProcessor> with MultiChannelOut {
  this : assert(maxWindowSize > 0.0, 'maxWindowSize must be positive');

  /// Creates a mono [PitchShifter] effect.
  factory mono({
    required Outlet input,
    ControlParam<double> semitones = const .value(0.0),
    ControlParam<double> windowSize = const .value(0.05),
    ControlParam<double> feedback = const .value(0.0),
    ControlParam<double> damp = const .value(0.0),
    ControlParam<double> mix = const .value(1.0),
    double maxWindowSize = 0.2,
    double interpTime = 0.02,
  }) => PitchShifter(
    channels: [input],
    semitones: semitones,
    windowSize: windowSize,
    feedback: feedback,
    damp: damp,
    mix: mix,
    maxWindowSize: maxWindowSize,
    interpTime: interpTime,
  );

  /// Creates a stereo [PitchShifter] effect with phase-locked phasors across
  /// left and right channels.
  factory stereo({
    required Outlet leftInput,
    required Outlet rightInput,
    ControlParam<double> semitones = const .value(0.0),
    ControlParam<double> windowSize = const .value(0.05),
    ControlParam<double> feedback = const .value(0.0),
    ControlParam<double> damp = const .value(0.0),
    ControlParam<double> mix = const .value(1.0),
    double maxWindowSize = 0.2,
    double interpTime = 0.02,
  }) => PitchShifter(
    channels: [leftInput, rightInput],
    semitones: semitones,
    windowSize: windowSize,
    feedback: feedback,
    damp: damp,
    mix: mix,
    maxWindowSize: maxWindowSize,
    interpTime: interpTime,
  );

  @override
  int get numChannels => channels.length;

  static const semitonesInlet = 0;
  static const windowSizeInlet = 1;
  static const feedbackInlet = 2;
  static const dampInlet = 3;
  static const mixInlet = 4;
  static const audioInletOffset = 5;

  @override
  List<Inlet> get inlets => [
    Inlet(node: this, index: semitonesInlet, source: semitones.outletOrNull),
    Inlet(node: this, index: windowSizeInlet, source: windowSize.outletOrNull),
    Inlet(node: this, index: feedbackInlet, source: feedback.outletOrNull),
    Inlet(node: this, index: dampInlet, source: damp.outletOrNull),
    Inlet(node: this, index: mixInlet, source: mix.outletOrNull),
    ...List.generate(
      numChannels,
      (i) =>
          Inlet(node: this, index: audioInletOffset + i, source: channels[i]),
    ),
  ];

  @override
  List<Outlet> get outlets =>
      List.generate(numChannels, (i) => Outlet(node: this, index: i));

  @override
  Outlet get outlet => outlets.first;
  @override
  Outlet get left => outlets[0];
  @override
  Outlet get right => outlets[1];

  @override
  PitchShifterProcessor createProcessor() => PitchShifterProcessor(
    numChannels: numChannels,
    semitones: semitones.valueOrNull,
    windowSize: windowSize.valueOrNull,
    feedback: feedback.valueOrNull,
    damp: damp.valueOrNull,
    mix: mix.valueOrNull,
    maxWindowSize: maxWindowSize,
    interpTime: interpTime,
  );

  @override
  PitchShifterParams get params => (
    semitones: semitones.valueOrNull,
    windowSize: windowSize.valueOrNull,
    feedback: feedback.valueOrNull,
    damp: damp.valueOrNull,
    mix: mix.valueOrNull,
    maxWindowSize: maxWindowSize,
    interpTime: interpTime,
  );

  @override
  List<AudioNodeError> get errors => [
    if (channels.isEmpty)
      const AudioNodeParamError(param: 'channels', error: 'must not be empty'),
    if (maxWindowSize <= 0.0)
      const AudioNodeParamError(
        param: 'maxWindowSize',
        error: 'must be positive',
      ),
    if (interpTime < 0.0)
      const AudioNodeParamError(
        param: 'interpTime',
        error: 'must be non-negative',
      ),
  ];

  @override
  List<Object?> get fixedProps => [channels.length, maxWindowSize];

  @override
  List<Object?> get dynamicProps => [
    semitones,
    windowSize,
    feedback,
    damp,
    mix,
    interpTime,
  ];
}

/// Runtime processor for [PitchShifter].
class PitchShifterProcessor({
  required final int numChannels,
  var double? semitones,
  var double? windowSize,
  var double? feedback,
  var double? damp = 0.0,
  var double? mix,
  final double maxWindowSize = 0.2,
  var double interpTime = 0.02,
}) implements AudioProcessor {
  static const double _twoPi = 2.0 * math.pi;
  // ln(2) / 12 so 2^(st/12) = exp(st * _ln2Over12) without boxing via math.pow.
  static const double _ln2Over12 = 0.057762265046662105;
  static const double _minSemitones = -36.0;
  static const double _maxSemitones = 36.0;
  static const double _minDelaySamples = 2.0;
  static const double _minWindowSamples = 16.0;

  int _sampleRate = 0;
  int _bufferMask = 0;
  int _writeIndex = 0;
  // Start at 0.5 so at unison (0 semitones) tap 0 has weight 1.0 and tap 1 has
  // weight 0.0, avoiding static comb filtering between the two taps.
  double _phase = 0.5;
  List<Float32List>? _buffers;
  late final Float32List _dampStates = Float32List(numChannels);

  late final SmoothedValue _semitonesSmoother = SmoothedValue(
    (semitones ?? 0.0).fastClamp(_minSemitones, _maxSemitones),
  );
  late final SmoothedValue _windowSmoother = SmoothedValue(
    (windowSize ?? 0.05).fastClamp(0.001, maxWindowSize),
  );
  late final SmoothedValue _fbSmoother = SmoothedValue(
    (feedback ?? 0.0).fastClamp(-0.999, 0.999),
  );
  late final SmoothedValue _dampSmoother = SmoothedValue(
    (damp ?? 0.0).fastClamp(0.0, 1.0),
  );
  late final SmoothedValue _mixSmoother = SmoothedValue(
    (mix ?? 1.0).fastClamp(0.0, 1.0),
  );

  void _ensureBuffers(int sampleRate) {
    if (_sampleRate == sampleRate && _buffers != null) return;
    _sampleRate = sampleRate;

    // Power-of-two ring buffer covering maxWindowSize + minimum read offset
    // + margin for 4-point cubic Hermite interpolation neighbors.
    final needed = (maxWindowSize * sampleRate).ceil() + 8;
    int size = 1;
    while (size < needed) {
      size <<= 1;
    }
    _bufferMask = size - 1;
    _writeIndex = 0;
    _phase = 0.5;
    _buffers = List.generate(numChannels, (_) => Float32List(size));
  }

  @override
  void update(Object params) {
    final p = params as PitchShifterParams;
    final oldSemitones = semitones;
    final oldWindowSize = windowSize;
    final oldFb = feedback;
    final oldDamp = damp;
    final oldMix = mix;

    semitones = p.semitones;
    windowSize = p.windowSize;
    feedback = p.feedback;
    damp = p.damp;
    mix = p.mix;
    interpTime = p.interpTime;

    if (p.semitones != null) {
      final target = p.semitones!.fastClamp(_minSemitones, _maxSemitones);
      if (oldSemitones == null || interpTime <= 0.0) {
        _semitonesSmoother.snapTo(target);
      } else {
        _semitonesSmoother.setTarget(target);
      }
    }

    if (p.windowSize != null) {
      final target = p.windowSize!.fastClamp(0.001, maxWindowSize);
      if (oldWindowSize == null || interpTime <= 0.0) {
        _windowSmoother.snapTo(target);
      } else {
        _windowSmoother.setTarget(target);
      }
    }

    if (p.feedback != null) {
      final target = p.feedback!.fastClamp(-0.999, 0.999);
      if (oldFb == null || interpTime <= 0.0) {
        _fbSmoother.snapTo(target);
      } else {
        _fbSmoother.setTarget(target);
      }
    }

    if (p.damp != null) {
      final target = p.damp!.fastClamp(0.0, 1.0);
      if (oldDamp == null || interpTime <= 0.0) {
        _dampSmoother.snapTo(target);
      } else {
        _dampSmoother.setTarget(target);
      }
    }

    if (p.mix != null) {
      final target = p.mix!.fastClamp(0.0, 1.0);
      if (oldMix == null || interpTime <= 0.0) {
        _mixSmoother.snapTo(target);
      } else {
        _mixSmoother.setTarget(target);
      }
    }
  }

  /// Reads a fractional delay using 4-point cubic Hermite (Catmull-Rom)
  /// interpolation. Requires `delay >= 2.0` and `delay + 2 < buf.length`.
  @pragma('vm:prefer-inline')
  double _readHermite(
    Float32List buf,
    int mask,
    int writeIndex,
    double delay,
  ) {
    final int intPart = delay.floor();
    final double t = delay - intPart;
    final int i1 = (writeIndex - intPart) & mask;
    final double y0 = buf[(i1 + 1) & mask];
    final double y1 = buf[i1];
    final double y2 = buf[(i1 - 1) & mask];
    final double y3 = buf[(i1 - 2) & mask];

    final double c1 = 0.5 * (y2 - y0);
    final double c2 = y0 - 2.5 * y1 + 2.0 * y2 - 0.5 * y3;
    final double c3 = 0.5 * (y3 - y0) + 1.5 * (y1 - y2);
    return ((c3 * t + c2) * t + c1) * t + y1;
  }

  @override
  void process(
    ProcessContext context,
    List<Float32List> inputs,
    List<Float32List> outputs,
  ) {
    _ensureBuffers(context.sampleRate);

    final buffers = _buffers!;
    final mask = _bufferMask;
    final length = context.vectorSize;
    final sampleRate = context.sampleRate.toDouble();
    final maxWindowSamples = maxWindowSize * sampleRate;

    _semitonesSmoother.configure(sampleRate: sampleRate, rampTime: interpTime);
    _windowSmoother.configure(sampleRate: sampleRate, rampTime: interpTime);
    _fbSmoother.configure(sampleRate: sampleRate, rampTime: interpTime);
    _dampSmoother.configure(sampleRate: sampleRate, rampTime: interpTime);
    _mixSmoother.configure(sampleRate: sampleRate, rampTime: interpTime);

    final semitones = this.semitones;
    final windowSize = this.windowSize;
    final feedback = this.feedback;
    final damp = this.damp;
    final mix = this.mix;

    final int audioOffset = inputs.length > PitchShifter.audioInletOffset
        ? PitchShifter.audioInletOffset
        : 0;
    final Float32List? stBuf =
        semitones == null && inputs.length > PitchShifter.semitonesInlet
        ? inputs[PitchShifter.semitonesInlet]
        : null;
    final Float32List? winBuf =
        windowSize == null && inputs.length > PitchShifter.windowSizeInlet
        ? inputs[PitchShifter.windowSizeInlet]
        : null;
    final Float32List? fbBuf =
        feedback == null && inputs.length > PitchShifter.feedbackInlet
        ? inputs[PitchShifter.feedbackInlet]
        : null;
    final Float32List? dampBuf =
        damp == null && inputs.length > PitchShifter.dampInlet
        ? inputs[PitchShifter.dampInlet]
        : null;
    final Float32List? mixBuf =
        mix == null && inputs.length > PitchShifter.mixInlet
        ? inputs[PitchShifter.mixInlet]
        : null;

    final bool isStSettled = _semitonesSmoother.isSettled;
    final bool isWinSettled = _windowSmoother.isSettled;
    final bool isFbSettled = _fbSmoother.isSettled;
    final bool isDampSettled = _dampSmoother.isSettled;
    final bool isMixSettled = _mixSmoother.isSettled;

    final double constRatio = (semitones != null && isStSettled)
        ? math.exp(
            _semitonesSmoother.current.fastClamp(_minSemitones, _maxSemitones) *
                _ln2Over12,
          )
        : 1.0;
    final double constWindowSamples = (windowSize != null && isWinSettled)
        ? (_windowSmoother.current * sampleRate).fastClamp(
            _minWindowSamples,
            maxWindowSamples,
          )
        : _minWindowSamples;
    final double constFb = (feedback != null && isFbSettled)
        ? _fbSmoother.current.fastClamp(-0.999, 0.999)
        : (feedback ?? 0.0).fastClamp(-0.999, 0.999);
    final double constDamp = (damp != null && isDampSettled)
        ? _dampSmoother.current.fastClamp(0.0, 1.0)
        : (damp ?? 0.0).fastClamp(0.0, 1.0);
    final double constDry = (mix != null && isMixSettled)
        ? equalPowerDry(_mixSmoother.current)
        : 0.0;
    final double constWet = (mix != null && isMixSettled)
        ? equalPowerWet(_mixSmoother.current)
        : 0.0;

    int writeIndex = _writeIndex;
    double phase0 = _phase;

    for (int i = 0; i < length; i++) {
      // Resolve pitch ratio R = 2^(semitones / 12).
      final double ratio;
      if (stBuf != null) {
        final st = stBuf[i].fastClamp(_minSemitones, _maxSemitones);
        ratio = math.exp(st * _ln2Over12);
      } else if (semitones != null) {
        if (!isStSettled) {
          final st = _semitonesSmoother.next().fastClamp(
            _minSemitones,
            _maxSemitones,
          );
          ratio = math.exp(st * _ln2Over12);
        } else {
          ratio = constRatio;
        }
      } else {
        ratio = 1.0;
      }

      // Resolve grain/window length in samples.
      final double winSamples;
      if (winBuf != null) {
        winSamples = (winBuf[i] * sampleRate).fastClamp(
          _minWindowSamples,
          maxWindowSamples,
        );
      } else if (windowSize != null) {
        if (!isWinSettled) {
          winSamples = (_windowSmoother.next() * sampleRate).fastClamp(
            _minWindowSamples,
            maxWindowSamples,
          );
        } else {
          winSamples = constWindowSamples;
        }
      } else {
        winSamples = constWindowSamples;
      }

      // Second tap is 180 degrees out of phase so its peak aligns with tap 0's
      // wrap point (where tap 0's Hann weight is exactly 0).
      double phase1 = phase0 + 0.5;
      if (phase1 >= 1.0) phase1 -= 1.0;

      final double delay0 = _minDelaySamples + phase0 * winSamples;
      final double delay1 = _minDelaySamples + phase1 * winSamples;

      // Complementary Hann weights: w0 + w1 == 1.0 using a single cos().
      final double w0 = 0.5 * (1.0 - math.cos(_twoPi * phase0));
      final double w1 = 1.0 - w0;

      // Resolve feedback, damping, and equal-power dry/wet gains.
      final double fb = fbBuf != null
          ? fbBuf[i].fastClamp(-0.999, 0.999)
          : (feedback != null
                ? (!isFbSettled
                      ? _fbSmoother.next().fastClamp(-0.999, 0.999)
                      : constFb)
                : constFb);
      final double dampCoef = dampBuf != null
          ? dampBuf[i].fastClamp(0.0, 1.0)
          : (damp != null
                ? (!isDampSettled
                      ? _dampSmoother.next().fastClamp(0.0, 1.0)
                      : constDamp)
                : constDamp);

      final double gainDry;
      final double gainWet;
      if (mixBuf != null) {
        final m = mixBuf[i];
        gainDry = equalPowerDry(m);
        gainWet = equalPowerWet(m);
      } else if (mix != null) {
        if (!isMixSettled) {
          final m = _mixSmoother.next();
          gainDry = equalPowerDry(m);
          gainWet = equalPowerWet(m);
        } else {
          gainDry = constDry;
          gainWet = constWet;
        }
      } else {
        gainDry = 0.0;
        gainWet = 0.0;
      }

      for (int c = 0; c < numChannels; c++) {
        final buf = buffers[c];
        final inSample = inputs[audioOffset + c][i];

        final tap0 = _readHermite(buf, mask, writeIndex, delay0);
        final tap1 = _readHermite(buf, mask, writeIndex, delay1);
        final wet = tap0 * w0 + tap1 * w1;

        // 1-pole lowpass damping in feedback path.
        final prevState = _dampStates[c];
        final damped = wet + dampCoef * (prevState - wet);
        _dampStates[c] = damped.abs() < 1e-15 ? 0.0 : damped;

        buf[writeIndex] = inSample + damped * fb;
        outputs[c][i] = inSample * gainDry + wet * gainWet;
      }

      // Advance shared phasor: dd/dn = 1 - R => dp/dn = (1 - R) / W.
      // Pitch up (R > 1) decreases delay; pitch down (R < 1) increases delay.
      phase0 += (1.0 - ratio) / winSamples;
      if (phase0 >= 1.0) {
        phase0 -= phase0.floorToDouble();
      } else if (phase0 < 0.0) {
        phase0 -= phase0.floorToDouble();
      }

      writeIndex = (writeIndex + 1) & mask;
    }

    _writeIndex = writeIndex;
    _phase = phase0;
  }
}

/// Convenience extension for attaching a [PitchShifter] to an [Outlet].
extension PitchShifterOutletExtension on Outlet {
  /// Inserts a mono [PitchShifter] on this outlet.
  PitchShifter pitchShifter({
    ControlParam<double> semitones = const .value(0.0),
    ControlParam<double> windowSize = const .value(0.05),
    ControlParam<double> feedback = const .value(0.0),
    ControlParam<double> damp = const .value(0.0),
    ControlParam<double> mix = const .value(1.0),
    double maxWindowSize = 0.2,
    double interpTime = 0.02,
  }) => PitchShifter.mono(
    input: this,
    semitones: semitones,
    windowSize: windowSize,
    feedback: feedback,
    damp: damp,
    mix: mix,
    maxWindowSize: maxWindowSize,
    interpTime: interpTime,
  );
}
