// A document found over an engine that outlived a restart of the Dart code: what `running` answers,
// what such a document's first round reads, how it shows the jobs the found engine lists, and what
// its end does. The finding is the seam of `document_found.dart`, and a test stands its own finding
// here: everything else a found document is — its rounds, its exports, its end — is the one
// document, run over a stand-in transport exactly as a started one is.

import 'dart:async';

import 'package:effects_dart/effects_dart.dart';
import 'package:effects_dart/src/state/document_found.dart';
import 'package:effects_dart/src/state/document_life.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/document_harness.dart';
import '../support/engine_life.dart';
import '../support/expectations.dart';
import '../support/exported_names.dart';
import '../support/mcp_json.dart';
import '../support/recorded_engine.dart';
import '../support/recording_transport.dart';
import '../support/reply_changes.dart';

/// The stand-in of a found engine: the recorded replies of a live engine that has a document of
/// its own, jobs a test moves by hand, and the number its document knows it by.
final class FoundRig {
  /// A stand-in known by [identity], listing the found jobs [found].
  FoundRig(this.identity, {List<StandInJob> found = const <StandInJob>[]})
    : _listed = found {
    engine
      ..jobs(idleJobs)
      ..state(recorded('facts.fields.0.get_state'))
      ..history(recorded('facts.fields.3.history'))
      ..project(recorded('facts.fields.1.get_project'))
      ..composition(recorded('facts.fields.2.get_comp'));
    transport = RecordingTransport(
      reply: <String, Object?>{},
      answerLine: engine.answer,
    )..decode = decodeLineInPlace;
  }

  /// What the engine is known by in these tests.
  final int identity;

  /// The stand-in engine, answering the recorded replies of a live one.
  final RecordedEngine engine = RecordedEngine();

  /// The transport of the found engine, which records what it is sent.
  late final RecordingTransport transport;

  final List<StandInJob> _listed;

  /// The engine as the finding answers it, listing [jobs] in place of what it was made with.
  FoundEngine found({List<StandInJob>? jobs}) => FoundEngine(
    transport: transport,
    jobs: <EngineJob>[...(jobs ?? _listed)],
    identity: identity,
  );
}

