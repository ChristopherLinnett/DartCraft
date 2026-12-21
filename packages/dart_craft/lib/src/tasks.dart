// What an engine tells of its background tasks, which land with no call of an app's: the words as
// an app hears them, and the one place the bridge's messages of them are read.

import 'dart:async';
import 'dart:collection';
import 'dart:typed_data';

import 'package:flutter/services.dart' show PlatformException;
import 'package:meta/meta.dart';

import 'craft_exception.dart';
import 'generated/bridge.g.dart';
import 'json_decoding.dart';
import 'own_words.dart';

/// One word an engine says of its background tasks: [TaskLanded] for a task that landed, and [TasksMissed] for
/// tasks that may have landed untold.
///
/// A background task, such as an import started with `background: true`, lands by itself: the engine applies it to
/// its document on its own thread, with no call of the app's, and then says so. So an app that keeps anything of the
/// engine's document hears here when to read it again. Which tasks an engine has, and what a task's record holds, are
/// its Craft app's own: nothing here names one.
///
/// The type is sealed, so a `switch` that names both kinds is exhaustive.
sealed class TaskEvent {
  /// A word of one of the two kinds.
  const TaskEvent();
}

/// A task that landed: the engine has applied it to its document. A task that lands is told once, as this or within a
/// [TasksMissed] (`CraftEngine.tasks` says when), so an app holds no count of the tasks it was told of.
final class TaskLanded extends TaskEvent {
  /// The landing of the task the engine keeps [record] of.
  const TaskLanded(this.record);

  /// The engine's record of the task, as JSON: the one its Craft app keeps of every task that has ended, as that app
  /// writes it.
  final Object? record;

  @override
  String toString() => 'TaskLanded($record)';
}

/// Tasks may have landed that were not told, so whoever keeps anything of the engine's document reads it again: what a
/// task that was not told did is in the document, and in no record. The engine says it when so many landed at once that
/// its record of its tasks may have let the oldest go, before the landings it kept; and wherever words are held for a
/// listener, it is the listener's first word, and the word that stands for every word held past [maxTaskBacklogWords]
/// or [maxTaskBacklogBytes], as `CraftEngine.tasks` says.
final class TasksMissed extends TaskEvent {
  /// The word that tasks may have landed untold.
  const TasksMissed();

  @override
  String toString() => 'TasksMissed()';
}

/// The most words of one engine's background tasks held for one listener, a [TasksMissed] that waits among them, where
/// words wait for it: natively for the main thread, and in Dart for a listener that is paused or still reading the word
/// before. Past it, what is held is let go and told as one [TasksMissed]: the listener is that far behind, and reads
/// again on that word anyway. More than an engine that keeps the records of its newest 50 tasks tells at once. Dart
/// gives it to the native side before it listens, so this is the one definition of it.
const int maxTaskBacklogWords = 64;

/// The most bytes of records of one engine's background tasks held for one listener, counted as the UTF-8 they cross
/// as. Past it, what is held is let go and told as one [TasksMissed], so a record larger than this is told so alone. It
/// is [nativeReplyBytes], the most a reply crosses the channel as bytes, since every word crosses so. Dart gives it to
/// the native side before it listens, so this is the one definition of it.
const int maxTaskBacklogBytes = nativeReplyBytes;

/// The task words of one bridge: the one place that listens to the native side's messages of them, and hands each to
/// the engine it names.
///
/// One upstream is shared while any listener listens: the first listener opens it, having given the native side the
/// bound, and the last one's leaving closes it, so a listener that comes back opens it again and hears the native side's
/// first [TasksMissed]. Each listener holds the words of its own engine in a queue of its own, bounded as the native
/// side's is, which begins with a [TasksMissed]: a listener that joins an upstream already open was told nothing of
/// what landed before, and one that is paused, or still reading a long record, never holds more than the bound.
///
/// An app never makes one: an engine's own `CraftEngine.tasks` goes through the shared bridge's.
@internal
final class Tasks {
  /// The task words that come from [events], listened to once while any listener listens, after [giveBound] has given
  /// the native side [maxTaskBacklogWords] and [maxTaskBacklogBytes]. [giveBound] fails with a [CraftException] alone.
  Tasks(this._events, this._giveBound);

  final Stream<TaskEventMessage> Function() _events;
  final Future<void> Function(int words, int bytes) _giveBound;

  /// The one upstream, as every listener hears it.
  late final StreamController<TaskEventMessage> _shared =
      StreamController<TaskEventMessage>.broadcast(
        onListen: _open,
        onCancel: _close,
        sync: true,
      );

  /// The upstream's subscription while it is open, and which opening is the current one: a bound answered after the
  /// last listener left opens nothing.
  StreamSubscription<TaskEventMessage>? _upstream;
  int _opening = 0;

  void _open() {
    final opening = ++_opening;
    unawaited(
      _giveBound(maxTaskBacklogWords, maxTaskBacklogBytes).then(
        (_) {
          if (opening != _opening) {
            return;
          }
          _upstream = _events().listen(
            _shared.add,
            onError: (Object error, StackTrace stack) =>
                _shared.addError(_unread(error), stack),
          );
        },
        onError: (Object error, StackTrace stack) {
          if (opening == _opening) {
            _shared.addError(_unread(error), stack);
          }
        },
      ),
    );
  }

