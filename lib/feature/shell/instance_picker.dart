import 'package:arcane_launcher/feature/shell/navigation.dart';
import 'package:arcane_launcher/page/setting/component/server.dart';
import 'package:arcane_launcher/schema/server.dart';
import 'package:arcane_launcher/theme/arcane_theme.dart';
import 'package:arcane_launcher/view_model/server_view_model.dart';
import 'package:arcane_launcher/widget/controls.dart';
import 'package:arcane_launcher/widget/dialog/panel.dart';
import 'package:arcane_launcher/widget/input.dart';
import 'package:arcane_launcher/widget/page_layout.dart';
import 'package:arcane_launcher/widget/run_action.dart';
import 'package:get_it/get_it.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:signals/signals_flutter.dart';

Future<void> pickInstance(BuildContext context) async {
  final vm = GetIt.instance<ServerViewModel>();
  final choice = await showPanel<ServerEntity>(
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
    return DesktopPanel(
      child: SizedBox(
        width: 560,
        child: Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const PanelHeading(Text('Switch instance')),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 20, 20, 4),
                child: ArcaneInput(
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
              ),
              const SizedBox(height: 12),
              Flexible(
                child: SignalBuilder(
                  builder: (context) {
                    final choices = _matches(vm).toList();
                    if (choices.isEmpty) {
                      return EmptyState(
                        LucideIcons.layers,
                        vm.servers.isEmpty
                            ? 'No instances registered'
                            : 'No matching instances',
                      );
                    }
                    return ListView.builder(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      shrinkWrap: true,
                      itemCount: choices.length,
                      itemBuilder: (context, index) {
                        final server = choices[index];
                        return ActionRow(
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 11,
                          ),
                          selected: server.active,

                          leading: Icon(
                            server.local
                                ? LucideIcons.server
                                : LucideIcons.monitor,
                          ),
                          title: Text(
                            server.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          subtitle: Text(
                            '${server.details}\n${server.root.isEmpty ? server.realmList : server.root}',
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                          trailing: server.active
                              ? Icon(
                                  LucideIcons.check,
                                  color: Arcane.of(context).colorScheme.primary,
                                )
                              : null,
                          onTap: () => Navigator.pop(context, server),
                        );
                      },
                    );
                  },
                ),
              ),
              const Hairline(height: 16),
              ArcaneButton(
                tone: ButtonTone.quiet,
                onPressed: () => Navigator.pop(context, ServerEntity()),
                icon: const Icon(LucideIcons.plus),
                child: const Text('Add instance'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
