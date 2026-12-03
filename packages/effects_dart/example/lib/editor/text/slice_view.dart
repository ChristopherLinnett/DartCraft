// What the engine answers of one slice, beside the refusal of the read that failed.
//
// Both have a slot of their own, there whether or not it has anything to say, so that a read that
// fails moves no field out of its place: what is typed in it and the focus it holds stay.

import 'package:effects_dart/effects_dart.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../common/failure_words.dart';

/// What a slice holds, shown beside what its last read failed with, and built again only when it
/// holds something else.
class SliceView<T extends Object> extends StatefulWidget {
  /// What [builder] makes of the slice that [slice] answers, under the refusal of its last read,
  /// which begins with [about] where one is given.
  const SliceView({
    super.key,
    required this.slice,
    required this.takes,
    required this.builder,
    this.about,
    this.tells = true,
  });

  /// Answers the slice, as the document hands it out when it is asked. It is asked again where the
  /// slice has closed and whatever listed it still shows it.
  final DocumentSlice<T> Function() slice;

  /// All that [builder] takes of a value: a value of which each is as it was builds nothing again.
  final List<Object?> Function(T value) takes;

  /// What is shown of the value.
  final Widget Function(BuildContext context, T value) builder;

  /// What the refusal is of, where the words of it do not say.
  final String? about;

  /// Whether the refusal is told here: one read feeds several slices, and is refused for all of them
  /// at once.
  final bool tells;

  @override
  State<SliceView<T>> createState() => _SliceViewState<T>();
}

class _SliceViewState<T extends Object> extends State<SliceView<T>> {
  late DocumentSlice<T> _slice;
  List<Object?>? _taken;
  CraftException? _failure;

  @override
  void initState() {
    super.initState();
    _listen();
  }

  @override
  void didUpdateWidget(SliceView<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    _listenAnew();
  }

  @override
  void dispose() {
    _leave();
    super.dispose();
  }

  void _listen() {
    _slice = widget.slice()..addListener(_heard);
    _slice.error.addListener(_heard);
    _note();
  }

  void _leave() {
    _slice.removeListener(_heard);
    _slice.error.removeListener(_heard);
  }

  void _listenAnew() {
    final DocumentSlice<T> before = _slice;
    if (identical(widget.slice(), before)) return _note();
    _leave();
    _listen();
  }

  void _note() {
    _taken = _takenNow;
    _failure = _slice.error.value;
  }

  List<Object?>? get _takenNow => switch (_slice.value) {
    final T value => widget.takes(value),
    null => null,
  };

  void _heard() {
    if (!_slice.isClosed &&
        identical(_slice.error.value, _failure) &&
        listEquals(_takenNow, _taken)) {
      return;
    }
    setState(_note);
  }

  @override
  Widget build(BuildContext context) {
    // Asked here and not as the slice closes: by the frame, whatever lists what is gone has taken
    // this off the screen, and asks for nothing of it.
    if (_slice.isClosed) _listenAnew();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        RefusalSlot(
          words: switch ((widget.tells ? _failure : null, widget.about)) {
            (null, _) => null,
            (final CraftException failure, null) => wordsOf(failure),
            (final CraftException failure, final String about) =>
              '$about: ${wordsOf(failure)}',
          },
        ),
        switch (_slice.value) {
          final T value => widget.builder(context, value),
          null when _failure == null => const Padding(
            padding: EdgeInsets.all(8),
            child: CircularProgressIndicator(),
          ),
          null => const SizedBox.shrink(),
        },
      ],
    );
  }
}

/// The refusal [words], in the place kept for it, which takes no room while there is none.
class RefusalSlot extends StatelessWidget {
  /// The slot saying [words], or empty where [words] is null.
  const RefusalSlot({super.key, required this.words});

  /// What was refused, in the words it was refused in, or null where nothing was.
  final String? words;

  @override
  Widget build(BuildContext context) => switch (words) {
    null => const SizedBox.shrink(),
    final String said => Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Text(
        said,
        style: TextStyle(color: Theme.of(context).colorScheme.error),
      ),
    ),
  };
}
