// Where the parent's Birthday Card lies among the example's assets, named once for the tests that
// read it and for `tool/birthday_card.dart`, which puts it there. It imports nothing, so the tool
// runs on the plain Dart VM.

/// The folder of the template among the example's assets, from the example's root.
const String cardFolder = 'assets/templates';

/// The template's file, as the parent names it.
const String cardTemplate = 'Birthday Card.ectemplate';

/// The file beside it that names the engine commit it was put there for.
const String cardStamp = 'Birthday Card.engine';
