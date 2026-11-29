import 'dart:async';
import 'dart:io';

import 'package:effects_dart/effects_dart.dart';
import 'package:material_ui/material_ui.dart';

import '../common/editor_environment.dart';
import '../common/media_source.dart';
import '../common/project_session.dart';
import 'media_icons.dart';
import 'media_importer.dart';

/// The sheet that offers the media of the environment's sources, and a file by its path, and
/// imports the one the person takes.
class ImportSheet extends StatefulWidget {
  /// A sheet that imports into the project of [session].
  const ImportSheet({super.key, required this.session});

  /// The open project.
  final ProjectSession session;

  @override
  State<ImportSheet> createState() => _ImportSheetState();
}

class _ImportSheetState extends State<ImportSheet> {
  final TextEditingController _path = TextEditingController();
  Future<List<MediaOffer>>? _offers;
  String? _failure;
  bool _busy = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _offers ??= _gather(EditorScope.of(context).mediaSources);
  }

  Future<List<MediaOffer>> _gather(List<MediaSource> sources) async =>
      <MediaOffer>[
        for (final MediaSource source in sources) ...await source.offers(),
      ];

  @override
  void dispose() {
    _path.dispose();
    super.dispose();
  }

  void _importPath() {
    final String path = _path.text.trim();
    if (path.isNotEmpty) unawaited(_import(MediaOffer.file(path)));
  }

  Future<void> _import(MediaOffer offer) async {
    // A second tap may come before the sheet has drawn that it takes none.
    if (_busy) return;
    setState(() {
      _busy = true;
      _failure = null;
    });
    // Taken now: the sheet may be dismissed while the engine reads the file, and the person is told
    // how the import ended all the same.
    final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
    try {
      await importMedia(widget.session, offer);
    } on Object catch (failure) {
      _sayFailed(messenger, _wordsOf(failure));
      return;
    }
    messenger.showSnackBar(SnackBar(content: Text('Imported ${offer.name}')));
    if (mounted && _isOnTop) Navigator.of(context).pop();
  }

  /// Whether the sheet is the page on top: one that was dismissed is there until it has slid away,
  /// and a pop would then take the page under it.
  bool get _isOnTop => ModalRoute.of(context)?.isCurrent ?? false;

  /// What a failure is called to the person. A source's own code may throw anything.
  String _wordsOf(Object failure) => switch (failure) {
    final CraftException refusal => refusal.message,
    final FileSystemException fault => '${fault.message}: ${fault.path}',
    _ => '$failure',
  };

  void _sayFailed(ScaffoldMessengerState messenger, String words) {
    if (mounted && _isOnTop) {
      setState(() {
        _busy = false;
        _failure = words;
      });
    } else {
      messenger.showSnackBar(SnackBar(content: Text(words)));
    }
  }

  @override
  Widget build(BuildContext context) => SafeArea(
    child: Padding(
      padding: EdgeInsets.only(
        bottom: MediaQuery.of(context).viewInsets.bottom,
        left: 16,
        right: 16,
        top: 8,
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(
              'Import media',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            FutureBuilder<List<MediaOffer>>(
              future: _offers,
              builder: (_, AsyncSnapshot<List<MediaOffer>> snapshot) => Column(
                children: <Widget>[
                  if (snapshot.error case final Object failure)
                    Text(_wordsOf(failure)),
                  for (final MediaOffer offer
                      in snapshot.data ?? <MediaOffer>[])
                    ListTile(
                      enabled: !_busy,
                      leading: Icon(iconOfMediaKind(offer.kind)),
                      title: Text(offer.name),
                      onTap: () => unawaited(_import(offer)),
                    ),
                ],
              ),
            ),
            Row(
              children: <Widget>[
                Expanded(
                  child: TextField(
                    controller: _path,
                    enabled: !_busy,
                    decoration: const InputDecoration(
                      labelText: 'Or the path of a file',
                    ),
                    onSubmitted: (_) => _importPath(),
                  ),
                ),
                TextButton(
                  onPressed: _busy ? null : _importPath,
                  child: const Text('Import file'),
                ),
              ],
            ),
            if (_failure case final String words)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Text(
                  words,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
            const SizedBox(height: 16),
          ],
        ),
      ),
    ),
  );
}
