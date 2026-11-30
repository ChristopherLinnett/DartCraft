import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'type_sheet.dart';
import 'value_box.dart';
import 'value_words.dart';

/// How far one logical pixel of a horizontal drag moves a number of the size of [value]: finer for
/// a number below 1, as an opacity as a fraction is, and coarser as it grows.
double scrubStep(double value) {
  final double size = value.abs();
  if (size < 1) return 0.01;
  if (size < 10) return 0.1;
  return 1;
}

/// What the finger that scrubs a number tells of: where it brought the number, that it was lifted,
/// that it was taken away before it was lifted, and that the number it is on is going away.
typedef Scrub = ({
  ValueChanged<double> to,
  VoidCallback end,
  VoidCallback cancel,
  VoidCallback drop,
});

/// One number a person changes by touch: dragged sideways it is scrubbed, and a tap opens a sheet
/// to type it in. A screen reader steps it up and down.
class NumberCell extends StatefulWidget {
  /// A cell that shows [value], which is [name]'s, and tells of what is done to it.
  const NumberCell({
    super.key,
    required this.name,
    required this.value,
    required this.onScrub,
    required this.onTyped,
    required this.onStepped,
    this.label,
  });

  /// What the number is of, as it is told to a person who hears it and as the sheet is called.
  final String name;

  /// The number to show.
  final double value;

  /// Begins a scrub, and answers what it is told to, or `null` when the number takes none now.
  final Scrub? Function() onScrub;

  /// The text typed, which is given as it is: whether it is a number is the engine's to say.
  final ValueChanged<String> onTyped;

  /// The number a step of a screen reader has brought it to.
  final ValueChanged<double> onStepped;

  /// What the cell shows before the number, as a vector's axis is, or `null` for a number alone.
  final String? label;

  @override
  State<NumberCell> createState() => _NumberCellState();
}

class _NumberCellState extends State<NumberCell> {
  Scrub? _scrub;
  double _scrubbed = 0;

  @override
  void dispose() {
    _scrub?.drop();
    super.dispose();
  }

  Future<void> _type() async {
    final String? typed = await askForText(
      context,
      title: widget.name,
      // The value itself, not the rounding the cell shows: what is given back is weighed against
      // the value, and a rounding would let the shown number set without being typed.
      text: widget.value.toString(),
      keyboardType: const TextInputType.numberWithOptions(
        decimal: true,
        signed: true,
      ),
    );
    if (typed != null && mounted) widget.onTyped(typed);
  }

  void _endScrub() {
    _scrub?.end();
    _scrub = null;
  }

  // A touch that is taken away ends the recognizer's drag as one that was lifted does, so it is
  // told of here, which is before that.
  void _cancelScrub(PointerCancelEvent _) {
    _scrub?.cancel();
    _scrub = null;
  }

  @override
  Widget build(BuildContext context) {
    final double step = scrubStep(widget.value);
    final double above = widget.value + step;
    final double below = widget.value - step;
    return MergeSemantics(
      child: Semantics(
        label: widget.name,
        value: shortNumber(widget.value),
        increasedValue: shortNumber(above),
        decreasedValue: shortNumber(below),
        onIncrease: () => widget.onStepped(above),
        onDecrease: () => widget.onStepped(below),
        child: Listener(
          onPointerCancel: _cancelScrub,
          child: GestureDetector(
            excludeFromSemantics: true,
            onHorizontalDragStart: (_) {
              _scrubbed = widget.value;
              _scrub = widget.onScrub();
            },
            onHorizontalDragUpdate: (DragUpdateDetails drag) {
              _scrubbed += drag.delta.dx * scrubStep(_scrubbed);
              _scrub?.to(_scrubbed);
            },
            onHorizontalDragEnd: (_) => _endScrub(),
            child: ValueBox(
              onTap: () => unawaited(_type()),
              child: ExcludeSemantics(
                child: Text(
                  '${widget.label == null ? '' : '${widget.label} '}'
                  '${shortNumber(widget.value)}',
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
