import 'package:arcane_launcher/theme/arcane_theme.dart';
import 'package:arcane_launcher/widget/controls.dart';
import 'package:arcane_launcher/widget/dialog/panel.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

Future<bool> runAction(
  BuildContext context,
  Future<void> Function() action, {
  bool Function()? reportError,
}) async {
  try {
    await action();
    return true;
  } catch (error) {
    if (context.mounted && (reportError?.call() ?? true)) {
      await showPanel<void>(
        context: context,
        builder: (context) => ReviewPanel(
          icon: Icon(
            LucideIcons.circleAlert,
            color: const Color(0xffffac9e),
            size: 30,
          ),
          title: const Text('Action could not be completed'),
          content: SingleChildScrollView(
            child: CopyText(switch (error) {
              FormatException(:final message) => message,
              StateError(:final message) => message,
              _ => error.toString(),
            }),
          ),
          actions: [
            ArcaneButton(
              tone: ButtonTone.quiet,
              onPressed: () => Navigator.pop(context),
              child: const Text('Close'),
            ),
          ],
        ),
      );
    }
    return false;
  }
}
