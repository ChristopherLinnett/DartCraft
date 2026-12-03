// The waits of both examples' integration tests are bounded by one rule, held here, over the one
// package that holds them: `tool/integration_waits`.
//
// What the rule is, and what it is not. It is a check of the forms these two folders write — the
// awaits, returns, joins, chains, hand-overs and expectations that stand in them — and it names,
// at its file and line, each such form that waits on what no shared wait bounds. It is not a
// proof over all Dart: no reading of a program's text can show that every wait the program makes
// ends, and forms these folders do not write — a future held under a wider type than Future, a
// test declared through a tear-off, a matcher the runner waits on with no await — are not traced
// here. What the rule does not see,
// the test's own limit covers: every test of both folders is declared with `boundedTest` or
// `boundedTestWidgets`, which the rule holds them to and which hand the runner `testLimit` as the
// test's own limit, so a wait the rule missed still ends at that limit, in a failure the runner
// gives under the test's name. That is the issue's first acceptance line — a bare wait is caught
// by "a test that finds a bare one fails, or the file's own timeout covers it and names the
// test" — and its two halves are this rule and that limit: the rule keeps a wait's own words the
// common failure, and the limit keeps every other one finite and named.
//
// A test of either example's `integration_test` folder runs where the integration binding gives
// tests no limit of their own, so a test that waited for good would wait past its run. The rule
// says which waits may end a test, and nothing else may be waited on. A value is a wait because
// the analyzer says its static type is a Future or a FutureOr — not because of what it is called
// — and a value of no such type is no wait and is passed freely. What the rule allows a test to
// wait on:
//
//  * a future the shared package hands back. Every future `integration_waits` gives out is a
//    bounded wait that says what it waits for, and everything it awaits inside is held to the same
//    bound — the package says so in its own words, and its own tests hold it to that — so any of
//    them ends a test by name. A function handed to one of its waits (a condition to ask, an end
//    to run) is that wait's to bound;
//  * a function of these folders that the rule itself bounds. A function here is bounded when
//    every wait inside it is one of these allowed forms — the same test the rule applies to a
//    test body, applied to a helper: a body whose awaits all end by name ends by name, however
//    deep the helpers reach. Nothing here is trusted by its name or its file: a returned future
//    is traced to what made it, and a helper that waits bare stands unbounded and names whoever
//    awaits it along with its own waits;
//  * a call of a parameter that takes a function answering a future, of a function these
//    folders declare by name, where every function handed to that parameter is itself a bounded
//    wait — one written where it is handed, weighed in its body, or any other this rule allows
//    as the function it is. A parameter handed a function nothing bounds, or one of a function
//    handed on to a package to call with functions of its own, is called inside a shared wait;
//  * the tester's own steps that draw no frame — a tap, a gesture's steps, making a widget
//    visible. Every other step of the tester waits for a frame the app draws, which on a
//    device it draws only while it is on the screen, so it is refused like any other wait and
//    goes through the shared package;
//  * a join or a chain of allowed waits — `Future.wait` of futures it lists one by one, a `.then`
//    on one — and an `expectLater` of a future, which add no waiting of their own to what they
//    wait on.
//
// Everything else that is waited on in those forms — a package call, a getter's future, a Flutter
// draw or readback, a helper whose own awaits this rule cannot bound, a future held where the rule
// cannot follow it to what made it — is named at its file and line, and stands until it goes
// through the shared package, which ends the test by the name of what it waited for. Where the
// analyzer cannot resolve such a future to one of the allowed forms, it is refused, never
// allowed. So:
//
//  * a future is waited on wherever it is awaited, returned, handed to `expectLater` or
//    `Future.wait`, or given back by a function written as one expression; a wait begins when the
//    future is set running, so each of two futures waited on together is bounded where it was
//    made, and the join says both their names;
//  * a future held in a local while another is awaited is refused, unless it is handled from
//    its making: a failure of it in the meantime is caught by no await of the test and goes out
//    as an uncaught error beside it; the two are joined as the second is asked;
//  * a function that answers a future, handed over rather than called — `addTearDown(x.end)` —
//    is waited on by whatever it was handed to, and is weighed as the future it answers, there;
//    handed to a shared wait it is that wait's to bound;
//  * a shared wait around a future that is already a bounded wait — a shared one, a function of
//    these folders the rule bounds that holds waits of its own, or a call of a parameter every
//    function handed to which is one — is refused: the outer bound would end first, under its
//    words and not the inner wait's;
//  * a wait in a `finally` is refused: when it fails as the body is failing, its failure takes
//    the place of the body's; what the body holds is ended where the body goes on, or by the
//    tear-down `made` registers, under a wait of its own;
//  * the tester's `runAsync` is refused: on the live binding these folders run on it reports a
//    failure of its body and answers null, so the test goes on past a wait that failed;
//  * a method of these folders that overrides one a package outside them declares — a
//    messenger's `send` — gives what it returns to that package, which waits on it inside the call
//    the test gives to the shared waits: what it returns is not weighed, its own awaits are, and a
//    test that awaits it directly is refused;
//  * a name is followed to what it holds only where it is a final local: a variable that can be
//    given another value, a parameter, and a field or a top-level variable are held by what this
//    rule cannot see, and a future read from one is refused;
//  * a join is allowed only where it lists its futures one by one — written in the call or held in
//    a final local — through a collection's `for` and `if`; one handed a list it cannot read, a
//    spread or an iterable made some other way, is refused, since what it waits on is unknown. A
//    join handed to a shared wait is that wait's to bound, as a whole, and what it lists is not
//    weighed again;
//  * `expectLater` is allowed over a future, weighed at the call, over a function written at the
//    call, whose own future is weighed there, and over a value that is neither future nor stream,
//    whose matcher answers as it is asked and waits on nothing; over a stream its matcher would
//    wait for events that may never come;
//  * `await for` over a stream, which ends only when the stream does, is refused;
//  * a `.then` that nothing waits on is no wait: it observes a future and holds no test;
//  * a declaration the runner times with its own default — `setUpAll`, `tearDownAll` — is refused,
//    since that default is no longer than one wait.
//
// The runtime bound holds what no static count can: a test declared with the package's bounded
// words hands its own limit to every shared wait of its body, so however many waits it stacks up
// they cannot add past the test, and the one that runs out says so with the test's words.
//
// The rule reads every file through the analyzer, which is the only tool that can tell a call of
// the framework's own `test` and `testWidgets` from a function someone named the same, tell a
// Future from a non-future whatever the names beside it say, resolve a call behind the name a
// variable wears, and evaluate a limit as the compiler would, rather than as a reader of its own
// spells it. The plants prove the rule bites, both ways: a refused shape planted is named, at its
// file, by the words of the branch that refuses it, and an allowed one passes. They stand on a
// copy of the repository in a folder of its own — a test never edits the repository it stands in
// — each shape in a file of its own beside the file it copies, so the copy is read once by each
// rule, from fresh analyzer contexts as the gate's own scan reads the tree, and what the rule says
// of each planted file is weighed after; the whole copy is removed at the end.

import 'dart:io';

import 'package:analyzer/dart/analysis/analysis_context_collection.dart';
import 'package:analyzer/dart/analysis/results.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/dart/constant/value.dart' hide ConstructorInvocation;
import 'package:analyzer/dart/element/element.dart';
import 'package:analyzer/dart/element/type.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'test_tree.dart';

