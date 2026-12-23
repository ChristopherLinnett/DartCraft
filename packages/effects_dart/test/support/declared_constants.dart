// The constants a generated file declares, as the analyzer reads them.

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';

/// Each static constant of each class of the Dart [source], in the order it is declared, as the class's
/// name, a dot and the constant's, with the source of what it holds as the analyzer prints it.
Map<String, String> constantsOf(String source) => <String, String>{
  for (final ClassDeclaration each in parseString(
    content: source,
  ).unit.declarations.whereType<ClassDeclaration>())
    for (final ClassMember member in each.body.members)
      if (member is FieldDeclaration && member.isStatic)
        for (final VariableDeclaration constant in member.fields.variables)
          '${each.namePart.typeName.lexeme}.${constant.name.lexeme}': constant
              .initializer!
              .toSource(),
};
