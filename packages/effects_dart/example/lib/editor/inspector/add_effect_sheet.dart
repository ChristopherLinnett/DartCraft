import 'dart:async';

import 'package:effects_dart/effects_dart.dart';
import 'package:material_ui/material_ui.dart';

import '../common/edit_turn.dart';
import 'close_sheet.dart';
import 'refusal.dart';
import 'said.dart';
import '../common/when_free.dart';

/// One effect the engine can apply, as its registry lists it.
typedef EffectChoice = ({String id, String name, String category});

/// The effects [reply], the engine's list of its registry, holds. An entry that has no id and no
/// name is not an effect to offer, and is left out.
List<EffectChoice> effectChoicesIn(Object? reply) => <EffectChoice>[
  if (reply is List<Object?>)
    for (final Object? entry in reply)
      if (entry case {
        'id': final String id,
        'name': final String name,
        'category': final String category,
      })
        (id: id, name: name, category: category),
];

/// A sheet that lists the engine's effects, narrowed as a name is typed, and adds the one that is
/// tapped.
class AddEffectSheet extends StatefulWidget {
  /// A sheet over [engine]'s effects that adds one by calling [add] with its id.
  const AddEffectSheet({
    super.key,
    required this.engine,
    required this.edits,
    required this.add,
  });

  /// The engine whose registry is listed.
  final EffectsEngine engine;

  /// The turn to change the project.
  final EditTurn edits;

  /// Adds the effect with the given id to the layer, and answers what there is to say of it, or
  /// `null` when it was added.
  final Future<String?> Function(String effect) add;

  @override
  State<AddEffectSheet> createState() => _AddEffectSheetState();
}

class _AddEffectSheetState extends State<AddEffectSheet> {
  List<EffectChoice>? _choices;
  String? _refusal;
  int _asked = 0;
  bool _adding = false;

  @override
  void initState() {
    super.initState();
    unawaited(_list(''));
  }

  Future<void> _list(String filter) async {
    final int mine = ++_asked;
    List<EffectChoice>? choices;
    final String? refused = await refusalOf(() async {
      choices = effectChoicesIn(
        await widget.engine.effect.list(filter: filter.isEmpty ? null : filter),
      );
    });
    // Only the latest question is answered to: a slower earlier one must not replace it.
    if (!mounted || mine != _asked) return;
    setState(() {
      _choices = choices ?? _choices;
      _refusal = refused;
    });
  }

  Future<void> _add(EffectChoice choice) async {
    // A second tap, before the sheet has gone, is not a second effect.
    if (_adding) return;
    _adding = true;
    final ScaffoldMessengerState? messenger = ScaffoldMessenger.maybeOf(
      context,
    );
    final String? refused = await widget.add(choice.id);
    _adding = refused == null;
    if (refused == null) {
      if (mounted) closeSheet(context);
    } else if (mounted && sheetIsOpen(context)) {
      setState(() => _refusal = refused);
    } else {
      // A sheet that was dismissed meanwhile says nothing to anyone.
      sayBelow(messenger, refused);
    }
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
    child: SizedBox(
      height: 420,
      child: Column(
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.all(12),
            child: TextField(
              decoration: const InputDecoration(
                labelText: 'Search effects',
                prefixIcon: Icon(Icons.search),
                border: OutlineInputBorder(),
              ),
              onChanged: (String text) => unawaited(_list(text)),
            ),
          ),
          if (_refusal case final String words)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Said(words),
            ),
          Expanded(
            child: switch (_choices) {
              null when _refusal == null => const Center(
                child: CircularProgressIndicator(),
              ),
              null => const SizedBox.shrink(),
              final List<EffectChoice> none when none.isEmpty => const Center(
                child: Text('No effect matches'),
              ),
              final List<EffectChoice> choices => ListView(
                children: <Widget>[
                  for (final EffectChoice choice in choices)
                    WhenFree(
                      edits: widget.edits,
                      builder:
                          (BuildContext context, bool mayPress, Widget? _) =>
                              ListTile(
                                title: Text(choice.name),
                                subtitle: Text(choice.category),
                                enabled: mayPress,
                                onTap: () => unawaited(_add(choice)),
                              ),
                    ),
                ],
              ),
            },
          ),
        ],
      ),
    ),
  );
}
