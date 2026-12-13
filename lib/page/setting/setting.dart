import 'package:arcane_launcher/feature/environment/environment_dialog.dart';
import 'package:arcane_launcher/page/setting/component/migration.dart';
import 'package:arcane_launcher/page/setting/component/server.dart';
import 'package:arcane_launcher/schema/setting.dart';
import 'package:arcane_launcher/view_model/setting_view_model.dart';
import 'package:arcane_launcher/widget/card.dart';
import 'package:arcane_launcher/widget/page_layout.dart';
import 'package:arcane_launcher/widget/run_action.dart';
import 'package:get_it/get_it.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:signals/signals_flutter.dart';

class SettingPage extends StatelessWidget {
  const SettingPage({super.key});
  @override
  Widget build(BuildContext context) {
    const instances = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionTitle('Instances'),
        SizedBox(height: 12),
        ArcaneCard(
          padding: EdgeInsets.symmetric(vertical: 8),
          child: ServersPage(),
        ),
      ],
    );
    final preferences = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SectionTitle('Appearance'),
        const SizedBox(height: 12),
        const ArcaneCard(child: _Appearance()),
        const SizedBox(height: 24),
        const SectionTitle('Launcher'),
        const SizedBox(height: 12),
        ArcaneCard(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Column(
            children: [
              ListTile(
                leading: const Icon(LucideIcons.wrench),
                title: const Text('Environment'),
                onTap: () => showEnvironment(context),
              ),
              ListTile(
                leading: const Icon(LucideIcons.folderOpen),
                title: const Text('Portable paths'),
                onTap: () => showPortablePaths(context),
              ),
              ListTile(
                leading: const Icon(LucideIcons.keyboard),
                title: const Text('Keyboard shortcuts'),
                onTap: () => showDialog<void>(
                  context: context,
                  builder: (context) => AlertDialog(
                    title: const Text('Keyboard shortcuts'),
                    scrollable: true,
                    content: const Text(
                      'Ctrl+N     Add instance\nCtrl+I       Switch instance\nCtrl+J      Activity\nAlt+1–5   Navigate pages\nCtrl+F      Filter settings or tools\nCtrl+S      Save changes\nEsc           Close dialog',
                    ),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.pop(context),
                        child: const Text('Close'),
                      ),
                    ],
                  ),
                ),
              ),
              ListTile(
                leading: const Icon(LucideIcons.info),
                title: const Text('About'),
                onTap: () => showAboutDialog(
                  context: context,
                  applicationName: 'Arcane Launcher',
                  applicationVersion: '1.0.0+1',
                ),
              ),
            ],
          ),
        ),
      ],
    );
    return LayoutBuilder(
      builder: (context, box) {
        final wide =
            box.maxWidth >= MediaQuery.textScalerOf(context).scale(870);
        return SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const PageHeading('Settings'),
              if (wide)
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Expanded(flex: 3, child: instances),
                    const SizedBox(width: 24),
                    Expanded(flex: 2, child: preferences),
                  ],
                )
              else ...[
                instances,
                const SizedBox(height: 24),
                preferences,
              ],
            ],
          ),
        );
      },
    );
  }
}

class _Appearance extends StatelessWidget {
  const _Appearance();
  static const _colors = [
    'Arcane blue',
    'Red',
    'Pink',
    'Purple',
    'Deep purple',
    'Indigo',
    'Blue',
    'Light blue',
    'Cyan',
    'Teal',
    'Green',
    'Light green',
    'Lime',
    'Yellow',
    'Amber',
    'Orange',
    'Deep orange',
    'Brown',
    'Blue grey',
  ];
  @override
  Widget build(BuildContext context) => SignalBuilder(
    builder: (context) {
      final vm = GetIt.instance<SettingViewModel>();
      final settings = vm.setting;
      final colors = [
        const Color(SettingEntity.defaultColor),
        ...Colors.primaries,
      ];
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Dark mode'),
            value: settings.darkMode,
            onChanged: (_) => runAction(context, vm.toggleBrightness),
          ),
          const Divider(height: 18),
          const Text('Accent color'),
          const SizedBox(height: 12),
          Wrap(
            spacing: 4,
            runSpacing: 4,
            children: [
              for (final (index, color) in colors.indexed)
                IconButton(
                  tooltip: _colors[index],
                  isSelected: color.toARGB32() == settings.color,
                  icon: Icon(Icons.circle, color: color, size: 28),
                  selectedIcon: Stack(
                    alignment: Alignment.center,
                    children: [
                      Icon(Icons.circle, color: color, size: 28),
                      Icon(
                        Icons.check,
                        color: color.computeLuminance() > .42
                            ? Colors.black
                            : Colors.white,
                        size: 18,
                      ),
                    ],
                  ),
                  onPressed: () => runAction(
                    context,
                    () => vm.updateColor(color.toARGB32()),
                  ),
                ),
            ],
          ),
        ],
      );
    },
  );
}
