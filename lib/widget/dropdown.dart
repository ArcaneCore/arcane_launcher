import 'package:arcane_launcher/theme/arcane_theme.dart';
import 'package:arcane_launcher/widget/controls.dart';

class ArcaneDropdown extends StatefulWidget {
  const ArcaneDropdown({
    super.key,
    this.controller,
    this.builder,
    this.width = 160,
    required this.child,
  });

  final ArcaneDropdownController? controller;
  final Widget Function(BuildContext)? builder;
  final double width;
  final Widget child;

  @override
  State<ArcaneDropdown> createState() => ArcaneDropdownState();
}

class ArcaneDropdownState extends State<ArcaneDropdown> {
  final link = LayerLink();
  OverlayEntry? entry;
  @override
  void initState() {
    super.initState();
    widget.controller?.addListener(_syncVisibility);
  }

  void _syncVisibility() {
    if (widget.controller?.showOverlay == false) removeOverlay();
  }

  @override
  void didUpdateWidget(ArcaneDropdown oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.controller != oldWidget.controller) {
      oldWidget.controller?.removeListener(_syncVisibility);
      widget.controller?.addListener(_syncVisibility);
    }
  }

  @override
  void dispose() {
    widget.controller?.removeListener(_syncVisibility);
    removeOverlay();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Pressable(
      onPressed: insertOverlay,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: AbsorbPointer(
          child: CompositedTransformTarget(link: link, child: widget.child),
        ),
      ),
    );
  }

  void insertOverlay() {
    if (entry != null) return;
    entry = OverlayEntry(
      builder: (context) {
        return _ArcaneDropdownOverlay(
          builder: widget.builder,
          link: link,
          onTap: removeOverlay,
          width: widget.width,
        );
      },
    );
    final overlay = Overlay.of(context);
    overlay.insert(entry!);
    widget.controller?.showOverlay = true;
  }

  void removeOverlay() {
    entry?.remove();
    entry?.dispose();
    entry = null;
    widget.controller?.showOverlay = false;
  }
}

class _ArcaneDropdownOverlay extends StatelessWidget {
  const _ArcaneDropdownOverlay({
    this.builder,
    required this.link,
    this.onTap,
    this.width = 160,
  });

  final Widget Function(BuildContext)? builder;
  final LayerLink link;
  final void Function()? onTap;
  final double width;

  @override
  Widget build(BuildContext context) {
    final theme = Arcane.of(context);
    final colorScheme = theme.colorScheme;
    final surface = colorScheme.surface;
    return Stack(
      children: [
        GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: handleTap,
          child: Container(color: ArcanePalette.transparent),
        ),
        if (builder != null)
          CompositedTransformFollower(
            followerAnchor: Alignment.bottomRight,
            targetAnchor: Alignment.topRight,
            link: link,
            offset: const Offset(0, -Arcane.space4),
            child: Container(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(Arcane.radiusCard),
                boxShadow: Arcane.shadow(colorScheme),
              ),
              child: Container(
                decoration: BoxDecoration(
                  color: surface,
                  borderRadius: Arcane.panelRadius,
                ),
                clipBehavior: Clip.antiAlias,
                child: Container(
                  constraints: BoxConstraints(
                    maxHeight: 200,
                    maxWidth: width,
                    minWidth: width,
                  ),
                  child: builder?.call(context),
                ),
              ),
            ),
          ),
      ],
    );
  }

  void handleTap() {
    onTap?.call();
  }
}

class ArcaneDropdownController extends ChangeNotifier {
  bool showOverlay = false;

  void removeOverlayEntry() {
    showOverlay = false;
    notifyListeners();
  }
}
