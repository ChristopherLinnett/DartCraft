// What the lifecycle's measuring program does once its deadline has come, run on the host over a stand-in engine: the
// rows name the call that was in flight, and once that call answers, as one may in the moments before the program
// exits, the program begins no call after it, writes nothing, shows nothing new and asks the hand for nothing.

import 'dart:convert';

import 'package:app_trip/held_native.dart';
import 'package:app_trip/program_run.dart';
import 'package:flutter/widgets.dart' show Text, Texture;
import 'package:flutter_test/flutter_test.dart';

import '../../tool/measure_lifecycle.dart'
    show MeasuringScreen, measureLifecycle, playSeconds;

void main() {
  for (final (String part, String kind, int nth, List<String> waitingOn)
      in <(String, String, int, List<String>)>[
        // Three calls the program makes before it begins the part.
        ('memory', 'memory', 0, <String>['memoryNow']),
        ('memory', 'request', 0, <String>['the GPU\'s start']),
        ('memory', 'create', 0, <String>['the preview\'s start']),
        ('turn', 'show', 0, <String>['the part turn', 'the show at rest']),
        (
          'turn',
          'size',
          0,
          <String>['the part turn', 'the size 2400x1800, rest'],
        ),
        (
          'turn',
          'show',
          1,
          <String>['the part turn', 'the frame at the size 2400x1800, rest'],
        ),
        ('freeze', 'play', 0, <String>['the part freeze', 'the play']),
        (
          'freeze',
          'frame',
          0,
          <String>['the part freeze', 'frameBytes call 0'],
        ),
        (
          'trips',
          'show',
          0,
          <String>['the part trips', 'the show before the trips with a play'],
        ),
        (
          'memory',
          'show',
          0,
          <String>['the part memory', 'the show before the warnings'],
        ),
        // The memory was read once before the part began.
        ('memory', 'memory', 1, <String>['the part memory', 'memoryNow']),
        (
          'playhead',
          'show',
          0,
          <String>[
            'the part playhead',
            'the show before the play at 1.0, a frame busy 0 ms',
          ],
        ),
        (
          'playhead',
          'play',
          0,
          <String>['the part playhead', 'the play at 1.0, a frame busy 0 ms'],
        ),
      ]) {
    testWidgets(
      '${waitingOn.join(', ')}, in flight at the deadline of a run of '
      '$part, is the last call begun, whatever it answers',
      (WidgetTester tester) async {
        final HeldNative native = HeldNative(kind, nth)
          ..install(tester.binding.defaultBinaryMessenger);
        final ProgramRun program = ProgramRun('lc1b_rows.jsonl');
        String said() => tester.widget<Text>(find.byType(Text)).data!;
        List<int> textures() => <int>[
          for (final Texture one in tester.widgetList(find.byType(Texture)))
            one.textureId,
        ];
        await tester.pumpWidget(const MeasuringScreen());
        await tester.runAsync(() async {
          bool over = false;
          final Future<void> measured = program
              .of(() => measureLifecycle(part, limit: heldRunLimit))
              .whenComplete(() => over = true);
          // A turn is taken once a frame has been laid out, which only a pump draws here.
          while (!over) {
            await tester.pump();
            await Future<void>.delayed(const Duration(milliseconds: 20));
          }
          await measured;
          expect(program.printed.last, 'LC1B DONE');
          expect(jsonDecode(program.kept.last), <String, Object?>{
            'kind': 'overdue',
            'wallMillis': isA<int>(),
            'limitSeconds': heldRunLimit.inMilliseconds / 1000,
            'waitingOn': waitingOn,
          });
          final List<String> asked = <String>[...native.asked];
          final List<String> kept = program.kept;
          final int printed = program.printed.length;
          final Set<String> files = program.files;
          final String words = said();
          final List<int> shown = textures();
          expect(asked.last, kind);

          // An answer of the stand-in reaches the program in a pump, and what the program does next may wait for
          // another.
          Future<void> answersReach() async {
            for (int frame = 0; frame < 3; frame++) {
              await pumpEventQueue();
              await tester.pump();
            }
          }

          native.release.complete();
          await answersReach();
          if (part == 'playhead' && kind == 'play') {
            // The program lets a play run before the call that stops it. Its timer was set as the play answered, and
            // this one is set after it for as long, so it fires after it.
            await Future<void>.delayed(
              Duration(milliseconds: (playSeconds * 1000).round()),
            );
            await answersReach();
          }
          expect(native.asked, asked);
          expect(program.kept, kept);
          expect(program.printed, hasLength(printed));
          expect(program.files, files);
          expect(said(), words);
          expect(textures(), shown);
        });
      },
    );
  }
}
