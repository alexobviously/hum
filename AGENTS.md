# AGENTS.md

Guidance for coding agents working in the `hum` Dart/Flutter audio DSP monorepo.

## Workspace Overview

This is a Dart Pub workspace (`resolution: workspace`) containing:

- `packages/hum` — Core DSP engine, declarative graph compiler/differ, nodes, `AudioHost` (`SyncAudioHost`, `IsolateAudioHost`), MIDI message/receiver primitives, and WAV I/O.
  - `package:hum/hum.dart` **must remain pure Dart** (no `dart:io`, works on VM, JS, and Wasm).
  - `package:hum/io.dart` holds `dart:io`-dependent code (`IsolateAudioHost`, WAV file I/O, subprocess I/O).
- `packages/hum_cpal` — Native real-time audio I/O via Rust `cpal` + lock-free `rtrb` ring buffers over Dart FFI.
- `packages/hum_codecs` — Cross-platform audio decoding via Rust `symphonia` (native) and Web Audio `decodeAudioData` (web).
- `packages/hum_midi` — Cross-platform hardware/virtual MIDI I/O via Rust `midir` (desktop/iOS) and Web MIDI (web).
- `packages/hum_web` — Browser Web Audio API (`AudioWorklet`) output/input bridge (JS & Dart2Wasm).
- `packages/hum_flutter` — Platform-adaptive Flutter facade (`HumAudioSession`, `HumAudioController`) selecting `hum_cpal` on native and `hum_web` on browsers.
- `examples/synth` — Polyphonic terminal synth showcasing `hum` + `hum_cpal` + `hum_midi`.

Root `pubspec.yaml` sets `hooks.user_defines.<pkg>.local_build: true` for `hum_cpal`, `hum_codecs`, and `hum_midi` so local Rust edits compile from source via `rustup` (matching each crate's `rust-toolchain.toml`).

## Real-Time DSP Rules (`AudioProcessor.process()`)

Audio callbacks run under strict real-time deadlines. **Zero heap allocations** inside `AudioProcessor.process()` and hot-loop helpers:

- **Never call `num.clamp(lo, hi)` in `process()`.** Dart's `num.clamp` returns `num` and heap-boxes `double`s on the VM. Always use `.fastClamp(lo, hi)` (defined in `packages/hum/lib/src/nodes/utils/clamp.dart`) or plain comparisons.
- **Never allocate** lists, maps, sets, closures, records, or objects inside `process()`. Pre-allocate `Float32List` / `Int32List` / parallel arrays in the constructor or lazily when `vectorSize` / `sampleRate` changes.
- **Hot-loop polling methods** (e.g. `takeStreamNotices()`) must return `const []` / `const {}` when empty so steady-state polling allocates nothing.
- **Keep DSP math in `process()` self-contained.** Do not perform string formatting, logging, or `dart:io` calls inside processors.
- **Sanitize / smooth parameters.** Use `SmoothedValue` for user-facing scalar parameters that can zipper at block boundaries.

## Declarative Graph & Isolate Safety

- `AudioNode`, `AudioOutput`, `AudioInput`, `params`, and `EventNode` events travel across Dart isolate boundaries (`IsolateAudioHost`). Store only isolate-sendable values (primitives, enums, records, typed data, sendable descriptors) — never `Function` closures, `ReceivePort`s, or FFI `Pointer`s.
- Keep `fixedProps` (triggers processor rebuild) vs. `dynamicProps` / `params` (in-place `update()` without audio glitch) accurate on every `AudioNode`.
- Mixins on generic `AudioNode<P>` (such as `EventNode<T, P>`) must carry `P` to avoid `conflicting_generic_interfaces`.

## Dart Style & Language Features

- Target SDK is **Dart 3.14+**. Prefer primary constructors (`class Foo({required final int bar})`) and dot-shorthands (`.value(440)`, `.float32`, `.deviceChanged`) in new code.
- Keep `dart analyze` at **0 issues** across the entire workspace.
- Format Dart changes with `./bin/format --apply` (check with `./bin/format`).

## Rust & Dart Native Assets (`hum_cpal`, `hum_codecs`, `hum_midi`)

- **Never allocate, lock, or block** inside CPAL or `midir` real-time audio/MIDI callbacks. Communicate with Dart via lock-free `rtrb` ring buffers and `Atomic*`s (e.g. atomic bitmasks for non-fatal notices).
- **FFI safety:** Handle null pointers safely in every `#[unsafe(no_mangle)] pub unsafe extern "C" fn`, guard panics with `catch_unwind` on creation/string-returning paths, and pair every Rust-allocated C string with `*_free_string`.
- Mark non-blocking leaf FFI calls `@Native(..., isLeaf: true)` in Dart.
- **`hook/` must contain only `build.dart`** (and `link.dart` if ever added). `pub.dev` rejects extra Dart files inside `hook/`; place shared hook helpers under `lib/src/hook/`.
- Any change to Rust `#[unsafe(no_mangle)]` symbols or behavior requires re-running the package's release workflow (`.github/workflows/release_<pkg>.yml`) and updating `lib/src/hook/prebuilt_hashes.dart` before publishing to `pub.dev`.
- Format and lint Rust changes with `./bin/format_rust --apply` and `cargo clippy --manifest-path packages/<pkg>/rust/Cargo.toml --all-targets -- -D warnings`.

## Commands & Verification

```bash
# Format checks
./bin/format
./bin/format_rust

# Static analysis (entire workspace)
dart analyze

# Unit tests
./bin/test                              # All workspace packages
./bin/test packages/hum/test            # Core hum only (no Rust needed)
cd packages/hum_cpal && dart test       # Triggers hook/build.dart
cd packages/hum_web && dart test -p chrome && dart test -p chrome -c dart2wasm

# Rust checks (per crate: hum_cpal, hum_codecs, hum_midi)
cargo clippy --manifest-path packages/hum_cpal/rust/Cargo.toml --all-targets -- -D warnings
cargo test --manifest-path packages/hum_cpal/rust/Cargo.toml

# AOT CLI builds with native assets (do not use `dart compile exe` — it skips build hooks)
cd examples/synth && dart build cli -o temp/build
```

## Common Pitfalls

- **Record returns in per-sample helpers:** Returning a Dart record like `(double lp, double hp)` from a helper called inside `process()` can heap-allocate on every sample if not inlined/scalar-replaced. Write to scalar fields on the processor instead.
- **Buffer aliasing & `context.epoch`:** The graph compiler reuses wire buffers via graph coloring, and `canProcessInPlace` nodes may share `inputs` and `outputs`. Any processor caching `Float32x4List` SIMD views over wire buffers must invalidate them when `context.epoch` changes.
- **Cross-target `hum` (`VM` / `dart2js` / `dart2wasm`):** Avoid `Int64List` in `package:hum/hum.dart` (unsupported on `dart2js`), and in `hum_web` pass `scratch.toJS` without a transfer list so staging buffers remain reusable across both `dart2wasm` and `dart2js`.
- **Native asset tests:** Always run `dart test` from inside `packages/<pkg>` (or via `./bin/test`) so Dart runs `hook/build.dart`.
- **Terminal CLI teardown (`dart:io`):** Restore `stdin.lineMode` and `stdin.echoMode` *before* awaiting `stdinSub.cancel()` to avoid `EBADF` (`errno = 9`).
