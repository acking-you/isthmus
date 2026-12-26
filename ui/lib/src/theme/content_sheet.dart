import 'package:isthmus_ui/src/theme/app_theme.dart';
import 'package:isthmus_ui/src/theme/metrics.dart';
import 'package:material_ui/material_ui.dart';

/// The opaque, rounded page content lives on, lifted off the [AppBackdrop].
/// [grouped] selects the grey ground that white cards sit on.
class ContentSheet extends StatelessWidget {
  const ContentSheet({super.key, required this.child, this.grouped = false});

  final Widget child;
  final bool grouped;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    const radius = BorderRadius.all(Radius.circular(kSheetRadius));
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: radius,
        boxShadow: sheetShadows(scheme),
      ),
      child: Material(
        color: sheetColor(scheme, grouped: grouped),
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          borderRadius: radius,
          side: BorderSide(color: sheetEdge(scheme)),
        ),
        child: child,
      ),
    );
  }
}
