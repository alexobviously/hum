/// Expressive pipe-based embedded DSL for building `hum` audio graphs.
///
/// ```dart
/// import 'package:hum/dsl.dart';
///
/// final graph = sine(220) >> lpf(800) >> pan(0.2) >> delay(0.25) >> verb() >>> out;
/// ```
library;

export 'src/dsl/ops.dart';
export 'src/dsl/signal.dart';
export 'src/dsl/stage.dart';
