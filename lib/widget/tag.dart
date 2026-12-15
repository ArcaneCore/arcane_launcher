import 'package:arcane_launcher/theme/arcane_theme.dart';

class ArcaneTag extends StatelessWidget {
  const ArcaneTag({super.key, required this.label, this.color, this.icon});
  final String label;
  final Color? color;
  final IconData? icon;
  @override
  Widget build(BuildContext context) {
    final theme = Arcane.of(context);
    final ink = color ?? theme.colorScheme.onSurfaceVariant;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: ink.withValues(alpha: .07),
        border: Border.all(color: ink.withValues(alpha: .19)),
        borderRadius: BorderRadius.circular(Arcane.radiusTag),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[
              Icon(icon, size: 14, color: ink),
              const SizedBox(width: 6),
            ],
            Flexible(
              child: Text(
                label,
                style: theme.textTheme.labelMedium.copyWith(color: ink),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
