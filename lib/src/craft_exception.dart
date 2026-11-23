// Why a call was refused: one exception type for each kind of refusal the parent SDK can answer
// with, and the one function that makes the right one from what the bridge reports.

/// Why a call across the bridge was refused: one type for each kind of refusal, and nothing else
/// ever reaches an app. Each says what an app can act on — a parameter to fix, something to make
/// before calling again, a call to stop making, a disk to free — and a [CancelledException] is
/// the answer of a call the engine was told to stop.
///
/// A failure's [message] is the sentence the core gives it, which is what an app shows its user.
/// It is the core's own sentence, carried across the bridge as the native side read it from the
/// core, so that how each kind reads has one definition, the core's, and no copy here to fall out
/// of step with it. The fields beside it are for an app that acts on the failure rather than only
/// reporting it. An app that makes one in its own tests, to see how its code handles a failure
/// without an engine, gives it the words it wants there as [message].
///
/// The types are final and the class is sealed, so a `switch` over a [CraftException] that names
/// every type is exhaustive.
sealed class CraftException implements Exception {
  /// A failure whose sentence is [message]; only the subtypes of this class are failures.
  const CraftException({required this.message});

  /// The failure a bridge call reported, as the exception of its kind.
  ///
  /// The native side of the bridge reports a refused call in the three parts a platform channel
  /// carries for an error — a code, a message and details — and Pigeon's generated Dart hands
  /// them over as a `PlatformException`'s `code`, `message` and `details`, which are this
  /// function's [kind], [message] and [details] as they came:
  ///
  /// - [kind]: the kind word. Each kind the parent can answer with has one, named as the parent
  ///   names it: `invalidParams`, `commandFailed`, `notFound`, `unsupported`, `cancelled`, `io`,
  ///   `gpu` and `internal`.
  /// - [message]: the sentence the core gives the failure, for every kind, which becomes the
  ///   exception's [CraftException.message] unchanged.
  /// - [details]: a map of the failure's own parts, read by key, whatever its key and value
  ///   types: `detail`, the text the failure carries in the words of whoever met it, for every
  ///   kind but `cancelled`, which carries none; and, for `commandFailed` alone, `command`, the
  ///   command as it is named to the engine, and `step`, the number of the step of a `run` that
  ///   failed, whole and not negative, and absent when the refused call was no `run`. A key no
  ///   kind reads is ignored.
  ///
  /// Each part is one the parent's own exception holds as it is, so a native side builds a report
  /// without reading any of the engine's words.
  ///
  /// A kind this version does not know — a newer parent's, or a native failure that is no
  /// refusal of the parent's, which Pigeon reports by its type's name — is an
  /// [InternalErrorException] holding the kind word and the message, whatever its details, so
  /// nothing a native side reports can stop an older Dart. A report in any other shape — no
  /// message, a known kind with no `detail` text where it needs one, a failed command that names
  /// no command, a step that is no count — is an [InternalErrorException] in its own words, which
  /// name the kind: a broken report is a failure too, and an app still gets one type.
  factory CraftException.fromReport({
    required String kind,
    required String? message,
    Object? details,
  }) {
    if (message == null) {
      return _unreadable(kind, 'with no message');
    }
    final Map<Object?, Object?> parts = details is Map<Object?, Object?>
        ? details
        : const <Object?, Object?>{};
    final Object? detail = parts['detail'];
    // Every kind but `cancelled` carries a detail and needs it, so one check stands for them all.
    CraftException fromDetail(CraftException Function(String detail) make) =>
        detail is String
        ? make(detail)
        : _unreadable(kind, 'with no detail text');
    return switch (kind) {
      'invalidParams' => fromDetail(
        (String detail) => InvalidParamsException(detail, message: message),
      ),
      'commandFailed' => fromDetail(
        (String detail) => _commandFailed(kind, parts, detail, message),
      ),
      'notFound' => fromDetail(
        (String detail) => NotFoundException(detail, message: message),
      ),
      'unsupported' => fromDetail(
        (String detail) => UnsupportedException(detail, message: message),
      ),
      'cancelled' => CancelledException(message: message),
      'io' => fromDetail(
        (String detail) => IoException(detail, message: message),
      ),
      'gpu' => fromDetail(
        (String detail) => GpuException(detail, message: message),
      ),
      'internal' => fromDetail(
        (String detail) => InternalErrorException(detail, message: message),
      ),
      // A kind this version does not know: keep the kind word and the message, and fail as the
      // one internal kind does, so a newer parent cannot stop an app built on an older core.
      _ => _ownWords('$kind: $message'),
    };
  }

