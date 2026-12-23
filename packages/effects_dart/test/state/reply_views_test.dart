// What a described value of a reply is read through: a field the reply leaves out, one it answers
// as `null`, a list and an object keyed by ids, each refused by the name of the field it is.

import 'package:effects_dart/src/state/reply_value.dart';
import 'package:effects_dart/src/state/reply_views.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/expectations.dart';

void main() {
  const ReplyValue reply = ReplyValue('a.read', <String, Object?>{
    'count': 2,
    'half': 0.5,
    'nothing': null,
    'list': <Object?>[1, 2],
    'byId': <String, Object?>{'7': 1, '9': 2},
  });

  Matcher refusal(String came, String field, String expected) => throwsA(
    internalError(
      '`a.read`: the engine replied with $came for `$field` where $expected '
      'was expected',
    ),
  );

  ReplyOptional<ReplyNumber> optional(String key) =>
      ReplyOptional<ReplyNumber>(reply[key], ReplyNumber.new);

  test('a number is read as its reader says, whole or not', () {
    expect(ReplyNumber(reply['count']).integer, 2);
    expect(ReplyNumber(reply['count']).number, 2.0);
    expect(ReplyNumber(reply['half']).number, 0.5);
    expect(ReplyNumber(reply['count']).json, isA<int>());
    expect(
      () => ReplyNumber(reply['half']).integer,
      refusal('a number', 'half', 'a whole number'),
    );
  });

  test('a field the reply leaves out is none, or refused by its name where '
      'the reply must hold it; one it answers as null is not left out', () {
    expect(optional('count').orNull?.integer, 2);
    expect(optional('count').orRefused.integer, 2);
    expect(optional('gone').orNull, isNull);
    expect(
      () => optional('gone').orRefused.integer,
      refusal('nothing', 'gone', 'a whole number'),
    );
    expect(
      () => optional('nothing').orNull?.integer,
      refusal('null', 'nothing', 'a whole number'),
    );
  });

  test('a value answered as null is none, and one the reply leaves out is '
      'refused by its name', () {
    expect(reply['nothing'].nullOr(ReplyNumber.new), isNull);
    expect(reply['count'].nullOr(ReplyNumber.new)?.integer, 2);
    expect(
      () => reply['gone'].nullOr(ReplyNumber.new)?.integer,
      refusal('nothing', 'gone', 'a whole number'),
    );
  });

  test('an object gives a field no view describes by its name, or none, and '
      'itself as JSON', () {
    const ReplyObject object = ReplyObject(reply);
    expect(object.undescribed('count')?.integer, 2);
    expect(object.undescribed('nothing')?.isNull, isTrue);
    expect(object.undescribed('gone'), isNull);
    expect(object.json, reply.value);
  });

  test('a list is read item by item, each named by its place, and at the '
      'length it must have', () {
    final ReplyList<ReplyNumber> list = ReplyList<ReplyNumber>(
      reply['list'],
      ReplyNumber.new,
    );
    int whole(ReplyNumber item) => item.integer;
    expect(list.each(whole), <int>[1, 2]);
    expect(list.exactly(2, whole, 'a pair'), <int>[1, 2]);
    expect(
      () => list.exactly(3, whole, 'three numbers'),
      refusal('a list', 'list', 'three numbers'),
    );
    expect(
      () => ReplyList<ReplyNumber>(
        const ReplyValue('a.read', <Object?>[1, 'left'], 'list'),
        ReplyNumber.new,
      ).each(whole),
      refusal('text', 'list[1]', 'a whole number'),
    );
  });

  test('an object keyed by ids is read entry by entry, by each id', () {
    int whole(ReplyNumber entry) => entry.integer;
    expect(
      ReplyEntries<ReplyNumber>(reply['byId'], ReplyNumber.new).byId(whole),
      <int, int>{7: 1, 9: 2},
    );
    expect(
      () =>
          ReplyEntries<ReplyNumber>(reply['list'], ReplyNumber.new).byId(whole),
      refusal('a list', 'list', 'an object'),
    );
  });
}