void main() {
  final repo = coreRepository();

  test('every wait of both examples\' integration folders is bounded: every awaited future, every '
      'future returned or handed to an expectLater, a join or a chain, and every function that '
      'answers a future handed over, is a shared wait, the future of a folder function the rule '
      'itself bounds, or a step of the tester that draws no frame; tests are declared bounded; '
      'no listenable is waited for nameless; and no future is timed', () async {
    expect(await waitProblems(repo), isEmpty);
  }, timeout: const Timeout(Duration(minutes: 10)));

  test(
    'the shared waits file keeps one whole patience inside what a bounded '
    'test has of its limit once it keeps its tear-down margin back',
    () async {
      expect(await waitsProblems(repo), isEmpty);
    },
    timeout: const Timeout(Duration(minutes: 5)),
  );

  test('each refused shape, planted, is named at its file by its own branch\'s words; each allowed '
      'form, planted, passes; limits are weighed as the compiler evaluates them — on a copy, and '
      'the repository this test stands in is not touched', () async {
    final copy = _copyForPlants(repo);
    addTearDown(() => copy.deleteSync(recursive: true));

    /// Each shape planted, by the file it stands in in the copy, the rule that reads it, and the
    /// words that rule must name it with: none, for a form the rule must let stand.
    final plants =
        <
          ({
            String file,
            Future<List<String>> Function(Directory copy) rule,
            String? words,
          })
        >[];

    /// Writes, in a file of its own beside [file] in the copy, [file] with [to] in place of
    /// [from] and [tail] after its end, for [rule] to read with every other plant.
    Future<void> planted(
      String file,
      String from,
      String to,
      Future<List<String>> Function(Directory copy) rule, {
      String tail = '',
      String? words,
    }) async {
      final original = File(p.join(repo.path, file)).readAsStringSync();
      expect(original, contains(from), reason: 'plant site in $file');
      final at = p.join(
        p.dirname(file),
        'planted_${plants.length}_${p.basename(file)}',
      );
      File(p.join(copy.path, at))
          .writeAsStringSync(original.replaceFirst(from, to) + tail);
      plants.add((file: at, rule: rule, words: words));
    }

    /// A refused shape: the rule must name its file with [words], the words of the one branch the
    /// shape is planted for, so a branch that broke is not hidden by another that names the same
    /// line.
    Future<void> refused(
      String file,
      String from,
      String to,
      String words,
      Future<List<String>> Function(Directory copy) rule, {
      String tail = '',
    }) => planted(file, from, to, rule, tail: tail, words: words);

    /// The other half of a plant: a form the rule must let stand, planted, to prove it bit the
    /// refused shape and not the file it stands in.
    Future<void> allowed(
      String file,
      String from,
      String to,
      Future<List<String>> Function(Directory copy) rule, {
      String tail = '',
    }) => planted(file, from, to, rule, tail: tail);

    // A limit that patience and the margin a bounded body keeps back (patience itself) fill
    // whole, so the first wait of a fresh body would be cut below its own patience; a second
    // more, and one whole patience fits.
    await refused(
      _waitsFile,
      '6 * _patienceSeconds',
      '2 * _patienceSeconds',
      'patience and tearMargin together reach the limit',
      waitsProblems,
    );
    await allowed(
      _waitsFile,
      '6 * _patienceSeconds',
      '2 * _patienceSeconds + 1',
      waitsProblems,
    );
    // A patience of none, and a margin of none, each leave a wait no time of its own.
    await refused(
      _waitsFile,
      'defaultValue: 30,',
      'defaultValue: 0,',
      'patience and tearMargin must each be longer than none',
      waitsProblems,
    );
    await refused(
      _waitsFile,
      'const Duration tearMargin = patience;',
      'const Duration tearMargin = Duration.zero;',
      'patience and tearMargin must each be longer than none',
      waitsProblems,
    );

    // A test declared plain, a declaration the runner times by its default, a bounded limit
    // shorter than the suite's, a limit of none, and a future timed in the folder — on
    // bridge_test, where every shape these rules hold stands.
    const bridge =
        'packages/dart_craft/example/integration_test/bridge_test.dart';
    await refused(
      bridge,
      '  boundedTest(',
      '  test(',
      'a test declared plain',
      waitProblems,
    );
    await refused(
      bridge,
      'timeout: testLimit,',
      'timeout: const Timeout(Duration(minutes: 1)),',
      'a test limit shorter than the suite\'s own',
      waitProblems,
    );
    await refused(
      bridge,
      'timeout: testLimit,',
      'timeout: Timeout.none,',
      'a limit of none',
      waitProblems,
    );
    await refused(
      bridge,
      "'what was under way when the context went to reach the object still "
          "held',\n      );",
      "'what was under way when the context went to reach the object still "
          "held',\n      ).timeout(const Duration(seconds: 1));",
      'a future timed here',
      waitProblems,
    );
    await refused(
      bridge,
      "await answered(mine.request('echo', {'still': true}), 'the echo')",
      "await mine.request('echo', {'still': true})",
      'a future a call answers with no words',
      waitProblems,
    );

    // A limit is what the compiler makes of it: three minutes spelt through a named constant
    // stands, and so does a whole day; a factor of the runner's default names no span at all.
    await allowed(
      bridge,
      'timeout: testLimit,',
      'timeout: const Timeout(Duration(minutes: plantedMinutes)),',
      waitProblems,
      tail: '\nconst int plantedMinutes = 3;\n',
    );
    await allowed(
      bridge,
      'timeout: testLimit,',
      'timeout: const Timeout(Duration(days: 1)),',
      waitProblems,
    );
    await refused(
      bridge,
      'timeout: testLimit,',
      'timeout: const Timeout.factor(2),',
      'a limit of none',
      waitProblems,
    );

    // A listenable waited for with no name, on the export controller's status.
    await refused(
      'packages/effects_dart/example/integration_test/export_controller_test.dart',
      "exporter.status,\n        what: 'the export controller\\'s status, told next',",
      "exporter.status,",
      'a listenable waited for without a name',
      waitProblems,
    );

    // A namespace call awaited bare: a call operator of a package namespace, not a plain method.
    await refused(
      'packages/effects_dart/example/integration_test/engine_test.dart',
      'await answered(\n        engine.edit.history(steps: 2.0),\n        \'the history read back two steps\',\n      );',
      'await engine.edit.history(steps: 2.0);',
      'a future a call answers with no words',
      waitProblems,
    );

    // Each shape below is planted as a test of its own in jobs_test, beside the ones it holds.
    const jobs = 'packages/dart_craft/example/integration_test/jobs_test.dart';
    const anchor =
        '  IntegrationTestWidgetsFlutterBinding.ensureInitialized();\n';
    Future<void> refusedTest(String body, String words, {String tail = ''}) =>
        refused(
          jobs,
          anchor,
          '$anchor$body\n',
          words,
          waitProblems,
          tail: tail,
        );
    Future<void> allowedTest(String body, {String tail = ''}) =>
        allowed(jobs, anchor, '$anchor$body\n', waitProblems, tail: tail);

    await refusedTest("  setUpAll(() {});", 'a setUpAll or tearDownAll');
    // A name that can be given another future is followed to nothing: what it holds when it is
    // awaited is not what it was first given.
    await refusedTest('''
  boundedTest('planted', () async {
    var pending = answered(Future<void>.value(), 'a first wait');
    pending = Completer<void>().future;
    await pending;
  });''', 'a future held where this rule cannot follow it');
    // A final name is followed to what made it, through a chain, with no end of its own.
    await allowedTest('''
  boundedTest('planted', () async {
    final chained = answered(Future<int>.value(1), 'a value').then((n) => n + 1);
    await chained;
  });''');
    await refusedTest('''
  boundedTest('planted', () async {
    final chained = CraftEngine.running().then((found) => found.length);
    await chained;
  });''', 'a future a call answers with no words');
    // A join lists its futures one by one, through a collection's for and if, or it is refused.
    await allowedTest('''
  boundedTest('planted', () async {
    await Future.wait(<Future<void>>[
      if (plantedOn) answered(Future<void>.value(), 'a first wait'),
      for (var n = 0; n < 2; n++) answered(Future<void>.value(), 'wait \$n'),
    ]);
  });''', tail: '\nconst bool plantedOn = true;\n');
    await refusedTest('''
  boundedTest('planted', () async {
    final pending = <Future<void>>[answered(Future<void>.value(), 'a wait')];
    await Future.wait(pending.toList());
  });''', 'a join of futures this rule cannot list');
    await refusedTest('''
  boundedTest('planted', () async {
    final pending = <Future<void>>[Completer<void>().future];
    await Future.wait(pending);
  });''', 'a future read from its place');
    await refusedTest('''
  boundedTest('planted', () async {
    await Future.wait(<Future<void>>[...<Future<void>>[Completer<void>().future]]);
  });''', 'a join of futures this rule cannot list');
    // A final list given futures after its declaration holds what its written list does not:
    // the join waits on what this rule, which reads initializers, cannot see.
    await refusedTest('''
  boundedTest('planted', () async {
    final pending = <Future<void>>[];
    pending.add(answered(Future<void>.value(), 'a wait'));
    await Future.wait(pending);
  });''', 'a join of futures this rule cannot list');
    await refusedTest('''
  boundedTest('planted', () async {
    final pending = <Future<void>>[answered(Future<void>.value(), 'a wait')];
    pending[0] = answered(Future<void>.value(), 'another wait');
    await Future.wait(pending);
  });''', 'a join of futures this rule cannot list');
    // A join given to a shared wait is bounded whole by it; the same join waited on bare is not.
    await allowedTest('''
  boundedTest('planted', () async {
    await answered(
      Future.wait(<Future<void>>[Completer<void>().future]),
      'the joined replies',
    );
  });''');
    await refusedTest('''
  boundedTest('planted', () async {
    await Future.wait(<Future<void>>[Completer<void>().future]);
  });''', 'a future read from its place');
    await refusedTest(
      '''
  boundedTest('planted', () async {
    await Future.wait(<Future<void>>[if (plantedOn) Completer<void>().future]);
  });''',
      'a future read from its place',
      tail: '\nconst bool plantedOn = true;\n',
    );
    // expectLater over a stream waits on the stream's matcher for good.
    await refusedTest('''
  boundedTest('planted', () async {
    await expectLater(StreamController<int>().stream, emitsDone);
  });''', 'an expectLater over what is no future');
    // expectLater over a value that is neither future nor stream answers as it is asked.
    await allowedTest('''
  boundedTest('planted', () async {
    await expectLater(1, equals(1));
  });''');
    await allowedTest('''
  boundedTest('planted', () async {
    await answered(
      expectLater(StreamController<int>().stream, emitsDone),
      'the stream at its end',
    );
  });''');
    // A function that answers a future, handed over: the taker waits on what it answers.
    await refusedTest('''
  boundedTest('planted', () async {
    final engine = await answered(CraftEngine.start(standInNoun), 'a start');
    addTearDown(engine.shutDown);
  });''', 'a function handed over');
    // A frame of the app, waited for bare.
    await refusedTest('''
  boundedTestWidgets('planted', (tester) async {
    await tester.pump();
  });''', 'a step of the tester that waits for a frame');
    // A frame asked of the tester inside a wait's words: the wait bounds the asking, but a
    // pump that times out leaves its frame standing in the binding, and every test of the
    // file after it pays for one test's missed frame. The helpers of the waits draw a missed
    // frame out of turn before they fail, which is why the frame is asked through them.
    await refusedTest('''
  boundedTestWidgets('planted', (tester) async {
    await answered(tester.pump(), 'a frame of the app');
  });''', 'a step of the tester that waits for a frame, wrapped in a wait');
    await refusedTest('''
  boundedTestWidgets('planted', (tester) async {
    await answered(
      tester.pumpWidget(const SizedBox()),
      'the empty screen',
    );
  });''', 'a step of the tester that waits for a frame, wrapped in a wait');
    await allowedTest('''
  boundedTestWidgets('planted', (tester) async {
    await pumpFrame(tester, 'a frame of the app');
  });''');
    await allowedTest('''
  boundedTestWidgets('planted', (tester) async {
    await mountFrame(tester, const SizedBox(), 'the empty screen');
  });''');
    await allowedTest('''
  boundedTestWidgets('planted', (tester) async {
    await settleFrames(tester, 'the screen come to rest');
  });''');
    // A future kept in a field, read back.
    await refusedTest(
      '''
  boundedTest('planted', () async {
    await PlantedHolder().held;
  });''',
      'a future read from a field',
      tail: '''
class PlantedHolder {
  final Future<void> held = Future<void>.value();
}
''',
    );
    // A method written as one expression gives back what it stands on.
    await refusedTest(
      '''
  boundedTest('planted', () async {
    await PlantedHolder().running();
  });''',
      'whose own waits this rule does not bound',
      tail: '''
class PlantedHolder {
  Future<List<CraftEngine>> running() => CraftEngine.running();
}
''',
    );
    // A stream waited for to its end.
    await refusedTest('''
  boundedTest('planted', () async {
    await for (final _ in StreamController<int>().stream) {}
  });''', 'a stream waited for to its end');
    // An observer that nothing waits on holds no test.
    await allowedTest('''
  boundedTest('planted', () async {
    final job = Completer<int>().future;
    job.then((_) {}, onError: (Object _) {}).ignore();
  });''');

    // A parameter that takes a function is called bare where every function handed to it is a
    // bounded wait, weighed where it is handed, and handed on to another such parameter as well;
    // one handed a function nothing bounds, or whose function is handed on to a package to call
    // with functions of its own, is not.
    const callTail = '''
Future<void> plantedCall(Future<void> Function() step) async {
  await step();
}
/// Hands [step] on to [plantedCall], which a comment names and hands to no one.
Future<void> plantedForward(Future<void> Function() step) => plantedCall(step);
''';
    await allowedTest('''
  boundedTest('planted', () async {
    await plantedForward(() => answered(Future<void>.value(), 'a step'));
  });''', tail: callTail);
    await refusedTest(
      '''
  boundedTest('planted', () async {
    await plantedCall(CraftEngine.running);
  });''',
      'a call of a parameter that is handed a function nothing bounds',
      tail: callTail,
    );
    await refusedTest(
      '''
  boundedTest('planted', () async {
    await answered(
      Future.forEach(
        <Future<void> Function()>[() => answered(Future<void>.value(), 'a step')],
        plantedCall,
      ),
      'the steps',
    );
  });''',
      'a call of a parameter that is handed a function nothing bounds',
      tail: callTail,
    );
    // A default is handed to its parameter where it is written, and weighed with what else is
    // handed to it: a package method as a default is refused where the parameter is called bare,
    // and allowed where its call is bounded.
    await refusedTest(
      '''
  boundedTest('planted', () async {
    await plantedDefault();
  });''',
      'a call of a parameter that is handed a function nothing bounds',
      tail: '''
Future<void> plantedDefault({
  Future<void> Function() step = CraftEngine.running,
}) async {
  await step();
}
''',
    );
    await allowedTest(
      '''
  boundedTest('planted', () async {
    await plantedDefault();
  });''',
      tail: '''
Future<void> plantedDefault({
  Future<void> Function() step = CraftEngine.running,
}) => answered(step(), 'the step');
''',
    );
    // A wait around a wait: a shared one, a function of these folders the rule bounds, and a
    // parameter every function handed to which is bounded. A parameter handed functions nothing
    // bounds is bounded at its call, and an ending a guard hands back is no wait of its own.
    await refusedTest('''
  boundedTest('planted', () async {
    await answered(
      answered(Future<void>.value(), 'the inner wait'),
      'the outer wait',
    );
  });''', 'a wait wrapped in a wait');
    await refusedTest(
      '''
  boundedTest('planted', () async {
    await answered(
      plantedCall(() => answered(Future<void>.value(), 'a step')),
      'the outer wait',
    );
  });''',
      'a wait wrapped in a wait',
      tail: callTail,
    );
    const wrapTail = '''
Future<void> plantedWrapped(Future<void> Function() step) =>
    answered(step(), 'the step, wrapped');
''';
    await refusedTest(
      '''
  boundedTest('planted', () async {
    await plantedWrapped(() => answered(Future<void>.value(), 'a step'));
  });''',
      'a wait wrapped in a wait',
      tail: wrapTail,
    );
    await allowedTest('''
  boundedTest('planted', () async {
    await plantedWrapped(CraftEngine.running);
  });''', tail: wrapTail);
    await allowedTest('''
  boundedTest('planted', () async {
    final end = endsOnce((int _) {});
    await answered(end(1), 'the end');
  });''');
    // A runAsync, which on the live binding reports its body's failure and goes on.
    await refusedTest('''
  boundedTestWidgets('planted', (tester) async {
    await tester.runAsync(() => answered(Future<void>.value(), 'real work'));
  });''', 'a runAsync');
    // A wait in a finally, whose failure takes the place of the body's; a clean-up that waits
    // on nothing may stand there, and the wait after the try.
    await refusedTest('''
  boundedTest('planted', () async {
    try {
      await answered(Future<void>.value(), 'the work');
    } finally {
      await answered(Future<void>.value(), 'the clean-up');
    }
  });''', 'a wait in a finally');
    await allowedTest('''
  boundedTest('planted', () async {
    final held = <int>[1];
    try {
      await answered(Future<void>.value(), 'the work');
    } finally {
      held.clear();
    }
    await answered(Future<void>.value(), 'the clean-up');
  });''');
    // A future held while another is awaited; joined as the second is asked, or handled from
    // its making, it is not.
    await refusedTest('''
  boundedTest('planted', () async {
    final first = answered(Future<void>.value(), 'the first');
    await answered(Future<void>.value(), 'the second');
    await first;
  });''', 'a wait held while another is awaited');
    await allowedTest('''
  boundedTest('planted', () async {
    final first = answered(Future<void>.value(), 'the first');
    await Future.wait(<Future<void>>[
      first,
      answered(Future<void>.value(), 'the second'),
    ]);
  });''');
    await allowedTest('''
  boundedTest('planted', () async {
    final first = Completer<void>().future..ignore();
    await answered(Future<void>.value(), 'the second');
    await answered(first, 'the first');
  });''');

    // Each rule reads the copy once, every plant of its own in it, and each planted file is held
    // to what was planted there; nothing but the planted files is named, so the files the copy
    // shares with the tree stand as the scan of the tree finds them.
    final folderSaid = await waitProblems(copy);
    final waitsSaid = await waitsProblems(
      copy,
      files: [
        for (final plant in plants)
          if (plant.rule == waitsProblems) plant.file,
      ],
    );
    final missed = <String>[];
    for (final plant in plants) {
      final said = (plant.rule == waitsProblems ? waitsSaid : folderSaid)
          .where((line) => line.startsWith('${plant.file}:'))
          .toList();
      final words = plant.words;
      if (words != null && !said.any((line) => line.contains(words))) {
        missed.add(
          'the rule did not name the plant in ${plant.file} with "$words": $said',
        );
      } else if (words == null && said.isNotEmpty) {
        missed.add(
          'the rule refused a plant in ${plant.file} it must allow: $said',
        );
      }
    }
    expect(missed, isEmpty);
    expect(
      folderSaid.where(
        (line) => !plants.any((plant) => line.startsWith('${plant.file}:')),
      ),
      isEmpty,
      reason: 'the rule named a file of the copy that holds no plant',
    );
  }, timeout: const Timeout(Duration(minutes: 30)));
}

