// The door of a document: it stands in front of the transport, so that it sees every call an app
// makes, and it is the one way in for a call that does not go through the transport. It lives in a
// library the package does not export, so an app never sees it.

import 'dart:ui' as ui;

import 'package:dart_craft/dart_craft.dart';

import '../engine_job.dart';
import '../engine_methods.dart';
import '../engine_transport.dart';
import '../frame_request.dart';
import '../preview_transport.dart';
import 'document_core.dart';
import 'effects_document.dart';

/// The door every call that can change a document goes through.
///
/// A document's engine sends its requests through the door, which hands each to the transport and,
/// once it is answered, tells the document what kind of call it was. A call of this package that
/// reaches the engine some other way says the same thing itself, so that nothing but the door
/// decides when the document reads again: it is made through [changing] when it can change the
/// document, and followed by [readAnswered] when it cannot. What changes the document with no call
/// of this package around it, such as an export that ends, is followed by [changeAnswered]. Calls
/// an app paces itself, as a drag's, are made one through [burst]. A shut down of the engine goes
/// through the door as every call does, and ends the document as it is asked.
///
/// ```dart
/// final DocumentDoor door = DocumentDoor.of(document);
/// await door.changing(() => somethingThatEdits());
/// ```
final class DocumentDoor implements EngineTransport, PreviewingTransport {
  /// The door in front of the transport, which calls [_onChange] after every call that can change
  /// the document, [_onEnding] as the engine is asked to shut down, [_onEnded] when a shut down
  /// has been answered, whether it ended the engine or failed, and [_onJob] with each job that was
  /// started through it.
  DocumentDoor(
    this._transport,
    this._onChange,
    this._onEnding,
    this._onEnded,
    this._onJob,
  );

  /// The door of [document].
  static DocumentDoor of(EffectsDocument document) =>
      DocumentCore.of(document).door;

  final EngineTransport _transport;
  final void Function() _onChange;
  final void Function() _onEnding;
  final void Function() _onEnded;
  final void Function(EngineJob job) _onJob;

  /// The shut down asked through this door that ended the engine or is ending it: `null` before
  /// one is asked, and again once the one it held has failed.
  Future<void>? _ending;

  /// How many calls made through [changing] are not answered yet.
  int _unanswered = 0;

  /// How many bursts made through [burst] have not ended yet.
  int _bursts = 0;

  int _changesMade = 0;

  /// How many calls that can change the document were handed on to the transport since the door
  /// was made, counted as each is handed on, before the engine answers it. It only grows, so
  /// whoever reads it twice knows how many such calls were made in between, and the engine takes
  /// them in that order.
  int get changesMade => _changesMade;

  /// Whether a call that can change the document was made and is not answered yet: a round will be
  /// asked for when it is, so a round that ends meanwhile is not the last one.
  bool get isChangeUnanswered => _unanswered > 0;

  /// Whether a burst is open: a round will be asked for when it ends, so a round that ends
  /// meanwhile is not the last one. Nothing says when that will be: an app holds its burst open
  /// for as long as it likes, so nobody is kept waiting for its end.
  bool get isBurstOpen => _bursts > 0;

  /// Makes [call], a call that can change the document, and tells the document when it is
  /// answered: the document reads again, whether the call succeeded or failed.
  ///
  /// A call that failed is followed by a round too: a run stops at the step that fails and keeps
  /// what the steps before it did, so a failure is no proof that nothing changed.
  ///
  /// Until [call] has ended no round is the last for now, so the slices over the document's budget
  /// wait for it, and so does a refresh: a call that never ends keeps them unread, and that
  /// refresh waiting, for good. So [call] is the call alone, which the engine answers, and never
  /// code that waits for the document.
  Future<T> changing<T>(Future<T> Function() call) => _until(call, () {
    _unanswered++;
    _changesMade++;
  }, () => _unanswered--);

  /// Makes everything [calls] does one burst: until its future has completed, with a value or
  /// with an error, no round is the last for now, and when it has the document reads again.
  ///
  /// It is counted apart from a call, because its end is the app's to bring and not the engine's:
  /// a round that leaves reads to it answers whoever waits for that round, where one that leaves
  /// them to an unanswered call keeps them waiting for the call's own round.
  Future<T> burst<T>(Future<T> Function() calls) =>
      _until(calls, () => _bursts++, () => _bursts--);

