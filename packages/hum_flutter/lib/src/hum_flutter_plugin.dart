/// Dart-only plugin entrypoint for non-Android native platforms (iOS, macOS,
/// Linux, and Windows).
///
/// Native audio I/O is handled via Dart Native Assets (`hum_cpal`), so no
/// platform-channel registration is required outside Android.
///
/// We need this so that pub.dev recognises that hum_flutter supports all
/// the platforms it supports (since we explicitly declare an android plugin).
final class HumFlutterPlugin {
  /// Called automatically by Flutter's generated plugin registrant.
  static void registerWith() {}
}
