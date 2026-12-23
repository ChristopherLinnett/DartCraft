import 'dart:convert';

import 'package:effects_dart/effects_dart.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('ItemReference', () {
    test('a number is written as a number', () {
      expect(jsonEncode(const ItemReference.number(7)), '7');
    });

    test('a name is written as text', () {
      expect(jsonEncode(const ItemReference.name('Title')), '"Title"');
    });

    test('a place is written as # and the place', () {
      expect(jsonEncode(ItemReference.place(2)), '"#2"');
    });

    test('an id alone is written as @ and the id', () {
      expect(jsonEncode(ItemReference.id(7)), '"@7"');
    });

    test(
      'every form is a constant, as a const widget or default takes one',
      () {
        const List<ItemReference> references = <ItemReference>[
          ItemReference.number(7),
          ItemReference.name('Title'),
          ItemReference.place(2),
          ItemReference.id(5),
        ];
        expect(jsonEncode(references), '[7,"Title","#2","@5"]');
      },
    );

    test('references are equal when they are written the same', () {
      expect(const ItemReference.number(1), const ItemReference.number(1));
      // Two separate instances, so equality cannot be the identity of one constant.
      expect(ItemReference.place(2), ItemReference.place(2));
      expect(ItemReference.place(2).hashCode, ItemReference.place(2).hashCode);
      expect(ItemReference.id(2), ItemReference.id(2));
      expect(
        const ItemReference.number(1),
        isNot(const ItemReference.number(2)),
      );
      expect(
        const ItemReference.name('1'),
        isNot(const ItemReference.number(1)),
      );
      expect(ItemReference.place(1), isNot(const ItemReference.number(1)));
      expect(ItemReference.id(1), isNot(const ItemReference.number(1)));
      expect(ItemReference.id(1), isNot(ItemReference.place(1)));
      expect(ItemReference.place(3), const ItemReference.name('#3'));
      expect(ItemReference.id(3), const ItemReference.name('@3'));
    });

    test('toString names what it holds', () {
      expect(const ItemReference.number(4).toString(), 'ItemReference(4)');
      expect(const ItemReference.name('A').toString(), 'ItemReference(A)');
      expect(ItemReference.id(4).toString(), 'ItemReference(@4)');
    });
  });
}
