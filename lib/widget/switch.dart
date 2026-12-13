import 'package:material_ui/material_ui.dart';

/// Use the platform switch's focus, keyboard and accessibility behaviour.
class ArcaneSwitch extends StatelessWidget {
  const ArcaneSwitch({super.key, required this.value, required this.onChanged});
  final bool value;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) =>
      Switch(value: value, onChanged: onChanged);
}