  /// The sentence the core gives this failure, which is what an app shows its user.
  final String message;

  @override
  String toString() => message;
}

/// A failed command's exception from its report's [parts]: the command it names, and the step of
/// a `run` when there is one.
CraftException _commandFailed(
  String kind,
  Map<Object?, Object?> parts,
  String detail,
  String message,
) {
  final Object? command = parts['command'];
  if (command is! String) {
    return _unreadable(kind, 'with no command text');
  }
  return switch (parts['step']) {
    null => CommandFailedException(command, detail, message: message),
    final int step when step >= 0 => CommandFailedException(
      command,
      detail,
      step: step,
      message: message,
    ),
    _ => _unreadable(kind, 'whose step is no count'),
  };
}

/// The failure of a report of [kind] this version cannot read, for [reason].
InternalErrorException _unreadable(String kind, String reason) => _ownWords(
  'the bridge reported a failure this version cannot read: a report of kind $kind $reason',
);

/// The internal failure this version makes of a report it cannot take as it came, in [words] of
/// its own, which are both its detail and its sentence, as the core's own internal failure reads.
InternalErrorException _ownWords(String words) =>
    InternalErrorException(words, message: words);

/// Unknown parameter, bad JSON, or parameters a check refused.
final class InvalidParamsException extends CraftException {
  /// The failure, with [detail] the check's own sentence about it.
  const InvalidParamsException(this.detail, {required super.message});

  /// Whichever check refused, in its own words.
  final String detail;
}

/// A command answered that it failed, or one step of a `run` did.
final class CommandFailedException extends CraftException {
  /// The failure, with [detail] the command's own sentence, and [step] only when the refused call
  /// was a `run`.
  const CommandFailedException(
    this.command,
    this.detail, {
    this.step,
    required super.message,
  });

  /// The command that failed, as it is named to the engine.
  final String command;

  /// The command's own sentence about why it failed.
  final String detail;

  /// Which step of a `run` failed, and `null` when the refused call was no `run`.
  final int? step;
}

/// Nothing the call looked for was there, neither an item nor a property it named.
final class NotFoundException extends CraftException {
  /// The failure, with [detail] what was looked for in the engine's words.
  const NotFoundException(this.detail, {required super.message});

  /// What was looked for, in the engine's words.
  final String detail;
}

/// A capability this platform or build lacks, such as an export format it does not carry.
final class UnsupportedException extends CraftException {
  /// The failure, with [detail] what is not possible here, which names what is.
  const UnsupportedException(this.detail, {required super.message});

  /// What is not possible here, in the engine's words, which names what it does answer.
  final String detail;
}

/// The call stopped because its cancel token was set: the export is wound down and half-written
/// files are gone.
final class CancelledException extends CraftException {
  /// The stop, which carries nothing beyond its sentence.
  const CancelledException({required super.message});
}

/// A file access the engine may not make or the disk will not do: missing, unreadable, unwritable,
/// outside the container, full.
final class IoException extends CraftException {
  /// The failure, with [detail] naming the folder or file and what went wrong with it.
  const IoException(this.detail, {required super.message});

  /// The folder or file, and what went wrong with it, in the operating system's words.
  final String detail;
}

/// A graphics device or surface that would not be made.
final class GpuException extends CraftException {
  /// The failure, with [detail] naming the device or surface that failed.
  const GpuException(this.detail, {required super.message});

  /// The device or surface that failed, in the driver's or the core's words.
  final String detail;
}

/// A failure no other kind fits: a caught panic, after which the engine keeps the document, or a
/// call the engine can no longer answer.
final class InternalErrorException extends CraftException {
  /// The failure, with [detail] what the engine found in its own words.
  const InternalErrorException(this.detail, {required super.message});

  /// What the engine found, in its own words.
  final String detail;
}
