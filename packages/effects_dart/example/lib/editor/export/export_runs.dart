// The exports of one open project: its one `ExportController`, the temporary movie files of its
// own that exports are rendered to, the gallery a finished one is saved to, and how each ended.
//
// An export is the project's, not the pane's: closing the pane, changing the tab or moving the app
// out of the foreground does not end it, and the pane that comes back shows the same export with
// its same progress, because it asks for the same runs held here. One export at a time runs, which
// is the controller's own state and nothing beside it: the pane switches its button off by
// `ExportStatus.isActive` alone.
//
// What an export may leave at its temporary path is said once, in `ExportController.cancel`'s own
// doc; nothing here repeats it. What the editor holds to is its side of that: a temporary file of
// its own is removed by the editor after the job has ended, whichever way it ended — never while
// the engine may still be writing it — except the one ending where the file becomes the project's
// gift to the gallery, a save that came away: then the gallery holds it and the temporary file is
// no longer needed, and where the gallery refused, the file is the only copy and stays.

import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:effects_dart/effects_dart.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../common/project_session.dart';
import 'background_export.dart';
import 'export_offer.dart';
import 'gallery.dart';

/// One format the engine lists as one it can export to, as its `renderQueue.formats` answer
/// names it. The editor holds no list of formats of its own: what the engine lists, the pane shows,
/// and what the engine's list says a format's export is written as, the temporary file is named
/// by.
@immutable
final class ExportFormat {
  /// A format the engine called [id], shown as [label], whose file is written as [extension], and
  /// which is a set of pictures or a sound rather than one movie when [isSequenceOrSound].
  const ExportFormat({
    required this.id,
    required this.label,
    required this.extension,
    required this.isSequenceOrSound,
  });

  /// The engine's own word for the format, which its render queue takes as its format.
  final String id;

  /// The name the engine gives the format, which is what the pane shows.
  final String label;

  /// The extension of the file a movie in this format is written as, without the dot.
  final String extension;

  /// Whether the engine writes this format as more than one file — a sequence of pictures — or
  /// as a sound, neither of which is a movie the gallery is given.
  final bool isSequenceOrSound;

  /// The formats of an engine's `renderQueue.formats` answer, holding to every shape the answer
  /// can be found in and refusing a reply that is no list.
  static List<ExportFormat> fromEngine(Object? answer) {
    if (answer is! Map || answer['formats'] is! List) {
      throw const FormatListFault('the engine answered no list of formats');
    }
    return <ExportFormat>[
      for (final Object? entry in answer['formats']! as List<Object?>)
        if (entry is Map && entry['available'] == true)
          ExportFormat(
            id: entry['id'] as String,
            label: entry['label'] as String,
            extension: entry['extension'] as String,
            isSequenceOrSound:
                entry['sequence'] == true || entry['video'] == false,
          ),
    ];
  }

  /// The format word for the engine, as the typed call of a render queue takes it. The id is the
  /// engine's own, so this hands the engine nothing the engine did not name.
  RenderQueueAddFormat get queueFormat => RenderQueueAddFormat(id);

  @override
  bool operator ==(Object other) =>
      other is ExportFormat &&
      other.id == id &&
      other.label == label &&
      other.extension == extension &&
      other.isSequenceOrSound == isSequenceOrSound;

  @override
  int get hashCode => Object.hash(id, label, extension, isSequenceOrSound);
}

/// Why the engine's list of formats could not be shown.
final class FormatListFault implements Exception {
  /// A fault saying [words].
  const FormatListFault(this.words);

  /// What was wrong, in the example's words.
  final String words;

  @override
  String toString() => words;
}

/// How the project's last export ended, or why no export was started.
enum ExportEnd {
  /// The movie was saved to the gallery and its temporary file is gone.
  saved,

  /// The gallery refused the movie, so it is kept at its temporary path and offered again.
  kept,

  /// The export was stopped.
  cancelled,

  /// The export failed, and its failure's words are the engine's.
  failed,

  /// No export was started, and why.
  refused,
}

