import 'package:arcane_launcher/feature/catalog/catalog.dart';
import 'package:arcane_launcher/feature/installation/checkout.dart';
import 'package:arcane_launcher/feature/version/candidate.dart';
import 'package:arcane_launcher/feature/version/files.dart';
import 'package:arcane_launcher/theme/arcane_theme.dart';
import 'package:arcane_launcher/widget/controls.dart';
import 'package:arcane_launcher/widget/dialog/panel.dart';
import 'package:arcane_launcher/widget/form_item.dart';
import 'package:arcane_launcher/widget/input.dart';
import 'package:arcane_launcher/widget/page_layout.dart';
import 'package:file_picker/file_picker.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:path/path.dart' as p;

import 'module_manager.dart';
import 'requirements.dart';

typedef PendingChange = (String, ModuleChange);

class ModuleSourceForm extends StatefulWidget {
  const ModuleSourceForm({
    super.key,
    this.entry,
    this.local = false,
    this.track,
  });
  final CatalogEntry? entry;
  final bool local;
  final MapEntry<String, Json>? track;
  @override
  State<ModuleSourceForm> createState() => _ModuleSourceFormState();
}

class _ModuleSourceFormState extends State<ModuleSourceForm> {
  late final url = TextEditingController(
    text:
        widget.entry?.resource.repository ?? widget.track?.value['repository'],
  );
  late final name = TextEditingController(
    text:
        widget.track?.key ??
        (url.text.isEmpty
            ? ''
            : p.posix.basename(repositoryIdentity(url.text))),
  );
  late final branch = TextEditingController(
    text:
        widget.entry?.resource.branch ??
        ((widget.track?.value['branch'] ?? '') != ''
            ? widget.track!.value['branch']
            : 'master'),
  );
  final commit = TextEditingController();
  String? error;
  @override
  void dispose() {
    for (final field in [url, name, branch, commit]) {
      field.dispose();
    }
    super.dispose();
  }

  void submit() {
    try {
      final id = moduleId(name.text.trim());
      final location = url.text.trim();
      final pin = commit.text.trim();
      if (widget.local && !p.isAbsolute(location)) {
        throw const FormatException('Select an absolute module path.');
      }
      final source = InstallSource(location, branch.text.trim());
      if (!widget.local) source.validate();
      if (pin.isNotEmpty && !RegExp(r'^[0-9a-f]{40}$').hasMatch(pin)) {
        throw const FormatException('Expected a full Git commit.');
      }
      Navigator.pop(context, (
        id,
        ModuleChange(
          widget.local
              ? ModuleAction.register
              : widget.track != null
              ? ModuleAction.track
              : ModuleAction.add,
          source: widget.local ? null : source,
          entry: widget.entry,
          directory: widget.local ? location : null,
          commit: pin.isEmpty ? null : pin,
        ),
      ));
    } catch (e) {
      setState(() => error = e is FormatException ? e.message : '$e');
    }
  }

  @override
  Widget build(BuildContext context) => ReviewPanel(
    title: Text(
      widget.local
          ? 'Register local module'
          : widget.track != null
          ? 'Track branch'
          : 'Add Git module',
    ),
    scrollable: true,
    content: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (error != null) Notice(error!, error: true),
        if (widget.entry != null) DetailRow('Source', widget.entry!.key),
        if (widget.track != null)
          DetailRow('Module', widget.track!.key)
        else
          ArcaneFormItem(
            label: 'Module folder',
            stacked: true,
            child: ArcaneInput(
              key: const ValueKey('module-name'),
              controller: name,
            ),
          ),
        if (widget.entry != null || widget.track != null)
          DetailRow('Repository', url.text, mono: true)
        else
          ArcaneFormItem(
            label: widget.local
                ? 'Local directory containing src/'
                : 'HTTPS or local Git repository',
            stacked: true,
            child: ArcaneInput(
              key: const ValueKey('module-path'),
              controller: url,
              trailing: ArcaneIconButton(
                semanticLabel: 'Choose directory',
                icon: const Icon(LucideIcons.folderOpen),
                onPressed: () async {
                  final path = await FilePicker.platform.getDirectoryPath();
                  if (!mounted || path == null) return;
                  url.text = path;
                  if (name.text.trim().isEmpty) name.text = p.basename(path);
                },
              ),
            ),
          ),
        if (!widget.local) ...[
          ArcaneFormItem(
            label: 'Tracking branch',
            stacked: true,
            child: ArcaneInput(controller: branch),
          ),
          if (widget.track == null)
            ArcaneFormItem(
              label: 'Pin to commit (optional, overrides branch)',
              stacked: true,
              child: ArcaneInput(controller: commit),
            ),
        ],
        const SizedBox(height: 4),
        Text(
          widget.local
              ? 'Arcane reads the selected files without creating a repository.'
              : 'Review fetches a separate copy. Build only trusted code.',
          style: Arcane.of(context).textTheme.bodySmall,
        ),
      ],
    ),
    actions: [
      ArcaneButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      ArcaneButton(
        tone: ButtonTone.primary,
        onPressed: submit,
        child: const Text('Add to plan'),
      ),
    ],
  );
}

enum PlanDecision {
  save,
  world,
  all;

  BuildTarget? get target => switch (this) {
    save => null,
    world => BuildTarget.world,
    all => BuildTarget.all,
  };
}

