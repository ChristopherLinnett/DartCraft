// The exports of one open project: its one `ExportController`, the export folder of its own that
// movies are rendered to, the gallery a finished one is saved to, and how each asking ended.
//
// An export is the project's, not the pane's: closing the pane, changing the tab or moving the app
// out of the foreground does not end it, and the pane that comes back shows the same export with
// its same progress, because it asks for the same runs held here. What the system's tasks hold of
// a backgrounded export, and what ends one while the app waits in the background, is
// [BackgroundExport]'s to say, and nothing here repeats it. One export at a time
// runs, held by one state value and one guard: [export], [saveAgain] and the offer's asking all
// pass the same guard, so no second asking can stand beside a first anywhere, and nothing else has
// to be watched to know whether the project is busy.
//
// The export folder is the whole story of what the gallery was not given: a movie the gallery
// would not take stays where it was written, and every pane lists the folder and offers what
// stands in it — through a new export, a reopened pane or a reopened project, the folder answers
// the same, and no kept file is remembered in Dart where the folder could be asked.
//
// What an export may leave at its temporary path is said once, in `ExportController.cancel`'s own
// doc; nothing here repeats it. What the editor holds to is its side of that: a temporary file of
// its own is taken back by the editor after the job has ended, whichever way it ended — never
// while the engine may still be writing it — except the ending where the gallery took the movie,
// and the one where it refused it, which leaves the movie as the folder's to offer. A taking back
// never says a file is gone unless it is gone, and everything a gallery or a system can answer
// with, in whatever shape, ends here in words the pane shows.

import 'dart:async';
import 'dart:io';

import 'package:effects_dart/effects_dart.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../common/gallery.dart';
import '../common/project_session.dart';
import 'background_export.dart';
import 'export_offer.dart';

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

/// What the project is doing of its own accord beside the engine's own export status: which one
/// asking of this pane is on its way. The engine's `ExportStatus` says where a running export has
/// got to; this says whether anything at all is on its way, so that one value answers the pane's
/// one question — may another export be asked? — and one guard beside it holds everywhere.
enum ExportOperation {
  /// Nothing is: no export is rendering and no movie is being put into the gallery.
  idle,

  /// A movie is being rendered, or is being asked for.
  rendering,

  /// A finished movie is being put into the gallery, which is the project's own work and no
  /// engine's: the export is ended by then but not yet over.
  saving,
}

/// How the project's last export ended, or why no export was started.
enum ExportEnd {
  /// The movie was saved to the gallery and its temporary file is gone.
  saved,

  /// The gallery would not take the movie, so it stands in the export folder, which offers it
  /// again for as long as it stands.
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
  /// An ending of [kind] told in [words], which shows [frame] when the gallery read one off the
  /// movie it took.
  const ExportOutcome(this.kind, this.words, {this.frame});

  /// Which ending this is.
  final ExportEnd kind;

  /// The words the pane shows: the engine's for a failure, the gallery's for a refusal, the
  /// example's for a save and a stop.
  final String words;

  /// The first frame read off the movie as it was saved, in PNG bytes, when the gallery read one:
  /// what the person is shown of the movie is what the gallery was given, not what the project
  /// has since been edited into.
  final Uint8List? frame;
}

/// The exports of one open project, held as long as the project is open, which is longer than any
/// pane showing them lives.
final class ExportRuns {
  /// The runs of [session], made at its first asking and the same for every asking after: the
  /// controller is the project's one, so the one export at a time is its one, and an export that
  /// was running when the pane went away is there when it comes back. The runs end with the
  /// project: they are among the things standing when [ProjectSession.close] runs, and end the
  /// controller there, so no export is left running over a document that is going away.
  static ExportRuns of(ProjectSession session, Gallery gallery) =>
      _held[session] ??= ExportRuns._(session, gallery);

  static final Expando<ExportRuns> _held = Expando<ExportRuns>(
    'the exports of an open project',
  );

  ExportRuns._(this.session, this.gallery)
    : controller = ExportController(session.document) {
    session.endings.add(_end);
  }

  /// The open project.
  final ProjectSession session;

  /// The gallery a finished movie is saved to, as the app's environment names it.
  final Gallery gallery;

  /// The document's export controller, the one the pane shows.
  final ExportController controller;

