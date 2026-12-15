import 'package:arcane_launcher/theme/arcane_theme.dart';
import 'package:arcane_launcher/widget/controls.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

/// Common title position for every destination in the landscape.
class PageHeading extends StatelessWidget {
  const PageHeading(this.title, {super.key});
  final String title;

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    return Padding(
      padding: EdgeInsets.only(
        bottom: size.height < 640 || size.width < 800 ? 12 : 26,
      ),
      child: Semantics(
        header: true,
        child: Text(title, style: Arcane.pageTitle(size)),
      ),
    );
  }
}

/// Section navigation sits on the painted scene in both appearances.
class SceneOption extends StatelessWidget {
  const SceneOption({
    super.key,
    required this.child,
    required this.onTap,
    this.selected,
  });
  final Widget child;
  final bool? selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final active = selected == true;
    return Padding(
      padding: const EdgeInsets.only(bottom: 5),
      child: Pressable(
        onPressed: onTap,
        selected: selected,
        fill: active ? const Color(0xdc142740) : const Color(0x33071020),
        border: active ? const Color(0x88ffd590) : null,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: IconTheme.merge(
          data: IconThemeData(
            color: active ? Arcane.gold : const Color(0xffc1d1e2),
            size: 18,
          ),
          child: DefaultTextStyle(
            style: Arcane.of(context).textTheme.titleMedium
                .copyWith(color: active ? Arcane.gold : Arcane.imageInk),
            child: child,
          ),
        ),
      ),
    );
  }
}

class SectionTitle extends StatelessWidget {
  const SectionTitle(this.label, {super.key, this.action});
  final String label;
  final Widget? action;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Expanded(
        child: Text(label, style: Arcane.of(context).textTheme.titleLarge),
      ),
      if (action != null) action!,
    ],
  );
}

/// The same alignment for labels, paths and identifiers in inspectors.
class DetailRow extends StatelessWidget {
  const DetailRow(
    this.label,
    this.value, {
    super.key,
    this.icon,
    this.mono = false,
  });
  final String label, value;
  final IconData? icon;
  final bool mono;

  @override
  Widget build(BuildContext context) {
    final theme = Arcane.of(context);
    final title = Row(
      children: [
        if (icon != null) ...[
          Icon(icon, size: 16, color: theme.colorScheme.onSurfaceVariant),
          const SizedBox(width: 10),
        ],
        Flexible(child: Text(label, style: theme.textTheme.bodySmall)),
      ],
    );
    final content = CopyText(
      value,
      style: mono ? Arcane.code : theme.textTheme.bodyMedium,
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: LayoutBuilder(
        builder: (context, box) {
          final scale = MediaQuery.textScalerOf(context).scale(1);
          if (box.maxWidth < 460 * scale) {
            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [title, const SizedBox(height: 4), content],
            );
          }
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(width: scale * 124, child: title),
              const SizedBox(width: 12),
              Expanded(child: content),
            ],
          );
        },
      ),
    );
  }
}

class EmptyState extends StatelessWidget {
  const EmptyState(
    this.icon,
    this.title, {
    super.key,
    this.message,
    this.action,
  });
  final IconData icon;
  final String title;
  final String? message;
  final Widget? action;
  @override
  Widget build(BuildContext context) {
    final theme = Arcane.of(context);
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 26, color: theme.colorScheme.brass),
            const SizedBox(height: 10),
            Text(
              title,
              textAlign: TextAlign.center,
              style: theme.textTheme.titleLarge,
            ),
            if (message != null) ...[
              const SizedBox(height: 6),
              Text(
                message!,
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall,
              ),
            ],
            if (action != null) ...[const SizedBox(height: 6), action!],
          ],
        ),
      ),
    );
  }
}

class Notice extends StatelessWidget {
  const Notice(this.message, {super.key, this.error = false});
  final String message;
  final bool error;
  @override
  Widget build(BuildContext context) {
    final cs = Arcane.of(context).colorScheme;
    final color = error ? cs.error : Arcane.caution(cs);
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Color.alphaBlend(
          color.withValues(alpha: .08),
          cs.surfaceContainerLow,
        ),
        border: Border.all(color: color.withValues(alpha: .32)),
        borderRadius: Arcane.controlRadius,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: Icon(LucideIcons.circleAlert, size: 17, color: color),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: CopyText(message, style: TextStyle(color: color)),
          ),
        ],
      ),
    );
  }
}
