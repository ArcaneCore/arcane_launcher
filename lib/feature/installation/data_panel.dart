import 'dart:io';

import 'package:arcane_launcher/core/portable_paths.dart';
import 'package:arcane_launcher/schema/server.dart';
import 'package:arcane_launcher/theme/arcane_theme.dart';
import 'package:arcane_launcher/widget/controls.dart';
import 'package:arcane_launcher/widget/dialog/panel.dart';
import 'package:arcane_launcher/widget/page_layout.dart';
import 'package:arcane_launcher/widget/switch.dart';
import 'package:get_it/get_it.dart';

import 'extraction.dart';
import 'installation_manager.dart';

class ExtractButton extends StatelessWidget {
  const ExtractButton({super.key, required this.server});
  final ServerEntity server;

  Future<void> _open(BuildContext context) async {
    final manager = GetIt.instance<InstallationManager>();
    final s = server.copyWith();
    final sets = DataSet.values.toSet();
    final recovery = File(PortablePaths(s.root).inside(extractionJournal))
        .existsSync();
    String? error;
    final started = await showPanel<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, update) {
          return ReviewPanel(
            title: Text(recovery ? 'Restore previous data' : 'Extract data'),
            width: 660,
            scrollable: true,
            content: SizedBox(
              width: 580,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  DetailRow(s.name, s.root, mono: true),
                  if (recovery)
                    const Notice(
                      'A data replacement was interrupted. Stop World and restore the previous sets before starting services.',
                    )
                  else ...[
                    DetailRow(
                      'Game client',
                      s.clientPath.isEmpty ? 'Not configured' : s.clientPath,
                      mono: true,
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'Stop World first. Only run matching extraction tools you trust. Arcane backs up the selected folders before replacing them.',
                      style: Arcane.of(context).textTheme.bodySmall,
                    ),
                    const Hairline(height: 22),
                    ArcaneSwitch(
                      checkbox: true,
                      title: const Text('All data'),
                      value: sets.length == DataSet.values.length,
                      onChanged: (v) => update(() {
                        if (v) {
                          sets.addAll(DataSet.values);
                        } else {
                          sets.clear();
                        }
                        error = null;
                      }),
                    ),
                    for (final set in DataSet.values)
                      ArcaneSwitch(
                        checkbox: true,
                        title: Text(set.folder),
                        value: sets.contains(set),
                        onChanged: (v) => update(() {
                          if (v) {
                            sets.add(set);
                          } else {
                            sets.remove(set);
                          }
                          error = null;
                        }),
                      ),
                    const SizedBox(height: 10),
                    Text(
                      'Pathfinding (mmaps) needs maps and vmaps. Existing sets are copied to temporary storage when omitted.',
                      style: Arcane.of(context).textTheme.bodySmall,
                    ),
                  ],
                  if (error != null) Notice(error!, error: true),
                ],
              ),
            ),
            actions: [
              ArcaneButton(
                autofocus: true,
                onPressed: () => Navigator.pop(context),
                child: const Text('Cancel'),
              ),
              ArcaneButton(
                tone: ButtonTone.primary,
                onPressed: sets.isEmpty
                    ? null
                    : () async {
                        try {
                          final plan = await Extraction.fromServer(s, sets);
                          if (!recovery) plan.check();
                          if (!context.mounted) return;
                          manager.extract(s, sets, recover: recovery);
                          Navigator.pop(context, true);
                        } catch (e) {
                          if (context.mounted) update(() => error = '$e');
                        }
                      },
                child: Text(recovery ? 'Restore' : 'Extract selected'),
              ),
            ],
          );
        },
      ),
    );
    if (started == true && context.mounted) {
      showFeedback(context, 'Data task started');
    }
  }

  @override
  Widget build(BuildContext context) => ArcaneButton(
    onPressed: () => _open(context),
    child: const Text('Extract data'),
  );
}