void main() {
  late Future<List<FoundEngine>> Function() wasFinding;
  setUp(() => wasFinding = DocumentFound.finding);
  tearDown(() => DocumentFound.finding = wasFinding);

  /// Makes the finding answer [engines], however often it is asked.
  void finds(List<FoundEngine> engines) =>
      DocumentFound.finding = () async => engines;

  /// What an export of a small composition is asked with.
  const Map<String, Object?> request = <String, Object?>{
    'comp': 1,
    'format': 'png',
    'output': 'out.png',
  };

  group('running answers the engines that are still running', () {
    test('none found answers no documents', () async {
      finds(<FoundEngine>[]);
      expect(await EffectsDocument.running(), isEmpty);
    });

    test('one document per found engine, in the order the finding gave the '
        'engines, each reading its own engine', () async {
      // The first found engine has a running export and the second none: that is
      // how the test tells their documents apart.
      final FoundRig first = FoundRig(
        11,
        found: <StandInJob>[StandInJob(110, 'export', request)],
      );
      final FoundRig second = FoundRig(12);
      finds(<FoundEngine>[first.found(), second.found()]);
      final List<EffectsDocument> documents = await EffectsDocument.running();
      expect(documents, hasLength(2));
      for (final EffectsDocument document in documents) {
        Calls(document.jobs);
      }
      await settle();
      expect(
        documents[0].jobs.value!.exports.map((ExportState e) => e.id),
        <int>[110],
      );
      expect(documents[1].jobs.value!.exports, isEmpty);
      expect(first.transport.lines, isNotEmpty);
      expect(second.transport.lines, isNotEmpty);
      expect(callsOf(first.transport.lines.first), contains(eagerReads.first));
    });
  });

  group('a found document\'s first round', () {
    test('reads the whole state through the round the document always runs, '
        'and asks the engine for nothing but its rounds', () async {
      final FoundRig rig = FoundRig(31);
      finds(<FoundEngine>[rig.found()]);
      final EffectsDocument document = (await EffectsDocument.running()).single;
      Calls(document.jobs);
      Calls(document.history);
      Calls(document.project);
      Calls(document.compositions);
      expect(await document.refresh(), RefreshOutcome.readEverything);
      await settle();
      expect(document.jobs.value, isNotNull);
      expect(document.history.value, isNotNull);
      expect(document.project.value, isNotNull);
      expect(document.compositions.value, isNotNull);
      expect(
        callsOf(rig.transport.lines.first),
        containsAll(eagerReads),
        reason: 'the first round is an eager one, as any first round is',
      );
      expect(
        rig.transport.life.recoveries,
        0,
        reason: 'finding asks the engine for nothing but the reading of it',
      );
      expect(
        rig.transport.requests,
        isEmpty,
        reason: 'every read of a round travels in the round\'s line',
      );
    });
  });

  group('the jobs a found engine lists, shown as exports', () {
    test('a running one shows its progress and its end, and the step it made '
        'stands in the history after the round that follows the end', () async {
      final StandInJob job = StandInJob(71, 'export', request);
      final FoundRig rig = FoundRig(71, found: <StandInJob>[job]);
      finds(<FoundEngine>[rig.found()]);
      final EffectsDocument document = (await EffectsDocument.running()).single;
      Calls(document.jobs);
      await settle();
      expect(document.jobs.value!.exports, <ExportState>[
        ExportState(id: 71, phase: ExportPhase.running),
      ]);
      // The history shows the export's own step once it ended, and no read can
      // see it earlier.
      rig.engine.history(
        withStepOnTop(
          recorded('facts.fields.3.history'),
          id: 'sfound',
          label: 'Add to Render Queue',
        ),
      );
      final Calls history = Calls(document.history);
      await settle();
      expect(
        document.history.value!.currentStep.label,
        isNot('Add to Render Queue'),
      );
      job.report(5, 30);
      expect(
        document.jobs.value!.exports.single.progress,
        const Progress(done: 5, total: 30),
      );
      final int lines = rig.transport.lines.length;
      job.report(30, 30);
      job.finish(<String, Object?>{'frames': 30});
      await settle();
      expect(rig.transport.lines, hasLength(lines + 1));
      expect(
        document.jobs.value!.exports.single,
        ExportState(
          id: 71,
          phase: ExportPhase.succeeded,
          progress: const Progress(done: 30, total: 30),
        ),
      );
      expect(document.history.value!.currentStep.label, 'Add to Render Queue');
      expect(history.count, greaterThan(0));
    });

    test('an export the engine is rendering shows at once, with its progress '
        'and its end, while the first round waits behind it as a real engine '
        'holds every read until the export has ended', () async {
      final StandInJob job = StandInJob(77, 'export', request);
      final FoundRig rig = FoundRig(77, found: <StandInJob>[job]);
      rig.transport.holdLines = true;
      finds(<FoundEngine>[rig.found()]);
      final EffectsDocument document = (await EffectsDocument.running()).single;
      expect(document.jobs.value!.exports, <ExportState>[
        ExportState(id: 77, phase: ExportPhase.running),
      ]);
      expect(document.jobs.value!.tasks, isEmpty);
      expect(document.jobs.value!.finished, isEmpty);
      final Calls told = Calls(document.jobs);
      await settle();
      expect(
        rig.transport.held,
        hasLength(1),
        reason: 'the document asks for its first round itself',
      );
      job.report(5, 30);
      expect(told.count, 1);
      expect(
        document.jobs.value!.exports.single.progress,
        const Progress(done: 5, total: 30),
      );
      expect(document.history.value, isNull, reason: 'no round has answered');
      job.finish(<String, Object?>{'frames': 30});
      await settle();
      expect(document.jobs.value!.exports.single.phase, ExportPhase.succeeded);
      rig.transport.holdLines = false;
      rig.transport.answerHeld();
      await settle();
      expect(document.history.value, isNotNull);
      expect(document.jobs.value!.exports.single.phase, ExportPhase.succeeded);
    });

    test(
      'a job of another method is no export, and asks for no round',
      () async {
        final StandInJob other = StandInJob(78, 'another', request);
        final FoundRig rig = FoundRig(78, found: <StandInJob>[other]);
        finds(<FoundEngine>[rig.found()]);
        final EffectsDocument document =
            (await EffectsDocument.running()).single;
        await settle();
        expect(document.jobs.value, isNull);
        expect(rig.transport.lines, isEmpty);
        expect(other.isListened, isFalse);
      },
    );

    test('one that ended while no Dart code was there shows its end once the '
        'first round has read the jobs, and a result the engine kept no more '
        'shows that refusal', () async {
      final StandInJob done = StandInJob(72, 'export', request)
        ..finish(<String, Object?>{'frames': 1});
      final StandInJob failed = StandInJob(73, 'export', request)
        ..fail(const IoException('out.png', message: 'the disk is full'));
      final StandInJob unheard = StandInJob(74, 'export', request)
        ..fail(
          const InternalErrorException(
            'unknown-job: the answer was pushed out',
            message: 'unknown-job: the answer was pushed out',
          ),
        );
      final FoundRig rig = FoundRig(
        72,
        found: <StandInJob>[done, failed, unheard],
      );
      finds(<FoundEngine>[rig.found()]);
      final EffectsDocument document = (await EffectsDocument.running()).single;
      Calls(document.jobs);
      await settle();
      expect(document.jobs.value!.exports, <ExportState>[
        ExportState(id: 72, phase: ExportPhase.succeeded),
        ExportState(
          id: 73,
          phase: ExportPhase.failed,
          failure: 'the disk is full',
        ),
        ExportState(
          id: 74,
          phase: ExportPhase.failed,
          failure: 'unknown-job: the answer was pushed out',
        ),
      ]);
    });

    test(
      'two jobs of one method are both shown, each following its own end',
      () async {
        final StandInJob one = StandInJob(75, 'export', request);
        final StandInJob two = StandInJob(76, 'export', request);
        final FoundRig rig = FoundRig(75, found: <StandInJob>[one, two]);
        finds(<FoundEngine>[rig.found()]);
        final EffectsDocument document =
            (await EffectsDocument.running()).single;
        Calls(document.jobs);
        await settle();
        expect(document.jobs.value!.exports, <ExportState>[
          ExportState(id: 75, phase: ExportPhase.running),
          ExportState(id: 76, phase: ExportPhase.running),
        ]);
        one.finish(null);
        await settle();
        expect(document.jobs.value!.exports, <ExportState>[
          ExportState(id: 75, phase: ExportPhase.succeeded),
          ExportState(id: 76, phase: ExportPhase.running),
        ]);
        await two.cancel();
        await settle();
        expect(
          document.jobs.value!.exports.last,
          ExportState(id: 76, phase: ExportPhase.cancelled),
        );
      },
    );
  });

  group('one document holds one engine', () {
    test(
      'calling running again answers the same document for an engine whose '
      'document has not ended, and adopts the listed jobs no second time',
      () async {
        final FoundRig rig = FoundRig(
          51,
          found: <StandInJob>[StandInJob(510, 'export', request)],
        );
        finds(<FoundEngine>[rig.found()]);
        final EffectsDocument found = (await EffectsDocument.running()).single;
        final List<EffectsDocument> again = await EffectsDocument.running();
        expect(again.single, same(found));
        Calls(found.jobs);
        await settle();
        expect(found.jobs.value!.exports, <ExportState>[
          ExportState(id: 510, phase: ExportPhase.running),
        ], reason: 'the listed job is followed once, not once per finding');
      },
    );

    test(
      'two calls at once answer one document, which follows the jobs once',
      () async {
        final StandInJob job = StandInJob(520, 'export', request);
        final FoundRig rig = FoundRig(52, found: <StandInJob>[job]);
        finds(<FoundEngine>[rig.found()]);
        final List<List<EffectsDocument>> both = await Future.wait(
          <Future<List<EffectsDocument>>>[
            EffectsDocument.running(),
            EffectsDocument.running(),
          ],
        );
        expect(both.last.single, same(both.first.single));
        expect(both.first.single.jobs.value!.exports, hasLength(1));
      },
    );

    test('a document that ends while the listing is on its way gets no '
        'successor over the engine it is ending', () async {
      final FoundRig rig = FoundRig(53);
      finds(<FoundEngine>[rig.found()]);
      final EffectsDocument held = (await EffectsDocument.running()).single;
      final Completer<List<FoundEngine>> listing =
          Completer<List<FoundEngine>>();
      DocumentFound.finding = () => listing.future;
      final Future<List<EffectsDocument>> found = EffectsDocument.running();
      await held.dispose();
      listing.complete(<FoundEngine>[rig.found()]);
      expect(await found, isEmpty);
      expect(rig.transport.life.shutDowns, 1);
    });

    test('an engine whose document is still ending it is not answered, and a '
        'listing asked for then makes no second holder', () async {
      final FoundRig rig = FoundRig(54);
      finds(<FoundEngine>[rig.found()]);
      final EffectsDocument held = (await EffectsDocument.running()).single;
      final Completer<void> ends = Completer<void>();
      rig.transport.life.endsWhen = ends.future;
      final Future<void> ending = held.dispose();
      expect(await EffectsDocument.running(), isEmpty);
      ends.complete();
      await ending;
    });

    test(
      'an engine whose shut down failed has ended all the same: it is listed '
      'no more, no document is answered for it, a second dispose answers '
      'nothing, and the registry keeps no holder for it',
      () async {
        final FoundRig rig = FoundRig(55);
        // As the core lists engines: one that was shut down is not among them, its end failed or not.
        DocumentFound.finding = () async => <FoundEngine>[
          if (!rig.transport.life.hasEnded) rig.found(),
        ];
        final EffectsDocument failed = (await EffectsDocument.running()).single;
        const IoException refusal = IoException(
          'x',
          message: 'it would not end',
        );
        rig.transport.failure = refusal;
        await expectLater(failed.dispose(), throwsA(same(refusal)));
        expect(rig.transport.life.hasEnded, isTrue);
        expect(await EffectsDocument.running(), isEmpty);
        // A listing that names the number again, as a stale one would, finds no holder left for
        // the failed document: it is not answered, and a new document is made.
        finds(<FoundEngine>[rig.found()]);
        final EffectsDocument again = (await EffectsDocument.running()).single;
        expect(again, isNot(same(failed)));
        // The second dispose answers nothing, and takes no newer holder's place away.
        await failed.dispose();
        expect(rig.transport.life.shutDowns, 2);
        expect((await EffectsDocument.running()).single, same(again));
        finds(<FoundEngine>[]);
        unawaited(again.dispose().catchError((Object _) {}));
      },
    );

    test(
      'a start still under way is waited for, and its engine is answered '
      'with the document that start makes, of the length it asked for',
      () async {
        final TestWidgetsFlutterBinding binding =
            TestWidgetsFlutterBinding.ensureInitialized();
        const String channel =
            'dev.flutter.pigeon.dart_craft.CraftBridgeApi.startEngine';
        final Completer<int> handle = Completer<int>();
        binding.defaultBinaryMessenger.setMockMessageHandler(
          channel,
          (ByteData? _) async => const StandardMessageCodec().encodeMessage(
            <Object?>[await handle.future],
          ),
        );
        addTearDown(
          () => binding.defaultBinaryMessenger.setMockMessageHandler(
            channel,
            null,
          ),
        );
        final Future<EffectsDocument> started = EffectsDocument.start(
          heavyReadLength: 5,
        );
        final FoundRig rig = FoundRig(56);
        finds(<FoundEngine>[rig.found()]);
        final Future<List<EffectsDocument>> found = EffectsDocument.running();
        await settle();
        handle.complete(56);
        final EffectsDocument document = await started;
        expect((await found).single, same(document));
        expect(document.heavyReadLength, 5);
        // Over the mock its engine has no end to answer: the stand-in's finding lists it no more.
        finds(<FoundEngine>[]);
        unawaited(document.dispose().catchError((Object _) {}));
      },
    );

    test('every start under way is waited for, one asked while the wait itself '
        'included, so each engine is answered with the document its own start '
        'makes, of the length that start asked for', () async {
      final TestWidgetsFlutterBinding binding =
          TestWidgetsFlutterBinding.ensureInitialized();
      const String channel =
          'dev.flutter.pigeon.dart_craft.CraftBridgeApi.startEngine';
      final Completer<int> first = Completer<int>();
      final Completer<int> second = Completer<int>();
      final List<Completer<int>> answers = <Completer<int>>[first, second];
      int asked = 0;
      binding.defaultBinaryMessenger.setMockMessageHandler(
        channel,
        (ByteData? _) async => const StandardMessageCodec().encodeMessage(
          <Object?>[await answers[asked++].future],
        ),
      );
      addTearDown(
        () =>
            binding.defaultBinaryMessenger.setMockMessageHandler(channel, null),
      );
      final Future<EffectsDocument> startedFirst = EffectsDocument.start(
        heavyReadLength: 11,
      );
      finds(<FoundEngine>[FoundRig(91).found(), FoundRig(92).found()]);
      final Future<List<EffectsDocument>> listing = EffectsDocument.running();
      await settle();
      // A second start is asked while the listing already waits on the first.
      final Future<EffectsDocument> startedSecond = EffectsDocument.start(
        heavyReadLength: 12,
      );
      await settle();
      first.complete(91);
      await settle();
      second.complete(92);
      final EffectsDocument one = await startedFirst;
      final EffectsDocument two = await startedSecond;
      final List<EffectsDocument> documents = await listing;
      expect(documents, hasLength(2));
      expect(documents[0], same(one));
      expect(documents[0].heavyReadLength, 11);
      expect(documents[1], same(two));
      expect(documents[1].heavyReadLength, 12);
      // Over the mock the engines have no end to answer: the stand-in's
      // finding lists them no more.
      finds(<FoundEngine>[]);
      unawaited(one.dispose().catchError((Object _) {}));
      unawaited(two.dispose().catchError((Object _) {}));
    });

    test('the length is that of each document made, one answered again keeps '
        'its own, and a length below 0 is refused by name', () async {
      final FoundRig rig = FoundRig(57);
      finds(<FoundEngine>[rig.found()]);
      final EffectsDocument made = (await EffectsDocument.running(
        heavyReadLength: 7,
      )).single;
      expect(made.heavyReadLength, 7);
      expect(
        (await EffectsDocument.running(heavyReadLength: 9)).single,
        same(made),
      );
      expect(made.heavyReadLength, 7);
      await expectLater(
        EffectsDocument.running(heavyReadLength: -1),
        throwsA(
          refusedArgument('heavyReadLength is -1: a length is 0 or more'),
        ),
      );
    });

    test('what finds an engine stays inside the package', () async {
      expect(
        (await exportedNames()).keys.toSet().intersection(<String>{
          'CoreTransport',
          'DocumentFound',
          'FoundEngine',
        }),
        isEmpty,
      );
    });

    test('a document that has ended is answered no more: a fresh one comes of '
        'the listing instead, and its reads fail typed, with no hang', () async {
      final FoundRig rig = FoundRig(61);
      finds(<FoundEngine>[rig.found()]);
      final EffectsDocument ended = (await EffectsDocument.running()).single;
      await ended.dispose();
      // A real finding lists an ended document's engine no more — its end ended
      // the engine. Stood in here anyway, to show the ended document answers none.
      final EffectsDocument made = (await EffectsDocument.running()).single;
      expect(made, isNot(same(ended)));
      Calls(made.jobs);
      // The stand-in's engine is shut down: every read of the fresh document is
      // the answer of an engine that has ended, and nothing hangs on it.
      expect(await made.refresh(), isNot(RefreshOutcome.disposed));
      await settle();
      expect(
        made.error.value,
        isA<InternalErrorException>().having(
          (InternalErrorException failure) => failure.message,
          'message',
          contains('not-started'),
        ),
      );
      expect(made.jobs.value, isNull, reason: 'nothing was ever read');
    });
  });

  group('the end of a found document', () {
    test('dispose ends the engine too, and asks it once however often it is '
        'asked again', () async {
      final FoundRig rig = FoundRig(41);
      finds(<FoundEngine>[rig.found()]);
      final EffectsDocument document = (await EffectsDocument.running()).single;
      await document.dispose();
      expect(rig.transport.life.shutDowns, 1);
      expect(rig.transport.life.hasEnded, isTrue);
      expect(DocumentLife.hasEnded(document).value, isTrue);
      await document.dispose();
      expect(rig.transport.life.shutDowns, 1);
      expect(await document.refresh(), RefreshOutcome.disposed);
    });

    test('a shut down through the found document ends the engine, and the '
        'dispose after it asks for nothing more', () async {
      final FoundRig rig = FoundRig(42);
      finds(<FoundEngine>[rig.found()]);
      final EffectsDocument document = (await EffectsDocument.running()).single;
      await document.engine.shutDown();
      expect(rig.transport.life.shutDowns, 1);
      await document.dispose();
      expect(rig.transport.life.shutDowns, 1);
    });

    test('an export running when the document ends leaves the document with '
        'it: its reports and its end are told to nobody after', () async {
      final StandInJob job = StandInJob(430, 'export', request);
      final FoundRig rig = FoundRig(43, found: <StandInJob>[job]);
      finds(<FoundEngine>[rig.found()]);
      final EffectsDocument document = (await EffectsDocument.running()).single;
      final Calls told = Calls(document.jobs);
      await settle();
      expect(document.jobs.value!.exports.single.phase, ExportPhase.running);
      expect(job.isListened, isTrue);
      final int counts = told.count;
      final int lines = rig.transport.lines.length;
      await document.dispose();
      // What the ended engine does to a running export on a real device — the
      // cancel, and what it leaves of the files — is the proof line run on the
      // emulator. Over the stand-in the job keeps its own ends, as it does for a
      // document over a transport: what is pinned here is that the document,
      // ended, is told of them no more, and has let go of its progress.
      expect(job.isListened, isFalse);
      job.report(1, 2);
      job.fail(const CancelledException(message: 'the engine ended'));
      await settle();
      expect(told.count, counts);
      expect(rig.transport.lines, hasLength(lines));
    });
  });

  group('where the finding crosses', () {
    test('a platform the package registers no engine for is refused the '
        'finding, in the words a start is refused with', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      await expectLater(
        EffectsDocument.running(),
        throwsA(
          isA<UnsupportedException>().having(
            (UnsupportedException refusal) => refusal.message,
            'message',
            'effects_dart registers no engine on macOS: it starts one on '
                'Android and iOS',
          ),
        ),
      );
    });

    test('where the platform answers it, the finding crosses to the native '
        'side, which this machine has none of: the bridge answers it as it '
        'answers a start here', () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      await expectLater(
        EffectsDocument.running(),
        throwsA(
          isA<InternalErrorException>().having(
            (InternalErrorException failure) => failure.message,
            'message',
            allOf(startsWith('channel-error: '), contains('runningEngines')),
          ),
        ),
      );
    });

    test('an engine that ended between being listed and being read answers '
        'every round as an ended engine answers every call: typed, never a '
        'hang and never a crash', () async {
      final StandInJob job = StandInJob(810, 'export', request);
      final FoundRig rig = FoundRig(81, found: <StandInJob>[job]);
      finds(<FoundEngine>[rig.found()]);
      final EffectsDocument document = (await EffectsDocument.running()).single;
      Calls(document.jobs);
      // Another hand ends the engine before the first round: the document was
      // made for a live engine and finds it gone.
      await rig.transport.shutDown();
      expect(await document.refresh(), isNot(RefreshOutcome.disposed));
      await settle();
      expect(
        document.error.value,
        isA<InternalErrorException>().having(
          (InternalErrorException failure) => failure.message,
          'message',
          contains('not-started'),
        ),
      );
      expect(document.jobs.value!.exports.single.id, 810);
      expect(document.history.value, isNull, reason: 'nothing was ever read');
      expect(DocumentLife.hasEnded(document).value, isFalse);
    });
  });
}
