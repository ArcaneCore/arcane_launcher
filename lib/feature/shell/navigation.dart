import 'package:arcane_launcher/schema/server.dart';
import 'package:arcane_launcher/theme/arcane_theme.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

enum LauncherSection {
  home('Home', LucideIcons.house),
  instance('Instance info', LucideIcons.server),
  config('Configuration', LucideIcons.slidersHorizontal),
  tools('External tools', LucideIcons.blocks),
  settings('Settings', LucideIcons.settings),
  console('Console', LucideIcons.terminal);

  const LauncherSection(this.label, this.icon);
  final String label;
  final IconData icon;

  String title(ServerEntity server) =>
      this == instance && server.hasSource ? 'Source & paths' : label;

  bool visible(ServerEntity server) => switch (this) {
    console => server.id != null && server.local,
    instance => server.id != null,
    config =>
      server.id != null &&
          (server.local ||
              server.authServerConfig.isNotEmpty ||
              server.worldServerConfig.isNotEmpty),
    _ => true,
  };
}

extension InstanceDisplay on ServerEntity {
  bool get hasSource => local && mode == InstanceMode.source;
  String get displayMode => !local
      ? 'Client only'
      : hasSource
      ? 'Source'
      : 'Prebuilt';
  String get displayAdapter =>
      adapter == 'azerothcore' ? 'AzerothCore' : 'Generic';
  String get details => [
    if (local) displayAdapter,
    displayMode,
    if (version.isNotEmpty) version,
  ].join('  ·  ');
}