/// A copy of the repository for the plants: every file its listing names, byte for byte, plus the
/// one package configuration pub wrote at the root — its paths reach the copy's own folders, so
/// the analyzer resolves the copy as it resolves the tree. What the configuration's packages
/// hold outside the repository (the Flutter SDK, the pub cache) is read where it stands. The
/// listing is git's NUL-separated one, which writes every path as it is; a path git still lists
/// that no longer stands in the tree, a file removed and not yet committed, is no part of it.
Directory _copyForPlants(Directory repo) {
  final listed = Process.runSync('git', [
    'ls-files',
    '-co',
    '--exclude-standard',
    '-z',
  ], workingDirectory: repo.path);
  expect(
    listed.exitCode,
    0,
    reason: 'git could not list the tree: ${listed.stderr}',
  );
  final config = File(p.join(repo.path, '.dart_tool', 'package_config.json'));
  expect(
    config.existsSync(),
    isTrue,
    reason: 'resolve the workspace first (flutter pub get in its root)',
  );
  final copy = Directory.systemTemp.createTempSync('wait-bounds-');
  void copyFile(String rel) {
    final source = p.join(repo.path, rel);
    if (FileSystemEntity.typeSync(source, followLinks: false) ==
        FileSystemEntityType.notFound) {
      return;
    }
    final target = File(p.join(copy.path, rel));
    target.parent.createSync(recursive: true);
    File(source).copySync(target.path);
  }

  for (final rel in (listed.stdout as String).split('\u0000')) {
    if (rel.isNotEmpty) copyFile(rel);
  }
  copyFile(p.join('.dart_tool', 'package_config.json'));
  return copy;
}

