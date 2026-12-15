import 'dart:io';

import 'package:arcane_launcher/theme/arcane_theme.dart';
import 'package:window_manager/window_manager.dart';

/// Allows dragging the frameless window from top bars without double-click maximize.
class WindowDragArea extends StatelessWidget {
  const WindowDragArea({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => GestureDetector(
    behavior: HitTestBehavior.translucent,
    onPanStart: (_) => windowManager.startDragging(),
    child: child,
  );
}

/// Leading horizontal inset to avoid overlapping native macOS traffic lights.
double windowLeadingInset({required bool compact}) =>
    Platform.isMacOS ? (compact ? 76 : 84) : (compact ? 8 : 28);

/// Native-style window buttons on Windows where hidden title bar removes system caption buttons.
/// On macOS, native traffic-light buttons stay visible automatically.
class WindowCaptionButtons extends StatelessWidget {
  const WindowCaptionButtons({super.key});

  @override
  Widget build(BuildContext context) {
    if (!Platform.isWindows) return const SizedBox.shrink();
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        const SizedBox(width: 8),
        WindowCaptionButton.minimize(
          brightness: Brightness.dark,
          onPressed: windowManager.minimize,
        ),
        WindowCaptionButton.close(
          brightness: Brightness.dark,
          onPressed: windowManager.close,
        ),
      ],
    );
  }
}
