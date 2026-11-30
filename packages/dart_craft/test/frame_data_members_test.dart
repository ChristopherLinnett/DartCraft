import 'dart:io';

import 'package:analyzer/dart/analysis/features.dart';
import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:flutter_test/flutter_test.dart';

/// The names of everything the class called [name] in the file at [path] declares, read through the analyzer's own
/// parser: its constructors by the class's name, and its fields, getters and methods by their own.
Set<String> _membersOf(String path, String name) {
  final unit = parseFile(
    path: File(path).absolute.path,
    featureSet: FeatureSet.latestLanguageVersion(),
  ).unit;
  final declaration = unit.declarations
      .whereType<ClassDeclaration>()
      .singleWhere((declared) => declared.namePart.typeName.lexeme == name);
  return {
    for (final member in (declaration.body as BlockClassBody).members)
      ...switch (member) {
        ConstructorDeclaration() => [name],
        MethodDeclaration() => [member.name.lexeme],
        FieldDeclaration() => [
          for (final field in member.fields.variables) field.name.lexeme,
        ],
        _ => <String>[],
      },
  };
}

void main() {
  // A list once handed out cannot be made to refuse a read, so a frame's bytes have no call that frees them: the
  // collector does. Whatever is added to the type is weighed against that here, by whoever adds it.
  test('a frame as bytes is its size, its layout and its bytes, with nothing '
      'that frees them', () {
    expect(_membersOf('lib/src/frames.dart', 'FrameData'), {
      'FrameData',
      'bytesPerPixel',
      'layout',
      'width',
      'height',
      'rowBytes',
      'bytes',
      'toString',
    });
  });
}