/// The folders the rule holds: each example's integration tests.
const _folders = [
  'packages/dart_craft/example/integration_test',
  'packages/effects_dart/example/integration_test',
];

/// Where the one waits file lives, in the package both examples import.
const _waitsFile = 'tool/integration_waits/lib/waits.dart';

/// What breaks the rule that every wait of those folders is bounded and named, one line per
/// fault, each at its file and line: a declaration the runner times by a limit of its own; a
/// bounded test whose own limit is none or shorter than the suite's; a future timed in the
/// folder, where no words name what it waited for; a listenable waited for without a name; a
/// stream waited for to its end; and a future waited on, or a function that answers one handed
/// over, that is none of the allowed forms — with every value read as the analyzer types it,
/// never as its name sounds.
Future<List<String>> waitProblems(Directory repo) async {
  final (limit, readProblems) = await _sharedTestLimit(repo);
  final found = <String>[...readProblems];
  final root = repo.resolveSymbolicLinksSync();
  final rule = _Rule([
    for (final rel in _folders) p.join(root, rel) + p.separator,
  ]);
  final waits = <_Wait>[];
  final inside = <Element, List<_Wait>>{};
  found.addAll(
    await _readEach(repo, limit, rule, (wait) {
      waits.add(wait);
      if (wait.inFunction case final element?) {
        inside.putIfAbsent(element, () => <_Wait>[]).add(wait);
      }
      if (wait.handed && wait.into != null) {
        rule.handedTo.putIfAbsent(wait.into!, () => <_Wait>[]).add(wait);
      }
    }),
  );
  // What a folder function bounds is what its own waits bound: the helpers are not trusted but
  // held to this same rule, until no more of them can stand bounded. A helper that still waits
  // bare never joins, and names its own waits and whoever awaits it in turn; one with no waits
  // of its own bounds trivially.
  rule.withWaits.addAll(inside.keys);
  var grew = true;
  while (grew) {
    grew = false;
    for (final entry in inside.entries) {
      if (rule.bounded.contains(entry.key)) continue;
      if (entry.value.every((wait) => rule.unallowed(wait) == null)) {
        rule.bounded.add(entry.key);
        grew = true;
      }
    }
  }
  for (final wait in waits) {
    if (rule.unallowed(wait) case final why?) {
      found.add('${wait.where}: $why [${wait.waited.toSource()}]');
    }
  }
  for (final (given, where) in rule.wraps) {
    if (rule.wrapsAWait(given)) {
      found.add(
        '$where: a wait wrapped in a wait: what it wraps is a bounded wait that names itself, '
        'and the outer bound, falling due first, would end the test under its own words: '
        'await it bare [${given.toSource()}]',
      );
    }
  }
  return found..sort();
}

/// One place a future is waited on — or a function that answers one is handed over, [handed] —
/// with the folder function standing around it (nothing, at the top of a test body) and the file
/// and line to name it with.
class _Wait {
  _Wait(
    this.waited,
    this.inFunction,
    this.where, {
    this.handed = false,
    this.into,
  });

  final Expression waited;
  final Element? inFunction;
  final String where;
  final bool handed;

  /// The parameter a function handed over was handed to, where the analyzer names one.
  final Element? into;
}

/// The rule's judgement of a wait, over the names the walk recorded and the folder functions it
/// has found bounded so far.
class _Rule {
  _Rule(this.folderPaths);

  /// The folders the rule holds, as absolute paths.
  final List<String> folderPaths;

  /// Every local of the folders that was given a value as it was declared, and that value.
  final Map<Element, Expression> names = {};

  /// The final local collections of the folders that were given something after their
  /// declaration: what one holds when a join is handed it is not what its written list listed,
  /// so its name stands for no list this rule can read — it reads initializers alone.
  final Set<Element> changedLists = {};

  /// The folder functions that wait on anything, and those of them found bounded so far.
  final Set<Element> withWaits = {};
  final Set<Element> bounded = {};

  /// The methods of these folders that a package outside them calls — each overrides a member
  /// declared there, as a messenger's `send` does — whose futures that package waits on, inside
  /// the call the test gives to the shared waits.
  final Set<Element> calledFromOutside = {};

  /// The parameters that take a function answering a future, of the functions these folders
  /// declare by name, each with its function.
  final Map<Element, Element> weighedParameters = {};

  /// The functions handed over to each such parameter, where they were handed.
  final Map<Element, List<_Wait>> handedTo = {};

  /// The functions of these folders named anywhere but as the one called: handed on, a function
  /// is called by whatever took it, with functions this rule never weighed.
  final Set<Element> tornOff = {};

  /// Each future handed to a shared wait to bound, with its file and line: weighed once every
  /// helper's bound is known, since a wait around a wait is known only then.
  final List<(Expression, String)> wraps = [];

  /// The parameters being weighed now, so a function that hands its parameter on to itself is
  /// weighed once and not for good.
  final Set<Element> _weighing = {};

  /// The parameter whose function [function], called, stands for, where it is one.
  Element? _parameterOf(Expression function) => switch (_source(function)) {
    SimpleIdentifier(:final element?)
        when weighedParameters.containsKey(element) =>
      element,
    _ => null,
  };

  /// Whether every function handed to [parameter] is a bounded wait: one written where it is
  /// handed is weighed in its body, and any other is weighed here as the function it is. A
  /// function of these folders that is handed on to a package is called there, with functions
  /// this rule never sees, so its parameters hold nothing this rule can vouch for.
  bool _handedAllBounded(Element parameter) {
    if (tornOff.contains(weighedParameters[parameter])) return false;
    if (!_weighing.add(parameter)) return false;
    try {
      return (handedTo[parameter] ?? const <_Wait>[]).every(
        (handed) => _unallowedHanded(handed.waited) == null,
      );
    } finally {
      _weighing.remove(parameter);
    }
  }

  /// Whether [function], called, is a parameter whose every function is a bounded wait.
  bool _isWeighedParameter(Expression function) {
    final parameter = _parameterOf(function);
    return parameter != null && _handedAllBounded(parameter);
  }

