import 'package:material_ui/material_ui.dart';

/// The box a value stands in that is tapped to be changed, tall enough for a finger.
class ValueBox extends StatelessWidget {
  /// A box that shows [child] and calls [onTap].
  const ValueBox({super.key, required this.onTap, required this.child});

  /// What a tap does.
  final VoidCallback onTap;

  /// What the box shows.
  final Widget child;

  @override
  Widget build(BuildContext context) => Material(
    color: Theme.of(context).colorScheme.surfaceContainerHighest,
    borderRadius: BorderRadius.circular(6),
    clipBehavior: Clip.antiAlias,
    child: InkWell(
      onTap: onTap,
      child: ConstrainedBox(
        constraints: const BoxConstraints(
          minHeight: kMinInteractiveDimension,
          minWidth: kMinInteractiveDimension,
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: Align(
            alignment: Alignment.centerLeft,
            heightFactor: 1,
            child: child,
          ),
        ),
      ),
    ),
  );
}
