// One template the pane has opened, and the one way to what the open made.

import 'package:effects_dart/effects_dart.dart';
import 'package:flutter/foundation.dart';

import '../common/failure_words.dart';
import 'edits_alone.dart';
import 'gone.dart';

/// A template opened in the project, offered while edits alone lie between the reading before its
/// open and what the document reads now (`edits_alone.dart`), in a project found at one path. Any
/// other reading, that of an undo of the card's own fill too, and none, lets it go for good: its
/// listeners are told, and nothing reaches its instance any more.
final class OpenedTemplate extends ChangeNotifier {
  OpenedTemplate._(this._document, this.name) {
    for (final Listenable read in _watched) {
      read.addListener(_weigh);
    }
  }

  /// Opens the template at [path] in [document]'s project, giving it no values: each control is left
  /// as the template made it and filled afterwards. It is called [name].
  ///
  /// Throws what the engine refuses the open with, as a [CraftException]: a file that is no
  /// template, one outside the folders the engine reads, or one it cannot read. Nothing is opened
  /// where the state an open would land in cannot be read beforehand: the open adds compositions and
  /// moves what is active, and an open over a reading nobody could weigh could commit those changes
  /// to a project that is not the one it was weighed against. Then, and where the document has
  /// ended, a [Gone] says why, in the words the reads answered with, and nothing is asked of the
  /// engine.
  static Future<OpenedTemplate> open(
    EffectsDocument document, {
    required String name,
    required String path,
  }) async {
    final OpenedTemplate opened = OpenedTemplate._(document, name);
    try {
      if (await document.refresh() case RefreshOutcome.disposed) {
        throw Gone('$name: ${projectClosed.words}, so it is not opened');
      }
      opened._standsOn = opened._reading;
      if (opened._standsOn == null) {
        throw Gone('$name: ${opened._whyNot}, so it is not opened');
      }
      opened._instance = await document.engine.templates.open(path);
      // What the open made stands in the project until it is undone. Where the open is let go
      // before the first reading after its answer offers the card, the card never lives to say
      // that, and the line it became has to.
      opened._saidIfNeverOffered =
          'What it opened stands in the project until it is undone.';
    } on Object {
      opened.dispose();
      rethrow;
    }
    return opened;
  }

  final EffectsDocument _document;

  /// What the template is called.
  final String name;

  TemplateInstance? _instance;
  _Reading? _standsOn;
  String? _whyGone;

  /// What the line the card became has to say if the open's first weighing after its answer lets
  /// the card go — never offered on a reading — and which the first weighing that finds the open
  /// standing drops for good.
  String? _saidIfNeverOffered;

  bool _goneForGood = false;

  /// What the open made, or `null` from the moment it is not offered any more.
  TemplateInstance? get instance => _whyGone == null ? _instance : null;

  /// Why the open is not offered any more, in one line, or `null` while it is.
  String? get whyGone => _whyGone;

  List<Listenable> get _watched => <Listenable>[
    _document.history,
    _document.history.error,
    _document.project,
    _document.project.error,
  ];

  /// What the document reads now, or `null` where one of the reads was refused or not answered yet.
  _Reading? get _reading {
    final DocumentSlice<HistoryState> history = _document.history;
    final DocumentSlice<ProjectState> project = _document.project;
    if (history.error.value != null || project.error.value != null) return null;
    return switch ((history.value, project.value)) {
      (final HistoryState history, final ProjectState project) => (
        history: history,
        path: project.path,
      ),
      _ => null,
    };
  }

  /// What a reading that lets the open go says of it: the words a read was refused in, where one was.
  String get _whyNot =>
      switch (_document.history.error.value ?? _document.project.error.value) {
        final CraftException failure => wordsOf(failure),
        null => 'something may have been undone, or the project replaced',
      };

  void _weigh() {
    final _Reading? before = _standsOn;
    if (before == null) return;
    final _Reading? now = _reading;
    if (now != null &&
        now.path == before.path &&
        editsAloneMade(now.history, before: before.history)) {
      _standsOn = now;
      // Read standing: the card stands too, and tells what stands itself, from its fields.
      _saidIfNeverOffered = null;
    } else {
      _letGo(_whyNot);
    }
  }

  /// Makes [call] of the instance where the open still stands on a reading asked for here: the gate
  /// of every engine call a card makes, its reads, its fills and the import of a file among them.
  ///
  /// Every reading the document tells is weighed as it is told, by the listener of the history and
  /// the project and of their refusals, the one this round reads among them; so once the round has
  /// ended, whether the open stands is the verdict of the newest reading, and it is looked at and
  /// [call] made with nothing awaited between them. A round a burst of another part leaves its heavy
  /// slices out of still reads the history and the project as new as the ask
  /// ([RefreshOutcome.leftForBurst]), which are all the weighing reads; a read that was refused lets
  /// the open go, in the words it was refused in. A refresh does not wait for a burst, so a call is
  /// never held behind one.
  ///
  /// Throws what [call] throws, and a [Gone] where the open does not stand, with nothing called.
  Future<T> ask<T>(Future<T> Function(TemplateInstance instance) call) async {
    if (await _document.refresh() == RefreshOutcome.disposed) {
      _letGo(projectClosed.words);
    }
    return switch (instance) {
      final TemplateInstance instance => call(instance),
      null => throw Gone(_whyGone ?? name),
    };
  }

  /// Lets the open go in the engine's own [words], which say it does not hold the instance.
  void goneIn(String words) => _letGo(words);

  /// Says [words] where the card of this open stood: once the open is let go the card is a line,
  /// and a call of the card's that stopped halfway has something no field is left to say. Adds
  /// nothing while the open is offered, or after the pane has taken the line away.
  void saidWhereTheCardWas(String words) {
    if (_goneForGood || _whyGone == null) return;
    _whyGone = '$_whyGone. $words';
    notifyListeners();
  }

  void _letGo(String why) {
    if (_whyGone != null) return;
    _forget(why);
    notifyListeners();
  }

  void _forget(String why) {
    _whyGone =
        '$name: $why, so nothing here reads or fills it'
        '${_saidIfNeverOffered == null ? '' : '. $_saidIfNeverOffered'}';
    _saidIfNeverOffered = null;
    _instance = null;
    _standsOn = null;
    for (final Listenable read in _watched) {
      read.removeListener(_weigh);
    }
  }

  @override
  void dispose() {
    _goneForGood = true;
    // A card taken off its pane says nothing of standing: standing is what only a let-go line tells.
    _saidIfNeverOffered = null;
    if (_whyGone == null) _forget('it was taken off this pane');
    super.dispose();
  }
}

/// What the document reads of where it stands: its history, and the path its project is found at.
typedef _Reading = ({HistoryState history, String? path});