  /// Whether [given], handed to a shared wait, is already a bounded wait that names itself: one
  /// of the shared package's own, a call of a function of these folders this rule bounds that
  /// holds waits of its own, or a call of a parameter every function handed to which is one.
  bool wrapsAWait(Expression given) {
    final source = _source(given);
    if (source == null) return false;
    if (source case FunctionExpressionInvocation(:final function)
        when _isWeighedParameter(function)) {
      return true;
    }
    final madeBy = _madeBy(source);
    if (madeBy == null) return false;
    if (madeBy.library.uri.toString().startsWith(
      'package:integration_waits/',
    )) {
      return true;
    }
    return _declaredHere(madeBy) &&
        withWaits.contains(madeBy) &&
        bounded.contains(madeBy) &&
        !calledFromOutside.contains(madeBy);
  }

  /// Why [wait] stands outside the allowed forms, or null when it stands inside one.
  String? unallowed(_Wait wait) => !wait.handed
      ? _unallowedFuture(wait.waited)
      // A function handed to a parameter of these folders is weighed where that parameter is
      // called: a call bounded by a shared wait holds any function, and a bare one only
      // functions that are bounded waits.
      : weighedParameters.containsKey(wait.into)
      ? null
      : _unallowedHanded(wait.waited);

  /// Why the future [waited] stands outside the allowed forms. Every value's own static type says
  /// whether it is a wait at all; the analyzer's element says what made it, which no name could be
  /// trusted to tell.
  String? _unallowedFuture(Expression waited) {
    if (!_isWait(waited.staticType)) {
      return null; // not a wait: nothing bounds it, nothing asks.
    }
    final source = _source(waited);
    if (source == null) return _heldNowhere;
    final madeBy = _madeBy(source);
    if (madeBy != null) {
      if (_ownsFuture(madeBy) && source is MethodInvocation) {
        switch (madeBy.name) {
          // A join waits on the futures it was given, each weighed where it stands, and on no
          // future of its own — where it lists them.
          case 'wait':
            final given = source.argumentList.arguments.firstOrNull;
            return given is Expression && _listed(given) != null
                ? null
                : 'a join of futures this rule cannot list one by one: list them in the '
                      'join, or give the join to answered(...)';
          // A chain waits on what it chains from; its callbacks' own futures are weighed in
          // their bodies.
          case 'then' || 'whenComplete' || 'catchError':
            if (source.target case final target?) {
              return _unallowedFuture(target);
            }
        }
      }
      // expectLater waits on the future it is given, weighed at the call, or on the one a
      // function written at the call gives back, weighed in its body — and on a stream, whose
      // matcher would wait for events that may never come. Over a value that is neither, the
      // matcher answers as it is asked and waits on nothing.
      if (madeBy.name == 'expectLater' && _isFramework(madeBy)) {
        final actual = source is MethodInvocation
            ? source.argumentList.arguments.firstOrNull
            : null;
        return actual is FunctionExpression ||
                (actual is Expression && !_isStream(actual.staticType))
            ? null
            : 'an expectLater over what is no future, whose matcher waits on it for good: '
                  'give the expectLater to answered(...)';
      }
    }
    // A function written here and called where it stands gives back what its body stands on,
    // weighed in its body; a parameter that takes a function is called on what was handed to
    // it, each weighed where it was handed.
    if (source case FunctionExpressionInvocation(:final function)) {
      if (_source(function) is FunctionExpression) return null;
      if (_parameterOf(function) case final parameter?) {
        return _handedAllBounded(parameter)
            ? null
            : 'a call of a parameter that is handed a function nothing bounds, or whose '
                  'function is handed on to a package to call: give the call to '
                  'answered(...), which ends the test with its name when it does not answer';
      }
    }
    final why = _unallowedMaker(madeBy);
    if (why == null || why.isNotEmpty) return why;
    return switch (source) {
      MethodInvocation() || FunctionExpressionInvocation() =>
        'a future a call answers with no words and no bound of its own: give it to '
            'answered(...), which ends the test with its name when it does not answer',
      InstanceCreationExpression() =>
        'a future made here with no words and no bound of its own: give it to '
            'answered(...), which ends the test with its name when it does not answer',
      PropertyAccess() || PrefixedIdentifier() || SimpleIdentifier() =>
        'a future read from its place, which none of the words here names: give it to '
            'answered(...), which ends the test with its name when it does not answer',
      _ =>
        'a future none of the allowed forms waits on: only a shared wait, a function of '
            'these folders this rule bounds, or a step of the tester that draws no frame '
            'may be waited on',
    };
  }

  /// Why the function value [handed], given to something that waits on what it answers, stands
  /// outside the allowed forms: it is weighed as the future it answers, by the function it is.
  String? _unallowedHanded(Expression handed) {
    final source = _source(handed);
    if (source == null) return _heldNowhere;
    // A function written here gives back what its body stands on, weighed in its body; a
    // parameter handed on holds what was handed to it, weighed where it was handed.
    if (source is FunctionExpression || _isWeighedParameter(source)) {
      return null;
    }
    final element = _element(source);
    if (element is! ExecutableElement ||
        (element is PropertyAccessorElement && !element.isOriginDeclaration)) {
      return 'a function handed over that this rule cannot follow to what it answers: hand '
          'over a function written here, which gives what it answers to answered(...)';
    }
    final why = _unallowedMaker(element);
    if (why == null || why.isNotEmpty) return why;
    return 'a function handed over whose future nothing bounds or names '
        '(${element.displayName}): hand over a function written here, which gives it to '
        'answered(...)';
  }

  /// Null when a future [madeBy] makes is an allowed wait — the shared package's, a step of the
  /// tester that draws no frame, or a function of these folders this rule bounds; the words of a
  /// refusal that is [madeBy]'s own; and nothing to say, where nothing allows it and the caller
  /// names the shape.
  String? _unallowedMaker(ExecutableElement? madeBy) {
    final library = madeBy?.library.uri.toString() ?? '';
    // The shared package's futures are its waits: it says so, and its tests hold it to it.
    if (library.startsWith('package:integration_waits/')) return null;
    if (madeBy != null && library.startsWith('package:flutter_test/')) {
      return _drawsNoFrame(madeBy)
          ? null
          : 'a step of the tester that waits for a frame the app draws, which it draws only '
                'while it is on the screen: ask a pump through pumpFrame, mountFrame or '
                'settleFrames, and give any other such step to answered(...)';
    }
    if (madeBy != null && _declaredHere(madeBy)) {
      if (madeBy is PropertyAccessorElement && !madeBy.isOriginDeclaration) {
        return 'a future read from a field or a variable of these folders, which this rule '
            'cannot follow to what stored it: hold it in a final local, or give it to answered(...)';
      }
      if (calledFromOutside.contains(madeBy)) {
        return 'a wait of ${madeBy.displayName}, which these folders write for a package outside '
            'them to call and wait on: waited on here, give it to answered(...)';
      }
      if (!withWaits.contains(madeBy) || bounded.contains(madeBy)) return null;
      return madeBy is PropertyAccessorElement
          ? 'a future read from ${madeBy.displayName}, which these folders declare but whose '
                'own waits this rule does not bound: fix what it waits there'
          : 'a wait of ${madeBy.displayName}, which these folders declare but whose own waits '
                'this rule does not bound: fix what it waits there';
    }
    return '';
  }

  /// The words for a future held where this rule cannot follow it.
  static const _heldNowhere =
      'a future held where this rule cannot follow it to what made it — a variable that may be '
      'given another, a parameter, or a field: hold it in a final local, or give it to '
      'answered(...)';

  /// The expression a value stands for: itself, or — where it is a final local, or wears one —
  /// what that local was given as it was declared, followed as far as such names go. Null where
  /// a name holds what this rule cannot follow: a local that may be given another value, one
  /// given nothing as it was declared, or a final list that was given something after its
  /// declaration — this rule reads initializers alone.
  Expression? _source(Expression value, [Set<Element>? seen]) {
    switch (value) {
      case ParenthesizedExpression(:final expression):
        return _source(expression, seen);
      case SimpleIdentifier(:final element)
          when element is LocalVariableElement:
        if (changedLists.contains(element)) return null;
        final given = names[element];
        if (!(element.isFinal || element.isConst) || given == null) return null;
        seen ??= <Element>{};
        if (!seen.add(element)) return null;
        return _source(given, seen);
      default:
        return value;
    }
  }

  /// The futures a join lists, one by one, through a collection's `for` and `if`, or null where
  /// it is handed something it cannot list: a variable that is no final list written out, a
  /// final list given something after its declaration, a spread, or an iterable made some
  /// other way.
  List<Expression>? _listed(Expression argument) {
    final source = _source(argument);
    if (source is! ListLiteral) return null;
    final listed = <Expression>[];
    bool list(CollectionElement element) => switch (element) {
      Expression() => (listed..add(element)).isNotEmpty,
      ForElement(:final body) => list(body),
      IfElement(:final thenElement, :final elseElement) =>
        list(thenElement) && (elseElement == null || list(elseElement)),
      _ => false,
    };
    return source.elements.every(list) ? listed : null;
  }

