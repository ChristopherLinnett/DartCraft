// What the commands that put a part of the parent in the example share: they take no argument, so no
// folder of another parent can be named, and they say a refusal in its own words.

import 'dart:convert';
import 'dart:io';

import 'package:craft_gate/craft_gate.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import '../../tool/put_tool.dart';
import '../support/pin_scratch.dart';

/// What the process's standard error was told.
final class Told implements Stdout {
  final StringBuffer words = StringBuffer();

  @override
  Encoding encoding = utf8;

  @override
  void writeln([Object? line = '']) => words.writeln(line);

  @override
  Object? noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// What [runPutTool] of the tool `a_tool` with [arguments] says on the standard error, and the exit
/// code it leaves.
({String said, int code}) ran(List<String> arguments, PutPart put) {
  final Told told = Told();
  addTearDown(() => exitCode = 0);
  IOOverrides.runZoned(
    () => runPutTool('a_tool', arguments, put),
    stderr: () => told,
  );
  return (said: told.words.toString(), code: exitCode);
}

void main() {
  test('a command line with an argument is refused with the usage, ending 64, and puts '
      'nothing', () {
    bool put = false;
    expect(
      ran(
        <String>['/another/parent'],
        ({
          required Directory repository,
          required Directory package,
          required Map<String, String> environment,
        }) => put = true,
      ),
      (said: 'usage: dart run tool/a_tool.dart\n', code: 64),
    );
    expect(put, isFalse);
  });

  test(
    'a refusal of the pin or of the parent is said in its own words, ending 1',
    () {
      expect(
        ran(
          const <String>[],
          ({
            required Directory repository,
            required Directory package,
            required Map<String, String> environment,
          }) => throw const PinRefusal('no such parent'),
        ),
        (said: 'tool/a_tool.dart: no such parent\n', code: 1),
      );
    },
  );

  test('a run that puts what it came for says nothing and ends 0', () {
    final List<Map<String, String>> environments = <Map<String, String>>[];
    expect(
      ran(
        const <String>[],
        ({
          required Directory repository,
          required Directory package,
          required Map<String, String> environment,
        }) => environments.add(environment),
      ),
      (said: '', code: 0),
    );
    expect(environments.single, Platform.environment);
  });

  test('the file beside a part names the parent by the first twelve characters of its commit', () {
    final PinScratch scratch = PinScratch('0123456789ab${'c' * 28}', 'stamp-');
    final String path = p.join(scratch.root.path, 'stamp');
    writeStamp(Parent.read(scratch.root), path);
    expect(File(path).readAsStringSync(), '0123456789ab\n');
  });
}
