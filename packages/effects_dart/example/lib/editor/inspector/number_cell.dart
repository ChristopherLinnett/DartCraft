import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../common/edit_turn.dart';
import 'finger_drag.dart';
import 'property_calls.dart';
import 'type_sheet.dart';
import 'value_box.dart';
import 'value_words.dart';
import '../common/when_free.dart';

/// How far one logical pixel of a horizontal drag moves a number of the size of [value]: finer for
/// a number below 1, as an opacity as a fraction is, and coarser as it grows.
double scrubStep(double value) {
  final double size = value.abs();
  if (size < 1) return 0.01;
  if (size < 10) return 0.1;
  return 1;
}

/// What a text typed for a number is given to the engine as: the number it is, and the text itself
/// when it is none that JSON has, for the engine to refuse in its own words.
Object numberOrText(String typed) {
  final double? number = double.tryParse(typed);
  return number != null && number.isFinite ? number : typed;
}

/// One number a person changes by touch: dragged sideways it is scrubbed, and a tap opens a sheet
/// to type it in. A screen reader steps it up and down.
class NumberCell extends StatefulWidget {
  /// A cell that shows [value], a number that the property [calls] changes is made of. A number is
  /// given to the engine as what [whole] makes of it, the property's whole value, and [from] is the
  /// one it holds.
  const NumberCell({
    super.key,
    required this.calls,
    required this.name,
    required this.value,
    required this.from,
    required this.whole,
    this.label,
  });

  /// What changes the property.
  final PropertyCalls calls;

  /// What the number is of, as it is told to a person who hears it and as the sheet is called.
  final String name;

  /// The number to show.
  final double value;

  /// The property's value, which the number is of.
  final Object from;

  /// The property's value with the number that is given in place of this one. A text that is no
  /// number is given as it is: whether it is one is the engine's to say.
  final Object Function(Object number) whole;

  /// What the cell shows before the number, as a vector's axis is, or `null` for a number alone.
  final String? label;

  @override
  State<NumberCell> createState() => _NumberCellState();
}

class _NumberCellState extends State<NumberCell> {
  PropertyDrag<Object>? _drag;
  double _scrubbed = 0;

  PropertyDrag<Object>? _begin(EditHold hold) {
    _scrubbed = widget.value;
    return _drag = widget.calls.beginDrag(widget.from, hold);
  }

  void _move(double by) {
    _scrubbed += by * scrubStep(_scrubbed);
    _drag?.update(widget.whole(_scrubbed));
  }

  Future<String?> _set(Object number) => widget.calls.set(widget.whole(number));

  Future<void> _type() => askForText(
    context,
    title: widget.name,
    // The value itself, not the rounding the cell shows: what is given back is weighed against
    // the value, and a rounding would let the shown number set without being typed.
    text: widget.value.toString(),
    edits: widget.calls.scope.edits,
    give: (String typed) => _set(numberOrText(typed)),
    keyboardType: const TextInputType.numberWithOptions(
      decimal: true,
      signed: true,
    ),
  );

  @override
  Widget build(BuildContext context) {
    final double step = scrubStep(widget.value);
    final double above = widget.value + step;
    final double below = widget.value - step;
    return MergeSemantics(
      child: WhenFree(
        edits: widget.calls.scope.edits,
        read: widget.calls.read,
        builder: (BuildContext context, bool mayPress, Widget? cell) =>
            Semantics(
              label: widget.name,
              value: shortNumber(widget.value),
              increasedValue: shortNumber(above),
              decreasedValue: shortNumber(below),
              onIncrease: mayPress ? () => unawaited(_set(above)) : null,
              onDecrease: mayPress ? () => unawaited(_set(below)) : null,
              child: cell,
            ),
        child: FingerDrag(
          edits: widget.calls.scope.edits,
          begin: _begin,
          moved: _move,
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
    );
  }
}
