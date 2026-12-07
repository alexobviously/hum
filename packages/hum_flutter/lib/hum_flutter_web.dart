import 'package:flutter_web_plugins/flutter_web_plugins.dart';

/// Web plugin registration entrypoint for `hum_flutter`.
///
/// Browser audio I/O is handled via `hum_web` (`AudioWorklet`) directly from
/// Dart, so no platform-channel registration is required.
///
/// This doesn't do anything but we need it so pub.dev can detect that
/// hum_flutter supports web.
final class HumFlutterWebPlugin {
  /// Called automatically by Flutter's generated web plugin registrant.
  static void registerWith(Registrar registrar) {}
}