  void _close() {
    _opening++;
    final upstream = _upstream;
    _upstream = null;
    unawaited(upstream?.cancel());
  }

  /// What a failure of the stream is told to every listener as: the native side's own refusal as its typed error, and
  /// a message of a shape this version cannot read as the failure of this package's own words every such reply is.
  static CraftException _unread(Object error) => switch (error) {
    final CraftException typed => typed,
    final PlatformException refused => refusalOf(refused),
    _ => ownWords(
      'the bridge told a task word in a way this version cannot read: $error',
    ),
  };

  /// The words of the engine under [handle], in the order the native side told them, beginning with a [TasksMissed].
  ///
  /// A landing's record that is not JSON is told as an [InternalErrorException], in the place of that landing, and a
  /// failure of the stream, which names no engine, to every listener, as [_unread] says.
  Stream<TaskEvent> of(int handle) => Stream<TaskEvent>.multi((listener) {
    final held = _Held(listener);
    final shared = _shared.stream.listen((told) {
      if (told.handle == handle) {
        held.told(told.landed);
      }
    }, onError: held.failed);
    listener
      ..onPause = held.pause
      ..onResume = held.resume
      ..onCancel = () {
        held.cancel();
        return shared.cancel();
      };
    held.begin();
  });
}

/// One listener's words, held until it takes them: a [TasksMissed] first, then what its engine told, at most
/// [maxTaskBacklogWords] words and [maxTaskBacklogBytes] bytes of records, the record being read among them. A word
/// told past the bound lets go of all that waits, and a [TasksMissed] stands for it.
final class _Held {
  _Held(this._listener);

  final MultiStreamController<TaskEvent> _listener;

  /// Whether a [TasksMissed] waits to be told first: one does as the listener begins.
  bool _missed = true;

  /// The words that wait, in order: a record as UTF-8, a landing read already, with its record's bytes, and a failure.
  final Queue<Object> _words = Queue<Object>();

  /// The bytes of the records that wait, read or not.
  int _bytes = 0;

  /// The bytes of the record being read, or `null` when none is: it waits until it is told, or is let go with the rest.
  int? _reading;

  /// Whether what waited was let go while a record was read, which goes with it.
  bool _letGo = false;

  /// Whether the telling runs, reading a record or handing words over: one runs at a time, which keeps their order.
  bool _telling = false;

  bool _paused = false;
  bool _cancelled = false;

  int get _count =>
      _words.length + (_missed ? 1 : 0) + (_reading == null ? 0 : 1);

  int get _held => _bytes + (_reading ?? 0);

  /// Takes the landing of [record] in, or a [TasksMissed] where there is none.
  void told(Uint8List? record) {
    if (record == null ||
        _count + 1 > maxTaskBacklogWords ||
        _held + record.length > maxTaskBacklogBytes) {
      _collapse();
    } else {
      _words.add(record);
      _bytes += record.length;
    }
    unawaited(_tell());
  }

  /// Takes a failure of the stream in, as a word of its own.
  void failed(Object error, StackTrace stack) {
    if (_count + 1 > maxTaskBacklogWords) {
      _collapse();
    } else {
      _words.add((error, stack));
    }
    unawaited(_tell());
  }

  void _collapse() {
    _missed = true;
    _words.clear();
    _bytes = 0;
    _letGo = _reading != null;
  }

  /// Begins the telling: the listener's first word.
  void begin() => unawaited(_tell());

  void pause() => _paused = true;

  /// Tells what waits once the listener's resume has ended: a word handed over within it would wait in the stream's
  /// own buffer, unbounded, rather than reach the listener.
  void resume() {
    _paused = false;
    scheduleMicrotask(() => unawaited(_tell()));
  }

  void cancel() => _cancelled = true;

  /// Tells what waits, in order, while the listener is not paused, unless a telling runs already, which tells it.
  ///
  /// Each word is handed to the listener as it is taken, so none waits in the stream's own buffer beyond these: a
  /// listener that pauses in its handler stops the telling there. A record is read as JSON first, on another isolate
  /// when it is long, and what is told meanwhile waits behind it, held within the bound with it. The landing read is
  /// told next, unless what waited was let go meanwhile, when it goes too.
  Future<void> _tell() async {
    if (_telling) {
      return;
    }
    _telling = true;
    try {
      while (!_paused && !_cancelled && (_missed || _words.isNotEmpty)) {
        if (_missed) {
          _missed = false;
          _listener.addSync(const TasksMissed());
          continue;
        }
        switch (_words.removeFirst()) {
          case (final TaskLanded landed, final int bytes):
            _bytes -= bytes;
            _listener.addSync(landed);
          case (final Object error, final StackTrace stack):
            _listener.addErrorSync(error, stack);
          case final Uint8List record:
            _bytes -= record.length;
            _reading = record.length;
            Object word;
            try {
              word = (TaskLanded(await decodeJson(record)), record.length);
            } on CraftException catch (failure, stack) {
              word = (failure, stack);
            } finally {
              _reading = null;
            }
            if (_letGo) {
              _letGo = false;
            } else {
              _words.addFirst(word);
              if (word case (TaskLanded(), final int bytes)) {
                _bytes += bytes;
              }
            }
        }
      }
    } finally {
      _telling = false;
    }
  }
}