/// What an export ended with, as the pane tells it.
@immutable
final class ExportOutcome {
  /// An ending of [kind] told in [words], which keeps [kept] when the gallery refused it.
  const ExportOutcome(this.kind, this.words, {this.kept});

  /// Which ending this is.
  final ExportEnd kind;

  /// The words the pane shows: the engine's for a failure, the gallery's for a refusal, the
  /// example's for a save and a stop.
  final String words;

  /// The kept movie, which stands at its temporary path because the gallery would not take it.
  final File? kept;
}

/// The exports of one open project, held as long as the project is open, which is longer than any
/// pane showing them lives.
final class ExportRuns {
  /// The runs of [session], made at its first asking and the same for every asking after: the
  /// controller is the project's one, so the one export at a time is its one, and an export that
  /// was running when the pane went away is there when it comes back.
  static ExportRuns of(ProjectSession session) =>
      _held[session] ??= ExportRuns._(session);

  static final Expando<ExportRuns> _held = Expando<ExportRuns>(
    'the exports of an open project',
  );

  ExportRuns._(this.session) : controller = ExportController(session.document);

  /// The open project.
  final ProjectSession session;

  /// The document's export controller, the one the pane shows and the one-at-a-time guard is.
  final ExportController controller;

  /// How the last export ended, or why the last asking started nothing, `null` before the first.
  final ValueNotifier<ExportOutcome?> outcome = ValueNotifier<ExportOutcome?>(
    null,
  );

  /// The formats the engine lists, `null` until its answer came or was refused.
  final ValueNotifier<List<ExportFormat>?> formats =
      ValueNotifier<List<ExportFormat>?>(null);

  /// Why the engine's list of formats could not be shown, `null` while it stands or came.
  final ValueNotifier<String?> formatsFault = ValueNotifier<String?>(null);

  /// What the engine's start found of an export the app was ended during, `null` while nothing was
  /// found or asked. The pane shows the offer to export again from this, and empties it once the
  /// offer's export has been started or the person has passed it by.
  final ValueNotifier<Recovery?> interrupted = ValueNotifier<Recovery?>(null);

  /// Whether the editor is putting a finished movie into the gallery. The export is ended by
  /// then but not yet over: the pane says so, and offers no second export until this is false
  /// again — the movie of the export before is still lying where it was written.
  final ValueNotifier<bool> saving = ValueNotifier<bool>(false);

  /// The movie the gallery refused, which the editor keeps and offers again.
  File? _kept;
  Future<void>? _saving;
  Future<void>? _formatsAsked;
  Future<void>? _recoveryAsked;

  /// The folder the project's temporary movies are written to, inside the project's own folder —
  /// which is inside the engine's container, where the engine may write — and the example's.
  Directory get temporaryMovies =>
      Directory('${session.folder.directory.path}/export');

  /// Asks the engine what it can export, once. A refusal is told in [formatsFault] in the engine's
  /// words and nothing is listed; the pane offers no export until the engine has answered.
  Future<void> showFormats() => _formatsAsked ??= _askFormats();

  Future<void> _askFormats() async {
    try {
      formats.value = ExportFormat.fromEngine(
        await session.document.engine.renderQueue.formats(),
      );
    } on CraftException catch (refusal) {
      formatsFault.value =
          'The engine would not say what it can export: '
          '${refusal.message}';
    } on Object catch (answer) {
      // A reply that is no list, a word that is none the engine should write: told in the example's
      // words, and no export is offered over it.
      formatsFault.value = 'The engine answered its formats oddly: $answer';
    }
  }

  /// Asks the engine's start what it found of an export the app was ended during, once. An export
  /// that ended before it had written a file is not reported and not offered, and a clean start
  /// finds nothing.
  Future<void> showInterrupted() => _recoveryAsked ??= _askRecovery();

  Future<void> _askRecovery() async {
    final Recovery recovery = await session.document.engine.recovery();
    if (InterruptedExportOffer.found(recovery)) {
      interrupted.value = recovery;
    }
  }

