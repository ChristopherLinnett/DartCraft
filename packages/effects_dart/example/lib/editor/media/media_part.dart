import 'dart:async';

import 'package:effects_dart/effects_dart.dart';
import 'package:material_ui/material_ui.dart';

import '../common/editor_part.dart';
import '../common/media_source.dart';
import '../common/project_session.dart';
import 'import_sheet.dart';
import 'media_icons.dart';

/// The part of the project's media: what the engine's project holds of video, images, audio and
/// other files, and the way to import more.
const EditorPart mediaPart = EditorPart(
  title: 'Media',
  pane: EditorPane(
    region: PaneRegion.library,
    icon: Icons.perm_media,
    builder: _build,
  ),
);

Widget _build(BuildContext context, ProjectSession session, EditorPart part) =>
    MediaPane(session: session);

/// The project's media, as the document's project slice lists them.
class MediaPane extends StatelessWidget {
  /// The media of the project of [session].
  const MediaPane({super.key, required this.session});

  /// The open project.
  final ProjectSession session;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: <Widget>[
      Padding(
        padding: const EdgeInsets.all(8),
        child: FilledButton.icon(
          onPressed: () => unawaited(
            showModalBottomSheet<void>(
              context: context,
              isScrollControlled: true,
              builder: (_) => ImportSheet(session: session),
            ),
          ),
          icon: const Icon(Icons.add),
          label: const Text('Import media'),
        ),
      ),
      Expanded(
        child: ListenableBuilder(
          listenable: Listenable.merge(<Listenable>[
            session.document.project,
            session.document.project.error,
          ]),
          builder: (_, _) {
            final ProjectState? project = session.document.project.value;
            if (project == null) {
              return Center(
                child: switch (session.document.project.error.value) {
                  final CraftException failure => Text(failure.message),
                  null => const CircularProgressIndicator(),
                },
              );
            }
            final List<ProjectItem> media = <ProjectItem>[
              for (final ProjectItem item in project.items)
                if (isMedia(item)) item,
            ];
            if (media.isEmpty) {
              return const Center(child: Text('No media in this project yet'));
            }
            return ListView(
              children: <Widget>[
                for (final ProjectItem item in media) _MediaTile(item: item),
              ],
            );
          },
        ),
      ),
    ],
  );
}

class _MediaTile extends StatelessWidget {
  const _MediaTile({required this.item});

  final ProjectItem item;

  @override
  Widget build(BuildContext context) => ListTile(
    leading: Icon(iconOfMediaKind(MediaKind.ofEngineType(item.type))),
    title: Text(item.name),
    subtitle: Text(_detail(item)),
    trailing: item.missing
        ? const Icon(Icons.warning_amber, semanticLabel: 'file missing')
        : null,
  );
}

/// What a media item is, as the project says: its kind, size and length.
String _detail(ProjectItem item) => <String>[
  item.type,
  if (item.size case final ItemSize size) '${size.width} by ${size.height}',
  if (item.duration case final double seconds)
    '${seconds.toStringAsFixed(1)} s',
  if (item.missing) 'file missing',
].join(', ');
