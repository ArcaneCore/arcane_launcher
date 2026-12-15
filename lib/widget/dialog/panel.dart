import 'dart:ui' show ImageFilter;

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
    barrierColor: const Color(0x89040b16),
    transitionDuration: reduced
        ? Duration.zero
        : const Duration(milliseconds: 170),
    pageBuilder: (context, _, _) =>
        PanelBackdrop(child: FocusTraversalGroup(child: builder(context))),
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

/// Keep focus on the active window, while leaving the route barrier clickable.
class PanelBackdrop extends StatelessWidget {
  const PanelBackdrop({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => BackdropFilter(
    filter: ImageFilter.blur(sigmaX: 5, sigmaY: 5),
    child: child,
  );
}

class DesktopPanel extends StatelessWidget {
  const DesktopPanel({super.key, required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) {
    final plate = Arcane.of(context).colorScheme.plate(floating: true);
    return SafeArea(
      child: Padding(
        padding: MediaQuery.viewInsetsOf(context) + const EdgeInsets.all(16),
        child: Center(
          child: Semantics(
            scopesRoute: true,
            explicitChildNodes: true,
            child: Container(
              clipBehavior: Clip.antiAlias,
              padding: plate.padding,
              decoration: BoxDecoration(
                borderRadius: plate.borderRadius,
                gradient: plate.gradient,
                boxShadow: [
                  BoxShadow(
                    color: ArcanePalette.black.withValues(alpha: .24),
                    blurRadius: 48,
                    offset: const Offset(0, 20),
                  ),
                ],
              ),
              // Paint above the header and footer where they meet the corners.
              foregroundDecoration: BoxDecoration(
                borderRadius: plate.borderRadius,
                border: plate.border,
              ),
              child: child,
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
  Widget build(BuildContext context) {
    final cs = Arcane.of(context).colorScheme;
    final short = MediaQuery.sizeOf(context).height < 560;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: Arcane.dusk,
        image: DecorationImage(
          image: AssetImage(cs.scene),
          fit: BoxFit.cover,
          alignment: const Alignment(.65, -.43),
        ),
        border: const Border(bottom: BorderSide(color: Color(0x88ffd590))),
      ),
      child: DecoratedBox(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            colors: [
              Color(0xff0b182b),
              Color(0xf30b182b),
              Color(0x720b182b),
              Color(0x9f0b182b),
            ],
            stops: [0, .52, .82, 1],
          ),
        ),
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            24,
            short ? 10 : 19,
            16,
            short ? 10 : 19,
          ),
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
                    style: Arcane.display(short ? 22 : 27),
                    child: title,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              ArcaneIconButton(
                semanticLabel: 'Close',
                ink: Arcane.imageInk,
                fill: const Color(0x85071020),
                icon: const Icon(LucideIcons.x),
                onPressed: () => Navigator.pop(context),
              ),
            ],
          ),
        ),
      ),
    );
  }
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
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 15),
        child: Wrap(
          alignment: WrapAlignment.end,
          spacing: 10,
          runSpacing: 6,
          children: [
            for (final action in actions)
              ConstrainedBox(
                constraints: const BoxConstraints(minWidth: 88),
                child: action,
              ),
          ],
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
            child: scrollable
                ? _ScrollablePanelBody(child: content)
                : Padding(
                    padding: const EdgeInsets.fromLTRB(24, 20, 24, 22),
                    child: content,
                  ),
          ),
          if (actions.isNotEmpty) PanelActions(actions),
        ],
      ),
    ),
  );
}

class _ScrollablePanelBody extends StatefulWidget {
  const _ScrollablePanelBody({required this.child});
  final Widget child;
  @override
  State<_ScrollablePanelBody> createState() => _ScrollablePanelBodyState();
}

class _ScrollablePanelBodyState extends State<_ScrollablePanelBody> {
  final _scroll = ScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => CupertinoScrollbar(
    controller: _scroll,
    child: SingleChildScrollView(
      controller: _scroll,
      padding: const EdgeInsets.fromLTRB(24, 20, 24, 24),
      child: widget.child,
    ),
  );
}
