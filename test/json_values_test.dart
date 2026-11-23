import 'dart:convert';

import 'package:dart_craft/dart_craft.dart';
import 'package:flutter_test/flutter_test.dart';

/// Fails unless [value] is refused as no JSON, with the refusal naming exactly [detail].
void expectRefused(Object? value, String detail, {String? path}) {
  expect(
    () => path == null ? checkJson(value) : checkJson(value, path: path),
    throwsA(
      isA<InvalidParamsException>()
          .having(
            (InvalidParamsException refusal) => refusal.detail,
            'detail',
            detail,
          )
          .having(
            (InvalidParamsException refusal) => refusal.toString(),
            'words',
            detail,
          ),
    ),
  );
}

/// [value] as the one writer writes it, read back as the text it is.
String written(Object? value) => utf8.decode(encodeJson(value));

/// The parameters of the brief's own example: a point whose `x` is no JSON.
Map<String, Object?> offExample() => <String, Object?>{
  'points': <Object?>[
    <String, Object?>{'x': 1.0, 'y': 2.0},
    <String, Object?>{'x': 3.0, 'y': 4.0},
    <String, Object?>{'x': DateTime(2026, 11, 23), 'y': 5.0},
  ],
};

void main() {
  group('JSON stands as itself', () {
    test('null, bools, texts and finite numbers are JSON', () {
      checkJson(null);
      checkJson(true);
      checkJson(false);
      checkJson('a comp');
      checkJson(0);
      checkJson(3);
      checkJson(-1.5);
      checkJson(1e300);
    });

    test('lists and string-keyed maps of JSON are JSON', () {
      checkJson(<Object?>[]);
      checkJson(<String, Object?>{});
      checkJson(<Object?>[
        null,
        true,
        2,
        'two',
        <Object?>[3],
        <String, Object?>{'deep': 4},
      ]);
      checkJson(<String, Object?>{
        'a': <String, Object?>{
          'b': <Object?>[1.0, 2.0],
        },
      });
    });

    test('zero keeps its sign as JSON', () {
      checkJson(-0.0);
      checkJson(<Object?>[-0.0, 0.0]);
    });

    test('a whole number a double holds exactly is JSON, past 2^53 too', () {
      checkJson(9007199254740992);
      checkJson(-9007199254740992);
      checkJson(<String, Object?>{'big': 1152921504606846976});
      checkJson(-9223372036854775807 - 1);
    });

    test('a map with text keys is JSON whatever its type arguments', () {
      checkJson(<Object?, Object?>{'a': 1});
      checkJson(<Object, Object>{
        'b': <Object>[2, 'two'],
      });
      checkJson(<dynamic, dynamic>{
        'c': <dynamic, dynamic>{'d': null},
      });
    });

    test('the same list in two places is JSON, and no cycle', () {
      final List<Object?> shared = <Object?>[1, 2];
      checkJson(<Object?>[shared, shared]);
      checkJson(<String, Object?>{
        'a': shared,
        'b': <Object?>[shared],
      });
      const Vec2 twice = Vec2(1.0, 2.0);
      checkJson(<Object?>[twice, twice]);
    });

    test('a map that decodes from JSON is JSON', () {
      final Object? decoded = jsonDecode('{"points": [1, 2, 3]}');
      expect(decoded, isA<Map<String, Object?>>());
      checkJson(decoded);
    });
  });

  group('a typed value is accepted by asking it', () {
    test('one typed value stands where a parameter is', () {
      checkJson(<String, Object?>{'anchor': const Vec2(1.5, -2.0)});
      checkJson(const Vec3(1.0, 2.0, 3.0));
      checkJson(<String, Object?>{'color': const RgbColor(0.0, 0.5, 1.0)});
      checkJson(const HexColor('#ff8800'));
    });

    test(
      'a JSON object written by a typed value that holds no JSON is refused',
      () {
        expectRefused(
          LatePoint(DateTime(2026, 11, 23)),
          'params is not JSON: DateTime',
        );
        expectRefused(<String, Object?>{
          'at': LatePoint(DateTime(2026, 11, 23)),
        }, 'params.at is not JSON: DateTime');
      },
    );
  });

  group('a typed value nested in JSON is named through it', () {
    test('a typed value in a list is named by its place', () {
      expectRefused(<String, Object?>{
        'points': <Object?>[const Vec2(1.0, 2.0), const Vec2(double.nan, 0.0)],
      }, 'params.points[1][0] is not JSON: NaN');
      expectRefused(<Object?>[
        <String, Object?>{'at': const Vec3(0.0, 0.0, double.infinity)},
      ], 'params[0].at[2] is not JSON: Infinity');
    });
  });

  group('what is not JSON is refused where it sits', () {
    test('the brief example: params.points[2].x', () {
      expectRefused(offExample(), 'params.points[2].x is not JSON: DateTime');
    });

    test('a named path starts the name', () {
      expectRefused(
        offExample(),
        'frame.points[2].x is not JSON: DateTime',
        path: 'frame',
      );
    });

    test('NaN and the infinities have no JSON number', () {
      expectRefused(<String, Object?>{
        'x': double.nan,
      }, 'params.x is not JSON: NaN');
      expectRefused(<String, Object?>{
        'x': double.infinity,
      }, 'params.x is not JSON: Infinity');
      expectRefused(<String, Object?>{
        'x': -double.infinity,
      }, 'params.x is not JSON: -Infinity');
      expectRefused(double.nan, 'params is not JSON: NaN');
    });

    test('a whole number no double holds exactly is refused', () {
      expectRefused(<String, Object?>{
        'seed': 9007199254740993,
      }, 'params.seed is not JSON: no double holds 9007199254740993 exactly');
      expectRefused(
        -9007199254740993,
        'params is not JSON: no double holds -9007199254740993 exactly',
      );
      expectRefused(<Object?>[
        9223372036854775807,
      ], 'params[0] is not JSON: no double holds 9223372036854775807 exactly');
    });

    test('a value that holds itself is refused, never a stack overflow', () {
      final List<Object?> list = <Object?>[1];
      list.add(list);
      expectRefused(list, 'params[1] is not JSON: it holds itself');
      final Map<String, Object?> outer = <String, Object?>{};
      outer['inner'] = <String, Object?>{
        'back': <Object?>[outer],
      };
      expectRefused(outer, 'params.inner.back[0] is not JSON: it holds itself');
      expectRefused(<String, Object?>{
        'at': SelfWriting(),
      }, 'params.at is not JSON: it holds itself');
    });

    test('a map key that is no text refuses the map, naming the key', () {
      expectRefused(<Object, Object?>{
        1: 'one',
      }, 'params is not JSON: its key 1 is not text');
      expectRefused(<String, Object?>{
        'sizes': <Object, Object?>{2: 'two'},
      }, 'params.sizes is not JSON: its key 2 is not text');
    });

    test('the refusal names where the value sits, not only what it is', () {
      expect(
        () => checkJson(offExample()),
        throwsA(
          isA<InvalidParamsException>().having(
            (InvalidParamsException refusal) => refusal.detail,
            'detail',
            contains('points[2].x'),
          ),
        ),
      );
    });

    test('a value of no JSON kind is named by its type', () {
      expectRefused(DateTime(2026, 11, 23), 'params is not JSON: DateTime');
      expectRefused(<String, Object?>{
        'when': DateTime(2026, 11, 23),
      }, 'params.when is not JSON: DateTime');
      expectRefused(<String, Object?>{
        'items': <Object?>[
          <int, String>{1: 'one'},
        ],
      }, 'params.items[0] is not JSON: its key 1 is not text');
    });
  });

  group('the typed values write the JSON the parent writes', () {
    test('Vec2 writes [x, y]', () {
      expect(written(const Vec2(1.5, -2.0)), '[1.5,-2]');
      expect(written(const Vec2(0.0, 0.0)), '[0,0]');
      expect(written(const Vec2(3.0, 4.0)), '[3,4]');
    });

    test('Vec3 writes [x, y, z]', () {
      expect(written(const Vec3(1.5, -2.0, 3.25)), '[1.5,-2,3.25]');
    });

    test('RgbColor writes the three channels as an array', () {
      expect(written(const RgbColor(0.0, 0.5, 1.0)), '[0,0.5,1]');
    });

    test('HexColor writes the hex string', () {
      expect(written(const HexColor('#ff8800')), '"#ff8800"');
    });

    test('the writer writes a typed value standing in the parameters', () {
      expect(
        written(<String, Object?>{
          'anchor': const Vec2(1.5, -2.0),
          'color': const HexColor('#ff8800'),
        }),
        '{"anchor":[1.5,-2],"color":"#ff8800"}',
      );
    });
  });

  group('the typed values are values', () {
    test('equal vectors are equal and agree in hash', () {
      expect(const Vec2(1.5, 2.0), const Vec2(1.5, 2.0));
      expect(const Vec2(1.5, 2.0).hashCode, const Vec2(1.5, 2.0).hashCode);
      expect(
        const Vec2(1.5, 2.0).hashCode,
        isNot(const Vec2(1.5, 2.5).hashCode),
      );
      expect(const Vec2(1.5, 2.0), isNot(const Vec2(1.5, 2.5)));
      expect(const Vec2(1.5, 2.0), isNot(const Vec2(1.25, 2.0)));
      expect(const Vec2(1.5, 2.0), isNot(const Vec3(1.5, 2.0, 0.0)));
      expect(const Vec3(1.0, 2.0, 3.0), const Vec3(1.0, 2.0, 3.0));
      expect(
        const Vec3(1.0, 2.0, 3.0).hashCode,
        const Vec3(1.0, 2.0, 3.0).hashCode,
      );
      expect(
        const Vec3(1.0, 2.0, 3.0).hashCode,
        isNot(const Vec3(1.0, 2.0, 3.5).hashCode),
      );
      expect(const Vec3(1.0, 2.0, 3.0), isNot(const Vec3(0.5, 2.0, 3.0)));
      expect(const Vec3(1.0, 2.0, 3.0), isNot(const Vec3(1.0, 2.5, 3.0)));
      expect(const Vec3(1.0, 2.0, 3.0), isNot(const Vec3(1.0, 2.0, 3.5)));
      expect(const Vec3(1.0, 2.0, 3.0), isNot(const Vec2(1.0, 2.0)));
    });

    test('zero keeps its sign out of equality and hash', () {
      expect(const Vec2(0.0, 0.0), const Vec2(-0.0, 0.0));
      expect(const Vec2(0.0, 0.0).hashCode, const Vec2(-0.0, 0.0).hashCode);
    });

    test('colours of the same channels or hex are equal', () {
      expect(const RgbColor(0.0, 0.5, 1.0), const RgbColor(0.0, 0.5, 1.0));
      expect(
        const RgbColor(0.0, 0.5, 1.0).hashCode,
        const RgbColor(0.0, 0.5, 1.0).hashCode,
      );
      expect(
        const RgbColor(0.0, 0.5, 1.0),
        isNot(const RgbColor(0.1, 0.5, 1.0)),
      );
      expect(
        const RgbColor(0.0, 0.5, 1.0),
        isNot(const RgbColor(0.0, 0.6, 1.0)),
      );
      expect(
        const RgbColor(0.0, 0.5, 1.0),
        isNot(const RgbColor(0.0, 0.5, 0.9)),
      );
      expect(
        const RgbColor(0.0, 0.5, 1.0).hashCode,
        isNot(const RgbColor(0.0, 0.5, 0.9).hashCode),
      );
      expect(const HexColor('#ff8800'), const HexColor('#ff8800'));
      expect(
        const HexColor('#ff8800').hashCode,
        const HexColor('#ff8800').hashCode,
      );
      expect(
        const HexColor('#ff8800').hashCode,
        isNot(const HexColor('#0088ff').hashCode),
      );
      expect(const HexColor('#ff8800'), isNot(const HexColor('#0088ff')));
      expect(<CraftColor>[
        const RgbColor(1.0, 1.0, 1.0),
        const HexColor('#fff'),
      ], everyElement(isA<CraftColor>()));
      expect(<CraftColor>[
        const RgbColor(1.0, 1.0, 1.0),
      ], isNot(<CraftColor>[const HexColor('#ffffff')]));
    });
  });

  // An engine reads an id, a count or an index as an integer, and a number written `3.0` is none
  // of them to it: the parent's own Kotlin and Swift writers write a whole number whole, and so
  // does the one writer here, whatever holds the number.
  group('the one writer of what crosses', () {
    test('writes a whole double whole, wherever it stands', () {
      expect(written(3.0), '3');
      expect(written(-7.0), '-7');
      expect(written(<Object?>[1.0, 2.0, 2.5]), '[1,2,2.5]');
      expect(
        written(<String, Object?>{
          'steps': 3.0,
          'extra': <String, Object?>{
            'to': 2.0,
            'points': <Object?>[
              <String, Object?>{'point': 2.0},
            ],
          },
        }),
        '{"steps":3,"extra":{"to":2,"points":[{"point":2}]}}',
      );
    });

    test('writes a double with a fraction as it is', () {
      expect(written(2.5), '2.5');
      expect(written(-0.1), '-0.1');
      expect(written(1e-7), '1e-7');
      expect(written(3.0000000000000004), '3.0000000000000004');
    });

    test('writes an int as an int', () {
      expect(written(3), '3');
      expect(written(-1), '-1');
      expect(written(9007199254740992), '9007199254740992');
      expect(written(1152921504606846976), '1152921504606846976');
    });

    test('writes a zero whole, whichever zero it is', () {
      expect(written(0.0), '0');
      expect(written(-0.0), '0');
    });

    test('writes a whole double beyond 2^53 whole, every digit of it, up to '
        '9.0e18', () {
      expect(written(9007199254740992.0), '9007199254740992');
      expect(written(9007199254740994.0), '9007199254740994');
      expect(written(1e17), '100000000000000000');
      expect(written(9.0e18), '9000000000000000000');
      expect(written(-9.0e18), '-9000000000000000000');
    });

    test('writes a double beyond 9.0e18 as the real number it is', () {
      // The doubles next to the line on its far side, then well past it.
      expect(written(9000000000000001024.0), '9000000000000001000.0');
      expect(written(-9000000000000001024.0), '-9000000000000001000.0');
      expect(written(1e19), '10000000000000000000.0');
      expect(written(1e22), '1e+22');
      expect(written(1.5e300), '1.5e+300');
    });

    test('writes the same number the same, an int or a double', () {
      for (final whole in <int>[0, 1, -1, 42, 9007199254740992, 1 << 60]) {
        expect(written(whole.toDouble()), written(whole), reason: '$whole');
      }
    });

    test('what it writes reads back as the number it was given', () {
      final numbers = <double>[3.0, 2.5, -0.0, 1e17, 9.0e18, 1e19, 1e-7];
      expect(jsonDecode(written(numbers)), numbers);
    });

    test('refuses what checkJson refuses, in the same words', () {
      for (final (value, detail) in <(Object?, String)>[
        (double.nan, 'params is not JSON: NaN'),
        (double.infinity, 'params is not JSON: Infinity'),
        (
          <String, Object?>{'x': double.negativeInfinity},
          'params.x is not JSON: -Infinity',
        ),
        (
          9007199254740993,
          'params is not JSON: no double holds 9007199254740993 exactly',
        ),
        (<Object?>[DateTime(2026)], 'params[0] is not JSON: DateTime'),
      ]) {
        expectRefused(value, detail);
        expect(
          () => encodeJson(value),
          throwsA(
            isA<InvalidParamsException>().having(
              (InvalidParamsException refusal) => refusal.detail,
              'detail',
              detail,
            ),
          ),
        );
      }
      expect(
        () => encodeJson(double.nan, path: 'message'),
        throwsA(
          isA<InvalidParamsException>().having(
            (InvalidParamsException refusal) => refusal.detail,
            'detail',
            'message is not JSON: NaN',
          ),
        ),
      );
    });

    test('writes UTF-8, and leaves what it was given as it was', () {
      final given = <Object?>[1.0, 'é 日本語'];
      expect(encodeJson(given), utf8.encode('[1,"é 日本語"]'));
      expect(given, <Object?>[1.0, 'é 日本語']);
      expect(given.first, isA<double>());
    });
  });
}

/// A typed value that writes itself as itself, so asking it never reaches JSON.
final class SelfWriting implements JsonRepresentable {
  @override
  Object? toJson() => this;
}

/// A value whose JSON is no JSON: asking it writes what an engine cannot read.
final class LatePoint implements JsonRepresentable {
  LatePoint(this.at);

  final DateTime at;

  @override
  Object? toJson() => at;
}
