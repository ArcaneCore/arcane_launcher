import 'package:arcane_launcher/theme/arcane_theme.dart';
import 'package:arcane_launcher/widget/controls.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

/// A desktop input group. The leading mark, editor and trailing action share
/// one stable border and a focus ring that doesn't change the measured size.
class ArcaneInput extends StatefulWidget {
  const ArcaneInput({
    super.key,
    this.controller,
    this.placeholder,
    this.onChanged,
    this.onSubmitted,
    this.focusNode,
    this.autofocus = false,
    this.obscureText = false,
    this.icon,
    this.errorText,
    this.trailing,
  });
  final TextEditingController? controller;
  final String? placeholder, errorText;
  final ValueChanged<String>? onChanged, onSubmitted;
  final FocusNode? focusNode;
  final bool autofocus;
  final bool obscureText;
  final IconData? icon;
  final Widget? trailing;
  @override
  State<ArcaneInput> createState() => _ArcaneInputState();
}

class _ArcaneInputState extends State<ArcaneInput> {
  final _local = TextEditingController();
  final _focus = FocusNode();
  bool hover = false;
  @override
  void dispose() {
    _local.dispose();
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final node = widget.focusNode ?? _focus;
    final ctrl = widget.controller ?? _local;
    final theme = Arcane.of(context);
    final cs = theme.colorScheme;
    final invalid = widget.errorText != null;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        MouseRegion(
          onEnter: (_) => setState(() => hover = true),
          onExit: (_) => setState(() => hover = false),
          child: ListenableBuilder(
            listenable: node,
            builder: (context, _) {
              final ring = invalid ? cs.error : cs.primary;
              return AnimatedContainer(
                duration: feedbackTime(context),
                constraints: const BoxConstraints(minHeight: 40),
                decoration: BoxDecoration(
                  borderRadius: Arcane.controlRadius,
                  color: node.hasFocus
                      ? Color.alphaBlend(ring.withValues(alpha: .045), cs.field)
                      : cs.field,
                  border: Border.all(
                    color: node.hasFocus || invalid
                        ? ring
                        : hover
                        ? cs.outline
                        : Arcane.stroke(cs),
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: ring.withValues(alpha: node.hasFocus ? .18 : 0),
                      spreadRadius: 2,
                    ),
                  ],
                ),
                child: Row(
                  children: [
                    if (widget.icon != null)
                      Padding(
                        padding: const EdgeInsets.only(left: 11),
                        child: Icon(
                          widget.icon,
                          size: 16,
                          color: node.hasFocus ? ring : cs.onSurfaceVariant,
                        ),
                      ),
                    Expanded(
                      child: CupertinoTextField(
                        controller: ctrl,
                        focusNode: node,
                        autofocus: widget.autofocus,
                        obscureText: widget.obscureText,
                        autocorrect: !widget.obscureText,
                        enableSuggestions: !widget.obscureText,
                        placeholder: widget.placeholder,
                        placeholderStyle: theme.textTheme.bodySmall,
                        decoration: null,
                        cursorColor: cs.primary,
                        cursorWidth: 1.5,
                        style: theme.textTheme.bodyMedium,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 13,
                          vertical: 8,
                        ),
                        onChanged: widget.onChanged,
                        onSubmitted: widget.onSubmitted,
                      ),
                    ),
                    if (widget.trailing != null)
                      widget.trailing!
                    else if (widget.icon == LucideIcons.search)
                      ValueListenableBuilder(
                        valueListenable: ctrl,
                        builder: (_, value, _) => value.text.isEmpty
                            ? const SizedBox.shrink()
                            : ArcaneIconButton(
                                semanticLabel: 'Clear search',
                                icon: const Icon(LucideIcons.x, size: 15),
                                onPressed: () {
                                  ctrl.clear();
                                  widget.onChanged?.call('');
                                  node.requestFocus();
                                },
                              ),
                      ),
                  ],
                ),
              );
            },
          ),
        ),
        if (invalid)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Semantics(
              liveRegion: true,
              child: Text(
                widget.errorText!,
                style: theme.textTheme.bodySmall.copyWith(color: cs.error),
              ),
            ),
          ),
      ],
    );
  }
}
