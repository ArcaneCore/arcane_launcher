import 'package:arcane_launcher/theme/arcane_theme.dart';
import 'package:arcane_launcher/widget/controls.dart';
import 'package:arcane_launcher/widget/dialog/panel.dart';
import 'package:arcane_launcher/widget/run_action.dart';

/// Confirmation dialog: shared radius and Cancel / Confirm button layout.
class ArcaneConfirmDialog extends StatelessWidget {
  const ArcaneConfirmDialog({
    super.key,
    required this.title,
    required this.content,
    required this.onConfirm,
    required this.confirmLabel,
  });

  final String title, confirmLabel;
  final String content;
  final Future<void> Function() onConfirm;

  @override
  Widget build(BuildContext context) {
    return ReviewPanel(
      scrollable: true,
      title: Text(title),
      content: Text(content),

      actions: [
        ArcaneButton(
          autofocus: true,
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        ArcaneButton(
          tone: ButtonTone.danger,
          onPressed: () async {
            final ok = await runAction(context, onConfirm);
            if (ok && context.mounted) Navigator.of(context).pop();
          },
          child: Text(confirmLabel),
        ),
      ],
    );
  }
}
