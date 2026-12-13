import 'dart:io';

import 'package:arcane_launcher/core/portable_paths.dart';
import 'package:arcane_launcher/schema/application.dart';
import 'package:arcane_launcher/theme/arcane_theme.dart';
import 'package:arcane_launcher/util/yaml_store.dart';
import 'package:arcane_launcher/view_model/application_view_model.dart';
import 'package:arcane_launcher/widget/card.dart';
import 'package:arcane_launcher/widget/dialog/confirm_dialog.dart';
import 'package:arcane_launcher/widget/dialog/form_dialog.dart';
import 'package:arcane_launcher/widget/form_item.dart';
import 'package:arcane_launcher/widget/input.dart';
import 'package:arcane_launcher/widget/page_layout.dart';
import 'package:arcane_launcher/widget/run_action.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:get_it/get_it.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:signals/signals_flutter.dart';

void _edit(BuildContext context, [ApplicationEntity? app]) {
  showDialog<void>(
    context: context,
    builder: (_) => _Form(application: app ?? ApplicationEntity()),
  );
}

class ApplicationsPage extends StatefulWidget {
  const ApplicationsPage({super.key});
  @override
  State<ApplicationsPage> createState() => _ApplicationsPageState();
}

class _ApplicationsPageState extends State<ApplicationsPage> {
  final search = FocusNode();
  String query = '';
  @override
  void dispose() {
    search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final vm = GetIt.instance<ApplicationViewModel>();
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyF, control: true):
            search.requestFocus,
      },
      child: Focus(
        autofocus: true,
        skipTraversal: true,
        child: CustomScrollView(
          slivers: [
            SliverToBoxAdapter(
              child: PageHeading(
                'External tools',
                action: FilledButton.icon(
                  onPressed: () => _edit(context),
                  icon: const Icon(LucideIcons.plus, size: 17),
                  label: const Text('Add tool'),
                ),
              ),
            ),
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.only(bottom: 16),
                child: ArcaneInput(
                  focusNode: search,
                  icon: LucideIcons.search,
                  placeholder: 'Search tools',
                  onChanged: (v) =>
                      setState(() => query = v.trim().toLowerCase()),
                ),
              ),
            ),
            SignalBuilder(
              builder: (context) {
                final apps = vm.applications
                    .where(
                      (app) => '${app.name} ${app.path} ${app.description}'
                          .toLowerCase()
                          .contains(query),
                    )
                    .toList();
                if (apps.isEmpty) {
                  return SliverToBoxAdapter(
                    child: ArcaneCard(
                      child: Text(
                        query.isEmpty
                            ? 'Add a shortcut to launch a local program. Pinned tools appear on Home.'
                            : 'No matching tools',
                      ),
                    ),
                  );
                }
                return SliverList.builder(
                  itemCount: apps.length,
                  itemBuilder: (context, index) => Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: _Tool(app: apps[index]),
                  ),
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}

class _Tool extends StatelessWidget {
  const _Tool({required this.app});
  final ApplicationEntity app;

  @override
  Widget build(BuildContext context) {
    final vm = GetIt.instance<ApplicationViewModel>();
    final cs = Theme.of(context).colorScheme;
    final missing = !File(app.path).existsSync();
    final location = GetIt.instance<PortablePaths>().isExternal(app.path)
        ? 'External'
        : 'Portable';
    final details = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(app.name, style: Theme.of(context).textTheme.titleMedium),
        if (app.description.isNotEmpty) Text(app.description),
        const SizedBox(height: 4),
        SelectableText(
          '${missing ? 'Missing · edit to relocate' : location} · ${app.path}',
          style: TextStyle(
            color: missing ? cs.error : cs.onSurfaceVariant,
            fontSize: 13,
          ),
        ),
      ],
    );
    final actions = Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        TextButton.icon(
          onPressed: missing
              ? null
              : () => runAction(context, () => vm.launch(app)),
          icon: const Icon(LucideIcons.arrowUpRight, size: 16),
          label: const Text('Launch'),
        ),
        IconButton(
          tooltip: app.pinned ? 'Unpin from Home' : 'Pin to Home',
          icon: Icon(
            app.pinned ? LucideIcons.pinOff : LucideIcons.pin,
            size: 18,
          ),
          onPressed: () => runAction(context, () => vm.togglePin(app)),
        ),
        IconButton(
          tooltip: 'Edit tool',
          onPressed: () => _edit(context, app),
          icon: const Icon(LucideIcons.pencil, size: 18),
        ),
        IconButton(
          tooltip: 'Remove shortcut',
          icon: const Icon(LucideIcons.trash2, size: 18),
          onPressed: () => showDialog<void>(
            context: context,
            builder: (_) => ArcaneConfirmDialog(
              title: 'Remove ${app.name}?',
              content: 'Only the shortcut will be removed. The program will stay on disk.',
              onConfirm: () => vm.destroy(app),
            ),
          ),
        ),
      ],
    );
    return ArcaneCard(
      child: LayoutBuilder(
        builder: (context, box) {
          if (box.maxWidth < MediaQuery.textScalerOf(context).scale(560)) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [details, const SizedBox(height: 8), actions],
            );
          }
          return Row(
            children: [
              Icon(LucideIcons.appWindow, color: cs.primary),
              const SizedBox(width: 18),
              Expanded(child: details),
              const SizedBox(width: 12),
              actions,
            ],
          );
        },
      ),
    );
  }
}