  /// Whether [madeBy] lives in one of the folders the rule holds, comparing the library's file
  /// location (the analyzer gives it as a `file:` uri) with each folder's absolute path.
  bool _declaredHere(Element madeBy) {
    final uri = madeBy.library?.identifier ?? '';
    final path = uri.startsWith('file:') ? Uri.parse(uri).toFilePath() : uri;
    return folderPaths.any(path.startsWith);
  }

  /// The function or getter that made [source]: its element, resolved through whatever name the
  /// value wears — behind a namespace, behind a property, behind a prefix, and through a final
  /// local holding nothing but a reference to a function.
  ExecutableElement? _madeBy(Expression source) {
    final made = switch (source) {
      MethodInvocation(:final methodName) => methodName.element,
      // A call of a call operator stands as an invocation of a property — a namespace like
      // engine.edit.history is one — and a function called under a name of its own stands on
      // that name, followed to the function it wears.
      FunctionExpressionInvocation(:final function) => switch (_source(
        function,
      )) {
        final Expression called => _element(called),
        null => null,
      },
      InstanceCreationExpression(:final constructorName) =>
        constructorName.element,
      _ => _element(source),
    };
    return made is ExecutableElement ? made : null;
  }

  /// Whether [value], followed through whatever name it wears, is one of the tester's pumps:
  /// the steps that ask the app for a frame and wait for it drawn — pump, the widget pumped,
  /// the settle. These are the ones with a helper of the waits to ask them through; every
  /// other call, the tester's frameless steps among them, stands as it did.
  bool _standsForFrame(Expression value) {
    if (_source(value) case final MethodInvocation source) {
      final madeBy = _madeBy(source);
      return madeBy != null &&
          madeBy.library.uri.toString().startsWith('package:flutter_test/') &&
          const {
            'pump',
            'pumpWidget',
            'pumpAndSettle',
          }.contains(source.methodName.name);
    }
    return false;
  }
}

/// The element a name, a property or a tear-off stands on.
Element? _element(Expression source) => switch (source) {
  PropertyAccess(:final propertyName) => propertyName.element,
  PrefixedIdentifier(:final identifier) => identifier.element,
  SimpleIdentifier(:final element) => element,
  FunctionReference(:final function) => _element(function),
  _ => null,
};

/// Whether a value of this type is a wait: a Future or a FutureOr, the static types that say a
/// value is waited on whatever the names beside it claim.
bool _isWait(DartType? type) =>
    type is InterfaceType &&
    type.element.library.uri.toString() == 'dart:async' &&
    (type.element.name == 'Future' || type.element.name == 'FutureOr');

/// Whether a value of this type is a Future itself: a FutureOr a local holds, as a stand-in's
/// answer does, may be the value already, so holding one across an await is no wait left alone.
bool _isFuture(DartType? type) =>
    type is InterfaceType &&
    type.element.library.uri.toString() == 'dart:async' &&
    type.element.name == 'Future';

/// Whether a value of this type is a stream: an `expectLater` over one hands the matcher events
/// that may never come, which no bounded wait of these folders ends.
bool _isStream(DartType? type) =>
    type is InterfaceType &&
    type.element.library.uri.toString() == 'dart:async' &&
    type.element.name == 'Stream';

/// Whether a value of this type is a function that answers a wait.
bool _answersWait(DartType? type) =>
    type is FunctionType && _isWait(type.returnType);

/// Whether [madeBy] is a member of the runner's own `Future` class, where the joins and chains
/// that wait on what they are given live.
bool _ownsFuture(Element? madeBy) =>
    madeBy is ExecutableElement &&
    madeBy.library.uri.toString() == 'dart:async' &&
    madeBy.enclosingElement?.name == 'Future';

/// Whether [element] is the test framework's own.
bool _isFramework(Element element) {
  final library = element.library?.uri.toString() ?? '';
  return library.startsWith('package:flutter_test/') ||
      library.startsWith('package:test_api/') ||
      library.startsWith('package:matcher/');
}

/// The steps of the tester that draw no frame, by the class that declares each: a tap and the
/// gesture under it, which hand pointer events to the binding and wait for nothing it draws;
/// making a widget visible, which jumps its scroll view at no duration; and `runAsync`, which
/// draws none either and is refused where it is called, for what it does with a failure. Every
/// other step of the tester — a pump, a widget pumped, text entered, a settle, a find that waits —
/// asks the app for a frame and waits until it is drawn, which on a device it is only while the
/// app is on the screen.
const _frameless = <String, Set<String>>{
  'WidgetController': {'tap', 'tapAt', 'startGesture', 'ensureVisible'},
  'WidgetTester': {'runAsync'},
  'TestGesture': {'up', 'down', 'moveBy', 'moveTo', 'cancel'},
};

bool _drawsNoFrame(ExecutableElement madeBy) =>
    _frameless[madeBy.enclosingElement?.name]?.contains(madeBy.name) ?? false;

/// The span `testLimit` names in the shared package, in microseconds, with the faults that kept
/// it from being read. Every bounded test's own limit is weighed against it.
Future<(int?, List<String>)> _sharedTestLimit(Directory repo) async {
  final waits = (await _readWaits(repo, const [_waitsFile]))[_waitsFile];
  if (waits == null) {
    return (null, ['$_waitsFile: the analyzer cannot read it']);
  }
  final limit = waits.spanOf('testLimit');
  if (limit == null) {
    return (
      null,
      ['$_waitsFile: testLimit names no finite span this rule can read'],
    );
  }
  return (limit, const <String>[]);
}

/// What breaks the rule the shared waits file stands under, in each of [files] — the file itself,
/// or a planted copy of it: patience that does not fit, whole, in what a bounded test's body has of
/// the limit once it has kept `tearMargin` back, so the limit rather than a wait would end a
/// waiting test — or cut the first wait of a fresh body below its own patience.
Future<List<String>> waitsProblems(
  Directory repo, {
  List<String> files = const [_waitsFile],
}) async {
  final read = await _readWaits(repo, files);
  return [for (final file in files) ..._waitsProblemsIn(file, read[file])];
}

/// What breaks the waits file's rule in [file], whose constants are [waits].
List<String> _waitsProblemsIn(String file, _Waits? waits) {
  if (waits == null) return ['$file: the analyzer cannot read it'];
  final patience = waits.spanOf('patience');
  final margin = waits.spanOf('tearMargin');
  final limit = waits.spanOf('testLimit');
  if (patience == null || margin == null || limit == null) {
    return [
      '$file: it must name patience, tearMargin and testLimit as finite spans this rule '
          'can read',
    ];
  }
  return [
    if (patience <= 0 || margin <= 0)
      '$file: patience and tearMargin must each be longer than none: a patience of none '
          'leaves a wait no time to wait, and a margin of none lets a body run to the limit, so '
          'the limit, not a wait, would end the test',
    if (patience + margin >= limit)
      '$file: patience and tearMargin together reach the limit a test holds itself to: '
          'a bounded body keeps tearMargin back, and what is left must still hold one whole '
          'patience, or the limit, not a wait, would end the test',
  ];
}

/// The top-level constants of each of [files], read through one fresh collection of analyzer
/// contexts over [repo], or nothing for one the analyzer cannot read.
Future<Map<String, _Waits?>> _readWaits(
  Directory repo,
  List<String> files,
) async {
  final folder = repo.resolveSymbolicLinksSync();
  final contexts = AnalysisContextCollection(includedPaths: [folder]);
  try {
    return {
      for (final file in files)
        file: switch (await contexts
            .contextFor(p.join(folder, file))
            .currentSession
            .getResolvedUnit(p.join(folder, file))) {
          final ResolvedUnitResult read => _Waits(read.libraryElement),
          _ => null,
        },
    };
  } finally {
    await contexts.dispose();
  }
}

/// The shared waits file's top-level constants by name, so spans are weighed as the compiler
/// evaluates them and not guessed from text.
class _Waits {
  _Waits(LibraryElement library) {
    for (final variable in library.topLevelVariables) {
      spans['${variable.name}'] = _spanValue(variable.computeConstantValue());
    }
  }

  final Map<String, int?> spans = {};

  int? spanOf(String name) => spans[name];
}

