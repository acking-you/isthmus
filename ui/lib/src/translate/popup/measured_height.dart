import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

/// Reports its child's height whenever a layout changes it.
class MeasuredHeight extends SingleChildRenderObjectWidget {
  const MeasuredHeight({super.key, required this.onHeight, super.child});

  final ValueChanged<double> onHeight;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      RenderMeasuredHeight(onHeight);

  @override
  void updateRenderObject(
    BuildContext context,
    RenderMeasuredHeight renderObject,
  ) => renderObject.onHeight = onHeight;
}

/// The render object behind [MeasuredHeight]. It reports a height only when
/// it differs from the last one.
class RenderMeasuredHeight extends RenderProxyBox {
  RenderMeasuredHeight(this.onHeight);

  ValueChanged<double> onHeight;
  double? _last;

  @override
  void performLayout() {
    super.performLayout();
    if (size.height == _last) return;
    _last = size.height;
    onHeight(size.height);
  }
}
