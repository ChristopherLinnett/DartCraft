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
      expect(jsonEncode(const Vec2(1.5, -2.0).toJson()), '[1.5,-2.0]');
      expect(jsonEncode(const Vec2(0.0, 0.0).toJson()), '[0.0,0.0]');
    });

    test('Vec3 writes [x, y, z]', () {
      expect(
        jsonEncode(const Vec3(1.5, -2.0, 3.25).toJson()),
        '[1.5,-2.0,3.25]',
      );
    });

    test('RgbColor writes the three channels as an array', () {
      expect(
        jsonEncode(const RgbColor(0.0, 0.5, 1.0).toJson()),
        '[0.0,0.5,1.0]',
      );
    });

    test('HexColor writes the hex string', () {
      expect(jsonEncode(const HexColor('#ff8800').toJson()), '"#ff8800"');
    });

    test('an encoder writes a typed value standing in the parameters', () {
      expect(
        jsonEncode(<String, Object?>{
          'anchor': const Vec2(1.5, -2.0),
          'color': const HexColor('#ff8800'),
        }),
        '{"anchor":[1.5,-2.0],"color":"#ff8800"}',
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
