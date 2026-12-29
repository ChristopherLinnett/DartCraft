// What the example offers once the engine has found that the app was ended while it exported. The engine's journal has
// removed the unfinished files by then, so the app's part is to say so and to offer the export again: there is no file
// left to look for. The Export pane asks the engine's start once for a project, through `ExportRuns`, and shows this
// when the start found an export the ending took in; the offer goes once its export has been started.

import 'package:effects_dart/effects_dart.dart';
import 'package:material_ui/material_ui.dart';

/// The offer to export again that follows a process that ended while it exported, built from what the engine's start
/// reported. It is made once, however many exports the process ran, since the report names files and not exports, and
/// it goes once the person has declined it or the export it leads to has been started.
///
/// The report is the engine's own start's, so the offer is for that run of the app: one that is neither taken up nor
/// declined before the process ends again is not made by the next, which finds nothing to remove. An export is offered
/// from the moment the engine has made the folder it renders in, whether or not a frame was in it; one its engine had
/// not come to yet is not reported and not offered.
class InterruptedExportOffer extends StatefulWidget {
  /// An offer for what [recovery] found, which [onExportAgain] starts again when the person asks for it.
  const InterruptedExportOffer({
    required this.recovery,
    required this.onExportAgain,
    super.key,
  });

  /// What the engine's start found and removed.
  final Recovery recovery;

  /// What the person's asking for the export again does. The offer goes when it answers; it stays when it fails, as it
  /// does when the composition that was exported is no longer there, and shows why.
  final Future<void> Function() onExportAgain;

  /// Whether [recovery] found an export that was interrupted: the engine removed the folder it rendered in, or a file
  /// it had finished and nobody had been told of.
  static bool found(Recovery recovery) => recovery.removed.isNotEmpty;

  @override
  State<InterruptedExportOffer> createState() => _InterruptedExportOfferState();
}

class _InterruptedExportOfferState extends State<InterruptedExportOffer> {
  bool _gone = false;
  bool _starting = false;
  Object? _failure;

  // The buttons are turned off by the next build, not by this frame: activations
  // dispatched before it all reach the handler of the build before, so each handler
  // reads the state itself and only the first is taken.
  Future<void> _exportAgain() async {
    if (_starting) {
      return;
    }
    setState(() => _starting = true);
    Object? failure;
    try {
      await widget.onExportAgain();
    } on Object catch (thrown) {
      failure = thrown;
    }
    if (mounted) {
      setState(() {
        _starting = false;
        _failure = failure;
        _gone = failure == null;
      });
    }
  }

  void _decline() {
    if (_starting) {
      return;
    }
    setState(() => _gone = true);
  }

  @override
  Widget build(BuildContext context) {
    if (_gone || !InterruptedExportOffer.found(widget.recovery)) {
      return const SizedBox.shrink();
    }
    return MaterialBanner(
      content: Text(
        _failure == null
            ? 'The app was ended while it exported, and the unfinished files were removed.'
            : 'The export could not be started again: $_failure',
      ),
      actions: <Widget>[
        TextButton(
          onPressed: _starting ? null : _decline,
          child: const Text('Not now'),
        ),
        TextButton(
          onPressed: _starting ? null : _exportAgain,
          child: const Text('Export again'),
        ),
      ],
    );
  }
}
