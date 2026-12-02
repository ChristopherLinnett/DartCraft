// What a person reads on the card of an opened template, row by row, as the widget test of the pane
// over a stand-in engine and the integration test of it over a real one both read it.

import 'package:effects_dart/effects_dart.dart';
import 'package:effects_dart_example/editor/text/template_card.dart';
import 'package:effects_dart_example/editor/text/template_fill.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// A row's own words: a control's name and the kind the engine answers it, in one line.
final RegExp rowWords = RegExp(r'^.+\([a-z]+\)$');

/// The row of the control [control], as [cardRows] reads it: its name and kind, and the words that
/// there is no filling for it here where [fillable] says so.
List<String> rowOf(TemplateControl control, {required bool fillable}) =>
    <String>[
      '${control.name} (${control.kind})',
      if (!fillable) cannotFillWords(control),
    ];

/// Every row of the one card on the screen, in its order, each as its own words and then each thing
/// it says of there being no filling here: a row is read in its own place, so two controls of one
/// type, and one row that says it twice, are each told apart.
List<List<String>> cardRows() => <List<String>>[
  for (final Element title
      in find
          .descendant(
            of: find.byType(TemplateInstanceCard),
            matching: find.byWidgetPredicate(
              (Widget each) =>
                  each is Text && rowWords.hasMatch(each.data ?? ''),
            ),
          )
          .evaluate())
    <String>[
      (title.widget as Text).data!,
      for (final Element said
          in find
              .descendant(
                of: find
                    .ancestor(
                      of: find.byElementPredicate(
                        (Element each) => identical(each, title),
                      ),
                      matching: find.byType(Column),
                    )
                    .first,
                matching: find.textContaining(cannotFillStart),
              )
              .evaluate())
        (said.widget as Text).data!,
    ],
];