  /// What is on its way through this project: the one value that says whether anything may be
  /// asked again, and the guard every asking reads before it asks.
  final ValueNotifier<ExportOperation> phase = ValueNotifier<ExportOperation>(
    ExportOperation.idle,
  );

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

  /// Why the engine's finding could not be told, `null` while it stands or came. A failed asking
  /// is no answer, and is asked again at the next pane rather than kept against the engine.
  final ValueNotifier<String?> interruptedFault = ValueNotifier<String?>(null);

  Future<void>? _formatsAsked;
  Future<void>? _recoveryAsked;
  bool _ending = false;

  /// The folder the project's temporary movies are written to, inside the project's own folder —
  /// which is inside the engine's container, where the engine may write — and the example's.
  Directory get temporaryMovies =>
      Directory('${session.folder.directory.path}/export');

  /// Every movie standing in the export folder, in name's order: the folder is the whole story
  /// of what the gallery was not given, and every pane that opens asks it. A folder that is not
  /// there yet is no movies, and not a fault.
  List<File> movies() {
    final Directory folder = temporaryMovies;
    if (!folder.existsSync()) {
      return const <File>[];
    }
    final List<File> standing = folder.listSync().whereType<File>().toList();
    standing.sort((File a, File b) => a.path.compareTo(b.path));
    return standing;
  }

  /// Asks the engine what it can export, once. A refusal is told in [formatsFault] in the engine's
  /// words and nothing is listed; the pane offers no export until the engine has answered. A
  /// faulted asking is no answer and stands for none: the next pane asks again.
  Future<void> showFormats() => _formatsAsked ??= _askFormats();

  Future<void> _askFormats() async {
    try {
      formats.value = ExportFormat.fromEngine(
        await session.document.engine.renderQueue.formats(),
      );
      formatsFault.value = null;
    } on CraftException catch (refusal) {
      _formatsAsked = null;
      formatsFault.value =
          'The engine would not say what it can export: '
          '${refusal.message}';
    } on Object catch (answer) {
      // A reply that is no list, a word that is none the engine should write: told in the example's
      // words, and no export is offered over it.
      _formatsAsked = null;
      formatsFault.value = 'The engine answered its formats oddly: $answer';
    }
  }

  /// Asks the engine's start what it found of an export the app was ended during, once: what is
  /// offered again is [InterruptedExportOffer]'s to say, and a clean start finds nothing. A failed
  /// asking is told in [interruptedFault] and asked again at the next pane, since an engine that
  /// says nothing now may answer next time.
  Future<void> showInterrupted() => _recoveryAsked ??= _askRecovery();

  Future<void> _askRecovery() async {
    try {
      final Recovery recovery = await session.document.engine.recovery();
      if (InterruptedExportOffer.found(recovery)) {
        interrupted.value = recovery;
      }
      interruptedFault.value = null;
    } on CraftException catch (refusal) {
      _recoveryAsked = null;
      interruptedFault.value =
          'The engine would not say what it found of the '
          'export before: ${refusal.message}';
    } on Object catch (answer) {
      _recoveryAsked = null;
      interruptedFault.value = 'The engine answered its start oddly: $answer';
    }
  }

