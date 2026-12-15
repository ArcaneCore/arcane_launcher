import 'package:arcane_launcher/theme/arcane_theme.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

Duration feedbackTime(BuildContext context) =>
    MediaQuery.disableAnimationsOf(context)
    ? Duration.zero
    : const Duration(milliseconds: 120);

/// Pointer, keyboard, and accessibility activation share the same action.
/// The focus outline is painted inside the hit box, including in clipped lists.
class Pressable extends StatefulWidget {
  const Pressable({
    super.key,
    required this.onPressed,
    required this.child,
    this.fill,
    this.border,
    this.radius = Arcane.controlRadius,
    this.padding = EdgeInsets.zero,
    this.autofocus = false,
    this.selected,
    this.tooltip,
    this.toggled,
    this.checked,
    this.minHeight = 34,
  });
  final VoidCallback? onPressed;
  final Widget child;
  final Color? fill, border;
  final BorderRadius radius;
  final EdgeInsetsGeometry padding;
  final bool autofocus;
  final bool? selected, toggled, checked;
  final String? tooltip;
  final double minHeight;
  @override
  State<Pressable> createState() => _PressableState();
}

class _PressableState extends State<Pressable> {
  bool hover = false, pressed = false, focus = false;
  @override
  Widget build(BuildContext context) {
    final cs = Arcane.of(context).colorScheme;
    final enabled = widget.onPressed != null;
    final base = widget.fill ?? ArcanePalette.transparent;
    final focusInk = base == Arcane.gold
        ? Arcane.onGold
        : base == cs.error
        ? cs.onError
        : cs.primary;
    final overlay = (base == Arcane.gold ? Arcane.onGold : cs.onSurface)
        .withValues(
          alpha: !enabled
              ? 0
              : pressed
              ? .14
              : hover
              ? .065
              : 0,
        );
    final interactive = Semantics(
      button: widget.checked == null && widget.toggled == null,
      selected: widget.selected,
      checked: widget.checked,
      toggled: widget.toggled,
      enabled: enabled,
      onTap: widget.onPressed,
      child: FocusableActionDetector(
        enabled: enabled,
        autofocus: widget.autofocus,
        mouseCursor: enabled
            ? SystemMouseCursors.click
            : SystemMouseCursors.basic,
        onShowHoverHighlight: (v) => setState(() => hover = v),
        onShowFocusHighlight: (v) => setState(() => focus = v),
        onFocusChange: (v) {
          if (v) {
            final bounds = context.findRenderObject();
            if (bounds is RenderBox && bounds.hasSize) {
              Scrollable.ensureVisible(
                context,
                alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
              );
              Scrollable.ensureVisible(
                context,
                alignmentPolicy:
                    ScrollPositionAlignmentPolicy.keepVisibleAtStart,
              );
            }
          }
        },
        shortcuts: const {
          SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(),
          SingleActivator(LogicalKeyboardKey.space): ActivateIntent(),
          SingleActivator(LogicalKeyboardKey.numpadEnter): ActivateIntent(),
        },
        actions: {
          ActivateIntent: CallbackAction<ActivateIntent>(
            onInvoke: (_) {
              widget.onPressed?.call();
              return null;
            },
          ),
        },
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          excludeFromSemantics: true,
          onTap: widget.onPressed,
          onTapDown: enabled ? (_) => setState(() => pressed = true) : null,
          onTapCancel: () => setState(() => pressed = false),
          onTapUp: (_) => setState(() => pressed = false),
          child: AnimatedContainer(
            duration: pressed ? Duration.zero : feedbackTime(context),
            curve: Curves.easeOut,
            constraints: BoxConstraints(minHeight: widget.minHeight),
            padding: widget.padding,
            decoration: BoxDecoration(
              borderRadius: widget.radius,
              color: Color.alphaBlend(overlay, base),
              border: Border.all(
                color: widget.border ?? ArcanePalette.transparent,
              ),
            ),
            foregroundDecoration: BoxDecoration(
              borderRadius: widget.radius,
              border: Border.all(
                width: 2,
                color: enabled && focus ? focusInk : ArcanePalette.transparent,
              ),
            ),
            child: Align(widthFactor: 1, heightFactor: 1, child: widget.child),
          ),
        ),
      ),
    );
    return widget.tooltip == null
        ? interactive
        : ArcaneHint(message: widget.tooltip!, child: interactive);
  }
}

enum ButtonTone { primary, secondary, quiet, danger }