  /// Renders a movie of the open project in [format], under the platform's own recipe for a
  /// background export, and brings it to the gallery when it is done.
  ///
  /// The export is rendered to a temporary file of the app's own, inside the project's folder.
  /// When the job has ended: a finished one is saved to the gallery and its temporary file is
  /// removed after the save came away; a save the gallery refused leaves the movie kept, and
  /// [outcome] offers it again in the gallery's words; a stopped or failed one leaves nothing at
  /// the temporary path, the editor removing its own file after the job, since what the engine
  /// leaves there is said by the controller's doc and is the editor's to clear.
  ///
  /// [started], when given, is answered as this export is asked for by the offer of an interrupted
  /// one: it completes once the export has been started — the offer goes then, not when the export
  /// ends — and fails, and only then, when no export could be started at all, so the offer can stay
  /// and say why. An export asked for for its own sake tells everything it has to say through
  /// [outcome] and throws nothing back.
  Future<void> export(ExportFormat format, {Completer<void>? started}) async {
    late final File temp;
    late Future<ExportStatus> answer;
    try {
      // Made of the tap's own hand, in the same breath: the folder is the editor's to hold
      // before any export is asked for, as the store's folders are made at their asking. A
      // folder that cannot be made stops the export before it is asked, as any other start the
      // world refuses, and leaves nothing behind.
      temporaryMovies.createSync(recursive: true);
      temp = File(
        '${temporaryMovies.path}/'
        '${_movieName(session.folder.name, DateTime.now())}.${format.extension}',
      );
      final BackgroundExport underService = await BackgroundExport.start(() {
        answer = controller.start(
          output: temp.path,
          format: format.queueFormat,
        );
        return Future<EngineJob>.value(_ControllerJob(controller, answer));
      });
      // The export ends where the controller hears it, in [answer]; the service's copy of the
      // job's own answer is taken in here so an ended one goes to no ear that was not asked.
      unawaited(underService.result.catchError((Object _) => null));
      if (started != null && !started.isCompleted) {
        started.complete();
      }
    } on PlatformException catch (service) {
      _refused(
        started,
        'The system would not hold the export running: '
        '${service.message ?? service.code}',
      );
      return;
    } on Object catch (refusal) {
      // A second export while one runs is the controller's refusal, and the service's own.
      _refused(started, 'The export was not started: $refusal');
      return;
    }
    final ExportStatus ended;
    try {
      ended = await answer;
    } on CraftException catch (refusal) {
      // A start the engine refused outright answers as this error and no status: the export never
      // began, and there is nothing at the temporary path for it to have left.
      _remove(temp);
      _refused(started, 'The export was not started: ${refusal.message}');
      return;
    }
    switch (ended.stage) {
      case ExportStage.done:
        await _saveToGallery(temp);
      case ExportStage.cancelled:
        _remove(temp);
        _ended(
          const ExportOutcome(ExportEnd.cancelled, 'The export was stopped.'),
        );
      case ExportStage.failed:
        _remove(temp);
        _ended(
          ExportOutcome(
            ExportEnd.failed,
            'The export failed: '
            '${ended.failure?.message ?? 'the engine said nothing'}',
          ),
        );
      case ExportStage.idle || ExportStage.starting || ExportStage.running:
        // `start` answers only an ended status; this is here for the switch to be the engine's.
        break;
    }
  }

  void _refused(Completer<void>? started, String words) {
    _ended(ExportOutcome(ExportEnd.refused, words));
    if (started != null && !started.isCompleted) {
      started.completeError(ExportRefusedToStart(words));
    }
  }

  /// The first frame of the composition, as the engine renders it: the picture the pane shows of
  /// a saved movie. Whoever asks disposes the image.
  Future<ui.Image> firstFrame() =>
      session.document.engine.frameImage(time: 0.0);

  /// Offers the kept movie to the gallery again. Asked twice at once, the asking before is what
  /// answers: the gallery is told once.
  Future<void> saveTheKeptMovie() {
    final File? kept = _kept;
    if (kept == null) {
      return Future<void>.value();
    }
    return _saving ??= _finish(_saveToGallery(kept));
  }

