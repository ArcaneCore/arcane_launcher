import 'package:arcane_launcher/theme/arcane_theme.dart';
import 'package:material_ui/material_ui.dart';

class ArcaneInput extends StatelessWidget {
  const ArcaneInput({
    super.key,
    this.controller,
    this.placeholder,
    this.onChanged,
    this.onSubmitted,
    this.focusNode,
    this.autofocus = false,
    this.icon,
  });

  final TextEditingController? controller;
  final String? placeholder;
  final void Function(String)? onChanged;
  final ValueChanged<String>? onSubmitted;
  final FocusNode? focusNode;
  final bool autofocus;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    return TextField(
      focusNode: focusNode,
      autofocus: autofocus,
      controller: controller,
      decoration: InputDecoration(
        hintText: placeholder,
        prefixIcon: icon == null ? null : Icon(icon, size: Arcane.space16),
      ),
      onChanged: onChanged,
      onSubmitted: onSubmitted,
    );
  }
}
