import 'dart:async';
import 'dart:io';

/// A server on the loopback address that stands in for a host the gate asks,
/// for a test that scripts what the host answers. It ends itself after a
/// minute whatever a test did, since it is the test's own and nothing else
/// may end it.
final class LoopbackServer {
  LoopbackServer._(this._server, void Function(HttpRequest request) answer) {
    _guard = Timer(const Duration(minutes: 1), stop);
    _server.listen((request) async {
      asked.add(request.uri.path);
      answer(request);
      await request.response.close();
    });
  }

  /// Starts one that writes each request's answer by [answer], and closes it.
  static Future<LoopbackServer> start(
    void Function(HttpRequest request) answer,
  ) async => LoopbackServer._(
    await HttpServer.bind(InternetAddress.loopbackIPv4, 0),
    answer,
  );

  final HttpServer _server;
  late final Timer _guard;

  /// The paths it was asked for, in order.
  final asked = <String>[];

  /// The address it is asked at.
  String get url => 'http://${_server.address.host}:${_server.port}';

  /// Ends it.
  Future<void> stop() async {
    _guard.cancel();
    await _server.close(force: true);
  }
}
