import 'dart:async';

import 'package:effects_dart/effects_dart.dart';
import 'package:material_ui/material_ui.dart';

import 'held_slice.dart';
import 'number_cell.dart';
import 'property_calls.dart';
import 'property_outline.dart';
import 'type_sheet.dart';
import 'value_box.dart';
import 'value_words.dart';

/// The names of a vector's parts, in the order the engine lists them, by the engine's word for the
/// property's type.
const Map<String, List<String>> _axes = <String, List<String>>{
  'vec2': <String>['x', 'y'],
  'vec3': <String>['x', 'y', 'z'],
  'color': <String>['r', 'g', 'b', 'a'],
};

/// What a text typed for a number is given to the engine as: the number it is, and the text itself
/// when it is none that JSON has, for the engine to refuse in its own words.
Object numberOrText(String typed) {
  final double? number = double.tryParse(typed);
  return number != null && number.isFinite ? number : typed;
}

/// What changes one property's value, by the property's type: numbers that are dragged or typed, a
/// switch, a menu of its choices or of the composition's layers, a text, and for a type the editor
/// has no control for, a path or a gradient or a menu whose choices the engine does not list, the
/// value as the engine holds it.
class ValueEditor extends StatelessWidget {
  /// The editor of [value], which [node] says the type of, and which [calls] changes.
  const ValueEditor({
    super.key,
    required this.node,
    required this.value,
    required this.calls,
  });

  /// The property, as the layer's outline lists it.
  final OutlineNode node;

  /// The value to show: what a drag asks for while there is one, and otherwise the property's.
  final Object? value;

  /// What changes the value.
  final PropertyCalls calls;

  @override
  Widget build(BuildContext context) => switch ((node.type, value)) {
    ('scalar', final num number) => _numberCell(
      calls,
      name: node.name,
      value: number.toDouble(),
      from: number,
      whole: (Object typed) => typed,
    ),
    (final String type, final List<Object?> parts)
        when _axes.containsKey(type) && parts.every((Object? p) => p is num) =>
      _Vector(
        name: node.name,
        axes: _axes[type]!,
        parts: <double>[
          for (final Object? part in parts) (part! as num).toDouble(),
        ],
        calls: calls,
        swatch: type == 'color',
      ),
    ('bool', final bool on) => Align(
      alignment: Alignment.centerLeft,
      child: MergeSemantics(
        child: Semantics(
          label: node.name,
          child: Switch(value: on, onChanged: calls.set),
        ),
      ),
    ),
    ('enum', final Object? choice) when node.options.isNotEmpty => _Menu(
      name: node.name,
      value: choice,
      choices: node.options,
      calls: calls,
    ),
    ('layer', final num? layer) => _LayerMenu(
      name: node.name,
      layer: layer?.toInt(),
      calls: calls,
    ),
    // A text layer's own text, which may hold several lines, and a text an effect takes.
    ('text' || 'string', final String text) => _Text(
      name: node.name,
      text: text,
      lines: node.type == 'text' || text.contains('\n'),
      calls: calls,
    ),
    _ => Text(valueWords(value), maxLines: 2, overflow: TextOverflow.ellipsis),
  };
}

/// The cell of one number that the property [calls] changes is made of. A number is given to the
/// engine as what [whole] makes of it, the property's whole value, and [from] is the one it holds.
NumberCell _numberCell(
  PropertyCalls calls, {
  required String name,
  required double value,
  required Object from,
  required Object Function(Object number) whole,
  String? label,
}) => NumberCell(
  name: name,
  label: label,
  value: value,
  onScrub: () {
    final PropertyDrag<Object>? drag = calls.beginDrag(from);
    return drag == null
        ? null
        : (
            to: (double number) => drag.update(whole(number)),
            end: drag.end,
            cancel: drag.cancel,
            drop: drag.drop,
          );
  },
  onTyped: (String typed) => calls.set(whole(numberOrText(typed))),
  onStepped: (double number) => calls.set(whole(number)),
);

/// The parts of a vector or a colour, each a number of its own. A drag or typing of one part sets
/// the whole vector, with the others as they are.
class _Vector extends StatelessWidget {
  const _Vector({
    required this.name,
    required this.axes,
    required this.parts,
    required this.calls,
    required this.swatch,
  });

