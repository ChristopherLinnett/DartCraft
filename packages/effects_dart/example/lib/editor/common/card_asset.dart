// Where the parent's Birthday Card lies among the example's assets, named once for the part that
// offers it, for the tests that read it, and for `tool/birthday_card.dart`, which puts it there.
// It imports nothing, so the tool runs on the plain Dart VM.

/// The folder of the template among the example's assets, from the example's root.
const String cardFolder = 'assets/templates';

/// The template's file, as the parent names it.
const String cardTemplate = 'Birthday Card.ectemplate';

/// The file beside it that names the parent it was put there for.
const String cardStamp = 'Birthday Card.parent';

/// The template's bytes among the app's assets.
const String cardAsset = '$cardFolder/$cardTemplate';

/// The stamp's bytes among the app's assets, beside the template.
const String stampAsset = '$cardFolder/$cardStamp';

/// What makes the template and puts it where the app reads it, which a refusal names.
const String cardCommand =
    'run `dart run tool/birthday_card.dart` in packages/effects_dart, which '
    'takes the template from the built parent of the pin (`dart run '
    'craft_gate:parent build` adds it to a parent built before it held one), '
    'and build the example again';
