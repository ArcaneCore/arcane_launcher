import 'package:arcane_launcher/feature/catalog/catalog_panel.dart';
import 'package:arcane_launcher/feature/environment/environment_dialog.dart';
import 'package:arcane_launcher/page/setting/component/licenses.dart';
import 'package:arcane_launcher/page/setting/component/migration.dart';
import 'package:arcane_launcher/page/setting/component/server.dart';
import 'package:arcane_launcher/schema/setting.dart';
import 'package:arcane_launcher/theme/arcane_theme.dart';
import 'package:arcane_launcher/view_model/setting_view_model.dart';
import 'package:arcane_launcher/widget/card.dart';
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
      Container(
        height: 1,
        color: const Color(0x38ffffff),
        margin: const EdgeInsets.symmetric(vertical: 16),
      ),
      option(LucideIcons.wrench, 'Environment', () => showEnvironment(context)),
      option(
        LucideIcons.library,
        'Extension sources',
        () => showCatalog(context),
      ),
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
      ),
    ];
    return LayoutBuilder(
      builder: (context, box) {
        final scale = MediaQuery.textScalerOf(context).scale(1);
        final compact = box.maxWidth < scale * 810;
        final body = ArcaneCard(
          padding: EdgeInsets.all(compact ? 18 : 28),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (compact)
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
                )
              else
                Text(
                  instances ? 'Manage instances' : 'Theme',
                  style: Arcane.display(28)
                      .copyWith(color: theme.colorScheme.onSurface),
                ),
              const SizedBox(height: 18),
              if (instances) const ServersPage() else const _Appearance(),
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
                ...options.skip(3),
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
                crossAxisAlignment: CrossAxisAlignment.start,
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
                  Expanded(child: SingleChildScrollView(child: body)),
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
    'Arcane gold',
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
                if (dark) const SizedBox(width: 18),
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
          const Hairline(height: 46),
          Row(
            children: [
              Expanded(
                child: Text('Accent color', style: theme.textTheme.titleLarge),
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
                    const {0, 1, 5, 9, 10, 17, 19}.contains(index))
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
    return Pressable(
      onPressed: onTap,
      selected: selected,
      child: AnimatedContainer(
        duration: feedbackTime(context),
        decoration: BoxDecoration(
          borderRadius: Arcane.panelRadius,
          border: Border.all(
            width: 2,
            color: selected ? cs.primary : cs.outlineVariant,
          ),
        ),
        padding: const EdgeInsets.all(4),
        child: ClipRRect(
          borderRadius: Arcane.controlRadius,
          child: Stack(
            alignment: Alignment.bottomLeft,
            children: [
              AspectRatio(
                aspectRatio: 1.75,
                child: Image.asset(
                  dark ? 'asset/frost.png' : 'asset/gateway.png',
                  fit: BoxFit.cover,
                  excludeFromSemantics: true,
                ),
              ),
              Positioned.fill(
                child: DecoratedBox(
                  decoration: const BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        Color(0x00071020),
                        Color(0x26071020),
                        Color(0xf9071020),
                      ],
                      stops: [0, .53, 1],
                    ),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.all(14),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        dark ? 'Dark mode' : 'Light mode',
                        style: theme.textTheme.titleMedium.copyWith(
                          color: Arcane.imageInk,
                        ),
                      ),
                    ),
                    if (selected)
                      const Icon(
                        LucideIcons.circleCheck,
                        size: 18,
                        color: Arcane.gold,
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
