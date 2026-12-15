import 'dart:math';

import 'package:arcane_launcher/theme/arcane_theme.dart';
import 'package:arcane_launcher/widget/controls.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

class MenuChoice<T> {
  const MenuChoice(this.value, this.label, {this.enabled = true, this.icon});
  final T value;
  final String label;
  final bool enabled;
  final IconData? icon;
}

/// An anchored desktop command list. Open above the invoking control if there
/// is more room there. The modal route handles outside click and Escape.
class ArcaneMenu<T> extends StatelessWidget {
  const ArcaneMenu({
    super.key,
    required this.choices,
    required this.onSelected,
    required this.child,
    this.selected,
    this.semanticLabel,
    this.width = 232,
    this.alignEnd = false,
    this.padding = const EdgeInsets.all(8),
    this.enabled = true,
    this.border,
    this.fill,
  });
  final List<MenuChoice<T>> choices;
  final T? selected;
  final ValueChanged<T> onSelected;
  final String? semanticLabel;
  final Widget child;
  final double width;
  final bool enabled, alignEnd;
  final Color? border, fill;
  final EdgeInsets padding;

  Future<void> _open(BuildContext context) async {
    final box = context.findRenderObject()! as RenderBox;
    final anchor = box.localToGlobal(Offset.zero) & box.size;
    final result = await showGeneralDialog<MenuChoice<T>>(
      context: context,
      barrierDismissible: true,
      barrierColor: ArcanePalette.transparent,
      barrierLabel: CupertinoLocalizations.of(context).modalBarrierDismissLabel,
      transitionDuration: feedbackTime(context),
      pageBuilder: (context, _, _) {
        final cs = Arcane.of(context).colorScheme;
        final size = MediaQuery.sizeOf(context);
        final top = anchor.top.clamp(12.0, size.height - 12);
        final bottom = anchor.bottom.clamp(top, size.height - 12);
        final below = size.height - bottom;
        final above = below < min(320, choices.length * 42 + 20) && top > below;
        final w = min(size.width - 24, width);
        final left = (alignEnd ? anchor.right - w : anchor.left)
            .clamp(12.0, max(12.0, size.width - w - 12))
            .toDouble();
        final first = choices.indexWhere(
          (item) => item.enabled && item.value == selected,
        );
        final initial = first < 0
            ? choices.indexWhere((item) => item.enabled)
            : first;
        return Stack(
          children: [
            Positioned(
              left: left,
              width: w,
              top: above ? null : bottom + 5,
              bottom: above ? size.height - top + 5 : null,
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxHeight: (max(above ? top : below, 40) - 18)
                      .clamp(20, 380)
                      .toDouble(),
                ),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    borderRadius: Arcane.panelRadius,
                    boxShadow: Arcane.shadow(cs),
                  ),
                  child: Container(
                    clipBehavior: Clip.antiAlias,
                    decoration: cs.plate(floating: true),
                    child: CallbackShortcuts(
                      bindings: {
                        const SingleActivator(
                          LogicalKeyboardKey.arrowDown,
                        ): () =>
                            FocusManager.instance.primaryFocus?.nextFocus(),
                        const SingleActivator(LogicalKeyboardKey.arrowUp): () =>
                            FocusManager.instance.primaryFocus?.previousFocus(),
                      },
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.all(6),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            for (final (i, item) in choices.indexed)
                              Pressable(
                                autofocus: i == initial,
                                selected: item.value == selected,
                                fill: item.value == selected
                                    ? Color.alphaBlend(
                                        cs.primary.withValues(alpha: .07),
                                        cs.surfaceContainerHigh,
                                      )
                                    : null,
                                onPressed: item.enabled
                                    ? () => Navigator.pop(context, item)
                                    : null,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 8,
                                ),
                                child: Row(
                                  children: [
                                    if (item.icon != null) ...[
                                      Icon(item.icon, size: 15),
                                      const SizedBox(width: 10),
                                    ],
                                    Expanded(
                                      child: Text(
                                        item.label,
                                        style: TextStyle(
                                          color: item.enabled
                                              ? cs.onSurface
                                              : cs.outline,
                                        ),
                                      ),
                                    ),
                                    if (item.value == selected)
                                      Icon(
                                        LucideIcons.check,
                                        size: 15,
                                        color: cs.primary,
                                      ),
                                  ],
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
    if (result != null && context.mounted) onSelected(result.value);
  }

  @override
  Widget build(BuildContext context) => Pressable(
    semanticLabel: semanticLabel,
    onPressed: enabled ? () => _open(context) : null,
    padding: padding,
    border: border,
    fill: fill,
    child: child,
  );
}

class ArcaneSelect<T> extends StatelessWidget {
  const ArcaneSelect({
    super.key,
    required this.value,
    required this.options,
    required this.onChanged,
    this.placeholder = '',
    this.prefix = '',
  });
  final T? value;
  final Map<T, String> options;
  final String placeholder, prefix;
  final ValueChanged<T> onChanged;
  @override
  Widget build(BuildContext context) {
    final cs = Arcane.of(context).colorScheme;
    return ArcaneMenu<T>(
      selected: value,
      choices: [
        for (final entry in options.entries) MenuChoice(entry.key, entry.value),
      ],
      onSelected: onChanged,
      border: Arcane.stroke(cs),
      fill: cs.field,
      padding: const EdgeInsets.symmetric(vertical: 9, horizontal: 12),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (prefix.isNotEmpty) ...[
            Text(prefix, style: Arcane.of(context).textTheme.bodySmall),
            const SizedBox(width: 8),
          ],
          Flexible(
            child: Text(
              options[value] ?? placeholder,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          const SizedBox(width: 14),
          const Icon(LucideIcons.chevronsUpDown, size: 14),
        ],
      ),
    );
  }
}
