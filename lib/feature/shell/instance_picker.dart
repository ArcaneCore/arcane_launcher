import 'package:arcane_launcher/feature/shell/navigation.dart';
import 'package:arcane_launcher/page/setting/component/server.dart';
import 'package:arcane_launcher/schema/server.dart';
import 'package:arcane_launcher/theme/arcane_theme.dart';
import 'package:arcane_launcher/view_model/server_view_model.dart';
import 'package:arcane_launcher/widget/input.dart';
import 'package:arcane_launcher/widget/run_action.dart';
import 'package:get_it/get_it.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:signals/signals_flutter.dart';

Future<void> pickInstance(BuildContext context) async {
  final vm = GetIt.instance<ServerViewModel>();
  final choice = await showDialog<ServerEntity>(
    context: context,
    builder: (_) => const _Picker(),
  );
  if (!context.mounted || choice == null) return;
  if (choice.id == null) {
    await showServerEditor(context);
  } else if (choice.id != vm.activeServer.id) {
    await runAction(context, () => vm.activate(choice));
  }
}

class _Picker extends StatefulWidget {
  const _Picker();
  @override
  State<_Picker> createState() => _PickerState();
}

class _PickerState extends State<_Picker> {
  String query = '';

  Iterable<ServerEntity> _matches(ServerViewModel vm) => vm.servers.where(
    (s) => '${s.name} ${s.details} ${s.root} ${s.realmList}'
        .toLowerCase()
        .contains(query),
  );

  @override
  Widget build(BuildContext context) {
    final vm = GetIt.instance<ServerViewModel>();
    final cs = Theme.of(context).colorScheme;
    return Dialog(
      shape: const RoundedRectangleBorder(borderRadius: Arcane.panelRadius),
      insetPadding: const EdgeInsets.all(20),
      child: SizedBox(
        width: 510,
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'Switch instance',
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                  ),
                  IconButton(
                    tooltip: 'Close',
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(LucideIcons.x),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              ArcaneInput(
                placeholder: 'Search instances',
                icon: LucideIcons.search,
                autofocus: true,
                onChanged: (v) =>
                    setState(() => query = v.trim().toLowerCase()),
                onSubmitted: (_) {
                  final match = _matches(vm).firstOrNull;
                  if (match != null) Navigator.pop(context, match);
                },
              ),
              const SizedBox(height: 12),
              Flexible(
                child: SignalBuilder(
                  builder: (context) {
                    final choices = _matches(vm).toList();
                    if (choices.isEmpty) {
                      return Padding(
                        padding: const EdgeInsets.all(16),
                        child: Text(
                          vm.servers.isEmpty
                              ? 'No instances registered'
                              : 'No matching instances',
                        ),
                      );
                    }
                    return ListView.builder(
                      shrinkWrap: true,
                      itemCount: choices.length,
                      itemBuilder: (context, index) {
                        final server = choices[index];
                        return ListTile(
                          selected: server.active,
                          shape: const RoundedRectangleBorder(
                            borderRadius: Arcane.controlRadius,
                          ),
                          selectedTileColor: cs.primary.withValues(alpha: .09),
                          leading: Icon(
                            server.local
                                ? LucideIcons.server
                                : LucideIcons.monitor,
                          ),
                          title: Text(
                            server.name,
                            overflow: TextOverflow.ellipsis,
                          ),
                          subtitle: Text(
                            '${server.details}\n${server.root.isEmpty ? server.realmList : server.root}',
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                          trailing: server.active
                              ? const Icon(LucideIcons.check)
                              : null,
                          onTap: () => Navigator.pop(context, server),
                        );
                      },
                    );
                  },
                ),
              ),
              const Divider(height: 16),
              TextButton.icon(
                onPressed: () => Navigator.pop(context, ServerEntity()),
                icon: const Icon(LucideIcons.plus),
                label: const Text('Add instance'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
