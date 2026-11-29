import 'package:material_ui/material_ui.dart';

/// What a pane shows until the part of the editor that fills it is built: its name and what will
/// come, so the layout can be seen whole.
class PanePlaceholder extends StatelessWidget {
  /// A placeholder for the pane called [title], which will hold [coming].
  const PanePlaceholder({super.key, required this.title, required this.coming});

  /// The pane's name.
  final String title;

  /// What the pane will hold.
  final String coming;

  @override
  Widget build(BuildContext context) => Center(
    child: SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Text(title, style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 4),
          Text(coming, textAlign: TextAlign.center),
        ],
      ),
    ),
  );
}
