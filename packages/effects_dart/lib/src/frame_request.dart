// The request of a frame of a composition: the one place its keys are named, for the engine that sends
// them and for the document that watches them go by. A frame is a door of the engine's own, which its
// method table does not hold, so the surface the facade is generated from names none of them; the
// tests hold them to the parent's two SDKs and to the engine's refusal of a key it does not take.

import 'generated/item_reference.dart';
import 'request_fields.dart';

/// The six arguments of every typed frame call, each under the key the engine reads it by.
Map<String, Object?> _arguments({
  ItemReference? comp,
  double? time,
  int? frame,
  int? maxSide,
  double? scale,
  bool? transparent,
}) => <String, Object?>{
  'comp': comp,
  'time': time,
  'frame': frame,
  'maxSide': maxSide,
  'scale': scale,
  'transparent': transparent,
};

/// The request the six arguments make: one left out is a key not sent, and each is checked to be
/// JSON under its own key.
Map<String, Object?> frameRequest({
  required ItemReference? comp,
  required double? time,
  required int? frame,
  required int? maxSide,
  required double? scale,
  required bool? transparent,
}) => requestFields(
  _arguments(
    comp: comp,
    time: time,
    frame: frame,
    maxSide: maxSide,
    scale: scale,
    transparent: transparent,
  ),
);

/// The keys of the six arguments, in the order the engine names them when it refuses a key a frame
/// does not take.
final List<String> frameKeys = List<String>.unmodifiable(_arguments().keys);

/// Whether the frame [params] ask for is one of a composition the project holds, which is rendered
/// and changes nothing in the document: every key of it is one a typed frame call sends.
///
/// A frame asked for with any other key may change the document, one this package does not know
/// yet included: a template's makes an instance in the project before it renders it.
bool changesNothing(Map<String, Object?> params) =>
    params.keys.every(frameKeys.contains);