class ArcaneButton extends StatelessWidget {
  const ArcaneButton({
    super.key,
    required this.onPressed,
    required this.child,
    this.icon,
    this.autofocus = false,
    this.tone = ButtonTone.secondary,
    this.tooltip,
  });
  final VoidCallback? onPressed;
  final Widget child;
  final Widget? icon;
  final bool autofocus;
  final ButtonTone tone;
  final String? tooltip;
  @override
  Widget build(BuildContext context) {
    final theme = Arcane.of(context);
    final cs = theme.colorScheme;
    final quiet = tone == ButtonTone.quiet;
    final (fill, ink) = switch (tone) {
      ButtonTone.primary => (Arcane.gold, Arcane.onGold),
      ButtonTone.danger => (cs.error, cs.onError),
      ButtonTone.secondary => (cs.surfaceContainerLow, cs.onSurface),
      ButtonTone.quiet => (ArcanePalette.transparent, cs.primary),
    };
    final fg = onPressed == null
        ? cs.onSurfaceVariant.withValues(alpha: .65)
        : ink;
    return Pressable(
      onPressed: onPressed,
      autofocus: autofocus,
      tooltip: tooltip,
      fill: onPressed == null && !quiet ? cs.surfaceContainerHigh : fill,
      minHeight: quiet ? 34 : 39,
      border: switch (tone) {
        ButtonTone.secondary => Arcane.stroke(cs),
        ButtonTone.primary when onPressed != null =>
          cs.dark ? const Color(0xffffe3b8) : const Color(0xffd6a15c),
        _ => null,
      },
      padding: EdgeInsets.symmetric(
        horizontal: quiet ? 9 : 17,
        vertical: quiet ? 7 : 8,
      ),
      child: IconTheme.merge(
        data: IconThemeData(color: fg, size: 16),
        child: DefaultTextStyle(
          style: theme.textTheme.titleSmall.copyWith(
            color: fg,
            fontWeight: tone == ButtonTone.primary
                ? FontWeight.w700
                : FontWeight.w600,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (icon != null) ...[icon!, const SizedBox(width: 7)],
              Flexible(child: child),
            ],
          ),
        ),
      ),
    );
  }
}

class ArcaneIconButton extends StatelessWidget {
  const ArcaneIconButton({
    super.key,
    required this.onPressed,
    required this.icon,
    required this.tooltip,
    this.selected,
    this.fill,
    this.ink,
    this.size = 36,
  });
  final Widget icon;
  final String tooltip;
  final VoidCallback? onPressed;
  final bool? selected;
  final Color? fill, ink;
  final double size;
  @override
  Widget build(BuildContext context) {
    final cs = Arcane.of(context).colorScheme;
    return Pressable(
      onPressed: onPressed,
      selected: selected,
      tooltip: tooltip,
      fill: fill,
      minHeight: size,
      child: SizedBox.square(
        dimension: size - 2,
        child: Center(
          child: IconTheme.merge(
            data: IconThemeData(
              size: 17,
              color: onPressed == null
                  ? cs.outline
                  : ink ?? cs.onSurfaceVariant,
            ),
            child: icon,
          ),
        ),
      ),
    );
  }
}

class ActionRow extends StatelessWidget {
  const ActionRow({
    super.key,
    this.leading,
    required this.title,
    this.subtitle,
    this.trailing,
    this.onTap,
    this.selected,
    this.contentPadding = const EdgeInsets.symmetric(
      horizontal: 14,
      vertical: 12,
    ),
  });
  final Widget? leading, subtitle, trailing;
  final Widget title;
  final VoidCallback? onTap;
  final bool? selected;
  final EdgeInsetsGeometry contentPadding;
  @override
  Widget build(BuildContext context) {
    final theme = Arcane.of(context);
    final cs = theme.colorScheme;
    return Pressable(
      onPressed: onTap,
      selected: selected,
      padding: contentPadding,
      fill: selected == true ? cs.primary.withValues(alpha: .095) : null,
      border: selected == true ? cs.primary.withValues(alpha: .32) : null,
      child: Row(
        children: [
          if (leading != null) ...[leading!, const SizedBox(width: 12)],
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                DefaultTextStyle(
                  style: theme.textTheme.titleSmall,
                  child: title,
                ),
                if (subtitle != null) ...[
                  const SizedBox(height: 3),
                  DefaultTextStyle(
                    style: theme.textTheme.bodySmall,
                    child: subtitle!,
                  ),
                ],
              ],
            ),
          ),
          if (trailing != null) ...[const SizedBox(width: 12), trailing!],
        ],
      ),
    );
  }
}

