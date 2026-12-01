// The Export pane: what the engine can export, the button that starts it, how far the export has
// got while it runs, and how it ended. All of that is the runs of the open project, which outlive
// this pane: closing it, or the tab it stands under, leaves the export running and the next pane
// shows the same one.

import 'dart:async';
import 'dart:ui' as ui;

import 'package:effects_dart/effects_dart.dart';
import 'package:material_ui/material_ui.dart';

import '../common/project_session.dart';
import 'export_offer.dart';
import 'export_runs.dart';

/// The Export pane of the open [session].
class ExportPane extends StatefulWidget {
  /// The pane of exports of [session].
  const ExportPane({super.key, required this.session});

  /// The open project.
  final ProjectSession session;

  @override
  State<ExportPane> createState() => _ExportPaneState();
}

class _ExportPaneState extends State<ExportPane> {
  late final ExportRuns _runs = ExportRuns.of(widget.session);
  ExportFormat? _chosen;
  ui.Image? _firstFrame;
  Future<ui.Image>? _frameAsked;
  String? _frameWords;

  @override
  void initState() {
    super.initState();
    _runs.showFormats();
    _runs.showInterrupted();
    _runs.outcome.addListener(_showTheResult);
  }

  @override
  void dispose() {
    _runs.outcome.removeListener(_showTheResult);
    _firstFrame?.dispose();
    super.dispose();
  }

  /// The engine's formats that are a single movie; a sequence of pictures or a sound is no movie
  /// for the gallery, and what stands here came from the engine, never from a list of the example's.
  List<ExportFormat> get _movies =>
      (_runs.formats.value ?? const <ExportFormat>[])
          .where((ExportFormat format) => !format.isSequenceOrSound)
          .toList();

  ExportFormat? get _exportTo =>
      _chosen ?? (_movies.isEmpty ? null : _movies.first);

  void _showTheResult() {
    if (_runs.outcome.value?.kind == ExportEnd.saved && _firstFrame == null) {
      _askFrame();
    }
    if (mounted) {
      setState(() {});
    }
  }

  /// The first frame's picture of the saved movie: the smaller of the two ways to show the result
  /// to hand, since the engine already renders it for free. A frame the engine will not give is
  /// said and the save stands.
  void _askFrame() {
    if (_frameAsked != null) {
      return;
    }
    final Future<ui.Image> asked = _runs.firstFrame();
    _frameAsked = asked;
    asked.then(
      (ui.Image image) {
        if (!mounted) {
          image.dispose();
          return;
        }
        setState(() => _firstFrame = image);
      },
      onError: (Object failure, _) {
        if (mounted) {
          setState(
            () => _frameWords = 'The first frame could not be shown: $failure',
          );
        }
      },
    );
  }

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
            () =>
                _frameWords = 'The engine would not stop the export: $failure',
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
        _runs.saving,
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
    final List<ExportFormat> movies = _movies;
    final ExportFormat? chosen = _exportTo;
    final String? fault = _runs.formatsFault.value;
    final ExportOutcome? outcome = _runs.outcome.value;
    final Recovery? interrupted = _runs.interrupted.value;
    return <Widget>[
      Text('Export', style: Theme.of(context).textTheme.titleMedium),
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
                onChanged: status.isActive || _runs.saving.value
                    ? null
                    : (ExportFormat? format) {
                        if (format != null) {
                          setState(() => _chosen = format);
                        }
                      },
              ),
            ),
            FilledButton.icon(
              // One export at a time, held by the controller's own state and nothing else.
              onPressed:
                  status.isActive ||
                      _runs.saving.value ||
                      chosen == null ||
                      fault != null
                  ? null
                  : () => _start(chosen),
              icon: const Icon(Icons.upload),
              label: const Text('Export'),
            ),
          ],
        ),
      if (status.isActive)
        _progress(status)
      else if (_runs.saving.value)
        const Padding(
          padding: EdgeInsets.only(top: 8),
          child: Text('Putting the movie in the gallery…'),
        ),
      if (outcome != null) ...<Widget>[
        const SizedBox(height: 8),
        Text(outcome.words),
        if (outcome.kind == ExportEnd.kept)
          OutlinedButton(
            onPressed: () => unawaited(_runs.saveTheKeptMovie()),
            child: const Text('Save to the gallery again'),
          ),
      ],
      if (_firstFrame != null)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: SizedBox(
            height: 140,
            child: RawImage(image: _firstFrame, fit: BoxFit.contain),
          ),
        )
      else if (_frameWords != null)
        Text(_frameWords!),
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
