import 'package:arcane_launcher/feature/environment/environment_dialog.dart';
import 'package:arcane_launcher/page/setting/component/migration.dart';
import 'package:arcane_launcher/page/setting/component/server.dart';
import 'package:arcane_launcher/schema/setting.dart';
import 'package:arcane_launcher/theme/arcane_theme.dart';
import 'package:arcane_launcher/view_model/setting_view_model.dart';
import 'package:arcane_launcher/widget/controls.dart';
import 'package:arcane_launcher/widget/dialog/panel.dart';
import 'package:arcane_launcher/widget/page_layout.dart';
import 'package:arcane_launcher/widget/run_action.dart';
import 'package:flutter/foundation.dart' show LicenseRegistry;
import 'package:get_it/get_it.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:signals/signals_flutter.dart';

class SettingPage extends StatefulWidget {
  const SettingPage({super.key});

  @override
  State<SettingPage> createState() => _SettingPageState();
}

class _SettingPageState extends State<SettingPage> {
  bool instances = false;
  @override
  Widget build(BuildContext context) {
    final theme = Arcane.of(context);
    Widget option(
      IconData icon,
      String title,
      VoidCallback action, {
      bool? selected,
    }) => ActionRow(
      leading: Icon(
        icon,
        size: 18,
        color: selected == true ? theme.colorScheme.primary : null,
      ),
      title: Text(title),
      selected: selected,
      onTap: action,
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
      trailing: selected == null
          ? const Icon(LucideIcons.arrowUpRight, size: 14)
          : null,
    );
    final options = [
      option(
        LucideIcons.palette,
        'Appearance',
        () => setState(() => instances = false),
        selected: !instances,
      ),
      option(
        LucideIcons.layers,
        'Instances',
        () => setState(() => instances = true),
        selected: instances,
      ),
      const Hairline(height: 28),
      option(LucideIcons.wrench, 'Environment', () => showEnvironment(context)),
      option(
        LucideIcons.folderOpen,
        'Portable paths',
        () => showPortablePaths(context),
      ),
      option(
        LucideIcons.keyboard,
        'Keyboard shortcuts',
        () => _shortcuts(context),
      ),
      option(
        LucideIcons.info,
        'About',
        () => showPanel<void>(
          context: context,
          builder: (context) => ReviewPanel(
            title: const Text('Arcane Launcher'),
            content: const Text('Version 1.0.0+1'),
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
      ),
    ];
    final body = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          instances ? 'Manage instances' : 'Theme',
          style: theme.textTheme.headlineSmall,
        ),
        const SizedBox(height: 18),
        if (instances) const ServersPage() else const _Appearance(),
      ],
    );
    return LayoutBuilder(
      builder: (context, box) {
        if (box.maxWidth < MediaQuery.textScalerOf(context).scale(770)) {
          return SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const PageHeading('Settings'),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    for (final (title, value) in [
                      ('Appearance', false),
                      ('Instances', true),
                    ])
                      ArcaneSegment(
                        title,
                        selected: instances == value,
                        onSelect: () => setState(() => instances = value),
                      ),
                  ],
                ),
                const SizedBox(height: 20),
                body,
                const Hairline(height: 32),
                ...options.skip(3),
              ],
            ),
          );
        }
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: MediaQuery.textScalerOf(context).scale(246),
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [const PageHeading('Settings'), ...options],
                ),
              ),
            ),
            const Hairline.vertical(width: 64),
            Expanded(child: SingleChildScrollView(child: body)),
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
            if (items == null) {
              return const Center(child: CupertinoActivityIndicator());
            }
            return ListView.builder(
              itemCount: items.length,
              itemBuilder: (context, i) {
                final entry = items[i];
                return Disclosure(
                  title: Text(entry.packages.join(', ')),
                  children: [
                    CopyText(
                      entry.paragraphs.map((p) => p.text).join('\\n\\n'),
                    ),
                  ],
                );
              },
            );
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

  void _shortcuts(BuildContext context) => showPanel<void>(
    context: context,
    builder: (context) => ReviewPanel(
      title: const Text('Keyboard shortcuts'),
      scrollable: true,
      content: SizedBox(
        width: 400,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final (label, key) in const [
              ('Add instance', 'Ctrl + N'),
              ('Switch instance', 'Ctrl + I'),
              ('Activity', 'Ctrl + J'),
              ('Navigate pages', 'Alt + 1–5'),
              ('Service console', 'Alt + 6'),
              ('Filter settings or tools', 'Ctrl + F'),
              ('Save changes', 'Ctrl + S'),
              ('Close dialog', 'Esc'),
            ])
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Row(
                  children: [
                    Expanded(child: Text(label)),
                    const SizedBox(width: 12),
                    DecoratedBox(
                      decoration: BoxDecoration(
                        color: Arcane.of(context)
                            .colorScheme
                            .surfaceContainerLow,
                        borderRadius: Arcane.controlRadius,
                        border: Border.all(
                          color: Arcane.of(context).colorScheme.outlineVariant,
                        ),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          vertical: 4,
                          horizontal: 10,
                        ),
                        child: Text(key, style: Arcane.code),
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
      actions: [
        ArcaneButton(
          tone: ButtonTone.quiet,
          onPressed: () => Navigator.pop(context),
          child: const Text('Close'),
        ),
      ],
    ),
  );
}

class _Appearance extends StatefulWidget {
  const _Appearance();

  @override
  State<_Appearance> createState() => _AppearanceState();
}

class _AppearanceState extends State<_Appearance> {
  bool expanded = false;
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
        ...ArcanePalette.accents,
      ];
      final theme = Arcane.of(context);
      final cs = theme.colorScheme;
      final selected = colors.indexWhere(
        (color) => color.toARGB32() == settings.color,
      );
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              for (final dark in [false, true]) ...[
                if (dark) const SizedBox(width: 12),
                Expanded(
                  child: _ModePreview(
                    dark: dark,
                    selected: settings.darkMode == dark,
                    onTap: () {
                      if (settings.darkMode != dark) {
                        runAction(context, vm.toggleBrightness);
                      }
                    },
                  ),
                ),
              ],
            ],
          ),
          const Hairline(height: 36),
          Row(
            children: [
              Expanded(
                child: Text('Accent color', style: theme.textTheme.titleSmall),
              ),
              Text(
                selected < 0 ? 'Custom' : _colors[selected],
                style: theme.textTheme.bodySmall,
              ),
            ],
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              for (final (index, color) in colors.indexed)
                if (expanded ||
                    index == selected ||
                    const {0, 4, 8, 9, 14, 16, 18}.contains(index))
                  ArcaneIconButton(
                    tooltip: _colors[index],
                    selected: selected == index,
                    icon: Container(
                      width: 30,
                      height: 30,
                      padding: const EdgeInsets.all(3),
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        border: Border.all(
                          width: 2,
                          color: index == selected
                              ? cs.onSurface
                              : ArcanePalette.transparent,
                        ),
                      ),
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: color,
                          shape: BoxShape.circle,
                        ),
                        child: index == selected
                            ? Icon(
                                LucideIcons.check,
                                color: color.computeLuminance() > .32
                                    ? ArcanePalette.black
                                    : ArcanePalette.white,
                                size: 14,
                              )
                            : null,
                      ),
                    ),
                    onPressed: () => runAction(
                      context,
                      () => vm.updateColor(color.toARGB32()),
                    ),
                  ),
              ArcaneButton(
                tone: ButtonTone.quiet,
                onPressed: () => setState(() => expanded = !expanded),
                child: Text(expanded ? 'Fewer colors' : 'All colors'),
              ),
            ],
          ),
        ],
      );
    },
  );
}

