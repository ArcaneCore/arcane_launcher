import 'package:arcane_launcher/theme/arcane_theme.dart';
import 'package:arcane_launcher/widget/controls.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

class ArcaneSwitch extends StatelessWidget {
  const ArcaneSwitch({
    super.key,
    required this.value,
    required this.onChanged,
    this.title,
    this.subtitle,
    this.checkbox = false,
  });
  final bool value;
  final ValueChanged<bool>? onChanged;
  final Widget? title, subtitle;
  final bool checkbox;
  @override
  Widget build(BuildContext context) {
    final theme = Arcane.of(context);
    final cs = theme.colorScheme;
    final fill = value ? cs.primary : cs.field;
    final control = AnimatedContainer(
      duration: feedbackTime(context),
      width: checkbox ? 18 : 38,
      height: checkbox ? 18 : 22,
      padding: EdgeInsets.all(checkbox ? 0 : 2),
      decoration: BoxDecoration(
        color: onChanged == null ? cs.surfaceContainerLow : fill,
        borderRadius: BorderRadius.circular(checkbox ? 4 : 12),
        border: Border.all(
          color: onChanged == null
              ? cs.outlineVariant
              : !value
              ? cs.outline
              : fill,
        ),
      ),
      child: checkbox
          ? value
                ? Icon(
                    LucideIcons.check,
                    size: 14,
                    color: onChanged == null ? cs.outline : cs.onPrimary,
                  )
                : null
          : AnimatedAlign(
              duration: feedbackTime(context),
              curve: Curves.easeOutCubic,
              alignment: value ? Alignment.centerRight : Alignment.centerLeft,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: onChanged == null
                      ? cs.outline
                      : value
                      ? cs.onPrimary
                      : cs.onSurfaceVariant,
                ),
                child: const SizedBox.square(dimension: 16),
              ),
            ),
    );
    return MergeSemantics(
      child: Pressable(
        onPressed: onChanged == null ? null : () => onChanged!(!value),
        toggled: checkbox ? null : value,
        checked: checkbox ? value : null,
        padding: EdgeInsets.fromLTRB(title != null ? 2 : 5, 6, 5, 6),
        child: Row(
          mainAxisSize: title == null ? MainAxisSize.min : MainAxisSize.max,
          children: [
            if (checkbox) ...[control, const SizedBox(width: 10)],
            if (title != null)
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    DefaultTextStyle(
                      style: theme.textTheme.bodyMedium,
                      child: title!,
                    ),
                    if (subtitle != null)
                      DefaultTextStyle(
                        style: theme.textTheme.bodySmall,
                        child: subtitle!,
                      ),
                  ],
                ),
              ),
            if (!checkbox) control,
          ],
        ),
      ),
    );
  }
}
