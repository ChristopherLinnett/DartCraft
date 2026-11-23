// The state layer holds no UI: it is listenables of immutable values and calls, and nothing it is
// made of imports a library with a widget in it, and nothing the package exports from it is a widget.

import 'package:flutter_test/flutter_test.dart';

import '../support/no_widget.dart';
import '../support/workbench.dart';

/// The folder of the state layer, from the repository's root.
const String stateFolder = 'lib/src/state';

void main() {
  test('nothing the state layer is made of imports a library with a widget in '
      'it: neither the folder\'s sources nor any source they reach', () {
    final List<String> sources = sourcesOf(stateFolder);
    expect(
      sources,
      containsAll(<String>[
        '$stateFolder/effects_document.dart',
        '$stateFolder/document_core.dart',
        '$stateFolder/jobs_values.dart',
        '$stateFolder/history_values.dart',
      ]),
    );
    expect(
      sourceClosure(sources),
      contains('lib/src/engine_job.dart'),
      reason: 'the search follows what the folder imports',
    );
    expectNoWidgetLibraryReached(sources);
  });

  test('nothing the package exports from the state layer is a widget, a '
      'widget\'s state or element, or a render object', () async {
    expect(
      await namesExportedFrom(stateFolder),
      containsAll(<String>[
        'EffectsDocument',
        'DocumentSlice',
        'HistoryState',
        'JobsState',
        'ExportState',
        'LayerPropertiesState',
      ]),
    );
    expect(await viewsExportedFrom(stateFolder), isEmpty);
  });
}
