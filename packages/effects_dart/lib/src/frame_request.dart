// The request of a frame of a composition: the one place its arguments are written as a request, for
// the engine that sends it and for the document that watches it go by. A frame is a door of the
// engine's own, which its method table does not hold: its keys and its mark are those the parent's
// facade model gives the door.

import 'generated/engine_doors.dart';
import 'generated/item_reference.dart';
import 'request_fields.dart';

/// The request the arguments of every typed frame call make: one left out is a key not sent, and each
/// is checked to be JSON under its own key.
Map<String, Object?> frameRequest({
  required ItemReference? comp,
  required double? time,
  required int? frame,
  required int? maxSide,
  required double? scale,
  required bool? transparent,
}) => requestFields(<String, Object?>{
  FrameDoorKeys.comp: comp,
  FrameDoorKeys.time: time,
  FrameDoorKeys.frame: frame,
  FrameDoorKeys.maxSide: maxSide,
  FrameDoorKeys.scale: scale,
  FrameDoorKeys.transparent: transparent,
});

/// Whether the frame [params] ask for is one of a composition the project holds, which is rendered
/// and changes nothing in the document: every key of it is one the engine's door for such a frame
/// takes, and the engine's surface marks that door as changing nothing.
///
/// A frame asked for with any other key may change the document, one this package does not know
/// yet included: a template's makes an instance in the project before it renders it.
bool changesNothing(Map<String, Object?> params) =>
    EngineDoors.changingNothing.contains(EngineDoors.frame) &&
    params.keys.every(EngineDoors.keysOf[EngineDoors.frame]!.contains);
