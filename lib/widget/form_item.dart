import 'package:arcane_launcher/theme/arcane_theme.dart';
import 'package:material_ui/material_ui.dart';

class ArcaneFormItem extends StatelessWidget {
  const ArcaneFormItem({super.key, required this.label, required this.child});

  final String label;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: Arcane.space16),
      child: LayoutBuilder(
        builder: (context, box) {
          if (box.maxWidth < MediaQuery.textScalerOf(context).scale(425)) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [Text(label), const SizedBox(height: 6), child],
            );
          }
          return Row(
            children: [
              Container(
                alignment: Alignment.centerRight,
                width: 148,
                child: Text(label, textAlign: TextAlign.end),
              ),
              const SizedBox(width: Arcane.space8),
              Expanded(child: child),
            ],
          );
        },
      ),
    );
  }
}
