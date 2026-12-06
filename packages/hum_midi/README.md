# hum_midi

Cross-platform hardware and virtual MIDI I/O for [`hum`](https://pub.dev/packages/hum).

## Platform Support

| Platform | Backend | Notes |
|---|---|---|
| macOS, Linux, Windows, iOS | Rust [`midir`](https://github.com/Boddlnagg/midir) (Native Assets) | Hardware ports + virtual ports (Unix) |
| Web (JS & Wasm) | Browser Web MIDI API | Hardware ports (requires user permission / HTTPS) |
| Android | *Planned* | Throws `UnsupportedError` for now |

## Quick Start

```dart
import 'package:hum/hum.dart';
import 'package:hum_midi/hum_midi.dart';

// Wire a MidiReceiver into your Hum graph
final midi = MidiReceiver.poly(8);
// ... connect midi.voices to oscillators / envelopes and host.setGraph(...)
final channel = midi.events(host)!;

// Open a hardware MIDI controller and forward messages straight into Hum
final inputs = await HumMidi.listInputs();
final connection = await HumMidi.openInput(inputs.first);
final sub = connection.messages.listen(channel.send);

// Clean up when done
await sub.cancel();
await connection.close();
```
