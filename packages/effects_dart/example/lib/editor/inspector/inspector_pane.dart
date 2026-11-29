import 'package:effects_dart/effects_dart.dart';
import 'package:material_ui/material_ui.dart';

import '../common/project_session.dart';
import 'layer_inspector.dart';
import 'layer_scope.dart';
import 'property_calls.dart';

/// The properties of the layers that are selected in the open project's active composition.
class InspectorPane extends StatefulWidget {
  /// The inspector of the project of [session].
  const InspectorPane({super.key, required this.session});

  /// The open project.
  final ProjectSession session;

  @override
  State<InspectorPane> createState() => _InspectorPaneState();
}

class _InspectorPaneState extends State<InspectorPane> {
  late final InspectorController _inspector = InspectorController(
    widget.session.document,
  );

  final OneDrag _drag = OneDrag();

  @override
  void dispose() {
    _inspector.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      ValueListenableBuilder<InspectedLayers?>(
        valueListenable: _inspector.selected,
        builder: (BuildContext context, InspectedLayers? shown, Widget? _) {
          // No composition is active, or none has been read yet: either way there is no layer
          // selected, and a spinner here would never rest where no composition ever opens.
          if (shown == null || shown.layers.isEmpty) {
            return const Center(
              child: Text('Select a layer to see its properties'),
            );
          }
          return ListView(
            children: <Widget>[
              for (final int layer in shown.layers)
                LayerInspector(
                  key: ValueKey<(int, int)>((shown.composition, layer)),
                  scope: LayerScope(
                    inspector: _inspector,
                    drag: _drag,
                    composition: shown.composition,
                    layer: layer,
                  ),
                ),
            ],
          );
        },
      );
}
