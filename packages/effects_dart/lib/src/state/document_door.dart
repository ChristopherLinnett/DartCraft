// The door of a document: it stands in front of the transport, so that it sees every call an app
// makes, and it is the one way in for a call that does not go through the transport. It lives in a
// library the package does not export, so an app never sees it.

import 'dart:convert';
import 'dart:ui' as ui;

import 'package:dart_craft/dart_craft.dart';

import '../engine_job.dart';
import '../engine_transport.dart';
import '../frame_request.dart';
import '../generated/engine_methods.dart';
import '../generated/engine_tools.dart';
import '../preview_transport.dart';
import 'document_core.dart';
import 'effects_document.dart';
import 'round_line.dart';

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
  Future<T> changing<T>(Future<T> Function() call) =>
      _until(call, () => _unanswered++, () => _unanswered--);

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

  /// Says that a call that changes nothing in the document was just answered: a call the engine's
  /// surface marks as changing nothing, a frame of a composition, a preview or the engine's
  /// recovery. The document does not read again.
  void readAnswered() {}

  // A method of the engine's method table changes the document unless the engine's surface marks it
  // as changing nothing, and so may one the table does not list, of which nothing is known.
  @override
  Future<Object?> request(String method, Map<String, Object?> params) => _made(
    changes: !EngineMethods.changingNothing.contains(method),
    () => _transport.request(method, params),
  );

  @override
  Future<String?> mcp(String line) =>
      _made(changes: _lineChanges(line), () => _transport.mcp(line));

  @override
  Future<Object?> mcpJson(
    Object? message, {
    Object? Function(Object? reply)? thenParse,
  }) => _made(
    changes: _messageChanges(message),
    () => _transport.mcpJson(message, thenParse: thenParse),
  );

  // A job's method changes the document as a request's does, and the document follows the job from
  // the moment it is under way: its progress is the one thing the engine pushes. The document is told
  // of the job before the call is answered, so no round of that call is read without it.
  @override
  Future<EngineJob> startJob(
    String method,
    Map<String, Object?> params, {
    bool systemHeld = false,
  }) =>
      _made(changes: !EngineMethods.changingNothing.contains(method), () async {
        final EngineJob job = await _transport.startJob(
          method,
          params,
          systemHeld: systemHeld,
        );
        _onJob(job);
        return job;
      });

  // A frame of a composition is rendered and handed over, and changes nothing; one asked for in any
  // other way may change the document, as a template's does, which leaves its instance in it.
  @override
  Future<FrameData> frame(Map<String, Object?> params, FrameLayout layout) =>
      _made(
        changes: !changesNothing(params),
        () => _transport.frame(params, layout),
      );

  @override
  Future<ui.Image> frameImage(Map<String, Object?> params) => _made(
    changes: !changesNothing(params),
    () => _transport.frameImage(params),
  );

  // A preview draws frames and changes nothing in the document.
  @override
  Future<PreviewController> startPreview({required ui.Size pixelSize}) => _made(
    changes: false,
    () => previewingOf(_transport).startPreview(pixelSize: pixelSize),
  );

  // What the engine's start did is told back, and changes nothing.
  @override
  Future<Recovery> recovery() =>
      _made(changes: false, () => _transport.recovery());

  /// Makes [call] through [changing] where it [changes] the document, and followed by
  /// [readAnswered] where it does not, whether it succeeded or failed.
  Future<T> _made<T>(Future<T> Function() call, {required bool changes}) async {
    if (changes) {
      return changing(call);
    }
    try {
      return await call();
    } finally {
      readAnswered();
    }
  }

  /// Whether [message], a message of the MCP transport as JSON, can change the document: unless it
  /// calls tools alone, each one the engine's surface marks as changing nothing. What else a message
  /// does nothing here can tell, so it is taken to change the document.
  static bool _messageChanges(Object? message) =>
      !(toolsCalledBy(message)?.every(EngineTools.changingNothing.contains) ??
          false);

  /// Whether [line], a message of the MCP transport as text, can change the document, as
  /// [_messageChanges] says of it once it is read. A line that is no JSON is taken to change it, and
  /// so is a line of more bytes than [mcpLineInlineLimit], the size up to which the core decodes a
  /// line on the isolate the app's UI runs on: the bound is weighed in bytes there, and counted in
  /// bytes here too — a line of characters of more than one byte has more bytes than characters, so
  /// counting characters would read just such a line as the one bound stands against being read. A
  /// line past it is not read here: what it calls is left untold rather than read where it would
  /// hold that isolate up.
  static bool _lineChanges(String line) {
    // A line of more characters than the bound has more bytes than it whatever
    // its characters are, so the character count is weighed first and the
    // bytes only for the lines that count leaves within reach.
    if (line.length > mcpLineInlineLimit ||
        utf8.encode(line).length > mcpLineInlineLimit) {
      return true;
    }
    final Object? message;
    try {
      message = jsonDecode(line);
    } on FormatException {
      return true;
    }
    return _messageChanges(message);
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
