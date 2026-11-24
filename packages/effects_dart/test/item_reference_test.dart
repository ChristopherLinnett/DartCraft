import 'dart:convert';

import 'package:effects_dart/effects_dart.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('ItemReference', () {
    test('an id is written as a number', () {
      expect(jsonEncode(const ItemReference.id(7)), '7');
    });

    test('a name is written as text', () {
      expect(jsonEncode(const ItemReference.name('Title')), '"Title"');
    });

    test('a place is written as # and the place', () {
      expect(jsonEncode(ItemReference.index(2)), '"#2"');
    });

    test(
      'every kind is a constant, as a const widget or default takes one',
      () {
        const List<ItemReference> references = <ItemReference>[
          ItemReference.id(7),
          ItemReference.name('Title'),
          ItemReference.index(2),
        ];
        expect(jsonEncode(references), '[7,"Title","#2"]');
      },
    );

    test('references are equal when they are written the same', () {
      expect(const ItemReference.id(1), const ItemReference.id(1));
      // Two separate instances, so equality cannot be the identity of one constant.
      expect(ItemReference.index(2), ItemReference.index(2));
      expect(ItemReference.index(2).hashCode, ItemReference.index(2).hashCode);
      expect(const ItemReference.id(1), isNot(const ItemReference.id(2)));
      expect(const ItemReference.name('1'), isNot(const ItemReference.id(1)));
      expect(ItemReference.index(1), isNot(const ItemReference.id(1)));
      expect(ItemReference.index(3), const ItemReference.name('#3'));
    });

    test('toString names what it holds', () {
      expect(const ItemReference.id(4).toString(), 'ItemReference(4)');
      expect(const ItemReference.name('A').toString(), 'ItemReference(A)');
    });
  });
}
