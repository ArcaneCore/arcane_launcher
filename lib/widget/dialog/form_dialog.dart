import 'package:arcane_launcher/theme/arcane_theme.dart';
import 'package:arcane_launcher/widget/controls.dart';
import 'package:arcane_launcher/widget/dialog/panel.dart';
import 'package:flutter/services.dart';

/// Keep the title and commit action in reach even in a short window.
class ArcaneFormDialog extends StatelessWidget {
  const ArcaneFormDialog({
    super.key,
    required this.title,
    required this.child,
    required this.onSave,
    this.action = 'Save',
    this.width = 600,
  });
  final String title, action;
  final Widget child;
  final double width;
  final VoidCallback? onSave;

  @override
  Widget build(BuildContext context) {
    return CallbackShortcuts(
      bindings: {
        if (onSave != null)
          const SingleActivator(LogicalKeyboardKey.keyS, control: true):
              onSave!,
      },
      child: DesktopPanel(
        child: SizedBox(
          width: width,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              PanelHeading(Text(title)),
              Flexible(
                child: CupertinoScrollbar(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(24, 20, 24, 15),
                    child: child,
                  ),
                ),
              ),
              PanelActions([
                ArcaneButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('Cancel'),
                ),
                ArcaneButton(
                  onPressed: onSave,
                  tooltip: 'Ctrl+S',
                  tone: ButtonTone.primary,
                  child: Text(action),
                ),
              ]),
            ],
          ),
        ),
      ),
    );
  }
}
