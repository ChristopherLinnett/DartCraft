// A run of a conversation, started by `test/shell_test.dart` as a program of
// its own: one [Shell.converse] with a tool that starts a child which keeps
// the tool's stderr open, answers what is said to it, and ends — and for the
// endings where the conversation comes to no quiet end: a tool that answers
// nothing at all, and a talk that refuses what it was given. The program
// prints how the conversation ended and returns; its end is what the test
// reads, because the reading cannot be seen from the test: a pipe still read
// keeps its reader's program standing, so a program still standing past its
// answer says a reader of the tool's pipes is.
//
// The tool's child stands until the test creates `release` where it runs, or
// until forty seconds after the tool started, and writes `ended` as it goes:
// the record tells a reader that ended from a pipe that ended, and nothing
// this program started outlives the test that started it.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:craft_gate/craft_gate.dart';

/// The child the stand-in tools start: it holds the stderr it inherited — its
/// own printing sunk into nothing and its own input shut, so it neither takes
/// a word said to the tool nor prints beside the answer — and stands until
/// the test creates `release` where the tool runs, or until forty seconds
/// after the tool started, writing `ended` as it goes: the record tells a
/// reader that ended from a pipe that ended.
const holdingChild =
    r'(n=0; while [ ! -e release ] && [ $n -lt 400 ]; do sleep 0.1; '
    r'n=$((n+1)); done; echo gone > ended) </dev/null >/dev/null & ';

/// The stand-in tool: the child holding the stderr the two of them share,
/// and the tool itself answering `answered` with the word it was given and
/// ending.
const heldOpenTool = '${holdingChild}read -r word; echo "answered \$word"';

/// The same tool answering nothing: it stands until the conversation ends at
/// its limit, where the shell ends it through its own handle.
const silentTool = '${holdingChild}exec sleep 30';

Future<void> main(List<String> arguments) async {
  final [ending, seconds] = arguments;
  try {
    final answer = await SystemShell().converse<String>(
      'sh',
      ['-c', ending == 'silent' ? silentTool : heldOpenTool],
      directory: Directory.current,
      timeout: Duration(seconds: int.parse(seconds)),
      talk: (printed, say) async {
        final lines = StreamIterator(
          printed.transform(utf8.decoder).transform(const LineSplitter()),
        );
        say(utf8.encode('one\n'));
        final answer = await lines.moveNext() ? lines.current : '';
        await lines.cancel();
        if (ending == 'threw') throw const FormatException('no more');
        return answer;
      },
    );
    stdout.writeln('returned $answer');
  } on ToolTimedOut {
    stdout.writeln('timed out');
  } on FormatException {
    stdout.writeln('refused');
  }
}