/// The span [value] names, in microseconds, as the analyzer evaluated it: a `Timeout` over a
/// `Duration`, whose length is the one field the SDK's constructor computes it into,
/// `inMicroseconds`. Null when the value is none, a factor of the runner's default, or no span at
/// all — and for every span, were the SDK to keep its length under another name, so the rule
/// refuses every limit rather than pass one it cannot read.
int? _spanValue(DartObject? value) {
  if (value == null || value.isNull) return null;
  final type = value.type;
  if (type is! InterfaceType) return null;
  final library = type.element.library.uri.toString();
  if (type.element.name == 'Timeout' &&
      library.startsWith('package:test_api/')) {
    return _spanValue(value.getField('duration'));
  }
  if (type.element.name == 'Duration' && library == 'dart:core') {
    return value.getField('inMicroseconds')?.toIntValue();
  }
  return null;
}

/// Resolves every Dart file of the rule's folders and walks each: [onWait] hears every place a
/// wait begins, so the caller can weigh them together — a helper bounds its callers only once its
/// own waits are bounded, which one file alone cannot say. Faults around a test's declaration are
/// named where the walk finds them.
Future<List<String>> _readEach(
  Directory repo,
  int? limit,
  _Rule rule,
  void Function(_Wait wait) onWait,
) async {
  final folder = repo.resolveSymbolicLinksSync();
  final contexts = AnalysisContextCollection(includedPaths: [folder]);
  final found = <String>[];
  try {
    for (final rel in _folders) {
      final files =
          Directory(p.join(folder, rel))
              .listSync(recursive: true)
              .whereType<File>()
              .where((f) => f.path.endsWith('.dart'))
              .map((f) => f.path)
              .toList()
            ..sort();
      for (final path in files) {
        final session = contexts.contextFor(path).currentSession;
        final read = await session.getResolvedUnit(path);
        if (read is! ResolvedUnitResult) {
          found.add('$rel: the analyzer cannot read $path');
          continue;
        }
        final file = p.relative(path, from: folder);
        String at(AstNode node) =>
            '$file:${read.lineInfo.getLocation(node.offset).lineNumber}';
        read.unit.accept(
          _Hold(
            limit,
            rule,
            (node, what) => found.add('${at(node)}: $what'),
            (node, inFunction, {bool handed = false, Element? into}) => onWait(
              _Wait(node, inFunction, at(node), handed: handed, into: into),
            ),
            (call, given) => rule.wraps.add((given, at(call))),
          ),
        );
      }
    }
  } finally {
    await contexts.dispose();
  }
  return found;
}

/// Walks one file for what stands outside the rule around a test's declaration, and gathers
/// every place a wait begins for the caller to weigh together. Nothing in these folders is
/// exempt — the waits moved out of the folders into the package, so a wait here is a wait of the
/// whole folder, and one without the package's words is a wait of none, everywhere here.
class _Hold extends RecursiveAstVisitor<void> {
  _Hold(this._limit, this._rule, this._onProblem, this._onWait, this._onWrap);

  final int? _limit;
  final _Rule _rule;
  final void Function(AstNode node, String what) _onProblem;
  final void Function(
    Expression waited,
    Element? inFunction, {
    bool handed,
    Element? into,
  })
  _onWait;
  final void Function(AstNode call, Expression given) _onWrap;

  /// The named function this place in the file stands inside, or nothing: a body passed to
  /// `boundedTest` or `setUp` is nobody's, and every wait it holds is weighed where it stands.
  Element? _in;

  @override
  void visitFunctionDeclaration(FunctionDeclaration node) {
    final outside = _in;
    final function = node.declaredFragment?.element;
    _in = function;
    _weighParameters(function, node.functionExpression.parameters);
    super.visitFunctionDeclaration(node);
    _in = outside;
  }

  @override
  void visitMethodDeclaration(MethodDeclaration node) {
    final outside = _in;
    final method = node.declaredFragment?.element;
    _in = method;
    if (method != null && _overridesOutside(method)) {
      _rule.calledFromOutside.add(method);
    } else {
      _weighParameters(method, node.parameters);
    }
    super.visitMethodDeclaration(node);
    _in = outside;
  }

  /// Marks each parameter of [function] that takes a function answering a future as one whose
  /// functions are weighed where they are handed, and hands it a default written among [written]
  /// as a function handed to it, weighed with the others where the parameter is called.
  void _weighParameters(
    ExecutableElement? function,
    FormalParameterList? written,
  ) {
    if (function == null) return;
    for (final parameter in function.formalParameters) {
      if (_answersWait(parameter.type)) {
        _rule.weighedParameters[parameter] = function;
      }
    }
    for (final parameter in written?.parameters ?? const <FormalParameter>[]) {
      final given = parameter.defaultClause?.value;
      if (given != null && _answersWait(given.staticType)) {
        _onWait(
          given,
          function,
          handed: true,
          into: parameter.declaredFragment?.element,
        );
      }
    }
  }

  @override
  void visitSimpleIdentifier(SimpleIdentifier node) {
    super.visitSimpleIdentifier(node);
    final element = node.element;
    final called = switch (node.parent) {
      MethodInvocation(:final methodName) => identical(methodName, node),
      FunctionExpressionInvocation(:final function) => identical(
        function,
        node,
      ),
      _ => false,
    };
    if (element is ExecutableElement &&
        !called &&
        !node.inDeclarationContext() &&
        !_inComment(node)) {
      _rule.tornOff.add(element);
    }
  }

  /// Whether [node] stands in a comment, which names a function and hands it to no one.
  static bool _inComment(AstNode node) {
    for (AstNode? at = node.parent; at != null; at = at.parent) {
      if (at is Comment) return true;
      if (at is Statement || at is Declaration) return false;
    }
    return false;
  }

  /// Whether [method] overrides a member a package outside these folders declares, which that
  /// package calls and waits on: what it gives back is the package's to bound, inside the call
  /// the test waits on, so its returns are not this rule's to weigh — its own awaits still are.
  bool _overridesOutside(ExecutableElement method) {
    final owner = method.enclosingElement;
    final name = method.name;
    if (owner is! InterfaceElement || name == null) return false;
    return owner.allSupertypes.any((type) {
      final member =
          type.element.getMethod(name) ?? type.element.getGetter(name);
      return member != null && !_rule._declaredHere(member);
    });
  }

  /// Whether what the walk stands in now is written for a package outside these folders to
  /// call: its returns and what it hands over are that package's to wait on.
  bool get _forOutside => _rule.calledFromOutside.contains(_in);

  @override
  void visitVariableDeclaration(VariableDeclaration node) {
    super.visitVariableDeclaration(node);
    final given = node.initializer;
    final name = node.declaredFragment?.element;
    if (given != null && name != null) _rule.names[name] = given;
    if (given != null &&
        name is LocalVariableElement &&
        _isFuture(given.staticType) &&
        !_handledAtMaking(given) &&
        _heldAcrossAnAwait(node, name)) {
      _onProblem(
        node,
        'a wait held while another is awaited, whose failure in the meantime no await of '
        'the test catches: join the two with Future.wait as the second is asked, or hand it '
        'a handler as it is made',
      );
    }
  }

  /// Whether [given] is handed a handler as it is made — `..ignore()` — so a failure before the
  /// wait for it is no one's uncaught error, and that wait still receives it.
  static bool _handledAtMaking(Expression given) =>
      given is CascadeExpression &&
      given.cascadeSections.any(
        (section) =>
            section is MethodInvocation &&
            section.methodName.name == 'ignore' &&
            section.methodName.element?.library?.uri.toString() == 'dart:async',
      );

  /// Whether the function body [declaration] stands in awaits anything between it and the first
  /// place [local] is named after it: a future held so has no listener while that other wait
  /// runs.
  static bool _heldAcrossAnAwait(
    VariableDeclaration declaration,
    LocalVariableElement local,
  ) {
    AstNode? body = declaration.parent;
    while (body != null && body is! FunctionBody) {
      body = body.parent;
    }
    if (body == null) return false;
    final uses = _Uses(local, declaration.end);
    body.accept(uses);
    final first = uses.named.fold<int?>(
      null,
      (int? first, int at) => first == null || at < first ? at : first,
    );
    return uses.awaits.any(
      (AwaitExpression wait) => first == null || wait.end <= first,
    );
  }

  /// Mark the final local collection [target] names, if it is one: a collection given something
  /// after its declaration — by a method call, or by a place written in it — no longer holds
  /// what its written list listed, so no join handed it can be listed from its name.
  void _changedList(Expression target) {
    if (_element(target) case final LocalVariableElement local
        when local.isFinal) {
      if (local.type case final InterfaceType type
          when type.element.library.isDartCore &&
              const {'List', 'Set', 'Iterable'}.contains(type.element.name)) {
        _rule.changedLists.add(local);
      }
    }
  }

  @override
  void visitAssignmentExpression(AssignmentExpression node) {
    super.visitAssignmentExpression(node);
    if (node.leftHandSide case IndexExpression(:final target)
        when target is Expression) {
      _changedList(target);
    }
  }