Future<PlanDecision?> reviewModules(
  BuildContext context,
  String name,
  ModulePlan plan,
) => showPanel<PlanDecision>(
  context: context,
  builder: (ctx) {
    final core = plan.state.core;
    final blocked = plan.problems;
    return ReviewPanel(
      title: const Text('Review module plan'),
      width: 750,
      scrollable: true,
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          DetailRow('Instance', '$name · ${plan.instance}'),
          DetailRow(
            'Local core',
            core.head.isEmpty
                ? 'Local files · ${plan.state.content}'
                : '${core.record["repository"]} ${core.branch}\n${core.head}',
            mono: true,
          ),
          if (core.dirty) const Notice('Includes local core changes.'),
          for (final reason in blocked) Notice(reason, error: true),
          Text(
            '${plan.state.enabled.length} enabled · one build',
            style: Arcane.of(context).textTheme.titleMedium,
          ),
          const Hairline(height: 20),
          for (final line in plan.summary)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: CopyText(line),
            ),
          if (blocked.isEmpty)
            const Notice(
              'A changed selection requires fresh approval for automatic builds. Building runs this code with your permissions. Deployment requires separate confirmation and backup. Choose all targets for a first deployment or a changed core.',
            ),
        ],
      ),
      actions: [
        ArcaneButton(
          onPressed: () => Navigator.pop(ctx),
          child: const Text('Back'),
        ),
        if (blocked.isEmpty) ...[
          ArcaneButton(
            onPressed: () => Navigator.pop(ctx, PlanDecision.save),
            child: const Text('Save plan'),
          ),
          ArcaneButton(
            onPressed: () => Navigator.pop(ctx, PlanDecision.all),
            child: const Text('Build all'),
          ),
          ArcaneButton(
            tone: ButtonTone.primary,
            onPressed: () => Navigator.pop(ctx, PlanDecision.world),
            child: const Text('Build World'),
          ),
        ],
      ],
    );
  },
);

class ModuleDetails extends StatelessWidget {
  const ModuleDetails({
    super.key,
    required this.entry,
    required this.assessment,
    required this.canManage,
    required this.matches,
  });
  final CatalogEntry entry;
  final Assessment assessment;
  final bool canManage;
  final List<String> matches;
  @override
  Widget build(BuildContext context) {
    final r = entry.resource, d = r.data;
    final c = d['compatibility'] as Map? ?? {};
    final bots = isPlayerbots(r.name, r.repository!);
    final blocked = assessment.status == Compatibility.incompatible;
    return ReviewPanel(
      title: Text(r.name),
      width: 710,
      scrollable: true,
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            assessment.status.title,
            style: Arcane.of(context).textTheme.titleMedium,
          ),
          if (blocked)
            Notice(assessment.reason, error: true)
          else ...[
            const SizedBox(height: 4),
            Text(
              assessment.reason,
              style: Arcane.of(context).textTheme.bodySmall,
            ),
          ],
          if (r.description.isNotEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Text(r.description),
            ),
          DetailRow('Source', '${entry.source.name} · ${entry.key}'),
          DetailRow('Repository', r.repository!, mono: true),
          DetailRow('Branch', r.branch ?? 'Choose before fetching'),
          if (d['author'] != null)
            DetailRow('Author', '${d["author"]} · ★ ${d["stars"]}'),
          DetailRow(
            'Core',
            bots
                ? '$botsCore · $botsBranch'
                : [
                    (c['adapters'] as List?)?.join(', ') ?? 'Not specified',
                    c['repository'],
                    c['branch'],
                    c['commit'],
                  ].whereType<String>().join(' · '),
          ),
          if (c['verified'] != null)
            DetailRow(
              'Source test',
              '${c["verified"]["core_commit"]}\n${c["verified"]["module_commit"]}\n${c["verified"]["toolchain"]} · ${c["verified"]["date"]}',
              mono: true,
            ),
          DetailRow('Build', 'Static C++ · rebuild World'),
          for (final item in const {
            'dependencies': 'Requires',
            'conflicts': 'Conflicts',
            'configuration': 'Configuration',
            'manual_steps': 'Manual steps',
          }.entries)
            DetailRow(
              item.value,
              (d[item.key] as List?)?.join('\n') ?? 'Not declared',
            ),
          DetailRow('Database', switch (d['database']?['contains_sql']) {
            true => 'SQL included',
            false => 'No SQL declared',
            _ => 'Unknown · check module files',
          }),
          const SizedBox(height: 14),
          Text(
            'Catalog information comes from the source. Review the exact checkout before trusting it.',
            style: Arcane.of(context).textTheme.bodySmall,
          ),
          if (canManage && !blocked)
            for (final id in matches)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: ArcaneButton(
                    onPressed: () => Navigator.pop(context, id),
                    child: Text('Attach details to $id'),
                  ),
                ),
              ),
        ],
      ),
      actions: [
        ArcaneButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Close'),
        ),
        if (canManage && !blocked)
          ArcaneButton(
            tone: ButtonTone.primary,
            onPressed: () => Navigator.pop(context, '+'),
            child: const Text('Select module'),
          ),
        if (canManage && blocked && bots)
          ArcaneButton(
            tone: ButtonTone.primary,
            onPressed: () => Navigator.pop(context, '!'),
            child: const Text('New Playerbots instance'),
          ),
      ],
    );
  }
}
