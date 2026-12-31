import 'dart:async';
import 'dart:convert';
import 'dart:ui' as ui;

import 'package:effects_dart/effects_dart.dart';
import 'package:flutter_test/flutter_test.dart';

import 'engine_life.dart';
import 'mcp_json.dart';
import 'sent_params.dart';

/// What one request sent: the method, and the parameters as the JSON text an encoder writes.
typedef Sent = ({String method, String json});

/// One line that waits for its answer.
final class HeldLine {
  /// The [line], which waits to be answered.
  HeldLine(this.line);

  /// The line that was sent.
  final String line;

  final Completer<String?> _answer = Completer<String?>();
}

/// One request that waits for its answer.
final class HeldRequest {
  /// The request of [method] with [params], which waits to be answered.
  HeldRequest(this.method, this.params);

  /// The method that was sent.
  final String method;

  /// The parameters it was sent with.
  final Map<String, Object?> params;

  final Completer<Object?> _answer = Completer<Object?>();
}

/// A stand-in transport that records every request and line it is given, and answers each with
/// [reply] (or what [answerRequest] makes of the request, or [mcpReply], or what [answerLine]
/// makes of the line), or fails with [failure] when one is set. With [holdLines] or
/// [holdRequests], a line or a request is answered only when a test says so. Its engine tells of
/// its background tasks only what a test [tell]s.
base class RecordingTransport implements EngineTransport, TaskTellingTransport {
  /// A transport that answers every request with [reply] and every line with [mcpReply].
  RecordingTransport({
    this.reply,
    this.mcpReply,
    this.failure,
    this.answerLine,
    this.answerRequest,
  });

  /// What every request answers with, unless [answerRequest] is set.
  Object? reply;

  /// What answers each request from the request itself, when set, as a stand-in engine does: what
  /// it throws is what the request fails with.
  Object? Function(String method, Map<String, Object?> params)? answerRequest;

  /// What every line answers with, unless [answerLine] is set.
  String? mcpReply;

  /// What every call fails with, when set.
  CraftException? failure;

  /// What answers each line from the line itself, when set, as a stand-in engine does.
  String? Function(String line)? answerLine;

  /// How the line that answers a message handed over as JSON is decoded: in place, unless a test
  /// stands another decoder in, as `dart_craft`'s engine decodes a long reply on another isolate
  /// and a transport of an app's own may decode it wrongly.
  LineDecoder decode = decodeLineInPlace;

  /// Whether a line waits in [held] for [answerHeld] rather than being answered at once.
  bool holdLines = false;

  /// The lines that wait for their answer, the oldest first.
  final List<HeldLine> held = <HeldLine>[];

  /// Whether a request waits in [heldRequests] for [answerHeldRequest] rather than being answered
  /// at once.
  bool holdRequests = false;

  /// The requests that wait for their answer, the oldest first.
  final List<HeldRequest> heldRequests = <HeldRequest>[];

  /// What the engine was asked of its start and of its end, and whether it has ended: once it was
  /// shut down, every call fails as [EngineLife.refusal] says.
  final EngineLife life = EngineLife();

  /// Every request sent, in order.
  final List<Sent> requests = <Sent>[];

  /// Every line sent, in order.
  final List<String> lines = <String>[];

  /// What was sent, in order: [requestSent] for each request and [lineSent] for each line.
  final List<String> order = <String>[];

  /// What [order] holds for a request.
  static const String requestSent = 'request';

  /// What [order] holds for a line.
  static const String lineSent = 'line';

  @override
  Future<Object?> request(String method, Map<String, Object?> params) async {
    requests.add((method: method, json: jsonEncode(params)));
    order.add(requestSent);
    if (holdRequests) {
      final HeldRequest waiting = HeldRequest(method, params);
      heldRequests.add(waiting);
      return waiting._answer.future;
    }
    return _answerToRequest(method, params);
  }

  Object? _answerToRequest(String method, Map<String, Object?> params) {
    final CraftException? error = failure ?? life.refusal;
    if (error != null) {
      throw error;
    }
    final Object? Function(String method, Map<String, Object?> params)? answer =
        answerRequest;
    return answer == null ? reply : answer(method, params);
  }

  /// Answers the oldest request that waits, as the transport stands now: with [failure] when one
  /// is set, and with what [answerRequest] or [reply] gives otherwise.
  void answerHeldRequest() {
    final HeldRequest waiting = heldRequests.removeAt(0);
    try {
      waiting._answer.complete(
        _answerToRequest(waiting.method, waiting.params),
      );
    } on CraftException catch (error) {
      waiting._answer.completeError(error);
    }
  }

  @override
  Future<String?> mcp(String line) async {
    lines.add(line);
    order.add(lineSent);
    if (holdLines) {
      final HeldLine waiting = HeldLine(line);
      held.add(waiting);
      return waiting._answer.future;
    }
    return _answerTo(line);
  }

  String? _answerTo(String line) {
    final CraftException? error = failure ?? life.refusal;
    if (error != null) {
      throw error;
    }
    final String? Function(String line)? answer = answerLine;
    return answer == null ? mcpReply : answer(line);
  }

  // A message handed over as JSON is recorded and answered as the line it is, held when lines are.
  @override
  Future<Object?> mcpJson(
    Object? message, {
    Object? Function(Object? reply)? thenParse,
  }) => answerMcpJson(mcp, message, thenParse: thenParse, decode: decode);

  /// Answers the oldest line that waits, as the transport stands now: with [failure] when one is
  /// set, and with what [answerLine] or [mcpReply] gives otherwise.
  void answerHeld() {
    final HeldLine waiting = held.removeAt(0);
    try {
      waiting._answer.complete(_answerTo(waiting.line));
    } on CraftException catch (error) {
      waiting._answer.completeError(error);
    }
  }

  @override
  Future<EngineJob> startJob(
    String method,
    Map<String, Object?> params, {
    bool systemHeld = false,
  }) => answerStartJob(
    life,
    method,
    params,
    systemHeld: systemHeld,
    failure: failure,
  );

  @override
  Future<FrameData> frame(Map<String, Object?> params, FrameLayout layout) =>
      answerFrame(life, params, layout, failure: failure);

  @override
  Future<ui.Image> frameImage(Map<String, Object?> params) =>
      answerFrameImage(life, params, failure: failure);

  @override
  Future<Recovery> recovery() => answerRecovery(life, failure: failure);

  @override
  Future<void> shutDown() => answerShutDown(life, failure: failure);

  /// The words of the engine's background tasks, which a test says.
  final StreamController<TaskEvent> _told =
      StreamController<TaskEvent>.broadcast(sync: true);

  @override
  Stream<TaskEvent> get tasks => _told.stream;

  /// Tells whoever listens to [tasks] [word] at once, as the engine tells a task that lands.
  void tell(TaskEvent word) => _told.add(word);

  /// Tells whoever listens to [tasks] [failure] at once, as a landing whose record could not be
  /// read is told.
  void tellUnread(CraftException failure) => _told.addError(failure);

  /// Whether anything listens to [tasks].
  bool get isTellingHeard => _told.hasListener;
}

/// The parameters of each command [transport] was sent, in order: what an `exec` carries under
/// `params`.
List<SentParams> commandParams(RecordingTransport transport) =>
    commandParamsOf(transport.requests);

/// The parameters of each command [requests] ran, in order: what an `exec` carries under
/// `params`. A request that runs no command fails the test.
List<SentParams> commandParamsOf(Iterable<Sent> requests) => <SentParams>[
  for (final Sent request in requests)
    if (jsonDecode(request.json) case {
      'params': final Map<String, Object?> params,
    })
      SentParams(params)
    else
      throw TestFailure('this request runs no command: ${request.json}'),
];

/// Fails unless [transport] was sent exactly one request, of [expected]'s method and with the
/// JSON data [expected] holds.
void expectSent(
  RecordingTransport transport,
  (String, Map<String, Object?>) expected,
) {
  expect(transport.requests, hasLength(1));
  expect(transport.requests.single.method, expected.$1);
  expect(jsonDecode(transport.requests.single.json), expected.$2);
}
