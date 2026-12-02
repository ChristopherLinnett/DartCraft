// What the inspector's calls take and answer, as values: the clock a keyframe's time is on, where
// the engine says a keyframe is, the effect it added, what it made of an expression, and the
// layers an inspector shows.

import 'package:flutter/foundation.dart';

/// The clock a keyframe's time is told on.
///
/// A keyframe lives in its layer's own time, which starts where the layer does and runs at the
/// layer's stretch, and it shows in a timeline at a time of the composition. The engine answers
/// both for every keyframe, and takes either.
enum KeyClock {
  /// The layer's own time: what a property tree's keyframes and the selection give, and a
  /// property's keyframes as `layerTime`.
  layer,

  /// The composition's time, where a timeline draws the keyframe and where the playhead is: a
  /// property's keyframes give it as `compTime`.
  composition,
}

/// Where a keyframe is, as the engine answered it for a call that made, moved or removed it, and
/// what the engine warned of as it answered.
@immutable
final class KeyframeTime {
  /// The keyframe at [layer] seconds of its layer's time, which is [composition] seconds of the
  /// composition's, which the engine answered with [warning], if it warned of anything.
  const KeyframeTime({
    required this.layer,
    required this.composition,
    this.warning,
  });

  /// The keyframe's time in its layer, in seconds.
  final double layer;

  /// The keyframe's time in the composition, in seconds.
  final double composition;

  /// What the engine warns of, in its own words, or `null` when it warns of nothing: a keyframe
  /// outside the time its layer shows, which is kept all the same. Advice that comes in a shape
  /// this package does not read is told in this package's own words, with the value as it came,
  /// beside an answer that stands.
  final String? warning;

  /// The keyframe's time on [clock], in seconds.
  double on(KeyClock clock) => switch (clock) {
    KeyClock.layer => layer,
    KeyClock.composition => composition,
  };

  @override
  bool operator ==(Object other) =>
      other is KeyframeTime &&
      other.layer == layer &&
      other.composition == composition &&
      other.warning == warning;

  @override
  int get hashCode => Object.hash(layer, composition, warning);

  @override
  String toString() =>
      'KeyframeTime(layer: $layer, composition: $composition'
      '${warning == null ? '' : ', warning: $warning'})';
}

/// What the engine answered for a keyframe it was asked to add.
@immutable
final class AddedKeyframe {
  /// The keyframe at [time], on a property that holds [count] keyframes now.
  const AddedKeyframe({required this.time, required this.count, this.warning});

  /// Where the keyframe is: the frame nearest to the time asked for.
  final KeyframeTime time;

  /// How many keyframes the property holds now. A keyframe added where one was replaces its
  /// value, and the count stays.
  final int count;

  /// What the engine warns of, in its own words, or `null` when it warns of nothing: a keyframe
  /// outside the time its layer shows, which is kept all the same. Advice that comes in a shape
  /// this package does not read is told in this package's own words, with the value as it came,
  /// beside an answer that stands.
  final String? warning;

  @override
  bool operator ==(Object other) =>
      other is AddedKeyframe &&
      other.time == time &&
      other.count == count &&
      other.warning == warning;

  @override
  int get hashCode => Object.hash(time, count, warning);

  @override
  String toString() =>
      'AddedKeyframe($time, count: $count'
      '${warning == null ? '' : ', warning: $warning'})';
}

/// The effect the engine added to a layer.
@immutable
final class AddedEffect {
  /// The instance [uid] of [effect], at [path].
  const AddedEffect({
    required this.effect,
    required this.uid,
    required this.path,
  });

  /// The id of the effect, in the engine's name for it, whichever of its id and its name asked
  /// for it.
  final String effect;

  /// The uid of the group the layer's property tree holds for the instance, which names it in a
  /// call for as long as the layer holds it.
  final int uid;

  /// The path of that group from the layer, which is the instance's place among the layer's
  /// effects, and so changes when they are reordered.
  final String path;

  @override
  bool operator ==(Object other) =>
      other is AddedEffect &&
      other.effect == effect &&
      other.uid == uid &&
      other.path == path;

  @override
  int get hashCode => Object.hash(effect, uid, path);

  @override
  String toString() => 'AddedEffect($effect, uid: $uid, path: $path)';
}

/// What the engine made of an expression it was given, or of one it was told to switch.
@immutable
final class ExpressionAnswer {
  /// The answer that the property holds [expression] now, which the engine could not read when
  /// [error] says why.
  const ExpressionAnswer({this.expression, this.error});

  /// The text of the expression the property holds now, or `null` when it holds none.
  final String? expression;

  /// Why the engine could not read the expression, in its own words, or `null` when it could. The
  /// engine keeps the text of an expression it cannot read and switches it off.
  ///
  /// An expression that is read and then fails as it is evaluated is no failure of the call: the
  /// property's slice says so, with its `expressionError`.
  final String? error;

  @override
  bool operator ==(Object other) =>
      other is ExpressionAnswer &&
      other.expression == expression &&
      other.error == error;

  @override
  int get hashCode => Object.hash(expression, error);

  @override
  String toString() =>
      'ExpressionAnswer(${expression ?? 'none'}'
      '${error == null ? '' : ', error: $error'})';
}

/// The layers an inspector shows: those selected in the active composition.
@immutable
final class InspectedLayers {
  /// The [layers] selected in [composition].
  const InspectedLayers({required this.composition, required this.layers});

  /// The id of the active composition, which asks the document for its slices.
  final int composition;

  /// The ids of the layers selected in it, in the engine's order; none when nothing is selected.
  /// Each asks the composition's slices for its own: its row, its property tree, a property.
  final List<int> layers;

  @override
  bool operator ==(Object other) =>
      other is InspectedLayers &&
      other.composition == composition &&
      listEquals(other.layers, layers);

  @override
  int get hashCode => Object.hash(composition, Object.hashAll(layers));

  @override
  String toString() =>
      'InspectedLayers(composition: $composition, layers: $layers)';
}
