import 'package:arcane_launcher/page/config/config.dart';
import 'package:arcane_launcher/page/launcher/component/auth_server.dart';
import 'package:arcane_launcher/page/launcher/component/mysqld.dart';
import 'package:arcane_launcher/page/launcher/component/world_server.dart';
import 'package:arcane_launcher/page/setting/component/migration.dart';
import 'package:arcane_launcher/page/setting/setting.dart';
import 'package:arcane_launcher/schema/server.dart';
import 'package:arcane_launcher/theme/arcane_theme.dart';
import 'package:arcane_launcher/view_model/application_view_model.dart';
import 'package:arcane_launcher/view_model/auth_server_view_model.dart';
import 'package:arcane_launcher/view_model/config_view_model.dart';
import 'package:arcane_launcher/view_model/game_view_model.dart';
import 'package:arcane_launcher/view_model/mysqld_view_model.dart';
import 'package:arcane_launcher/view_model/server_view_model.dart';
import 'package:arcane_launcher/view_model/world_server_view_model.dart';
import 'package:arcane_launcher/widget/dropdown.dart';
import 'package:arcane_launcher/widget/log_view.dart';
import 'package:arcane_launcher/widget/page_layout.dart';
import 'package:arcane_launcher/widget/run_action.dart';
import 'package:arcane_launcher/widget/service_tile.dart';
import 'package:arcane_launcher/widget/start_button.dart';
import 'package:get_it/get_it.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:signals/signals_flutter.dart';

