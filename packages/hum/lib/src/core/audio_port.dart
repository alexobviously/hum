import 'package:hum/hum.dart';

class Inlet({
  required final AudioNode node,
  required final int index,
  required final Outlet? source,
}) {
  @override
  bool operator ==(Object other) {
    if (other is! Inlet) return false;
    return node == other.node && index == other.index;
  }

  @override
  int get hashCode => Object.hash(node, index);
}

/// A node, composite, or port that produces an ordered list of audio channel
/// [Outlet]s (mono, stereo, or N-channel bus).
abstract interface class ChannelOut {
  /// Ordered audio channel outlets.
  List<Outlet> get audioOutlets;

  /// Number of audio channels (`audioOutlets.length`).
  int get numChannels;
}

/// A node, composite, or port that exposes a mono [Outlet].
abstract mixin class MonoOut implements ChannelOut {
  /// Primary mono output outlet.
  Outlet get outlet;

  @override
  List<Outlet> get audioOutlets => [outlet];

  @override
  int get numChannels => 1;
}

/// A node or composite that exposes a stereo `(left, right)` [Outlet] pair.
abstract mixin class StereoOut implements ChannelOut {
  /// Left stereo output outlet.
  Outlet get left;

  /// Right stereo output outlet.
  Outlet get right;

  @override
  List<Outlet> get audioOutlets => [left, right];

  @override
  int get numChannels => 2;
}

/// Mixin for polymorphic multi-channel nodes whose [outlets] represent `1`,
/// `2`, or `N` audio channels.
///
/// Implements [MonoOut], [StereoOut], and [ChannelOut] so mono/stereo
/// factories work directly in typed pipelines. Code inspecting channel count
/// dynamically should check [numChannels] / [audioOutlets] rather than
/// `is MonoOut` / `is StereoOut`.
mixin MultiChannelOut implements MonoOut, StereoOut, ChannelOut {
  /// Underlying ordered outlets from the implementing node.
  List<Outlet> get outlets;

  @override
  Outlet get outlet => outlets.first;

  @override
  Outlet get left => outlets[0];

  @override
  Outlet get right => outlets[1];

  @override
  List<Outlet> get audioOutlets => outlets;

  @override
  int get numChannels => outlets.length;
}

class Outlet({required final AudioNode node, required final int index})
    with MonoOut {
  @override
  Outlet get outlet => this;

  @override
  bool operator ==(Object other) {
    if (other is! Outlet) return false;
    return node == other.node && index == other.index;
  }

  @override
  int get hashCode => Object.hash(node, index);
}
