// The keys a Swift function hands `given(`, as the compiler's own parse gives
// them. The compiler is a Mac's, so the tests that run it are skipped
// elsewhere, by name; the reading of what it prints is held on every system.

import 'dart:io';

import 'package:craft_gate/craft_gate.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'recording_shell.dart';

/// A file whose `frame` hands `given(` a dictionary of three keys, one of
/// them with a value that holds a closure, and whose `other` hands it one
/// more, as a parent's engine calls do.
const _source = '''
public func frame(comp: ItemReference? = nil, at time: Double? = nil) {
    try await frame(
        params: given([
            "comp": comp?.jsonValue,
            "time": time.map { .number(\$0) },
            "frame": frameNumber.map { .number(Double(\$0)) },
        ]),
        format: format
    )
}

func other() -> JSONValue {
    given(["unrelated": 1])
}

func twice() {
    given(["a": 1])
    given(["b": 1])
}

func dynamic(key: String) -> JSONValue {
    given([key: 1])
}

func notLiteral(values: [String: JSONValue]) -> JSONValue {
    given(values)
}

func over(extra: [String: JSONValue]) -> JSONValue {
    given(["comp": 1], over: extra)
}

func held() async throws -> JSONValue {
    let answer = try await request("held", given(["comp": 1, "time": 2]))
    return answer
}

func direct() -> JSONValue {
    let answer = given(["k": 1])
    return answer
}

func none() {}
''';

void main() {
  final onMac = Platform.isMacOS
      ? null
      : 'the Swift compiler this runs is a Mac\'s';
  late Directory scratch;
  setUp(() => scratch = Directory.systemTemp.createTempSync('swift-keys-'));
  tearDown(() => scratch.deleteSync(recursive: true));

  Future<GivenKeys> keysOf(String function, [String source = _source]) {
    final file = File(p.join(scratch.path, 'Calls.swift'))
      ..writeAsStringSync(source);
    return givenKeysIn(SystemShell(), file, function, scratch);
  }

  group('what the compiler parses,', () {
    test(
      'is the keys of the dictionary `given(` is handed in the function asked '
      'for, and no other function\'s',
      () async {
        final (:keys, :problem) = await keysOf('frame');
        expect(problem, isNull);
        expect(keys, {'comp', 'time', 'frame'});
        expect((await keysOf('other')).keys, {'unrelated'});
        expect((await keysOf('over')).keys, {'comp'});
        expect((await keysOf('held')).keys, {'comp', 'time'});
        expect((await keysOf('direct')).keys, {'k'});
      },
      skip: onMac,
    );

    test('is refused by name where the function is not there, or `given(` '
        'is called twice, or is handed no literal of plain keys', () async {
      for (final (function, said) in [
        ('missing', 'declares 0 functions named `missing`'),
        ('none', '`none` calls `given(` 0 times'),
        ('twice', '`twice` calls `given(` 2 times'),
        (
          'notLiteral',
          'the first argument of the `given(` of `notLiteral` is not a dictionary',
        ),
        ('dynamic', 'a key of the dictionary `dynamic` hands `given(`'),
      ]) {
        final (:keys, :problem) = await keysOf(function);
        expect(keys, isNull, reason: function);
        expect(problem, contains(said), reason: function);
      }
    }, skip: onMac);

    test(
      'is refused with what the compiler says where the compiler fails',
      () async {
        final failed = RecordingShell(
          captureOf: (_, _, _) => const RunResult(1, '', 'no such file'),
        );
        final file = File(p.join(scratch.path, 'Calls.swift'));
        final (keys: none, problem: refused) = await givenKeysIn(
          failed,
          file,
          'frame',
          scratch,
        );
        expect(none, isNull);
        expect(refused, contains('ended with 1: no such file'));
        expect(
          failed.captured.single.command,
          'xcrun swiftc -dump-parse ${file.path}',
        );
      },
    );
  });
}
