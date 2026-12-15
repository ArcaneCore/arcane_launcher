import 'package:arcane_launcher/feature/config/audit.dart';
import 'package:arcane_launcher/feature/config/fields.dart';
import 'package:arcane_launcher/theme/arcane_theme.dart';
import 'package:arcane_launcher/widget/controls.dart';
import 'package:arcane_launcher/widget/dialog/panel.dart';
import 'package:arcane_launcher/widget/switch.dart';

const backupWarning =
    'A plain-text backup may contain credentials. Protect the instance backups folder. Restart the affected service to apply changes.';

Future<bool?> reviewConfig(
  BuildContext context, {
  required String title,
  required String path,
  required List<String> lines,
  required String action,
  String cancel = 'Keep draft',
  bool save = false,
  bool danger = false,
}) => showPanel<bool>(
  context: context,
  builder: (ctx) {
    final theme = Arcane.of(ctx);
    final cs = theme.colorScheme;
    final notes = <String>[];
    final diffs = <String>[];
    for (final line in lines) {
      if (line.startsWith('L')) {
        diffs.add(line);
      } else {
        notes.add(line);
      }
    }
    return ReviewPanel(
      title: Text(title),
      width: 740,
      scrollable: true,
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          CopyText(
            path,
            style: Arcane.code.copyWith(color: cs.onSurfaceVariant),
          ),
          if (notes.isNotEmpty) ...[
            const SizedBox(height: 14),
            for (final line in notes)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(line),
              ),
          ],
          if (diffs.isNotEmpty) ...[
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: cs.field,
                borderRadius: Arcane.controlRadius,
                border: Border.all(color: cs.outlineVariant),
              ),
              child: CopyRegion(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (final (i, line) in diffs.indexed)
                      Padding(
                        padding: EdgeInsets.only(
                          bottom: i == diffs.length - 1 ? 0 : 6,
                        ),
                        child: Text(line, style: Arcane.code),
                      ),
                  ],
                ),
              ),
            ),
          ],
          if (save) ...[
            const SizedBox(height: 14),
            Text(backupWarning, style: theme.textTheme.bodySmall),
          ],
        ],
      ),
      actions: [
        ArcaneButton(
          autofocus: danger,
          onPressed: () => Navigator.pop(ctx),
          child: Text(cancel),
        ),
        ArcaneButton(
          tone: danger ? ButtonTone.danger : ButtonTone.primary,
          onPressed: () => Navigator.pop(ctx, true),
          child: Text(action),
        ),
      ],
    );
  },
);

/// A null result cancels the entire review. The bool is the separate opt-in
/// for transferring database update responsibility.
Future<bool?> reviewTemplates(BuildContext context, ConfigAudit plan) {
  var transfer = false;
  final theme = Arcane.of(context);
  final cs = theme.colorScheme;
  return showPanel<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, update) {
        final changes = plan.changes(transferAuth: transfer);
        return ReviewPanel(
          title: Text('Templates · ${plan.server.name}'),
          width: 850,
          scrollable: true,
          content: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '${plan.files.length} configurations · Files to write · ${changes.length}',
                style: theme.textTheme.titleLarge,
              ),
              const SizedBox(height: 6),
              Text(
                plan.origin?.receipt == null
                    ? 'Review the adjacent local .conf.dist files supplied with this instance. No verified build receipt.'
                    : 'Local templates checked against the deployment receipt.',
              ),
              for (final issue in plan.issues)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(issue, style: TextStyle(color: cs.error)),
                ),
              for (final pair in plan.files) ...[
                const Hairline(height: 24),
                Text(
                  '${pair.name} · ${!pair.template.exists
                      ? "No template"
                      : !pair.live.exists
                      ? "Create from template"
                      : pair.diff.missing.isEmpty
                      ? "No missing keys"
                      : pair.diff.missing.length == 1
                      ? "Add 1 key"
                      : "Add ${pair.diff.missing.length} keys"}',
                  style: theme.textTheme.titleSmall,
                ),
                CopyText(
                  pair.live.path,
                  style: Arcane.code.copyWith(color: cs.onSurfaceVariant),
                ),
                if (pair.template.exists)
                  Text(
                    'From ${pair.name}.dist',
                    style: theme.textTheme.bodySmall,
                  ),
                if (pair.diff.extra.isNotEmpty)
                  Text(
                    'Preserve outside template · ${pair.diff.extra.map((e) => "${e.key} (L${e.number})").join(", ")}',
                  ),
                for (final rename in pair.diff.renames)
                  Text('Possible rename · $rename · compare manually'),
                for (final e in pair.diff.missing)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '+  ${e.key} = ${safeValue(e)}    ·    L${e.number}',
                          style: theme.textTheme.titleSmall.copyWith(
                            color: cs.primary,
                          ),
                        ),
                        if (safeComment(e).isNotEmpty)
                          Text(
                            safeComment(e),
                            style: theme.textTheme.bodySmall,
                          ),
                      ],
                    ),
                  ),
              ],
              const Hairline(height: 24),
              for (final text in plan.notes)
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Text(text),
                ),
              if (plan.offerAuth)
                ActionRow(
                  title: const Text(
                    'Let World update the shared local login database',
                  ),
                  subtitle: const Text(
                    'Auth · Updates.EnableDatabases 1 → 0. World already updates this schema. Both services currently request it.',
                  ),
                  trailing: ArcaneSwitch(
                    value: transfer,
                    onChanged: (v) => update(() => transfer = v),
                  ),
                ),
              if (changes.isNotEmpty) ...[
                const SizedBox(height: 10),
                Text(backupWarning, style: theme.textTheme.bodySmall),
              ],
            ],
          ),
          actions: [
            ArcaneButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Close'),
            ),
            ArcaneButton(
              tone: ButtonTone.primary,
              onPressed:
                  changes.isEmpty ||
                      plan.issues.isNotEmpty ||
                      plan.offerAuth && !transfer
                  ? null
                  : () => Navigator.pop(ctx, transfer),
              child: const Text('Apply changes'),
            ),
          ],
        );
      },
    ),
  );
}
