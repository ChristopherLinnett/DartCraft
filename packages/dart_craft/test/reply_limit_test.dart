import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dart_craft/dart_craft.dart';
import 'package:dart_craft/src/craft_engine.dart';
import 'package:dart_craft/src/generated/bridge.g.dart';
import 'package:dart_craft/src/testing/stand_in_host.dart' show failure;
import 'package:dart_craft/testing.dart';
import 'package:flutter_test/flutter_test.dart';

/// The number the one line `<declaration> = <a product of plain numbers>` of [source] holds, or `null` unless exactly
/// one line reads so. The form is fixed so that any other way of writing the constant, a shift, a hexadecimal, a name,
/// a trailing comment or a second declaration, fails the comparison rather than being half understood; a comment
/// cannot pass for the constant, since the declaration has to begin its line.
int? declaredNumber(String source, String declaration) {
  final found = RegExp(
    '^${RegExp.escape(declaration)} = ([0-9]+(?: \\* [0-9]+)*)\$',
    multiLine: true,
  ).allMatches(source).toList();
  if (found.length != 1) return null;
  return found.single
      .group(1)!
      .split(' * ')
      .map(int.parse)
      .fold<int>(1, (product, factor) => product * factor);
}

const _kotlin =
    'android/src/main/kotlin/io/github/christopherlinnett/dartcraft/'
    'ReplyLimit.kt';
const _swift = 'ios/dart_craft/Sources/dart_craft/ReplyLimit.swift';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  late StandInHost host;
  late CraftBridge bridge;

  setUp(() {
    host = StandInHost()
      ..install(binding.defaultBinaryMessenger.setMockMessageHandler);
    bridge = CraftBridge(
      binaryMessenger: binding.defaultBinaryMessenger,
      runOffIsolate: <R>(R Function() computation) async => computation(),
      events: () => const Stream.empty(),
    );
    host.handlers['startEngine'] = (arguments) => [7];
  });

  Uint8List bytes(String text) => Uint8List.fromList(utf8.encode(text));

  /// The refusal the native side sends for a reply of [size] bytes.
  List<Object?> refusal(int size) => failure(
    'reply-too-large',
    'the reply is $size bytes, over the $maxReplyBytes bytes the bridge '
        'carries',
    {'size': size, 'limit': maxReplyBytes},
  );

  final tooLarge = maxReplyBytes + 1;
  final words =
      'the reply is $tooLarge bytes, over the $maxReplyBytes bytes the bridge '
      'carries';

  Matcher refusedAsTooLarge() => throwsA(
    isA<ReplyTooLargeException>()
        .having((error) => error.message, 'message', words)
        .having((error) => error.size, 'size', tooLarge)
        .having((error) => error.limit, 'limit', maxReplyBytes),
  );

  group('each limit is one number on each side', () {
    test('Kotlin and Swift hold the reply limit Dart does', () {
      expect(
        declaredNumber(
          File(_kotlin).readAsStringSync(),
          'const val MAX_REPLY_BYTES',
        ),
        maxReplyBytes,
      );
      expect(
        declaredNumber(File(_swift).readAsStringSync(), 'let maxReplyBytes'),
        maxReplyBytes,
      );
    });

    test('Kotlin and Swift hold the size a reply crosses as memory above, '
        'as Dart does', () {
      expect(
        declaredNumber(
          File(_kotlin).readAsStringSync(),
          'const val NATIVE_REPLY_BYTES',
        ),
        nativeReplyBytes,
      );
      expect(
        declaredNumber(File(_swift).readAsStringSync(), 'let nativeReplyBytes'),
        nativeReplyBytes,
      );
      expect(nativeReplyBytes, lessThan(maxReplyBytes));
    });

    test('Kotlin and Swift hold the failure text limit Dart does', () {
      expect(
        declaredNumber(
          File(_kotlin).readAsStringSync(),
          'const val MAX_FAILURE_TEXT_BYTES',
        ),
        maxFailureTextBytes,
      );
      expect(
        declaredNumber(
          File(_swift).readAsStringSync(),
          'let maxFailureTextBytes',
        ),
        maxFailureTextBytes,
      );
    });

    test('the reader takes a product and a plain number', () {
      expect(declaredNumber('let a = 2 * 1024 * 3\n', 'let a'), 6144);
      expect(declaredNumber('const val B = 7\n', 'const val B'), 7);
    });

    for (final (name, source) in [
      ('a shift', 'let a = 16 << 20\n'),
      ('a hexadecimal', 'let a = 0x1000000\n'),
      ('a separated number', 'let a = 16_000_000\n'),
      ('a name in the product', 'let a = 16 * mebibyte\n'),
      ('a sum', 'let a = 16 * 1024 + 1\n'),
      ('a trailing comment', 'let a = 16 // MiB\n'),
      ('a type', 'let a: Int = 16\n'),
      ('only a comment', '// let a = 16\n'),
      ('an indented declaration', '    let a = 16\n'),
      ('two declarations', 'let a = 16\nlet a = 8\n'),
      ('none', 'let b = 16\n'),
    ]) {
      test('the reader refuses $name', () {
        expect(declaredNumber(source, 'let a'), isNull);
      });
    }
  });

  group('a reply the native side refuses is a typed error', () {
    test('of a request, and the next call answers', () async {
      final engine = await bridge.startEngine('stand-in');
      host.handlers['request'] = (arguments) => refusal(tooLarge);
      await expectLater(engine.request('m', {}), refusedAsTooLarge());
      host.handlers['request'] = (arguments) => [bytes('{"ok":true}')];
      expect(await engine.request('m', {}), {'ok': true});
    });

    test('of an mcp line, and of a message sent as JSON', () async {
      final engine = await bridge.startEngine('stand-in');
      host.handlers['mcp'] = (arguments) => refusal(tooLarge);
      await expectLater(engine.mcp('line'), refusedAsTooLarge());
      await expectLater(engine.mcpJson({'a': 1}), refusedAsTooLarge());
      host.handlers['mcp'] = (arguments) => [bytes('{"ok":true}')];
      expect(await engine.mcp('line'), '{"ok":true}');
    });

    test('of a job\'s result, which is its call\'s reply', () async {
      final engine = await bridge.startEngine('stand-in');
      host.handlers['reserveJob'] = (arguments) => [41];
      host.handlers['forgetJob'] = (arguments) => [null];
      host.handlers['runJob'] = (arguments) => refusal(tooLarge);
      final job = await engine.startJob('export', {});
      await expectLater(job.result, refusedAsTooLarge());
      host.handlers['runJob'] = (arguments) => [bytes('{"done":1}')];
      host.handlers['reserveJob'] = (arguments) => [42];
      expect(await (await engine.startJob('export', {})).result, {'done': 1});
    });

    test('of a job joined after a restart', () async {
      final engine = await bridge.startEngine('stand-in');
      host.handlers['listJobs'] = (arguments) => [
        [HeldJobMessage(job: 14, handle: 7, method: 'export')],
      ];
      host.handlers['awaitJob'] = (arguments) => refusal(tooLarge);
      host.handlers['forgetJob'] = (arguments) => [null];
      final found = await engine.jobs();
      await expectLater(found.single.result, refusedAsTooLarge());
    });

    test('of a recovery report', () async {
      final engine = await bridge.startEngine('stand-in');
      host.handlers['recovery'] = (arguments) => refusal(tooLarge);
      await expectLater(engine.recovery(), refusedAsTooLarge());
    });
  });
}