class Disclosure extends StatefulWidget {
  const Disclosure({
    super.key,
    this.leading,
    required this.title,
    required this.children,
  });
  final Widget title;
  final Widget? leading;
  final List<Widget> children;
  @override
  State<Disclosure> createState() => _DisclosureState();
}

class _DisclosureState extends State<Disclosure> {
  bool open = false;
  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Semantics(
        expanded: open,
        child: ActionRow(
          title: widget.title,
          leading: widget.leading,
          contentPadding: const EdgeInsets.symmetric(
            vertical: 10,
            horizontal: 4,
          ),
          trailing: AnimatedRotation(
            duration: feedbackTime(context),
            turns: open ? .5 : 0,
            child: const Icon(LucideIcons.chevronDown, size: 16),
          ),
          onTap: () => setState(() => open = !open),
        ),
      ),
      if (open)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: widget.children,
          ),
        ),
    ],
  );
}

class ArcaneSegment extends StatelessWidget {
  const ArcaneSegment(
    this.label, {
    super.key,
    required this.selected,
    required this.onSelect,
  });
  final String label;
  final bool selected;
  final VoidCallback onSelect;
  @override
  Widget build(BuildContext context) {
    final theme = Arcane.of(context);
    final cs = theme.colorScheme;
    return Pressable(
      onPressed: onSelect,
      selected: selected,
      minHeight: 34,
      radius: BorderRadius.circular(5),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
      fill: selected ? cs.primary.withValues(alpha: .135) : null,
      border: selected ? cs.primary.withValues(alpha: .44) : null,
      child: Center(
        widthFactor: 1,
        child: Text(
          label,
          maxLines: 1,
          style: theme.textTheme.labelLarge.copyWith(
            color: selected ? cs.primary : cs.onSurfaceVariant,
          ),
        ),
      ),
    );
  }
}

/// Lazy editors and consoles keep draft, focus and scroll positions per page.
class ArcanePanes extends StatefulWidget {
  const ArcanePanes({
    super.key,
    required this.labels,
    required this.pages,
    this.title,
    this.initial = 0,
    this.inset = 18,
  });
  final List<String> labels;
  final List<Widget> pages;
  final Widget? title;
  final int initial;
  final double inset;
  @override
  State<ArcanePanes> createState() => _ArcanePanesState();
}

class _ArcanePanesState extends State<ArcanePanes> {
  late int index = widget.initial;
  late final visited = {index};
  late final scopes = [
    for (final label in widget.labels) FocusScopeNode(debugLabel: label),
  ];

  @override
  void dispose() {
    for (final scope in scopes) {
      scope.dispose();
    }
    super.dispose();
  }

  void _select(int next) {
    setState(() {
      index = next;
      visited.add(next);
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && next == index && scopes[next].context != null) {
        scopes[next].requestFocus();
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final cs = Arcane.of(context).colorScheme;
    final tabs = DecoratedBox(
      decoration: BoxDecoration(
        color: cs.surfaceContainerLow,
        border: Border.all(color: Arcane.stroke(cs)),
        borderRadius: Arcane.controlRadius,
      ),
      child: Padding(
        padding: const EdgeInsets.all(3),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final (i, label) in widget.labels.indexed)
              ArcaneSegment(
                label,
                selected: index == i,
                onSelect: () => _select(i),
              ),
          ],
        ),
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        LayoutBuilder(
          builder: (context, box) {
            final show =
                widget.title != null &&
                box.maxWidth > MediaQuery.textScalerOf(context).scale(535);
            return Padding(
              padding: EdgeInsets.fromLTRB(
                widget.inset,
                widget.inset == 0 ? 0 : 10,
                widget.inset,
                widget.inset == 0
                    ? (MediaQuery.sizeOf(context).height < 640 ? 10 : 26)
                    : 10,
              ),
              child: Row(
                children: [
                  if (show) ...[
                    Flexible(child: widget.title!),
                    const SizedBox(width: 26),
                  ],
                  if (show)
                    tabs
                  else
                    Expanded(
                      child: SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: tabs,
                      ),
                    ),
                ],
              ),
            );
          },
        ),
        if (widget.inset != 0) const Hairline(),
        Expanded(
          child: IndexedStack(
            index: index,
            sizing: StackFit.expand,
            children: [
              for (final (i, page) in widget.pages.indexed)
                if (visited.contains(i))
                  FocusScope(
                    node: scopes[i],
                    canRequestFocus: index == i,
                    descendantsAreFocusable: index == i,
                    skipTraversal: index != i,
                    child: TickerMode(enabled: index == i, child: page),
                  )
                else
                  const SizedBox.shrink(),
            ],
          ),
        ),
      ],
    );
  }
}
