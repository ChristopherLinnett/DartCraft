// The Export pane: what the engine can export, the button that starts it, how far the export has
// got while it runs, and how it ended. All of that is the runs of the open project, which outlive
// this pane: closing it, or the tab it stands under, leaves the export running and the next pane
// shows the same one. What the project holds for the gallery is asked of the export folder as each
// asking stands, so a kept movie is offered wherever it came to stand and no remembering is kept.

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:effects_dart/effects_dart.dart';
import 'package:material_ui/material_ui.dart';

import '../common/gallery.dart';
import '../common/project_session.dart';
import 'export_offer.dart';
import 'export_runs.dart';

/// The Export pane of the open [session], taking its finished movies to [gallery].
class ExportPane extends StatefulWidget {
  /// The pane of exports of [session]. The [gallery] is the environment's, handed down by the
  /// part; a test hands the pane a gallery of its own the way it hands it an engine of its own.
  const ExportPane({
    super.key,
    required this.session,
    this.gallery = const ChannelGallery(),
  });

  /// The open project.
  final ProjectSession session;

  /// Where this pane's finished movies are taken.
  final Gallery gallery;

  @override
  State<ExportPane> createState() => _ExportPaneState();
}

class _ExportPaneState extends State<ExportPane> {
  late final ExportRuns _runs = ExportRuns.of(widget.session, widget.gallery);
  ExportFormat? _chosen;
  String? _fault;

  @override
  void initState() {
    super.initState();
    unawaited(_runs.showFormats());
    unawaited(_runs.showInterrupted());
  }

  /// The engine's formats that are a single movie; a sequence of pictures or a sound is no movie
  /// for the gallery, and what stands here came from the engine, never from a list of the example's.
  List<ExportFormat> get _movies =>
      (_runs.formats.value ?? const <ExportFormat>[])
          .where((ExportFormat format) => !format.isSequenceOrSound)
          .toList();

  ExportFormat? get _exportTo =>
      _chosen ?? (_movies.isEmpty ? null : _movies.first);

  void _start(ExportFormat format) {
    // A plain start tells itself in the pane: it throws nothing back.
    unawaited(_runs.export(format));
  }

  /// The export the offer of an interrupted one asks for: what `export` says of a start that never
  /// started comes back to the offer, which keeps itself and says why; the offer goes once its
  /// export has been started, and the export is then told where the pane tells every export.
  Future<void> _startFromOffer() {
    final ExportFormat? to = _exportTo;
    if (to == null) {
      throw const FormatListFault('no format has been answered yet');
    }
    final Completer<void> started = Completer<void>();
    unawaited(_runs.export(to, started: started));
    // The offer stands only until its export has started; a start that failed is what the offer
    // itself catches and says, and the offer keeps itself.
    return started.future.then((_) => _runs.interrupted.value = null);
  }

  void _stop() {
    unawaited(
      _runs.controller.cancel().catchError((Object failure) {
        if (mounted) {
          setState(
            () => _fault = 'The engine would not stop the export: $failure',
          );
        }
      }),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge(<Listenable>[
        _runs.formats,
        _runs.formatsFault,
        _runs.outcome,
        _runs.interrupted,
        _runs.interruptedFault,
        _runs.phase,
        _runs.controller.status,
      ]),
      builder: (BuildContext context, _) => SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: _lines(context),
        ),
      ),
    );
  }

  List<Widget> _lines(BuildContext context) {
    final ExportStatus status = _runs.controller.status.value;
    final ExportOperation phase = _runs.phase.value;
    final bool busy = phase != ExportOperation.idle;
    final List<ExportFormat> movies = _movies;
    final ExportFormat? chosen = _exportTo;
    final String? fault = _runs.formatsFault.value;
    final ExportOutcome? outcome = _runs.outcome.value;
    final Recovery? interrupted = _runs.interrupted.value;
    final List<File> kept = _runs.movies();
    return <Widget>[
      Text('Export', style: Theme.of(context).textTheme.titleMedium),
      if (_runs.interruptedFault.value case final String told) Text(told),
      if (interrupted != null)
        InterruptedExportOffer(
          recovery: interrupted,
          onExportAgain: _startFromOffer,
        ),
      if (fault != null)
        Text(fault)
      else if (movies.isEmpty && _runs.formats.value == null)
        const Text('Asking the engine what it can export…')
      else if (movies.isEmpty)
        const Text('The engine has no movie format here.')
      else
        Row(
          children: <Widget>[
            Expanded(
              child: DropdownButton<ExportFormat>(
                value: chosen,
                isExpanded: true,
                underline: const SizedBox.shrink(),
                items: <DropdownMenuItem<ExportFormat>>[
                  for (final ExportFormat format in movies)
                    DropdownMenuItem(value: format, child: Text(format.label)),
                ],
                onChanged: busy || fault != null
                    ? null
                    : (ExportFormat? format) {
                        if (format != null) {
                          setState(() => _chosen = format);
                        }
                      },
              ),
            ),
            FilledButton.icon(
              // One operation at a time, held by the runs' one phase and nothing else: the same
              // guard the export and the saving are asked through, seen here.
              onPressed: busy || chosen == null || fault != null
                  ? null
                  : () => _start(chosen),
              icon: const Icon(Icons.upload),
              label: const Text('Export'),
            ),
          ],
        ),
      if (status.isActive)
        _progress(status)
      else if (phase == ExportOperation.saving)
        const Padding(
          padding: EdgeInsets.only(top: 8),
          child: Text('Putting the movie in the gallery…'),
        ),
      if (_fault case final String told) Text(told),
      if (outcome != null) ...<Widget>[
        const SizedBox(height: 8),
        Text(outcome.words),
        // The frame is the gallery's, read off the file as it was handed over: a frame of the
        // movie, so an edit made while it rendered shows up here as not being in the movie.
        if (outcome.frame case final Uint8List frame)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Image.memory(frame, height: 140, fit: BoxFit.contain),
          ),
      ],
      // Every movie standing in the export folder is offered, at every showing: the folder is
      // what says what is kept, after this export or that, after the pane went away, after the
      // project was reopened. Saving one again runs through the same one guard as everything.
      for (final File movie in kept)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: OutlinedButton(
            onPressed: busy ? null : () => unawaited(_runs.saveAgain(movie)),
            child: const Text('Save to the gallery again'),
          ),
        ),
    ];
  }

  Widget _progress(ExportStatus status) {
    final Progress? report = status.progress;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        LinearProgressIndicator(
          value: report == null || report.total == 0
              ? null
              : report.done / report.total,
        ),
        Row(
          children: <Widget>[
            Expanded(
              child: Text(
                status.stage == ExportStage.starting
                    ? 'Starting the export…'
                    : report == null
                    ? 'Rendering…'
                    : 'Rendering ${report.done} of ${report.total}',
                overflow: TextOverflow.ellipsis,
              ),
            ),
            TextButton(onPressed: _stop, child: const Text('Cancel')),
          ],
        ),
      ],
    );
  }
}
