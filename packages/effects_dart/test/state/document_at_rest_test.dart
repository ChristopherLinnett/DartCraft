// The document an integration test takes to show what a document has not read (`documentAtRest`),
// over the core's stand-in host. On a device the native side says its first word of the engine's
// tasks in its own time, and a document it reaches late reads once more than the test waited for;
// here the test says when it comes, so what a slow start does now and then is held every time.

import 'dart:async';

import 'package:dart_craft/testing.dart';
import 'package:effects_dart/effects_dart.dart';
import 'package:effects_dart/src/engine_platforms.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../example/integration_test/support.dart';
import '../support/document_harness.dart';

void main() {
  final TestWidgetsFlutterBinding binding =
      TestWidgetsFlutterBinding.ensureInitialized();

  test('a document at rest is made only once the native side has said its '
      'first word of the engine\'s tasks, and joins the subscription that word '
      'opened: one refresh of it is one round, and no other follows', () async {
    const int handle = 7;
    final Harness recordings = Harness();
    final Completer<void> spoken = Completer<void>();
    final List<bool> spokenWhenFound = <bool>[];
    final StandInHost host = StandInHost();
    // The host says a first word to each listener, as the native side does, once the test lets it:
    // so one that listens again hears it again.
    host.install((String channel, MessageHandler? handler) {
      binding.defaultBinaryMessenger.setMockMessageHandler(
        channel,
        handler == null || !channel.endsWith('.taskEvents')
            ? handler
            : (ByteData? message) {
                final MethodCall call = const StandardMethodCodec()
                    .decodeMethodCall(message);
                if (call.method == 'listen') {
                  unawaited(
                    spoken.future.then(
                      (_) => host.reportTask(handle, const TasksMissed()),
                    ),
                  );
                }
                return handler(message);
              },
      );
    });
    addTearDown(host.uninstall);
    host
      ..onStart((_) => handle)
      ..onRunning(() {
        spokenWhenFound.add(spoken.isCompleted);
        return <HeldEngine>[(handle: handle, noun: effectsNoun)];
      })
      ..onJobs(() => <HeldJob>[])
      ..onShutDown((_) {})
      ..onMcp((McpCall call) => recordings.engine.answer(call.line));

    final Future<({EffectsDocument document, CraftEngine core})> making =
        documentAtRest(foldersIn('/at-rest'));
    // All that can go on without the word has: a document that did not wait for it is made by now.
    await settle();
    spoken.complete();
    final (:EffectsDocument document, :CraftEngine core) = await making;
    expect(core.handle, handle);
    expect(spokenWhenFound, <bool>[
      true,
    ], reason: 'the engine was taken up by a document before the word came');

    expect(await document.refresh(), RefreshOutcome.readEverything);
    await settle();
    expect(
      host.mcpLines,
      hasLength(1),
      reason: 'a round that no one asked for followed the refresh',
    );
  });
}
