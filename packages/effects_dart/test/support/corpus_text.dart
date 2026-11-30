// The text of a corpus, for the tests that read one, and the words it is refused with.

import 'package:flutter_test/flutter_test.dart';

import '../../example/integration_test/conformance/corpus.dart';

/// The text of a scenario [id] that [sides] run, with [body] after its identity.
String scenario(String body, {String id = 'T1', String sides = 'plugin'}) =>
    '''
[[scenario]]
id = "$id"
title = "title of $id"
sides = "$sides"
$body
''';

/// The words of the [CorpusRefusal] [work] ends with, or fails when it is not refused.
String corpusRefusalOf(void Function() work) {
  try {
    work();
  } on CorpusRefusal catch (refusal) {
    return refusal.message;
  }
  fail('the work was not refused');
}
