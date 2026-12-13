import 'package:arcane_launcher/theme/arcane_theme.dart';
import 'package:arcane_launcher/widget/run_action.dart';
import 'package:material_ui/material_ui.dart';

/// Confirmation dialog: shared radius and Cancel / Confirm button layout.
class ArcaneConfirmDialog extends StatelessWidget {
  const ArcaneConfirmDialog({
    super.key,
    required this.title,
    required this.content,
    required this.onConfirm,
  });

  final String title;
  final String content;
  final Future<void> Function() onConfirm;

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      scrollable: true,
      title: Text(title),
      content: Text(content),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(Arcane.radiusCard),
      ),
      actions: [
        TextButton(
          autofocus: true,
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        TextButton(
          onPressed: () async {
            final ok = await runAction(context, onConfirm);
            if (ok && context.mounted) Navigator.of(context).pop();
          },
          child: const Text('Confirm'),
        ),
      ],
    );
  }
}