  /// Renders a movie of the open project in [format], under the platform's own recipe for a
  /// background export, and brings it to the gallery when it is done.
  ///
  /// The export is rendered to a temporary file of the app's own, inside the project's folder.
  /// When the job has ended: a finished one is saved to the gallery and its temporary file is
  /// taken back after the gallery has it; a gallery that refused leaves the movie standing in the
  /// export folder, told in the gallery's words and offered again for as long as it stands; a
  /// stopped or failed one has its file taken back — told with, if the taking could not be done,
  /// the words of why and the file that stands. Whatever any step answers with, in whatever shape
  /// it comes, ends in words here: nothing an export has to say is left unlistened to.
  ///
  /// [started], when given, is answered as this export is asked for by the offer of an interrupted
  /// one: it completes once the export has been started — the offer goes then, not when the export
  /// ends — and fails, and only then, when no export could be started at all, so the offer can stay
  /// and say why. An export asked for for its own sake tells everything it has to say through
  /// [outcome] and throws nothing back.
  Future<void> export(ExportFormat format, {Completer<void>? started}) async {
    if (_ending || phase.value != ExportOperation.idle) {
      // This asking never started, and an operation of another asking's runs on: its phase is its
      // own to end, and its words of how it ended are still to come. The refusal is told alone,
      // touching nothing of the operation that stands in the way.
      _refusedBeside(
        started,
        'The export was not started: one is on its way already.',
      );
      return;
    }
    phase.value = ExportOperation.rendering;
    File? made;
    late Future<ExportStatus> answer;
    try {
      // Made of the tap's own hand, in the same breath: the folder is the editor's to hold
      // before any export is asked for, as the store's folders are made at their asking. A
      // folder that cannot be made stops the export before it is asked, as any other start
      // that cannot be had, and leaves nothing behind.
      temporaryMovies.createSync(recursive: true);
      made = _nameMovieWhereNoneStands(format);
      final BackgroundExport underService = await BackgroundExport.start((
        bool systemHeld,
      ) {
        answer = controller.start(
          output: made!.path,
          format: format.queueFormat,
          systemHeld: systemHeld,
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
      // A start the system refused wrote nothing it has to take back — and if it wrote anything
      // before refusing, that is the one file this asking named, and only that one is taken: a
      // kept movie the folder holds was named by no asking and stands where it stands.
      _remove(made);
      _refused(
        started,
        'The system would not hold the export running: '
        '${service.message ?? service.code}',
      );
      return;
    } on Object catch (refusal) {
      // A second export while one runs is the controller's refusal, and the service's own, and
      // this is their backstop beside the phase guard. The name was taken where nothing stood,
      // so the file here, if the engine made one before refusing, is the one this asking named.
      _remove(made);
      _refused(started, 'The export was not started: $refusal');
      return;
    }
    final File temp = made;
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
        final String? left = _remove(temp);
        _ended(
          ExportEnd.cancelled,
          'The export was stopped.'
          '${left == null ? '' : ' Its movie could not be taken back: $left'}',
        );
      case ExportStage.failed:
        final String? left = _remove(temp);
        _ended(
          ExportEnd.failed,
          'The export failed: '
          '${ended.failure?.message ?? 'the engine said nothing'}'
          '${left == null ? '' : ' Its movie could not be taken back: $left'}',
        );
      case ExportStage.idle || ExportStage.starting || ExportStage.running:
        // `start` answers an ended status, and only the controller's own end can answer one that
        // is not ended — the project is ending, the export runs on in the engine until the
        // document takes it with it, and whatever it left the folder will offer. There is no
        // pane left to tell, and nothing here touches the ending project's values again.
        phase.value = ExportOperation.idle;
    }
  }

  /// Offers the movie standing at [movie] to the gallery again. The one guard covers this asking
  /// too: nothing is saved again while an export or another save is on its way.
  Future<void> saveAgain(File movie) async {
    if (_ending || phase.value != ExportOperation.idle) return;
    await _saveToGallery(movie);
  }

  Future<void> _saveToGallery(File movie) async {
    phase.value = ExportOperation.saving;
    Uint8List? frame;
    try {
      frame = await gallery.addMovie(movie);
    } on Object catch (refusal) {
      // Whatever the gallery answers with — its own refusal, a channel with nothing behind it,
      // a fault of a kind nobody foresaw — the movie stands where it was, the folder offers it
      // again, and the words are whatever it answered.
      _ended(
        ExportEnd.kept,
        'The gallery would not take the movie: $refusal. '
        'It is kept at its place in the project.',
      );
      return;
    }
    final String? left = _remove(movie);
    _ended(
      ExportEnd.saved,
      left == null
          ? 'The movie is in the gallery, and the temporary file is gone.'
          : 'The movie is in the gallery. Its temporary file could not be '
                'taken back: $left',
      frame: frame,
    );
  }

  void _ended(ExportEnd kind, String words, {Uint8List? frame}) {
    phase.value = ExportOperation.idle;
    outcome.value = ExportOutcome(kind, words, frame: frame);
  }

  void _refused(Completer<void>? started, String words) {
    _ended(ExportEnd.refused, words);
    if (started != null && !started.isCompleted) {
      started.completeError(ExportRefusedToStart(words));
    }
  }

  /// Tells a refusal that started nothing, beside an export or saving that runs on. The phase
  /// belongs to the operation that runs: only its own ending ends it, and a refusal of a second
  /// asking has no part in that telling. [started], the offer's own wait, is all this asking has
  /// left to answer with, and the refusal goes there. Unlike [_refused], which ends askings that
  /// had already taken the phase themselves, this one changes no phase: ending it here would end
  /// a running export's telling twice and hide what that export answers when it is done.
  void _refusedBeside(Completer<void>? started, String words) {
    outcome.value = ExportOutcome(ExportEnd.refused, words);
    if (started != null && !started.isCompleted) {
      started.completeError(ExportRefusedToStart(words));
    }
  }

  /// Ends the runs as the project ends: the controller's end answers every standing export with
  /// the status it then has, which [export] takes as the export that runs on in the engine until
  /// the document takes it, and leaves the folder to tell what it left. The values here are told
  /// nothing: a pane may still be listening at this moment, and an ending project has no news of
  /// an export for any pane to show.
  Future<void> _end() async {
    _ending = true;
    controller.dispose();
  }

  /// A movie file in [format] whose name no file yet stands at: the project's name with this
  /// second's stamp. The stamp runs to the second, so a person can read it; what makes the name
  /// unique is the folder's answer — when a file of this very second already stands, two exports
  /// in one second or one kept from before, the next name the folder has left, numbered, is taken
  /// until one stands at no file at all. The name is taken by
  /// asking the folder whether a file stands there and not by claiming the file: an export asked
  /// for a file that already stands is refused outright by some of the movie formats, so a name
  /// that would overwrite is no name to hand the engine at all, and the folder's listing is the
  /// whole story of what stands anyway.
  File _nameMovieWhereNoneStands(ExportFormat format) {
    final String safe = session.folder.name
        .replaceAll(RegExp(r'[^A-Za-z0-9 _-]'), '_')
        .replaceAll(RegExp(r'^ +| +$'), '');
    final String stamp = DateTime.now().toIso8601String().replaceAll(
      RegExp(r'[-:.]'),
      '',
    );
    final String stem =
        '${safe.isEmpty ? 'movie' : safe}-${stamp.substring(0, 15)}';
    for (int n = 0; ; n++) {
      final File named = File(
        '${temporaryMovies.path}/$stem${n == 0 ? '' : '-$n'}.${format.extension}',
      );
      if (!named.existsSync()) {
        return named;
      }
    }
  }

  /// Takes back one movie of the editor's own, after the export that wrote it has ended. Answers
  /// nothing when it is gone — it may never have been written, or the engine's own ending took it,
  /// which is no failure to report — and, when it stands still, the words of why it could not be
  /// taken: a removal never tells a file to be gone unless it is gone.
  String? _remove(File? file) {
    if (file == null) {
      return null;
    }
    try {
      if (file.existsSync()) {
        file.deleteSync();
      }
      return null;
    } on FileSystemException catch (failure) {
      return '${failure.message} (${file.path})';
    }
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

  @override
  Future<void> systemHeld() => controller.systemHeld();

  @override
  Future<void> systemHeldNoLonger() => controller.systemHeldNoLonger();

  /// What [id] is before the engine has answered the export's job, which is no engine's number.
  static const int _noId = 0;

  void _reported() {
    final Progress? report = controller.status.value.progress;
    if (report != null && report != _seen) {
      _seen = report;
      _progress.add(report);
    }
  }

  /// A controller whose `start` threw answers no status at all — the refusal is the answer — and
  /// the window to it closes with the throw, so nothing the platform follows hangs open.
  void _failure(Object failure) {
    controller.status.removeListener(_reported);
    _progress.close();
    _result.completeError(failure);
  }

  void _settled(ExportStatus status) {
    controller.status.removeListener(_reported);
    _progress.close();
    switch (status.stage) {
      case ExportStage.done:
        _result.complete(status.result);
      case ExportStage.cancelled:
        _result.completeError(
          const CancelledException(message: 'The export was stopped.'),
        );
      case ExportStage.failed:
        // A status that is failed always carries what failed it, as its own doc says.
        _result.completeError(status.failure!);
      case ExportStage.idle || ExportStage.starting || ExportStage.running:
        // A status that is not ended comes only when the controller was disposed of while it
        // exported — the answer is the status as it then stands. The window closes with it; the
        // export itself runs on in the engine until its document ends, and its file is whatever
        // the ending leaves, told by the folder as it stands.
        _result.complete(status.result);
    }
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
