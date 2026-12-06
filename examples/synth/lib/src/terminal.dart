import 'dart:async';
import 'dart:io' show stdin, stdout;

import 'ansi.dart';

/// Manages raw terminal mode, the alternate screen buffer, and a shared
/// broadcast input stream over `stdin`.
///
/// In `dart:io`, cancelling a subscription directly on `stdin` closes the
/// underlying file descriptor. Keeping a single subscription inside
/// [TerminalSession] allows multiple UI screens (e.g. MIDI picker -> synth)
/// to subscribe and unsubscribe cleanly without breaking `stdin`.
class TerminalSession._({
  required final bool _oldLineMode,
  required final bool _oldEchoMode,
}) {
  this {
    _stdinSub = stdin.listen(_inputController.add);
  }

  final StreamController<List<int>> _inputController =
      StreamController<List<int>>.broadcast();
  late final StreamSubscription<List<int>> _stdinSub;
  bool _disposed = false;

  /// Broadcast stream of raw byte chunks read from `stdin`.
  Stream<List<int>> get input => _inputController.stream;

  /// Enters raw mode, switches to the alternate screen buffer, and hides the
  /// cursor.
  static TerminalSession enter() {
    final oldLineMode = stdin.lineMode;
    final oldEchoMode = stdin.echoMode;
    stdin.lineMode = false;
    stdin.echoMode = false;
    stdout.write('$ansiAltScreenEnter$ansiCursorHide');

    return TerminalSession._(
      oldLineMode: oldLineMode,
      oldEchoMode: oldEchoMode,
    );
  }

  /// Restores terminal modes and exits the alternate screen buffer.
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;

    // Restore line/echo modes BEFORE cancelling the stdin subscription,
    // because cancelling stdin closes its file descriptor in dart:io.
    stdin.lineMode = _oldLineMode;
    stdin.echoMode = _oldEchoMode;
    stdout.write('$ansiCursorShow$ansiAltScreenExit');

    await _stdinSub.cancel();
    await _inputController.close();
  }
}
