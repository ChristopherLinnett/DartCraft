// The rules by which a real engine's reply is held to the recordings
// (`example/integration_test/reply_shapes.dart`), each proven here over small replies, since the
// device that runs them holds nothing a failure could be read from but its own words.

import 'package:flutter_test/flutter_test.dart';

import '../../example/integration_test/reply_shapes.dart';

const Map<String, ReadField> recorded = <String, ReadField>{
  'a': ReadField(required: true, kinds: <String>{'number'}),
  'b[].c': ReadField(required: true, kinds: <String>{'text'}),
  'd': ReadField(required: false, kinds: <String>{'text'}),
  'e': ReadField(required: true, kinds: <String>{'text'}),
};

void main() {
  group('a shape', () {
    test('holds every field path with the kinds found there, a whole number '
        'and a fraction both a number', () {
      expect(
        shapeOf(<String, Object?>{
          'a': 2,
          'f': 2.5,
          'b': <Object?>[
            <String, Object?>{'c': 'x'},
            <String, Object?>{'c': null},
          ],
          'ids': <String, Object?>{'12': <Object?>[]},
        }),
        <String, Set<String>>{
          'a': <String>{'number'},
          'f': <String>{'number'},
          'b': <String>{'list'},
          'b[]': <String>{'object'},
          'b[].c': <String>{'text', 'null'},
          'ids': <String>{'object'},
          'ids.{id}': <String>{'list'},
        },
      );
    });

    test('holds groups inside groups as one path, however deep the tree', () {
      final Map<String, Set<String>> shape = shapeOf(<String, Object?>{
        'properties': <String, Object?>{
          'children': <Object?>[
            <String, Object?>{
              'children': <Object?>[
                <String, Object?>{'value': 1},
              ],
            },
          ],
        },
      });
      expect(
        shape.keys,
        containsAll(<String>[
          'properties.children',
          'properties.children[]',
          'properties.children[].value',
        ]),
      );
      expect(
        shape.keys.where((String path) => path.contains('children[].children')),
        isEmpty,
      );
    });

    test('is written as text and read back as it was', () {
      const Map<String, Map<String, ReadField>> reads =
          <String, Map<String, ReadField>>{'tool:id': recorded};
      final Map<String, Map<String, ReadField>> back = parseReadFields(
        renderReadFields(reads),
      );
      expect(back.keys, <String>['tool:id']);
      expect(back['tool:id']!.keys.toSet(), recorded.keys.toSet());
      expect(back['tool:id']!['d']!.required, isFalse);
      expect(back['tool:id']!['b[].c']!.kinds, <String>{'text'});
      expect(renderReadFields(back), renderReadFields(reads));
    });
  });

  group('a live reply compared with the recordings', () {
    List<String> differences(Object? reply) =>
        shapeDifferences(shapeOf(reply), recorded);

    test('differs by no field when it holds every one', () {
      expect(
        differences(<String, Object?>{
          'a': 1.5,
          'b': <Object?>[
            <String, Object?>{'c': 'x'},
          ],
          'd': 'y',
          'e': 'z',
        }),
        isEmpty,
      );
    });

    test('is refused by the name of a required field it lacks', () {
      expect(differences(<String, Object?>{'a': 1, 'b': <Object?>[]}), <String>[
        '`e` is missing',
      ]);
    });

    test('may lack a field that is read only when present, but not hold it as '
        'another kind', () {
      expect(differences(<String, Object?>{'a': 1, 'e': 'z'}), isEmpty);
      expect(differences(<String, Object?>{'a': 1, 'e': 'z', 'd': 3}), <String>[
        '`d` is [number] where the recordings hold [text]',
      ]);
    });

    test('is not asked for a field of an entry it holds none of', () {
      expect(
        differences(<String, Object?>{'a': 1, 'e': 'z', 'b': <Object?>[]}),
        isEmpty,
      );
      expect(
        differences(<String, Object?>{
          'a': 1,
          'e': 'z',
          'b': <Object?>[<String, Object?>{}],
        }),
        <String>['`b[].c` is missing'],
      );
    });

    test('differs by a kind the recordings never held, `null` among them, '
        'and by none it held', () {
      expect(differences(<String, Object?>{'a': 'text', 'e': 'z'}), <String>[
        '`a` is [text] where the recordings hold [number]',
      ]);
      expect(differences(<String, Object?>{'a': null, 'e': 'z'}), <String>[
        '`a` is [null] where the recordings hold [number]',
      ]);
      // One entry as the recordings hold it does not excuse another that is not.
      expect(
        differences(<String, Object?>{
          'a': 1,
          'e': 'z',
          'b': <Object?>[
            <String, Object?>{'c': 'x'},
            <String, Object?>{'c': 3},
          ],
        }),
        <String>['`b[].c` is [number, text] where the recordings hold [text]'],
      );
      const Map<String, ReadField> withNull = <String, ReadField>{
        'n': ReadField(required: true, kinds: <String>{'null', 'number'}),
      };
      expect(
        shapeDifferences(shapeOf(<String, Object?>{'n': null}), withNull),
        isEmpty,
      );
      expect(
        shapeDifferences(shapeOf(<String, Object?>{'n': 2}), withNull),
        isEmpty,
      );
      expect(
        shapeDifferences(shapeOf(<String, Object?>{'n': 'x'}), withNull),
        <String>['`n` is [text] where the recordings hold [null, number]'],
      );
    });

    test('is not asked for a field of an object it holds as `null`, as a '
        'layer with no matte, but is asked once it holds one', () {
      const Map<String, ReadField> matte = <String, ReadField>{
        'm': ReadField(required: true, kinds: <String>{'null', 'object'}),
        'm.kind': ReadField(required: true, kinds: <String>{'text'}),
      };
      expect(
        shapeDifferences(shapeOf(<String, Object?>{'m': null}), matte),
        isEmpty,
      );
      expect(
        shapeDifferences(
          shapeOf(<String, Object?>{'m': <String, Object?>{}}),
          matte,
        ),
        <String>['`m.kind` is missing'],
      );
    });
  });

  group(
    'a live reply compared whole with the recorded reply of the same call',
    () {
      const Map<String, Object?> recordedReply = <String, Object?>{
        'a': 1,
        'b': <Object?>[
          <String, Object?>{'c': 'x'},
        ],
        'n': null,
      };

      List<String> mismatches(Object? reply) =>
          shapeMismatches(recordedReply, reply);

      test('names the reply itself when it is of another kind than the '
          'recorded one, a scalar among them, and nothing for another value of '
          'the same kind', () {
        for (final (Object? reply, String kind) in <(Object?, String)>[
          (null, 'null'),
          (false, 'bool'),
          ('50', 'text'),
          (<String, Object?>{}, 'object'),
          (<Object?>[50.0], 'list'),
        ]) {
          expect(shapeMismatches(50.0, reply), <String>[
            'the reply is $kind where the recording holds number',
            if (reply is List<Object?>) '`[]` is not in the recording',
          ], reason: '$reply');
        }
        expect(shapeMismatches(50.0, 60), isEmpty);
        expect(shapeMismatches(50.0, 0.5), isEmpty);
        expect(shapeMismatches(null, null), isEmpty);
        expect(mismatches(null), <String>[
          'the reply is null where the recording holds object',
          '`a` is missing',
          '`b` is missing',
          '`b[]` is missing',
          '`b[].c` is missing',
          '`n` is missing',
        ]);
      });

      test('differs by nothing when it is made of the same fields of the same '
          'kinds, whatever their values', () {
        expect(
          mismatches(<String, Object?>{
            'a': 2.5,
            'b': <Object?>[
              <String, Object?>{'c': 'y'},
              <String, Object?>{'c': 'z'},
            ],
            'n': null,
          }),
          isEmpty,
        );
      });

      test(
        'names a field the recording holds and the live reply lacks, an entry '
        'of a list among them',
        () {
          expect(mismatches(<String, Object?>{'a': 1, 'n': null}), <String>[
            '`b` is missing',
            '`b[]` is missing',
            '`b[].c` is missing',
          ]);
          expect(
            mismatches(<String, Object?>{'a': 1, 'b': <Object?>[], 'n': null}),
            <String>['`b[]` is missing', '`b[].c` is missing'],
          );
        },
      );

      test('names a field the live reply holds and the recording does not', () {
        expect(
          mismatches(<String, Object?>{
            'a': 1,
            'b': <Object?>[
              <String, Object?>{'c': 'x', 'd': true},
            ],
            'n': null,
          }),
          <String>['`b[].d` is not in the recording'],
        );
      });

      test(
        'names a field found as other kinds, `null` among them, either way',
        () {
          expect(
            mismatches(<String, Object?>{
              'a': 'one',
              'b': <Object?>[
                <String, Object?>{'c': 'x'},
              ],
              'n': 3,
            }),
            <String>[
              '`a` is [text] where the recording holds [number]',
              '`n` is [number] where the recording holds [null]',
            ],
          );
          expect(
            mismatches(<String, Object?>{
              'a': 1,
              'b': <Object?>[
                <String, Object?>{'c': 'x'},
                <String, Object?>{'c': null},
              ],
              'n': null,
            }),
            <String>[
              '`b[].c` is [null, text] where the recording holds [text]',
            ],
          );
        },
      );

      test('holds each field to what it says when asked to compare values, '
          'to the letter, and names each field that says otherwise', () {
        const Map<String, Object?> refusal = <String, Object?>{
          'kind': 'NotFound',
          'message': 'no layer 9',
        };
        expect(
          shapeMismatches(refusal, <String, Object?>{
            ...refusal,
          }, word: valueWord),
          isEmpty,
        );
        expect(
          shapeMismatches(refusal, <String, Object?>{
            'kind': 'CommandFailed',
            'message': 'No layer 9',
          }, word: valueWord),
          <String>[
            '`kind` is ["CommandFailed"] where the recording holds '
                '["NotFound"]',
            '`message` is ["No layer 9"] where the recording holds '
                '["no layer 9"]',
          ],
        );
        expect(
          shapeMismatches(refusal, <String, Object?>{
            'kind': 'NotFound',
            'message': 'no layer 9',
            'detail': 'no layer 9',
          }, word: valueWord),
          <String>['`detail` is not in the recording'],
        );
        expect(
          shapeMismatches('no layer 9', 'no layer 8', word: valueWord),
          <String>[
            'the reply is "no layer 8" where the recording holds '
                '"no layer 9"',
          ],
        );
        expect(
          shapeMismatches(refusal, <String, Object?>{
            'kind': 'CommandFailed',
            'message': 'No layer 9',
          }),
          isEmpty,
          reason: 'by kinds alone, two refusals are made of the same',
        );
      });
    },
  );

  group('the fields of the scene', () {
    const Map<String, ReadField> scene = <String, ReadField>{
      'held': ReadField(required: true, kinds: <String>{'text'}, inScene: true),
      'also': ReadField(
        required: false,
        kinds: <String>{'text'},
        inScene: true,
      ),
      'other': ReadField(required: true, kinds: <String>{'text'}),
    };

    test('are named when a real engine sent the same lines never answered '
        'them, an optional one too', () {
      expect(sceneFieldsNotSeen(<String>{'held'}, scene), <String>['also']);
      expect(sceneFieldsNotSeen(<String>{}, scene), <String>['held', 'also']);
    });

    test('leave out what only another recording holds', () {
      expect(sceneFieldsNotSeen(<String>{'held', 'also'}, scene), isEmpty);
    });

    test('are told apart in the text the device is given', () {
      final Map<String, ReadField> back = parseReadFields(
        renderReadFields(<String, Map<String, ReadField>>{'r': scene}),
      )['r']!;
      expect(back['held']!.inScene, isTrue);
      expect(back['other']!.inScene, isFalse);
    });
  });
}
