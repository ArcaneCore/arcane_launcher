import 'package:material_ui/material_ui.dart';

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
      await showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Action could not be completed'),
          content: SingleChildScrollView(
            child: SelectableText(error.toString()),
          ),
          actions: [
            TextButton(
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