  @override
  void visitMethodInvocation(MethodInvocation node) {
    super.visitMethodInvocation(node);
    if (node.target case final Expression target) {
      _changedList(target);
    }
    final element = node.methodName.element;
    final framework = element != null && _isFramework(element);
    final shared =
        element?.library?.uri.toString().startsWith(
          'package:integration_waits/',
        ) ??
        false;
    switch (node.methodName.name) {
      case 'test' || 'testWidgets' when framework:
        _onProblem(
          node,
          'a test declared plain: declare it with boundedTest or '
          'boundedTestWidgets, so every wait inside it takes a share of the '
          'test\'s own time',
        );
      case 'setUpAll' || 'tearDownAll' when framework:
        _onProblem(
          node,
          'a setUpAll or tearDownAll, which the runner times by its own default, '
          'no longer than one wait: do what a test needs in setUp, or in the test',
        );
      case 'runAsync' when framework:
        _onProblem(
          node,
          'a runAsync, which on the live binding these folders run on reports a failure of '
          'its body and answers null: the test goes on past a wait that failed; await the '
          'body itself',
        );
      case 'boundedTest' || 'boundedTestWidgets' when shared:
        final limits = node.argumentList.arguments
            .whereType<NamedArgument>()
            .where((a) => a.name.lexeme == 'timeout')
            .toList();
        if (limits.isEmpty) {
          break; // the default, testLimit, is finite by the other rule
        }
        final span = _spanValue(
          limits.single.argumentExpression.computeConstantValue()?.value,
        );
        if (span == null) {
          _onProblem(
            node,
            'a limit of none, no span, or one the compiler cannot evaluate: '
            'the test would outrun its waits or wait for good',
          );
        } else if (_limit != null && span < _limit) {
          _onProblem(
            node,
            'a test limit shorter than the suite\'s own: one patience must '
            'always fit inside a test\'s time',
          );
        }
      case 'nextChangeOf' when shared:
        final named = node.argumentList.arguments
            .whereType<NamedArgument>()
            .any((a) => a.name.lexeme == 'what');
        if (!named) {
          _onProblem(
            node,
            'a listenable waited for without a name: say what it is with '
            'what:, so its timeout says what it waited for',
          );
        }
      case 'answered' || 'made' || 'spend' when shared:
        if (node.argumentList.arguments.firstOrNull
            case final Expression given) {
          // A wait around a wait is known only once every helper's bound is: it is weighed then.
          _onWrap(node, given);
          // The wait's words bound what they wrap; a step of the tester is not that what wraps:
          // a pump of the tester whose frame never comes stands in the binding however long the
          // words around it wait, and every test of the file after it pays for one test's
          // missed frame. The frame is asked through the helpers of the waits, which draw a
          // missed one out of turn before the failure goes out.
          if (_rule._standsForFrame(given)) {
            _onProblem(
              node,
              'a step of the tester that waits for a frame, wrapped in a wait: ask the frame '
              'through pumpFrame, mountFrame or settleFrames, which end the test by its '
              'own words and leave the binding as the next test can use it',
            );
          }
        }
      case 'timeout' when node.target != null:
        _onProblem(
          node,
          'a future timed here, where no words name what it waited for: '
          'wait through the shared package, which does',
        );
      case 'expectLater' when framework:
        // expectLater waits on the future it is given wherever the call stands: it is one of
        // the places a wait begins, so that future goes through the rule right here.
        if (node.argumentList.arguments.firstOrNull case final Expression given
            when _isWait(given.staticType)) {
          _onWait(given, _in);
        }
      case 'wait' when _ownsFuture(element):
        // A joined wait: every future it lists began waiting at its own making, and each goes
        // through the rule there; a join that lists none it can read is refused where it is
        // waited on. A join handed to a shared wait is bounded whole by that wait, which ends
        // the test by its words when the join does not answer, so what it lists is no wait of
        // its own.
        if (_isArgumentOfSharedWait(node)) break;
        if (node.argumentList.arguments.firstOrNull
            case final Expression given) {
          for (final future in _rule._listed(given) ?? const <Expression>[]) {
            _onWait(future, _in);
          }
        }
    }
  }

  @override
  void visitArgumentList(ArgumentList node) {
    super.visitArgumentList(node);
    // A function handed to a shared wait is that wait's to bound; one handed anywhere else, to
    // a function of these folders as well, is weighed here, where it is handed.
    if (_forOutside || _handedToSharedWait(node)) {
      return;
    }
    for (final argument in node.arguments) {
      final value = argument is NamedArgument
          ? argument.argumentExpression
          : argument as Expression;
      // A function written here is weighed in its own body; any other function that answers a
      // future is waited on by whatever it was handed to.
      if (value is! FunctionExpression && _answersWait(value.staticType)) {
        _onWait(
          value,
          _in,
          handed: true,
          into: value.correspondingParameter?.baseElement,
        );
      }
    }
  }

  @override
  void visitAwaitExpression(AwaitExpression node) {
    super.visitAwaitExpression(node);
    _onWait(node.expression, _in);
    if (_inFinally(node)) {
      _onProblem(
        node,
        'a wait in a finally, whose failure, as the body fails, takes the place of the '
        'body\'s: end what the body holds where the body goes on, or through the tear-down '
        'made registers',
      );
    }
  }

  /// Whether [node] stands in the `finally` of a try statement of its own function body.
  static bool _inFinally(AstNode node) {
    for (
      AstNode? below = node, at = node.parent;
      at != null && at is! FunctionBody;
      below = at, at = at.parent
    ) {
      if (at is TryStatement && identical(at.finallyBlock, below)) return true;
    }
    return false;
  }

  @override
  void visitExpressionFunctionBody(ExpressionFunctionBody node) {
    super.visitExpressionFunctionBody(node);
    // A body written as one expression — a function's or a method's — gives back what it stands
    // on: whoever holds the function waits on it, so it goes through the rule as surely as an
    // await would. A function handed to a shared wait is that wait's to bound.
    final parent = node.parent;
    if (parent is FunctionExpression && _isArgumentOfSharedWait(parent)) return;
    if (parent is MethodDeclaration && _forOutside) return;
    if (_isWait(node.expression.staticType)) _onWait(node.expression, _in);
  }

  @override
  void visitReturnStatement(ReturnStatement node) {
    super.visitReturnStatement(node);
    final given = node.expression;
    if (given != null && _isWait(given.staticType) && !_forOutside) {
      // A returned future is waited on by whoever called: its bound is the caller's to hold,
      // and what it waits on is this function's.
      _onWait(given, _in);
    }
  }

  @override
  void visitForStatement(ForStatement node) {
    super.visitForStatement(node);
    _refuseAwaitFor(node, node.awaitKeyword);
  }

  @override
  void visitForElement(ForElement node) {
    super.visitForElement(node);
    _refuseAwaitFor(node, node.awaitKeyword);
  }

  void _refuseAwaitFor(AstNode node, Object? awaitKeyword) {
    if (awaitKeyword == null) return;
    _onProblem(
      node,
      'a stream waited for to its end, which only the stream decides: wait for what '
      'the test needs of it through the shared package',
    );
  }

  /// Whether [node] is an argument of a call of a shared wait — one that bounds what it is
  /// handed — and not of a test's declaration, whose body is the test.
  bool _isArgumentOfSharedWait(AstNode node) {
    final parent = node.parent;
    final list = parent is NamedArgument ? parent.parent : parent;
    return list is ArgumentList && _handedToSharedWait(list);
  }

  bool _handedToSharedWait(ArgumentList arguments) {
    final call = arguments.parent;
    if (call is! MethodInvocation) return false;
    final element = call.methodName.element;
    return (element?.library?.uri.toString().startsWith(
              'package:integration_waits/',
            ) ??
            false) &&
        element?.name != 'boundedTest' &&
        element?.name != 'boundedTestWidgets';
  }
}

/// The places a function body names [local] after [after], and the awaits it stands in there,
/// its own and none of a function written inside it, which runs when it is called.
class _Uses extends RecursiveAstVisitor<void> {
  _Uses(this.local, this.after);

  final LocalVariableElement local;
  final int after;
  final List<int> named = [];
  final List<AwaitExpression> awaits = [];
  int _inside = 0;

  @override
  void visitSimpleIdentifier(SimpleIdentifier node) {
    if (node.offset > after && node.element == local) named.add(node.offset);
  }

  @override
  void visitAwaitExpression(AwaitExpression node) {
    if (_inside == 0 && node.offset > after) awaits.add(node);
    super.visitAwaitExpression(node);
  }

  @override
  void visitFunctionExpression(FunctionExpression node) {
    _inside++;
    super.visitFunctionExpression(node);
    _inside--;
  }
}
