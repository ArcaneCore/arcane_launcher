import 'package:arcane_launcher/theme/arcane_theme.dart';
import 'package:material_ui/material_ui.dart';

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
  LayerLink link = LayerLink();
  OverlayEntry? entry;
  bool active = false;

  @override
  void initState() {
    super.initState();
    widget.controller?.addListener(() {
      if (!mounted) return;
      if (widget.controller?.showOverlay == false) {
        removeOverlay();
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: insertOverlay,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: AbsorbPointer(
          child: CompositedTransformTarget(link: link, child: widget.child),
        ),
      ),
    );
  }

  void insertOverlay() {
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
    setState(() {
      active = !active;
    });
    widget.controller?.showOverlay = true;
  }

  void removeOverlay() {
    entry?.remove();
    setState(() {
      active = !active;
    });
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
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final surface = colorScheme.surface;
    return Stack(
      children: [
        GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: handleTap,
          child: Container(color: Colors.transparent),
        ),
        if (builder != null)
          CompositedTransformFollower(
            followerAnchor: Alignment.bottomRight,
            targetAnchor: Alignment.topRight,
            link: link,
            offset: const Offset(0, -Arcane.space4),
            // Shadow lives outside the Material; the Material itself provides
            // the background and hosts ink splashes from ListTile etc.
            child: Container(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(Arcane.radiusCard),
                boxShadow: Arcane.shadow(colorScheme),
              ),
              child: Material(
                color: surface,
                borderRadius: BorderRadius.circular(Arcane.radiusCard),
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
