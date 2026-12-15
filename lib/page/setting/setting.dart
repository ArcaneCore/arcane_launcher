import 'package:arcane_launcher/feature/catalog/catalog_panel.dart';
import 'package:arcane_launcher/feature/environment/environment_dialog.dart';
import 'package:arcane_launcher/page/setting/component/licenses.dart';
import 'package:arcane_launcher/page/setting/component/migration.dart';
import 'package:arcane_launcher/page/setting/component/server.dart';
import 'package:arcane_launcher/theme/arcane_theme.dart';
import 'package:arcane_launcher/widget/card.dart';
import 'package:arcane_launcher/widget/controls.dart';
import 'package:arcane_launcher/widget/dialog/panel.dart';
import 'package:arcane_launcher/widget/page_layout.dart';
import 'package:flutter/foundation.dart' show LicenseRegistry;
import 'package:lucide_icons_flutter/lucide_icons.dart';

enum _Section {
  instances('Instances', 'Manage instances', LucideIcons.layers),
  environment('Environment', 'Environment', LucideIcons.wrench),
  catalog('Extension sources', 'Extension sources', LucideIcons.library),
  portable('Portable paths', 'Portable paths', LucideIcons.folderOpen);

  const _Section(this.label, this.heading, this.icon);
  final String label, heading;
  final IconData icon;
}

class SettingPage extends StatefulWidget {
  const SettingPage({super.key});

  @override
  State<SettingPage> createState() => _SettingPageState();
}

class _SettingPageState extends State<SettingPage> {
  _Section section = _Section.instances;
  @override
  Widget build(BuildContext context) {
    final theme = Arcane.of(context);
    Widget option(
      IconData icon,
      String title,
      VoidCallback action, {
      bool? selected,
    }) => SceneOption(
      selected: selected,
      onTap: action,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 14),
        child: Row(
          children: [
            Icon(icon),
            const SizedBox(width: 14),
            Expanded(child: Text(title)),
            if (selected == null)
              const Icon(LucideIcons.arrowUpRight, size: 15),
          ],
        ),
      ),
    );
    final about = option(
      LucideIcons.info,
      'About',
      () => showPanel<void>(
        context: context,
        builder: (context) => ReviewPanel(
          width: 470,
          icon: const CustomPaint(
            size: Size.square(28),
            painter: ArcaneMark(Arcane.gold),
          ),
          title: const Text('Arcane Launcher'),
          content: const DetailRow(
            'Windows x64',
            'Version 1.0.0+1',
            mono: true,
          ),
          actions: [
            ArcaneButton(
              onPressed: () => _licenses(context),
              child: const Text('Licenses'),
            ),
            ArcaneButton(
              tone: ButtonTone.primary,
              onPressed: () => Navigator.pop(context),
              child: const Text('Close'),
            ),
          ],
        ),
      ),
    );
    final options = [
      for (final item in _Section.values)
        option(
          item.icon,
          item.label,
          () => setState(() => section = item),
          selected: section == item,
        ),
      Container(
        height: 1,
        color: const Color(0x38ffffff),
        margin: const EdgeInsets.symmetric(vertical: 16),
      ),
      about,
    ];
    Widget content() => switch (section) {
      _Section.instances => const ServersPage(),
      _Section.environment => const EnvironmentView(),
      _Section.catalog => const CatalogView(),
      _Section.portable => const PortablePathsView(),
    };
    return LayoutBuilder(
      builder: (context, box) {
        final scale = MediaQuery.textScalerOf(context).scale(1);
        final compact = box.maxWidth < scale * 810;
        final pinned = !compact && section == _Section.catalog;
        final body = ArcaneCard(
          padding: EdgeInsets.all(compact ? 18 : 28),
          child: Column(
            mainAxisSize: pinned ? MainAxisSize.max : MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (compact)
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    for (final item in _Section.values)
                      ArcaneSegment(
                        item.label,
                        selected: section == item,
                        onSelect: () => setState(() => section = item),
                      ),
                  ],
                )
              else
                Text(
                  section.heading,
                  style: Arcane.display(28)
                      .copyWith(color: theme.colorScheme.onSurface),
                ),
              const SizedBox(height: 18),
              if (pinned) Expanded(child: content()) else content(),
            ],
          ),
        );
        if (compact) {
          return SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const PageHeading('Settings'),
                body,
                const SizedBox(height: 18),
                about,
              ],
            ),
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const PageHeading('Settings'),
            Expanded(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SizedBox(
                    width: (box.maxWidth * .25).clamp(252 * scale, 326 * scale),
                    child: SingleChildScrollView(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: options,
                      ),
                    ),
                  ),
                  SizedBox(width: box.maxWidth * .035),
                  Expanded(
                    child: pinned
                        ? body
                        : SingleChildScrollView(child: body),
                  ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }

  void _licenses(BuildContext context) {
    final licenses = LicenseRegistry.licenses.toList();
    showPanel<void>(
      context: context,
      builder: (context) => ReviewPanel(
        title: const Text('Open source licenses'),
        width: 720,
        content: FutureBuilder(
          future: licenses,
          builder: (context, snapshot) {
            final items = snapshot.data;
            if (snapshot.hasError) {
              return SingleChildScrollView(
                child: Notice('${snapshot.error}', error: true),
              );
            }
            if (items == null) {
              return Center(
                child: CupertinoActivityIndicator(
                  color: Arcane.of(context).colorScheme.brass,
                ),
              );
            }
            if (items.isEmpty) {
              return const SizedBox(
                height: 180,
                child: EmptyState(LucideIcons.fileText, 'No licenses found'),
              );
            }
            return PackageLicenses(entries: items);
          },
        ),
        actions: [
          ArcaneButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }
}
