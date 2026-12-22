/// Expressive pipe-based embedded DSL for building `hum` audio graphs.
///
/// ```dart
/// import 'package:hum/dsl.dart';
///
/// final graph = sine(220) >> lpf(800) >> pan(0.2) >> delay(0.25) >> verb() >>> out;
/// ```
library;

export 'src/dsl/ops/dynamics.dart';
export 'src/dsl/ops/effects.dart';
export 'src/dsl/ops/filters.dart';
export 'src/dsl/ops/modulation.dart';
export 'src/dsl/ops/routing.dart';
export 'src/dsl/ops/sources.dart';
export 'src/dsl/signal.dart';
export 'src/dsl/stage.dart';
