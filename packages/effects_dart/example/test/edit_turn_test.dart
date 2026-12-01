import 'dart:async';

import 'package:effects_dart_example/editor/common/edit_turn.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

/// A widget that has the turn from its first build until it goes away.
class _Holder extends StatefulWidget {
  const _Holder(this.turn);

  final EditTurn turn;

  @override
  State<_Holder> createState() => _HolderState();
}

class _HolderState extends State<_Holder> {
  late final EditHold? _hold = widget.turn.take();

  @override
  void dispose() {
    _hold?.giveBack();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      Text('${_hold?.isHeld}', textDirection: TextDirection.ltr);
}

void main() {
  late EditTurn turn;
  late List<bool> told;

  setUp(() {
    turn = EditTurn();
    told = <bool>[];
    turn.addListener(() => told.add(turn.value));
  });

  test(
    'one edit has the turn, and another has it once that one gave it back',
    () {
      final EditHold? first = turn.take();
      expect(first?.isHeld, isTrue);
      expect(turn.value, isFalse);
      expect(turn.take(), isNull);

      first!.giveBack();
      expect(first.isHeld, isFalse);
      expect(turn.value, isTrue);
      expect(turn.take()?.isHeld, isTrue);
    },
  );

  test('an edit that gave the turn back gives back no other\'s', () {
    final EditHold first = turn.take()!..giveBack();
    final EditHold second = turn.take()!;

    first.giveBack();

    expect(second.isHeld, isTrue);
    expect(turn.value, isFalse);
  });

  test(
    'a call has the turn until it completes, and none is made meanwhile',
    () async {
      final Completer<void> answer = Completer<void>();
      final List<String> made = <String>[];

      final Future<bool> first = turn.run(() {
        made.add('first');
        return answer.future;
      });
      expect(turn.value, isFalse);
      expect(await turn.run(() async => made.add('second')), isFalse);
      expect(turn.value, isFalse);

      answer.complete();
      expect(await first, isTrue);
      expect(turn.value, isTrue);
      expect(made, <String>['first']);
      expect(await turn.run(() async => made.add('third')), isTrue);
      expect(made, <String>['first', 'third']);
    },
  );

  test(
    'a call that fails, at once or later, gives the turn back and is thrown',
    () async {
      await expectLater(
        turn.run(() => throw StateError('at once')),
        throwsA(isA<StateError>()),
      );
      expect(turn.value, isTrue);

      await expectLater(
        turn.run(() async {
          await Future<void>.value();
          throw StateError('later');
        }),
        throwsA(isA<StateError>()),
      );
      expect(turn.value, isTrue);
    },
  );

  test('what listens is told after the code that changed it, once', () async {
    final EditHold hold = turn.take()!;
    expect(told, isEmpty);
    await Future<void>.value();
    expect(told, <bool>[false]);

    hold
      ..giveBack()
      ..giveBack();
    expect(told, <bool>[false]);
    await Future<void>.value();
    expect(told, <bool>[false, true]);
  });

  testWidgets(
    'a widget takes it as it is built and gives it back as it goes away',
    (WidgetTester tester) async {
      final ValueListenable<bool> free = turn;
      Widget around(Widget child) => Column(
        children: <Widget>[
          ValueListenableBuilder<bool>(
            valueListenable: free,
            builder: (BuildContext context, bool isFree, _) =>
                Text('free: $isFree', textDirection: TextDirection.ltr),
          ),
          child,
        ],
      );

      await tester.pumpWidget(around(_Holder(turn)));
      await tester.pump();
      expect(find.text('true'), findsOneWidget);
      expect(find.text('free: false'), findsOneWidget);

      await tester.pumpWidget(around(const SizedBox()));
      await tester.pump();
      expect(find.text('free: true'), findsOneWidget);
    },
  );
}