  /// Makes [made], counted by [begins] until it has ended, with a value or with an error, and by
  /// [ends] from then on, and asks for the round that follows it.
  Future<T> _until<T>(
    Future<T> Function() made,
    void Function() begins,
    void Function() ends,
  ) async {
    begins();
    try {
      return await made();
    } finally {
      ends();
      changeAnswered();
    }
  }

  /// Says that something that can change the document just ended: the document reads again.
  void changeAnswered() => _onChange();

  /// Says that a call that changes nothing in the document was just answered: one of the bridge's
  /// own reads and renders. The document does not read again.
  void readAnswered() {}

  @override
  Future<Object?> request(String method, Map<String, Object?> params) async {
    if (!EngineMethods.reads.contains(method)) {
      return changing(() => _transport.request(method, params));
    }
    try {
      return await _transport.request(method, params);
    } finally {
      readAnswered();
    }
  }

  // Nothing says of a line that it only reads: any tool may run a command, and commands that are
  // not journalled change the document too.
  @override
  Future<String?> mcp(String line) => changing(() => _transport.mcp(line));

  // A line handed over as JSON is a line all the same, and may change the document as any other.
  @override
  Future<Object?> mcpJson(
    Object? message, {
    Object? Function(Object? reply)? thenParse,
  }) => changing(() => _transport.mcpJson(message, thenParse: thenParse));

  // A job is a call that can change the document, and the document follows it from the moment it is
  // under way: its progress is the one thing the engine pushes. The document is told of the job
  // before the call is answered, so no round of that call is read without it.
  @override
  Future<EngineJob> startJob(String method, Map<String, Object?> params) =>
      changing(() async {
        final EngineJob job = await _transport.startJob(method, params);
        _onJob(job);
        return job;
      });

  @override
  Future<FrameData> frame(Map<String, Object?> params, FrameLayout layout) =>
      _rendering(params, () => _transport.frame(params, layout));

  @override
  Future<ui.Image> frameImage(Map<String, Object?> params) =>
      _rendering(params, () => _transport.frameImage(params));

  /// Makes [render], the call of a frame asked for with [params]. A frame of a composition is
  /// rendered and handed over, and the document does not read again; one asked for in any other way
  /// may change the document, as a template's does, which leaves its instance in it.
  Future<T> _rendering<T>(
    Map<String, Object?> params,
    Future<T> Function() render,
  ) async {
    if (!changesNothing(params)) {
      return changing(render);
    }
    try {
      return await render();
    } finally {
      readAnswered();
    }
  }

  // A preview draws frames and changes nothing in the document: the document does not read again.
  @override
  Future<PreviewController> startPreview({required ui.Size pixelSize}) async {
    try {
      return await previewingOf(_transport).startPreview(pixelSize: pixelSize);
    } finally {
      readAnswered();
    }
  }

  // What the engine's start did is told back, and changes nothing.
  @override
  Future<Recovery> recovery() async {
    try {
      return await _transport.recovery();
    } finally {
      readAnswered();
    }
  }

  // An engine asked to shut down holds no document to read from then on, whether its end succeeds
  // or not, so the document ends as it is asked: what a read made meanwhile is answered with, the
  // engine's refusal of a read it met as it ended among them, reaches no listener. One that fails
  // has ended the engine all the same, and its failure is its caller's alone: it is not kept, so a
  // later shut down asks again, which the ended engine answers with nothing. The handler of a
  // failure runs after this has kept the future it handles, so it knows its own.
  @override
  Future<void> shutDown() {
    _onEnding();
    late final Future<void> ending;
    ending = Future<void>.sync(_transport.shutDown)
        .catchError((Object failure, StackTrace trace) {
          if (identical(_ending, ending)) {
            _ending = null;
          }
          Error.throwWithStackTrace(failure, trace);
        })
        .whenComplete(_onEnded);
    _ending ??= ending;
    return ending;
  }

  /// Ends the engine, unless a shut down asked through this door ended it or is ending it, which
  /// this answers instead: a document that holds its engine ends it once, however often it is
  /// told to.
  Future<void> endEngine() => _ending ?? shutDown();
}
