// The one way both inspector tests find the inspector's own rows: `inspector_test.dart` beside
// it, and `../integration_test/inspector_test.dart`, which reaches across the folders the way
// `../integration_test/timeline_test.dart` reaches `../test/timeline_fake.dart`.

import 'package:effects_dart_example/editor/inspector/inspector_pane.dart';
import 'package:flutter_test/flutter_test.dart';

/// Counts [matcher] in the inspector's pane and nowhere beside it. The workspace's wide layout
/// puts the timeline beside the inspector, and the timeline's row for the selected layer shows
/// that layer's name too: a finder that counted a name across the whole workspace would count
/// both panes' rows and say nothing about the inspector's.
Finder inInspector(Finder matcher) =>
    find.descendant(of: find.byType(InspectorPane), matching: matcher);