  Future<void> _finish(Future<void> saving) async {
    try {
      await saving;
    } finally {
      _saving = null;
    }
  }

  Future<void> _saveToGallery(File movie) async {
    saving.value = true;
    try {
      try {
        await Gallery.addMovie(movie);
      } on GalleryRefusal catch (refusal) {
        _kept = movie;
        _ended(
          ExportOutcome(
            ExportEnd.kept,
            'The gallery would not take the movie: ${refusal.words}. '
            'It is kept at its place in the project.',
            kept: movie,
          ),
        );
        return;
      }
      _kept = null;
      _remove(movie);
      _ended(
        ExportOutcome(
          ExportEnd.saved,
          'The movie is in the gallery, and the temporary file is gone.',
        ),
      );
    } finally {
      saving.value = false;
    }
  }

  void _ended(ExportOutcome outcome) => this.outcome.value = outcome;

  /// Removes the editor's own temporary file, after the job has ended. A file that is not there —
  /// the engine's own ending took it, or none was ever written — is no failure to report.
  void _remove(File file) {
    try {
      if (file.existsSync()) {
        file.deleteSync();
      }
    } on FileSystemException catch (_) {
      // The file may not be the editor's to take — a folder stands where it was. That is said by
      // the export's own ending, which failed to write there.
    }
  }

  static String _movieName(String project, DateTime now) {
    final String safe = project
        .replaceAll(RegExp(r'[^A-Za-z0-9 _-]'), '_')
        .replaceAll(RegExp(r'^ +| +$'), '');
    final String stamp = now.toIso8601String().replaceAll(RegExp(r'[-:.]'), '');
    return '${safe.isEmpty ? 'movie' : safe}-${stamp.substring(0, 14)}';
  }
}

/// The export a controller runs, told as the engine job the platform's recipe needs: it reports
/// the controller's progress, ends with the controller's answer, and stops at the controller's
/// stop, so the notification's Cancel and the system's taking its time back come to the very
/// export the pane shows. `ExportController` holds its job to itself; this is the window onto it.
final class _ControllerJob implements EngineJob {
  /// A window on the export [answer] is, of the [controller] running it.
  _ControllerJob(this.controller, this.answer) {
    controller.status.addListener(_reported);
    answer.then(_settled, onError: (Object failure) => _failure(failure));
  }

  final ExportController controller;
  final Future<ExportStatus> answer;
  final StreamController<Progress> _progress = StreamController<Progress>();
  final Completer<Object?> _result = Completer<Object?>();
  Progress? _seen;

  @override
  int get id => controller.status.value.jobId ?? _noId;

  @override
  String get method => 'export';

  @override
  Stream<Progress> get progress => _progress.stream;

  @override
  Future<Object?> get result => _result.future;

  @override
  Future<void> cancel() => controller.cancel();

  /// What [id] is before the engine has answered the export's job, which is no engine's number.
  static const int _noId = 0;

  void _reported() {
    final Progress? report = controller.status.value.progress;
    if (report != null && report != _seen) {
      _seen = report;
      _progress.add(report);
    }
  }

  void _settled(ExportStatus status) {
    controller.status.removeListener(_reported);
    switch (status.stage) {
      case ExportStage.done:
        _progress.close();
        _result.complete(status.result);
      case ExportStage.cancelled:
        _progress.close();
        _result.completeError(
          const CancelledException(message: 'The export was stopped.'),
        );
      case ExportStage.failed:
        _progress.close();
        // A status that is failed always carries what failed it, as its own doc says.
        _failure(status.failure!);
      case ExportStage.idle || ExportStage.starting || ExportStage.running:
        break;
    }
  }

  void _failure(Object failure) {
    controller.status.removeListener(_reported);
    _progress.close();
    _result.completeError(failure);
  }
}

/// Why an export the interrupted one's offer asked for never started.
final class ExportRefusedToStart implements Exception {
  /// A refusal saying [words].
  const ExportRefusedToStart(this.words);

  /// Why, in the example's words.
  final String words;

  @override
  String toString() => words;
}
