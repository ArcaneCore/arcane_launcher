import 'package:arcane_launcher/theme/arcane_theme.dart';

class ArcaneFormItem extends StatelessWidget {
  const ArcaneFormItem({
    super.key,
    required this.label,
    required this.child,
    this.stacked = false,
  });

  final bool stacked;
  final String label;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final input = Semantics(label: label, child: child);
    final title = Text(label, style: Arcane.of(context).textTheme.titleSmall);
    return Padding(
      padding: const EdgeInsets.only(bottom: Arcane.space16),
      child: LayoutBuilder(
        builder: (context, box) {
          if (stacked ||
              box.maxWidth < MediaQuery.textScalerOf(context).scale(425)) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [title, const SizedBox(height: 6), input],
            );
          }
          return Row(
            children: [
              Container(
                alignment: Alignment.centerLeft,
                width: 158,
                child: title,
              ),
              const SizedBox(width: Arcane.space8),
              Expanded(child: input),
            ],
          );
        },
      ),
    );
  }
}
