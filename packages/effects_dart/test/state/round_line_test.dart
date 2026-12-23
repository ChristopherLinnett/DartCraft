// The one writer and the one reader of a round's line.

import 'dart:convert';

import 'package:effects_dart/effects_dart.dart' show CommandFailedException;
import 'package:effects_dart/src/state/document_reads.dart';
import 'package:effects_dart/src/state/round_line.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/expectations.dart';
import '../support/recorded_engine.dart';

void main() {
  final List<ToolCall> calls = <ToolCall>[
    const ReadJobs().call,
    const ReadProject().call,
    const ReadHistory().call,
  ];

  test('a line is a JSON-RPC batch of tool calls, written as the recordings '
      'sent the one the engine answered', () {
    // The line of the recording whose reply is the fixture below, with the ids a document gives.
    expect(
      jsonEncode(roundMessage(calls)),
      '[{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"command_run","arguments":{"id":"jobs.list","params":{}}}},'
      '{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"get_project","arguments":{}}},'
      '{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"history","arguments":{}}}]',
    );
  });

  test('each read calls its tool with its arguments', () {
    String sent(DocumentRead<Object> read) =>
        '${read.tool} ${jsonEncode(read.arguments)}';
    expect(
      sent(const ReadJobs()),
      'command_run {"id":"jobs.list","params":{}}',
    );
    expect(sent(const ReadState()), 'get_state {}');
    expect(sent(const ReadHistory()), 'history {}');
    expect(sent(const ReadProject()), 'get_project {}');
    expect(sent(const ReadComposition(177)), 'get_comp {"comp":177}');
    expect(
      sent(const ReadLayerProperties(177, 91, 2)),
      'get_layer {"comp":177,"layer":"@91","depth":2}',
    );
    expect(
      sent(const ReadProperty(177, 91, 'effects/#1/blurriness')),
      'get_property {"comp":177,"layer":"@91","path":"effects/#1/blurriness"}',
    );
  });

  group('the reply the engine recorded for a line of three calls', () {
    // Recorded with the ids 29 to 31, which become the ids the line above gives.
    final List<Object?> recordedReply =
        jsonDecode(recorded('jobline.line_first.2.batch')) as List<Object?>;
    List<Object?> withIds(List<int> ids) => <Object?>[
      for (int index = 0; index < recordedReply.length; index++)
        <String, Object?>{
          ...recordedReply[index]! as Map<String, Object?>,
          'id': ids[index],
        },
    ];

    test('holds the text each tool answered, in the calls\' order', () {
      final List<ToolAnswer> answers = readRoundReply(
        withIds(<int>[1, 2, 3]),
        calls,
      );
      expect(answers, everyElement(isA<ToolText>()));
      expect(
        (answers[0] as ToolText).text,
        startsWith('{"finished":[{"id":"task:1"'),
      );
      expect((answers[1] as ToolText).text, startsWith('{"activeComp":1,'));
      expect((answers[2] as ToolText).text, startsWith('{"branches":0,'));
    });

    test(
      'is read by each answer\'s id, whatever order the answers come in',
      () {
        final List<ToolAnswer> answers = readRoundReply(
          withIds(<int>[1, 2, 3]).reversed.toList(),
          calls,
        );
        expect(
          (answers[0] as ToolText).text,
          startsWith('{"finished":[{"id":"task:1"'),
        );
        expect((answers[2] as ToolText).text, startsWith('{"branches":0,'));
      },
    );

    test('holds a refusal for the call it does not answer, and for what is no '
        'answer at all', () {
      final List<ToolAnswer> answers = readRoundReply(<Object?>[
        withIds(<int>[1, 9, 3])[0],
        7,
        'text',
        null,
        withIds(<int>[1, 9, 3])[2],
      ], calls);
      expect(answers[0], isA<ToolText>());
      expect(
        answers[1],
        isA<ToolRefusal>()
            .having((ToolRefusal r) => r.byTool, 'byTool', isFalse)
            .having(
              (ToolRefusal r) => r.failure.message,
              'message',
              '`get_project`: the engine replied with nothing where an answer '
                  'was expected',
            ),
      );
      expect(answers[2], isA<ToolText>());
    });

    test('is read through the second parse into what each read holds, and a '
        'text that is the read\'s last one is not parsed again', () {
      final List<RoundRead> reads = <RoundRead>[
        const RoundRead(ReadJobs()),
        RoundRead(
          const ReadProject(),
          lastText:
              (readRoundReply(withIds(<int>[1, 2, 3]), calls)[1] as ToolText)
                  .text,
        ),
        const RoundRead(ReadHistory(), lastText: '{"states":[]}'),
      ];
      final List<ReadOutcome> outcomes = readRound(
        withIds(<int>[1, 2, 3]),
        reads,
      );
      expect(outcomes[0], isA<ReadAnswered>());
      expect(outcomes[1], isA<ReadUnchanged>());
      expect(
        outcomes[2],
        isA<ReadAnswered>().having(
          (ReadAnswered a) => a.text,
          'text',
          startsWith('{"branches":0,'),
        ),
      );
      expect(roundParser(reads)(withIds(<int>[1, 2, 3])), hasLength(3));
    });
  });

  test(
    'a read of a layer by an id no layer has any more is the engine\'s '
    'refusal, which says that what was asked for is gone, in its own words',
    () {
      // The engine's recorded refusals of the reads of a layer named by the id of one it deleted.
      const List<DocumentRead<Object>> reads = <DocumentRead<Object>>[
        ReadLayerProperties(1, 383, 1),
        ReadProperty(1, 383, 'transform/position'),
      ];
      final List<String> refused = <String>[
        recorded('facts2.stale_id.0.get_layer'),
        recorded('facts2.stale_id.1.get_property'),
      ];
      final List<ReadOutcome> outcomes = readRound(
        jsonDecode(
          '[${reIdentified(refused[0], 1)},${reIdentified(refused[1], 2)}]',
        ),
        <RoundRead>[
          for (final DocumentRead<Object> read in reads) RoundRead(read),
        ],
      );
      for (int index = 0; index < reads.length; index++) {
        expect(
          outcomes[index],
          isA<ReadFailed>()
              .having((ReadFailed failed) => failed.gone, 'gone', isTrue)
              .having(
                (ReadFailed failed) => failed.failure,
                'failure',
                isA<CommandFailedException>()
                    .having(
                      (CommandFailedException e) => e.command,
                      'command',
                      reads[index].tool,
                    )
                    .having(
                      (CommandFailedException e) => e.detail,
                      'detail',
                      textOf(refused[index]),
                    ),
              ),
        );
      }
    },
  );

  test('a reply that is no batch is refused as a whole', () {
    expect(
      () => readRoundReply(<String, Object?>{'id': 1}, calls),
      throwsA(
        internalError(
          '`mcp`: the engine replied with an object where a list was expected',
        ),
      ),
    );
  });
}