class PinnedTools extends StatelessWidget {
  const PinnedTools({super.key, required this.onManage});
  final VoidCallback onManage;
  @override
  Widget build(BuildContext context) {
    final vm = GetIt.instance<ApplicationViewModel>();
    final cs = Theme.of(context).colorScheme;
    return Column(
      children: [
        SectionTitle(
          'Quick tools',
          action: TextButton(
            onPressed: onManage,
            style: TextButton.styleFrom(
              minimumSize: Size.zero,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            ),
            child: const Text('Manage'),
          ),
        ),
        const SizedBox(height: 12),
        Expanded(
          child: ArcaneCard(
            padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
            child: SignalBuilder(
              builder: (context) {
                final apps = vm.applications
                    .where((app) => app.pinned)
                    .toList();
                if (apps.isEmpty) {
                  return Center(
                    child: SingleChildScrollView(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(LucideIcons.pin, size: 26, color: cs.outline),
                          const SizedBox(height: 10),
                          Text(
                            'No pinned tools',
                            style: TextStyle(color: cs.onSurfaceVariant),
                          ),
                          TextButton(
                            onPressed: vm.applications.isEmpty
                                ? () => _edit(context)
                                : onManage,
                            child: Text(
                              vm.applications.isEmpty
                                  ? 'Add tool'
                                  : 'Choose tools',
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                }
                return ListView.builder(
                  itemCount: apps.length,
                  itemBuilder: (context, i) {
                    final app = apps[i];
                    return Tooltip(
                      message: app.path,
                      child: ListTile(
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 12,
                        ),
                        minLeadingWidth: 20,
                        leading: Icon(
                          LucideIcons.appWindow,
                          size: 20,
                          color: cs.primary,
                        ),
                        title: Text(
                          app.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        trailing: const Icon(
                          LucideIcons.arrowUpRight,
                          size: 16,
                        ),
                        onTap: () => runAction(context, () => vm.launch(app)),
                      ),
                    );
                  },
                );
              },
            ),
          ),
        ),
      ],
    );
  }
}

class _Form extends StatefulWidget {
  const _Form({required this.application});

  final ApplicationEntity application;

  @override
  State<_Form> createState() => _FormState();
}

class _FormState extends State<_Form> {
  final nameCtrl = TextEditingController();
  final descCtrl = TextEditingController();
  final pathCtrl = TextEditingController();

  bool saving = false;
  @override
  void initState() {
    super.initState();
    nameCtrl.text = widget.application.name;
    descCtrl.text = widget.application.description;
    pathCtrl.text = widget.application.path;
  }

  @override
  Widget build(BuildContext context) {
    return ArcaneFormDialog(
      title: widget.application.id == null ? 'Add tool' : 'Edit tool',
      onSave: _store,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ArcaneFormItem(
            label: 'Name',
            child: ArcaneInput(controller: nameCtrl, autofocus: true),
          ),
          ArcaneFormItem(
            label: 'Description',
            child: ArcaneInput(controller: descCtrl),
          ),
          ArcaneFormItem(
            label: 'Program',
            child: Row(
              children: [
                Expanded(child: ArcaneInput(controller: pathCtrl)),
                const SizedBox(width: Arcane.space8),
                IconButton(
                  tooltip: 'Choose a program',
                  onPressed: _pickPath,
                  icon: const Icon(LucideIcons.ellipsis),
                ),
              ],
            ),
          ),
          if (GetIt.instance<YamlStore>().sessionOnly)
            const Text('Read-only folder. Changes apply to this session only.'),
          FilledButton(
            onPressed: saving ? null : _store,
            child: const Text('Save'),
          ),
        ],
      ),
    );
  }

  void _pickPath() async {
    final result = await FilePicker.platform.pickFiles();
    if (!mounted || result == null) return;
    pathCtrl.text = result.files.single.path!;
  }

  void _store() async {
    if (saving) return;
    setState(() => saving = true);
    final app = ApplicationEntity(pinned: widget.application.pinned);
    app.id = widget.application.id;
    app.name = nameCtrl.text;
    app.description = descCtrl.text;
    app.path = pathCtrl.text;
    final ok = await runAction(
      context,
      () => GetIt.instance.get<ApplicationViewModel>().store(app),
    );
    if (!mounted) return;
    setState(() => saving = false);
    if (!ok) return;
    Navigator.of(context).pop();
  }

  @override
  void dispose() {
    nameCtrl.dispose();
    descCtrl.dispose();
    pathCtrl.dispose();
    super.dispose();
  }
}
