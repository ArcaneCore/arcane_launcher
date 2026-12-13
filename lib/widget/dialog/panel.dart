import 'package:arcane_launcher/theme/arcane_theme.dart';
import 'package:arcane_launcher/widget/controls.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

Future<T?> showPanel<T>({
  required BuildContext context,
  required WidgetBuilder builder,
}) {
  final reduced = MediaQuery.disableAnimationsOf(context);
  return showGeneralDialog<T>(
    context: context,
    barrierDismissible: true,
    barrierLabel: CupertinoLocalizations.of(context).modalBarrierDismissLabel,
    barrierColor: ArcanePalette.black.withValues(
      alpha: Arcane.of(context).brightness == Brightness.dark ? .58 : .28,
    ),
    transitionDuration: reduced
        ? Duration.zero
        : const Duration(milliseconds: 170),
    pageBuilder: (context, _, _) =>
        FocusTraversalGroup(child: builder(context)),
    transitionBuilder: (context, animation, _, child) {
      final curve = animation.drive(CurveTween(curve: Curves.easeOutCubic));
      return FadeTransition(
        opacity: curve,
        child: ScaleTransition(
          scale: curve.drive(Tween(begin: .975, end: 1.0)),
          child: child,
        ),
      );
    },
  );
}

class DesktopPanel extends StatelessWidget {
  const DesktopPanel({super.key, required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) {
    final cs = Arcane.of(context).colorScheme;
    return SafeArea(
      child: Padding(
        padding: MediaQuery.viewInsetsOf(context) + const EdgeInsets.all(16),
        child: Center(
          child: Semantics(
            scopesRoute: true,
            explicitChildNodes: true,
            child: DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: Arcane.panelRadius,
                boxShadow: [
                  BoxShadow(
                    color: ArcanePalette.black.withValues(alpha: .24),
                    blurRadius: 48,
                    offset: const Offset(0, 20),
                  ),
                ],
              ),
              child: Container(
                clipBehavior: Clip.antiAlias,
                decoration: BoxDecoration(
                  color: cs.surface,
                  borderRadius: Arcane.panelRadius,
                  border: Border.all(color: Arcane.stroke(cs)),
                ),
                child: child,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class PanelHeading extends StatelessWidget {
  const PanelHeading(this.title, {super.key, this.icon});
  final Widget title;
  final Widget? icon;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(22, 14, 14, 14),
    child: Row(
      children: [
        if (icon != null) ...[icon!, const SizedBox(width: 12)],
        Expanded(
          child: Semantics(
            header: true,
            namesRoute: true,
            child: DefaultTextStyle(
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: Arcane.of(context).textTheme.titleLarge,
              child: title,
            ),
          ),
        ),
        ArcaneIconButton(
          tooltip: 'Close',
          icon: const Icon(LucideIcons.x),
          onPressed: () => Navigator.pop(context),
        ),
      ],
    ),
  );
}

class PanelActions extends StatelessWidget {
  const PanelActions(this.actions, {super.key});
  final List<Widget> actions;
  @override
  Widget build(BuildContext context) {
    final cs = Arcane.of(context).colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: cs.surfaceContainerLow,
        border: Border(top: BorderSide(color: cs.outlineVariant)),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
        child: Wrap(
          alignment: WrapAlignment.end,
          spacing: 8,
          runSpacing: 6,
          children: actions,
        ),
      ),
    );
  }
}

class ReviewPanel extends StatelessWidget {
  const ReviewPanel({
    super.key,
    required this.title,
    required this.content,
    required this.actions,
    this.icon,
    this.scrollable = false,
    this.width = 560,
  });
  final Widget title, content;
  final List<Widget> actions;
  final Widget? icon;
  final bool scrollable;
  final double width;
  @override
  Widget build(BuildContext context) => DesktopPanel(
    child: SizedBox(
      width: width,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          PanelHeading(title, icon: icon),
          Flexible(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(22, 0, 22, 22),
              child: scrollable
                  ? SingleChildScrollView(child: content)
                  : content,
            ),
          ),
          PanelActions(actions),
        ],
      ),
    ),
  );
}
