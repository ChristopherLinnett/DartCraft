/// The words Dart reserves, as the language's own documentation lists them
/// (https://dart.dev/language/keywords), and the one rule that spells a name
/// that is one of them.
library;

/// The reserved words: no identifier may be one.
const List<String> dartReservedWords = <String>[
  'assert',
  'break',
  'case',
  'catch',
  'class',
  'const',
  'continue',
  'default',
  'do',
  'else',
  'enum',
  'extends',
  'false',
  'final',
  'finally',
  'for',
  'if',
  'in',
  'is',
  'new',
  'null',
  'rethrow',
  'return',
  'super',
  'switch',
  'this',
  'throw',
  'true',
  'try',
  'var',
  'void',
  'while',
  'with',
];

/// The built-in identifiers: legal as a member's name, but no type, extension
/// or import prefix may be one. The generator spells them as it spells a
/// reserved word, so that no name it writes is one of the words the language
/// sets apart. `augment` is the toolchain's own newest entry.
const List<String> dartBuiltInIdentifiers = <String>[
  'abstract',
  'as',
  'augment',
  'covariant',
  'deferred',
  'dynamic',
  'export',
  'extension',
  'external',
  'factory',
  'Function',
  'get',
  'implements',
  'import',
  'interface',
  'late',
  'library',
  'mixin',
  'operator',
  'part',
  'required',
  'set',
  'static',
  'type',
  'typedef',
];

/// What follows a name that is one of the words above. A trailing underscore
/// keeps the name public (a leading one would make a named parameter
/// private) and passes the `non_constant_identifier_names` rule.
const String escapeSuffix = '_';

/// [name] as an identifier: itself, or, when it is a reserved word or a
/// built-in identifier, followed by [escapeSuffix].
String escapeName(String name) =>
    dartReservedWords.contains(name) || dartBuiltInIdentifiers.contains(name)
    ? '$name$escapeSuffix'
    : name;
