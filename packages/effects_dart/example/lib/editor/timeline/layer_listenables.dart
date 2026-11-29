import 'package:effects_dart/effects_dart.dart';
import 'package:flutter/foundation.dart';

/// What [_of] reads in what a slice holds, which tells its listeners when that changes and not
/// whenever the slice does: what is built from it is not built again by what it does not show.
class Derived<S extends Object, T> extends ValueNotifier<T> {
  /// What [_of] reads in [_slice], which this listens to until [dispose].
  Derived(this._slice, this._of) : super(_of(_slice.value)) {
    _slice.addListener(read);
  }

  final DocumentSlice<S> _slice;
  final T Function(S? held) _of;

  /// What the slice holds now, as this reads it.
  @protected
  T get held => _of(_slice.value);

  /// Takes what the slice holds, as it is told of it.
  @protected
  void read() => value = held;

  @override
  void dispose() {
    _slice.removeListener(read);
    super.dispose();
  }
}

/// The ids of a composition's layers from the top one down, or the order a row was dropped in
/// while the engine has not answered the drop yet.
final class LayerOrder extends Derived<CompositionLayers, List<int>> {
  /// The order of the layers [layers] holds, which this listens to until [dispose].
  LayerOrder(DocumentSlice<CompositionLayers> layers) : super(layers, _idsOf);

  static List<int> _idsOf(CompositionLayers? layers) => <int>[
    for (final LayerState layer in layers?.layers ?? const <LayerState>[])
      layer.id,
  ];

  /// The order that stands for the engine's, while a drop is not answered.
  List<int>? _dropped;

  /// Shows [ids], the same layers in another order, until [follow].
  void show(List<int> ids) {
    _dropped = ids;
    value = ids;
  }

  /// Shows the engine's order from here on, unless another drop than [dropped] is shown.
  void follow(List<int> dropped) {
    if (!identical(dropped, _dropped)) return;
    _dropped = null;
    read();
  }

  @override
  void read() {
    final List<int> ids = held;
    // A layer that is gone, or new, is no matter of the drop's, and its row comes and goes at once.
    if (_dropped case final List<int> dropped
        when setEquals(dropped.toSet(), ids.toSet())) {
      return;
    }
    _dropped = null;
    if (!listEquals(ids, value)) value = ids;
  }
}
