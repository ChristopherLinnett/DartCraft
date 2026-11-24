// What a composition holds, as the document's slices give it: its own figures, its layers and its
// work area.

import 'package:dart_craft/dart_craft.dart';
import 'package:flutter/foundation.dart';

/// A composition's own figures.
@immutable
final class CompositionState {
  /// The composition of [width] by [height] pixels.
  const CompositionState({
    required this.width,
    required this.height,
    required this.frameRate,
    required this.duration,
    required this.background,
    required this.resolution,
  });

  /// The width, in pixels.
  final int width;

  /// The height, in pixels.
  final int height;

  /// The frame rate, in frames a second.
  final double frameRate;

  /// The duration, in seconds.
  final double duration;

  /// The background colour.
  final RgbColor background;

  /// The resolution the composition is viewed at, in the engine's word for it.
  final String resolution;

  @override
  bool operator ==(Object other) =>
      other is CompositionState &&
      other.width == width &&
      other.height == height &&
      other.frameRate == frameRate &&
      other.duration == duration &&
      other.background == background &&
      other.resolution == resolution;

  @override
  int get hashCode =>
      Object.hash(width, height, frameRate, duration, background, resolution);

  @override
  String toString() =>
      'CompositionState($width x $height, frameRate: $frameRate, '
      'duration: $duration, background: $background, '
      'resolution: $resolution)';
}

/// The part of a composition's time the preview and a render keep to.
@immutable
final class WorkArea {
  /// The work area from [start] to [end], in seconds.
  const WorkArea({required this.start, required this.end});

  /// Where the work area starts, in seconds.
  final double start;

  /// Where the work area ends, in seconds.
  final double end;

  @override
  bool operator ==(Object other) =>
      other is WorkArea && other.start == start && other.end == end;

  @override
  int get hashCode => Object.hash(start, end);

  @override
  String toString() => 'WorkArea(start: $start, end: $end)';
}

/// A layer's switches, as the timeline shows them.
@immutable
final class LayerSwitches {
  /// The switches of a layer.
  const LayerSwitches({
    required this.video,
    required this.audio,
    required this.solo,
    required this.locked,
    required this.shy,
    required this.collapse,
    required this.quality,
    required this.sampling,
    required this.effects,
    required this.frameBlend,
    required this.motionBlur,
    required this.adjustment,
    required this.threeD,
    required this.guide,
  });

  /// Whether the layer's video switch is on.
  final bool video;

  /// Whether the layer's audio switch is on.
  final bool audio;

  /// Whether the layer is soloed.
  final bool solo;

  /// Whether the layer is locked.
  final bool locked;

  /// Whether the layer is shy.
  final bool shy;

  /// Whether the layer's collapse switch is on.
  final bool collapse;

  /// The quality the layer is drawn at, in the engine's word for it.
  final String quality;

  /// How the layer is sampled, in the engine's word for it.
  final String sampling;

  /// Whether the layer's effects switch is on.
  final bool effects;

  /// How the layer blends frames, in the engine's word for it.
  final String frameBlend;

  /// Whether the layer's motion blur switch is on.
  final bool motionBlur;

  /// Whether the layer is an adjustment layer.
  final bool adjustment;

  /// Whether the layer is a 3D layer.
  final bool threeD;

  /// Whether the layer is a guide layer.
  final bool guide;

  @override
  bool operator ==(Object other) =>
      other is LayerSwitches &&
      other.video == video &&
      other.audio == audio &&
      other.solo == solo &&
      other.locked == locked &&
      other.shy == shy &&
      other.collapse == collapse &&
      other.quality == quality &&
      other.sampling == sampling &&
      other.effects == effects &&
      other.frameBlend == frameBlend &&
      other.motionBlur == motionBlur &&
      other.adjustment == adjustment &&
      other.threeD == threeD &&
      other.guide == guide;

