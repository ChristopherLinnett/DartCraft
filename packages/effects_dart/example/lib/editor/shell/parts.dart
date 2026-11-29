import '../common/editor_part.dart';
import '../export/export_part.dart';
import '../history/history_part.dart';
import '../inspector/inspector_part.dart';
import '../media/media_part.dart';
import '../preview/preview_part.dart';
import '../text/text_part.dart';
import '../timeline/timeline_part.dart';

/// Every part of the workspace, in the order their panes stand under tabs and their actions stand
/// in the bar. A part that is built later fills the file of its own folder, and this list does not
/// change.
const List<EditorPart> editorParts = <EditorPart>[
  previewPart,
  mediaPart,
  textPart,
  timelinePart,
  inspectorPart,
  historyPart,
  exportPart,
];
