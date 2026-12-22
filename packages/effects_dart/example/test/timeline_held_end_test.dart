// A trim drag moves the end the engine holds: the controller over the stand-in composition, with
// no widget, after a change the engine took that no round of the document has read yet.

import 'package:effects_dart/effects_dart.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../test/support/document_harness.dart';
import '../../test/support/expected_requests.dart';
import '../../test/support/manual_frames.dart';
import '../../test/support/recording_transport.dart';
import '../../test/support/sent_params.dart';
import 'stand_in_engine.dart';
import 'timeline_fake.dart' hide settle;

/// The one layer of the composition the tests drag.
const int layerId = 4;

/// The layer another drag moves, which holds a burst open.
const int otherId = 28;

/// The command's requests among those [engine] was sent, in order: a round's reads are lines, not
/// requests.
List<SentParams> commandsSent(StandInEngine engine) => commandParamsOf(<Sent>[
  for (final String line in engine.sent)
    if (line.startsWith('exec '))
      (method: 'exec', json: line.substring('exec '.length)),
]);

void main() {
  for (final (String name, bool inPoints) in <(String, bool)>[
    ('out', false),
    ('in', true),
  ]) {
    test('a drag of the $name point goes on from the point the engine took '
        'before it, which no round has read', () async {
      final FakeComposition fake = FakeComposition.named(<String>['A', 'B']);
      final StandInEngine engine = fake.engine();
      final EffectsDocument document = EffectsDocument(
        engine,
        heavyReadLength: 0,
      );
      addTearDown(document.dispose);
      final ManualFrames frames = ManualFrames();
      final TimelineController timeline = TimelineController(
        document,
        frames: frames,
      );
      double point() =>
          inPoints ? fake.layer(layerId).inPoint : fake.layer(layerId).outPoint;

      // The slice reads the layers once.
      final DocumentSlice<CompositionLayers> layers = document
          .composition(FakeComposition.id)
          .layers;
      layers.addListener(() {});
      await settle();
      LayerState read() => layers.value!.layers.firstWhere(
        (LayerState layer) => layer.id == layerId,
      );
      expect(inPoints ? read().inPoint : read().outPoint, point());

      final double before = point();
      final double written = inPoints ? 2 : 8;
      // A drag of another layer holds a burst open, and a composition is read only once no burst is
      // open when every read of it is heavy: so the slice is as it was while the engine takes the
      // written point.
      final DocumentGesture<double> other = timeline.beginMove(
        composition: FakeComposition.id,
        layers: <int>[otherId],
        frameRate: 30,
      )..update(1);
      frames.frame();
      await settle();
      await timeline.trim(
        composition: FakeComposition.id,
        layers: <int>[layerId],
        inPoint: inPoints ? written : null,
        outPoint: inPoints ? null : written,
      );
      await settle();
      expect(point(), written, reason: 'the engine took the written point');
      expect(
        inPoints ? read().inPoint : read().outPoint,
        before,
        reason: 'the slice still holds the point from before it',
      );

      final int sentBefore = commandsSent(engine).length;
      final DocumentGesture<double> drag =
          (inPoints ? timeline.beginTrimIn : timeline.beginTrimOut)(
            composition: FakeComposition.id,
            layers: <int>[layerId],
            frameRate: 30,
          );
      // Two calls, the second of which is where a point weighed from the slice's older one
      // differs: it is sent what the first already moved.
      final double first = inPoints ? 1 : -1;
      final double second = inPoints ? 2 : -2;
      drag.update(first);
      frames.frame();
      await settle();
      drag.update(second);
      frames.frame();
      await settle();
      // Each end waits for the other burst's, which is when the heavy read is made.
      await Future.wait(<Future<Object?>>[drag.end(), other.end()]);

      expect(point(), written + second, reason: 'from the written point');
      final List<SentParams> sent = commandsSent(engine).sublist(sentBefore);
      final String undoStep = undoStepOf(
        EngineCommandIds.layerTiming,
        sent.first,
      );
      await expectMadeBy(sent, (
        EffectsEngine engine,
        Map<String, Object?> Function(int composition) inComposition,
      ) async {
        for (final double amount in <double>[first, second - first]) {
          await engine.layer.timing(
            layers: <int>[layerId],
            inDelta: inPoints ? amount : null,
            outDelta: inPoints ? null : amount,
            merge: undoStep,
            extra: inComposition(FakeComposition.id),
          );
        }
      });
    });
  }
}