class LauncherPage extends StatelessWidget {
  const LauncherPage({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: ArcanePageLayout(
        sidebar: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Image.asset('asset/world-of-warcraft.png', fit: BoxFit.cover),
            const ServiceTileDivider(label: 'Core Services'),
            const MysqldTile(),
            const WorldServerTile(),
            const AuthServerTile(),
            const ServiceTileDivider(label: 'Settings'),
            ServiceTile(
              leading: const Icon(LucideIcons.toggleRight),
              name: 'Emulator Config',
              trailing: const SizedBox(),
              onChanged: () => navigateConfigPage(context),
            ),
            ServiceTile(
              leading: const Icon(LucideIcons.settings),
              name: 'Settings',
              trailing: const SizedBox(),
              onChanged: () => navigateSettingPage(context),
            ),
            const Expanded(child: _ApplicationTile()),
            const ServiceTileDivider(label: 'Servers'),
            const _ServerSelect(),
            const SizedBox(height: Arcane.space8),
            _GameStarter(),
          ],
        ),
        content: Column(
          children: [
            const PortableNotice(),
            Expanded(
              child: SignalBuilder(
                builder: (context) {
                  return ArcaneLogView(
                    key: ValueKey(
                      GetIt.instance<ServerViewModel>().activeServer.id,
                    ),
                    watermark: 'MYSQLD',
                    logs: GetIt.instance.get<MysqldViewModel>().info.logs,
                  );
                },
              ),
            ),
            const SizedBox(height: Arcane.space16),
            Expanded(
              child: _serviceLog(
                'WORLD SERVER',
                GetIt.instance<WorldServerViewModel>(),
              ),
            ),
            const SizedBox(height: Arcane.space16),
            Expanded(
              child: _serviceLog(
                'AUTH SERVER',
                GetIt.instance<AuthServerViewModel>(),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _serviceLog(String title, ConfigViewModel vm) {
    return SignalBuilder(
      builder: (context) {
        final server = vm.servers.activeServer;
        final logs = vm.info.logs;
        if (server.id == null ||
            vm.busy(server.id!) ||
            logs.isNotEmpty ||
            vm.log(server).isEmpty) {
          return ArcaneLogView(
            key: ValueKey((server.id, vm.log(server))),
            watermark: title,
            logs: logs,
            path: vm.log(server),
          );
        }
        return FutureBuilder<List<String>>(
          key: ValueKey((server.id, vm.log(server))),
          future: vm.history(server),
          builder: (context, snapshot) => ArcaneLogView(
            watermark: '$title · HISTORY',
            path: vm.log(server),
            logs: snapshot.data ?? const [],
          ),
        );
      },
    );
  }

  void navigateConfigPage(BuildContext context) {
    Navigator.of(context)
        .push(MaterialPageRoute(builder: (context) => const ConfigPage()));
  }

  void navigateSettingPage(BuildContext context) {
    Navigator.of(context)
        .push(MaterialPageRoute(builder: (context) => const SettingPage()));
  }
}

class _ApplicationTile extends StatelessWidget {
  const _ApplicationTile();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final onSurface = theme.colorScheme.onSurface.withValues(alpha: 0.25);
    return SignalBuilder(
      builder: (context) {
        final vm = GetIt.instance.get<ApplicationViewModel>();
        final apps = vm.applications;
        if (apps.isEmpty) return const SizedBox();
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const ServiceTileDivider(label: 'Applications'),
            Expanded(
              child: ListView.builder(
                itemBuilder: (context, index) {
                  return ServiceTile(
                    leading: const Icon(LucideIcons.blocks),
                    name: apps[index].name,
                    trailing: Icon(LucideIcons.externalLink, color: onSurface),
                    onChanged: () => runAction(context, () => vm.start(index)),
                  );
                },
                itemCount: apps.length,
              ),
            ),
          ],
        );
      },
    );
  }
}

class _ServerSelect extends StatefulWidget {
  const _ServerSelect();

  @override
  State<_ServerSelect> createState() => _ServerSelectState();
}

class _ServerSelectState extends State<_ServerSelect> {
  final controller = ArcaneDropdownController();

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return ArcaneDropdown(
      controller: controller,
      width: 288,
      builder: (context) {
        return SignalBuilder(
          builder: (context) {
            final list = GetIt.instance.get<ServerViewModel>().servers;
            return ListView.builder(
              shrinkWrap: true,
              itemBuilder: (context, index) {
                return ListTile(
                  title: Text(
                    list[index].name,
                    overflow: TextOverflow.ellipsis,
                  ),
                  selected: list[index].active,
                  onTap: () => selectServer(list[index]),
                );
              },
              itemCount: list.length,
            );
          },
        );
      },
      child: AnimatedBuilder(
        animation: controller,
        builder: (context, child) {
          return Container(
            decoration: BoxDecoration(
              border: Border.all(color: Arcane.border(cs)),
              borderRadius: BorderRadius.circular(Arcane.radiusControl),
            ),
            padding: const EdgeInsets.all(Arcane.space8),
            child: Row(
              children: [
                Expanded(
                  child: SignalBuilder(
                    builder: (context) {
                      final server = GetIt.instance
                          .get<ServerViewModel>()
                          .activeServer;
                      return Text(
                        server.id == null ? 'Select an instance' : server.name,
                        overflow: TextOverflow.ellipsis,
                      );
                    },
                  ),
                ),
                AnimatedRotation(
                  turns: controller.showOverlay ? 0.5 : 0,
                  duration: Arcane.duration,
                  child: const Icon(LucideIcons.chevronDown),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  void selectServer(ServerEntity server) {
    runAction(
      context,
      () => GetIt.instance.get<ServerViewModel>().activate(server),
    );
    controller.removeOverlayEntry();
  }
}

class _GameStarter extends StatelessWidget {
  const _GameStarter();

  @override
  Widget build(BuildContext context) {
    return SignalBuilder(
      builder: (context) {
        final gameVM = GetIt.instance.get<GameViewModel>();
        return ArcaneStartButton(
          onPlay: () => runAction(context, gameVM.startGame),
          loading: gameVM.loading,
          loadingLabel: gameVM.stopping ? 'STOPPING...' : 'STARTING...',
          optionsBuilder: (overlayContext, close) => Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (gameVM.loading && !gameVM.stopping)
                ListTile(
                  title: const Text('Cancel Startup'),
                  onTap: () {
                    gameVM.cancel();
                    close();
                  },
                ),
              ListTile(
                title: const Text('Start All Services'),
                onTap: () {
                  runAction(context, gameVM.startServices);
                  close();
                },
              ),
              ListTile(
                title: const Text('Stop All Services'),
                onTap: () {
                  runAction(context, gameVM.stopServices);
                  close();
                },
              ),
              const Divider(),
              ListTile(
                title: const Text('Launch Client'),
                onTap: () {
                  runAction(context, gameVM.startClient);
                  close();
                },
              ),
            ],
          ),
        );
      },
    );
  }
}
