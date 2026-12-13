import 'package:arcane_launcher/theme/arcane_theme.dart';

/// Group related content on a single, clipped surface.
class ArcaneCard extends StatelessWidget {
  const ArcaneCard({
    super.key,
    this.margin,
    this.padding = const EdgeInsets.all(18),
    this.width,
    required this.child,
  });

  final EdgeInsetsGeometry? margin;
  final EdgeInsetsGeometry padding;
  final double? width;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final cs = Arcane.of(context).colorScheme;
    return Padding(
      padding: margin ?? EdgeInsets.zero,
      child: SizedBox(
        width: width,
        child: Container(
          decoration: BoxDecoration(
            color: cs.surface,
            border: Border.all(color: cs.outlineVariant),
            borderRadius: Arcane.panelRadius,
          ),
          clipBehavior: Clip.antiAlias,
          child: Padding(padding: padding, child: child),
        ),
      ),
    );
  }
}