  final String name;
  final List<String> axes;
  final List<double> parts;
  final PropertyCalls calls;
  final bool swatch;

  @override
  Widget build(BuildContext context) => Row(
    children: <Widget>[
      if (swatch)
        Container(
          width: 24,
          height: 24,
          margin: const EdgeInsets.only(right: 8),
          color: Color.from(
            alpha: parts.length > 3 ? parts[3].clamp(0, 1) : 1,
            red: parts[0].clamp(0, 1),
            green: parts[1].clamp(0, 1),
            blue: parts[2].clamp(0, 1),
          ),
        ),
      for (int at = 0; at < parts.length; at++)
        Expanded(
          child: Padding(
            padding: const EdgeInsets.only(right: 4),
            child: _numberCell(
              calls,
              name: axes.length > at ? '$name ${axes[at]}' : name,
              label: axes.length > at ? axes[at] : null,
              value: parts[at],
              from: parts,
              whole: (Object part) => <Object>[
                for (int i = 0; i < parts.length; i++)
                  i == at ? part : parts[i],
              ],
            ),
          ),
        ),
    ],
  );
}

/// A menu of [choices], which shows none when what the property holds is none of them.
class _Menu extends StatelessWidget {
  const _Menu({
    required this.name,
    required this.value,
    required this.choices,
    required this.calls,
  });

  final String name;
  final Object? value;
  final List<PropertyOption> choices;
  final PropertyCalls calls;

  @override
  Widget build(BuildContext context) => MergeSemantics(
    child: Semantics(
      label: name,
      child: DropdownButton<PropertyOption>(
        isExpanded: true,
        value: choices
            .where((PropertyOption choice) => choice.value == value)
            .firstOrNull,
        items: <DropdownMenuItem<PropertyOption>>[
          for (final PropertyOption choice in choices)
            DropdownMenuItem<PropertyOption>(
              value: choice,
              child: Text(choice.label, overflow: TextOverflow.ellipsis),
            ),
        ],
        onChanged: (PropertyOption? picked) {
          if (picked != null) unawaited(calls.set(picked.value));
        },
      ),
    ),
  );
}

/// The layer a property names, or none, picked among the layers of its composition.
class _LayerMenu extends StatefulWidget {
  const _LayerMenu({
    required this.name,
    required this.layer,
    required this.calls,
  });

  final String name;
  final int? layer;
  final PropertyCalls calls;

  @override
  State<_LayerMenu> createState() => _LayerMenuState();
}

class _LayerMenuState extends State<_LayerMenu> {
  late final HeldSlice<CompositionLayers> _layers =
      HeldSlice<CompositionLayers>(
        () => widget.calls.inspector.document
            .composition(widget.calls.composition)
            .layers,
      );

  @override
  void dispose() {
    _layers.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      ValueListenableBuilder<CompositionLayers?>(
        valueListenable: _layers,
        builder: (BuildContext context, CompositionLayers? held, Widget? _) {
          final List<LayerState> layers = held?.layers ?? <LayerState>[];
          final int? named = widget.layer;
          return _Menu(
            name: widget.name,
            value: named,
            choices: <PropertyOption>[
              const PropertyOption(value: null, label: 'None'),
              for (final LayerState layer in layers)
                PropertyOption(value: layer.id, label: layer.name),
              // One the composition does not list is what the property holds all the same.
              if (named != null &&
                  !layers.any((LayerState layer) => layer.id == named))
                PropertyOption(value: named, label: 'Layer $named'),
            ],
            calls: widget.calls,
          );
        },
      );
}

/// A text property: a box that a tap opens a sheet over, to type the text in.
class _Text extends StatelessWidget {
  const _Text({
    required this.name,
    required this.text,
    required this.lines,
    required this.calls,
  });

  final String name;
  final String text;
  final bool lines;
  final PropertyCalls calls;

  Future<void> _type(BuildContext context) async {
    final String? typed = await askForText(
      context,
      title: name,
      text: text,
      lines: lines,
    );
    if (typed != null && context.mounted) unawaited(calls.set(typed));
  }

  @override
  Widget build(BuildContext context) => MergeSemantics(
    child: Semantics(
      label: name,
      child: ValueBox(
        onTap: () => unawaited(_type(context)),
        child: Text(text, maxLines: 3, overflow: TextOverflow.ellipsis),
      ),
    ),
  );
}