class _ModePreview extends StatelessWidget {
  const _ModePreview({
    required this.dark,
    required this.selected,
    required this.onTap,
  });
  final bool dark, selected;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final theme = Arcane.of(context);
    final cs = theme.colorScheme;
    final window = dark ? Arcane.dusk : ArcanePalette.white;
    return Semantics(
      selected: selected,
      child: Pressable(
        onPressed: onTap,
        child: Column(
          children: [
            AnimatedContainer(
              duration: feedbackTime(context),
              decoration: BoxDecoration(
                borderRadius: Arcane.controlRadius,
                border: Border.all(
                  width: 2,
                  color: selected ? cs.primary : cs.outlineVariant,
                ),
              ),
              padding: const EdgeInsets.all(3),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(6),
                child: Stack(
                  alignment: Alignment.bottomCenter,
                  children: [
                    SizedBox(
                      width: double.infinity,
                      height: (MediaQuery.sizeOf(context).width * .135).clamp(
                        92,
                        176,
                      ),
                      child: Image.asset(
                        dark ? 'asset/frost.png' : 'asset/gateway.png',
                        alignment: const Alignment(.65, -.72),
                        fit: BoxFit.cover,
                        excludeFromSemantics: true,
                      ),
                    ),
                    ColoredBox(
                      color: window,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 10,
                        ),
                        child: Row(
                          children: [
                            for (final length in [2, 1, 1])
                              Expanded(
                                flex: length,
                                child: Container(
                                  height: 6,
                                  margin: const EdgeInsets.only(right: 4),
                                  decoration: BoxDecoration(
                                    color: length == 2
                                        ? cs.primary
                                        : (dark
                                                  ? ArcanePalette.white
                                                  : ArcanePalette.black)
                                              .withValues(alpha: .22),
                                    borderRadius: Arcane.controlRadius,
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 8),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (selected) ...[
                  Icon(LucideIcons.circleCheck, size: 16, color: cs.primary),
                  const SizedBox(width: 6),
                ],
                Flexible(
                  child: Text(
                    dark ? 'Dark mode' : 'Light mode',
                    style: theme.textTheme.titleSmall,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
