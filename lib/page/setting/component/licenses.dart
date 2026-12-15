import 'package:arcane_launcher/theme/arcane_theme.dart';
import 'package:arcane_launcher/widget/controls.dart';
import 'package:arcane_launcher/widget/input.dart';
import 'package:arcane_launcher/widget/page_layout.dart';
import 'package:flutter/foundation.dart' show LicenseEntry;
import 'package:lucide_icons_flutter/lucide_icons.dart';

/// A package can appear in many notices. Keep every notice and its original
/// list of attributions, but show each package only once in the index.
class PackageLicenses extends StatefulWidget {
  const PackageLicenses({super.key, required this.entries});
  final List<LicenseEntry> entries;

  @override
  State<PackageLicenses> createState() => _PackageLicensesState();
}

class _PackageLicensesState extends State<PackageLicenses> {
  final search = TextEditingController();
  late final groups = _group();
  String? selected;

  Map<String, List<LicenseEntry>> _group() {
    final result = <String, List<LicenseEntry>>{};
    for (final entry in widget.entries) {
      final names = entry.packages.toSet();
      if (names.isEmpty) names.add('Other notices');
      for (final name in names) {
        (result[name] ??= []).add(entry);
      }
    }
    return result;
  }

  @override
  void dispose() {
    search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final name = selected;
    final theme = Arcane.of(context);
    final query = search.text.trim().toLowerCase();
    final names =
        groups.keys.where((s) => s.toLowerCase().contains(query)).toList()
          ..sort();
    final notices = groups[name];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (name == null)
          ArcaneInput(
            controller: search,
            icon: LucideIcons.search,
            placeholder: 'Search packages',
            onChanged: (_) => setState(() {}),
          )
        else
          Row(
            children: [
              ArcaneIconButton(
                semanticLabel: 'Back to packages',
                onPressed: () => setState(() => selected = null),
                icon: const Icon(LucideIcons.arrowLeft),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  name,
                  style: theme.textTheme.titleLarge,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
        const Hairline(height: 22),
        Expanded(
          child: notices != null
              ? ListView.separated(
                  key: ValueKey(name),
                  itemCount: notices.length,
                  separatorBuilder: (_, _) => const Hairline(height: 34),
                  itemBuilder: (_, index) {
                    final entry = notices[index];
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (entry.packages.length > 1) ...[
                          Text(
                            entry.packages.join(', '),
                            style: theme.textTheme.bodySmall,
                          ),
                          const SizedBox(height: 10),
                        ],
                        CopyText(
                          entry.paragraphs.map((p) => p.text).join('\n\n'),
                        ),
                      ],
                    );
                  },
                )
              : names.isEmpty
              ? const EmptyState(LucideIcons.searchX, 'No matching packages')
              : ListView.separated(
                  key: PageStorageKey(query),
                  itemCount: names.length,
                  separatorBuilder: (_, _) => const Hairline(),
                  itemBuilder: (_, index) {
                    final package = names[index];
                    final count = groups[package]!.length;
                    return ActionRow(
                      title: Text(package),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            '$count ${count == 1 ? "notice" : "notices"}',
                            style: theme.textTheme.bodySmall,
                          ),
                          const SizedBox(width: 10),
                          const Icon(LucideIcons.chevronRight, size: 15),
                        ],
                      ),
                      onTap: () => setState(() => selected = package),
                    );
                  },
                ),
        ),
      ],
    );
  }
}
