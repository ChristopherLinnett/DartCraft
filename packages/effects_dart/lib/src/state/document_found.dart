// The seam an engine that outlived a restart of the Dart code is found through. It lives in a
// library the package does not export, and it is the one place a found document crosses to a real
// engine: a test of such a document stands a library of its own in place of one, at that point and
// no other.

import '../core_transport.dart';
import '../engine_job.dart';
import '../engine_transport.dart';

/// One engine found still running: the transport to it, the jobs it lists whose results this Dart
/// has not been given, and the number it is known by.
final class FoundEngine {
  /// The engine [identity], reached through [transport], listing the jobs [jobs].
  const FoundEngine({
    required this.transport,
    required this.jobs,
    required this.identity,
  });

  /// The transport of the found engine.
  final EngineTransport transport;

  /// The jobs of the engine whose results this Dart has not been given, in the order they
  /// started: those still running, and those that ended while no Dart code was there to hear them.
  final List<EngineJob> jobs;

  /// The number that names the engine for as long as it runs: the native handle of one found for
  /// real, and whatever a test says of its own.
  final int identity;
}

/// The seam `EffectsDocument.running` finds engines through.
abstract final class DocumentFound {
  /// The finding itself: the engines of this package's noun that this Flutter engine started and
  /// that run still, each with the jobs it lists, in the order the engines started — [_running]
  /// until a test stands a finding of its own here, which is how a found document is tested over
  /// a transport that holds no engine.
  static Future<List<FoundEngine>> Function() finding = _running;

  static Future<List<FoundEngine>> _running() async => <FoundEngine>[
    for (final CoreTransport engine in await CoreTransport.running())
      FoundEngine(
        transport: engine,
        jobs: await engine.jobs(),
        identity: engine.handle,
      ),
  ];
}