  @override
  int get hashCode => Object.hash(
    video,
    audio,
    solo,
    locked,
    shy,
    collapse,
    quality,
    sampling,
    effects,
    frameBlend,
    motionBlur,
    adjustment,
    threeD,
    guide,
  );

  @override
  String toString() =>
      'LayerSwitches(video: $video, audio: $audio, solo: $solo, '
      'locked: $locked, shy: $shy, collapse: $collapse, quality: $quality, '
      'sampling: $sampling, effects: $effects, frameBlend: $frameBlend, '
      'motionBlur: $motionBlur, adjustment: $adjustment, threeD: $threeD, '
      'guide: $guide)';
}

/// The layer another layer takes its track matte from, and how.
@immutable
final class TrackMatte {
  /// The matte taken from [layer] as [kind].
  const TrackMatte({required this.layer, required this.kind});

  /// The id of the layer the matte is taken from.
  final int layer;

  /// What of that layer makes the matte, in the engine's words for it.
  final String kind;

  @override
  bool operator ==(Object other) =>
      other is TrackMatte && other.layer == layer && other.kind == kind;

  @override
  int get hashCode => Object.hash(layer, kind);

  @override
  String toString() => 'TrackMatte(layer: $layer, kind: $kind)';
}

/// One layer of a composition, as a row of the timeline shows it.
@immutable
final class LayerState {
  /// The layer with the given [id].
  const LayerState({
    required this.id,
    required this.index,
    required this.name,
    required this.type,
    required this.label,
    required this.inPoint,
    required this.outPoint,
    required this.start,
    required this.stretch,
    required this.blendMode,
    required this.switches,
    this.parent,
    this.trackMatte,
  });

  /// The layer's id, which names it in a call and asks its composition for its slices, for as
  /// long as the composition lists it.
  final int id;

  /// The layer's place in the composition, counted from one at the top.
  final int index;

  /// The layer's name.
  final String name;

  /// What kind of layer it is, in the engine's word for it.
  final String type;

  /// The name of the layer's label colour.
  final String label;

  /// Where the layer starts to show, in seconds of the composition's time.
  final double inPoint;

  /// Where the layer stops showing, in seconds of the composition's time.
  final double outPoint;

  /// Where the layer's own time starts, in seconds of the composition's time.
  final double start;

  /// The layer's time stretch, in percent.
  final double stretch;

  /// The layer's blend mode, in the engine's words for it.
  final String blendMode;

  /// The layer's switches.
  final LayerSwitches switches;

  /// The id of the layer this one is parented to, or `null` when it has no parent.
  final int? parent;

  /// The layer's track matte, or `null` when it has none.
  final TrackMatte? trackMatte;

  @override
  bool operator ==(Object other) =>
      other is LayerState &&
      other.id == id &&
      other.index == index &&
      other.name == name &&
      other.type == type &&
      other.label == label &&
      other.inPoint == inPoint &&
      other.outPoint == outPoint &&
      other.start == start &&
      other.stretch == stretch &&
      other.blendMode == blendMode &&
      other.switches == switches &&
      other.parent == parent &&
      other.trackMatte == trackMatte;

  @override
  int get hashCode => Object.hash(
    id,
    index,
    name,
    type,
    label,
    inPoint,
    outPoint,
    start,
    stretch,
    blendMode,
    switches,
    parent,
    trackMatte,
  );

  @override
  String toString() => 'LayerState(id: $id, index: $index, name: $name)';
}

/// The layers of a composition.
@immutable
final class CompositionLayers {
  /// The [layers] of a composition, from the top one down.
  const CompositionLayers(this.layers);

  /// Every layer of the composition, from the top one down.
  final List<LayerState> layers;

  @override
  bool operator ==(Object other) =>
      other is CompositionLayers && listEquals(other.layers, layers);

  @override
  int get hashCode => Object.hashAll(layers);

  @override
  String toString() => 'CompositionLayers($layers)';
}
