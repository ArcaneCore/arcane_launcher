import 'dart:io';

import 'package:arcane_launcher/core/portable_paths.dart';
import 'package:arcane_launcher/schema/application.dart';
import 'package:arcane_launcher/theme/arcane_theme.dart';
import 'package:arcane_launcher/util/yaml_store.dart';
import 'package:arcane_launcher/view_model/application_view_model.dart';
import 'package:arcane_launcher/widget/controls.dart';
import 'package:arcane_launcher/widget/dialog/confirm_dialog.dart';
import 'package:arcane_launcher/widget/dialog/form_dialog.dart';
import 'package:arcane_launcher/widget/dialog/panel.dart';
import 'package:arcane_launcher/widget/form_item.dart';
import 'package:arcane_launcher/widget/input.dart';
import 'package:arcane_launcher/widget/menu.dart';
import 'package:arcane_launcher/widget/page_layout.dart';
import 'package:arcane_launcher/widget/run_action.dart';
import 'package:arcane_launcher/widget/tag.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:get_it/get_it.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:signals/signals_flutter.dart';

void _edit(BuildContext context, [ApplicationEntity? app]) {
  showPanel<void>(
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
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const PageHeading('External tools'),
            Flexible(
              child: Container(
                decoration: Arcane.of(context).colorScheme.plate(),
                clipBehavior: Clip.antiAlias,
                child: SignalBuilder(
                  builder: (context) {
                    final all = vm.applications;
                    final apps = all
                        .where(
                          (app) => '${app.name} ${app.path} ${app.description}'
                              .toLowerCase()
                              .contains(query),
                        )
                        .toList();
                    final count = apps.length;
                    return Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Padding(
                          padding: const EdgeInsets.all(20),
                          child: Row(
                            children: [
                              if (MediaQuery.sizeOf(context).width >
                                  MediaQuery.textScalerOf(context).scale(760))
                                Expanded(
                                  child: Text(
                                    query.isEmpty
                                        ? '$count ${count == 1 ? "shortcut" : "shortcuts"}'
                                        : '$count of ${all.length}',
                                    style: Arcane.of(context)
                                        .textTheme
                                        .titleLarge,
                                  ),
                                ),
                              Expanded(
                                child: ArcaneInput(
                                  focusNode: search,
                                  icon: LucideIcons.search,
                                  placeholder: 'Search tools',
                                  onChanged: (v) => setState(
                                    () => query = v.trim().toLowerCase(),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 16),
                              ArcaneButton(
                                tone: ButtonTone.primary,
                                onPressed: () => _edit(context),
                                icon: const Icon(LucideIcons.plus, size: 17),
                                child: const Text('Add tool'),
                              ),
                            ],
                          ),
                        ),
                        const Hairline(),
                        Flexible(
                          child: apps.isEmpty
                              ? ConstrainedBox(
                                  constraints: const BoxConstraints(
                                    maxHeight: 220,
                                  ),
                                  child: EmptyState(
                                    query.isEmpty
                                        ? LucideIcons.appWindow
                                        : LucideIcons.searchX,
                                    query.isEmpty
                                        ? 'No tools yet'
                                        : 'No matching tools',
                                    message: query.isEmpty
                                        ? 'Use Add tool to choose a program.'
                                        : 'Try a different name or path.',
                                  ),
                                )
                              : ListView.separated(
                                  shrinkWrap: true,
                                  itemCount: apps.length,
                                  separatorBuilder: (_, _) =>
                                      const Hairline(indent: 20, endIndent: 20),
                                  itemBuilder: (context, index) =>
                                      _Tool(app: apps[index]),
                                ),
                        ),
                      ],
                    );
                  },
                ),
              ),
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
    final cs = Arcane.of(context).colorScheme;
    final missing = !File(app.path).existsSync();
    final location = GetIt.instance<PortablePaths>().isExternal(app.path)
        ? 'External'
        : 'Portable';
    final details = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 10,
          runSpacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(app.name, style: Arcane.of(context).textTheme.titleMedium),
            ArcaneTag(
              label: missing ? 'Missing' : location,
              color: missing ? cs.error : null,
            ),
            if (app.pinned) ArcaneTag(label: 'Pinned', color: cs.primary),
          ],
        ),
        if (app.description.isNotEmpty) Text(app.description),
        const SizedBox(height: 4),
        CopyText(
          app.path,
          style: Arcane.code.copyWith(
            color: missing ? cs.error : cs.onSurfaceVariant,
          ),
        ),
      ],
    );
    final actions = Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        ArcaneButton(
          onPressed: missing
              ? null
              : () => runAction(context, () => vm.launch(app)),
          icon: const Icon(LucideIcons.arrowUpRight, size: 16),
          child: const Text('Launch'),
        ),
        const SizedBox(width: 8),
        ArcaneIconButton(
          tooltip: app.pinned ? 'Unpin from Home' : 'Pin to Home',
          icon: Icon(
            app.pinned ? LucideIcons.pinOff : LucideIcons.pin,
            size: 18,
          ),
          onPressed: () => runAction(context, () => vm.togglePin(app)),
        ),
        ArcaneIconButton(
          tooltip: 'Edit tool',
          onPressed: () => _edit(context, app),
          icon: const Icon(LucideIcons.pencil, size: 18),
        ),
        ArcaneIconButton(
          tooltip: 'Remove shortcut',
          icon: const Icon(LucideIcons.trash2, size: 18),
          onPressed: () => showPanel<void>(
            context: context,
            builder: (_) => ArcaneConfirmDialog(
              title: 'Remove ${app.name}?',
              confirmLabel: 'Remove shortcut',
              content: 'Only the shortcut will be removed. The program will stay on disk.',
              onConfirm: () => vm.destroy(app),
            ),
          ),
        ),
      ],
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 20, horizontal: 20),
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
              ExcludeSemantics(
                child: Container(
                  width: 48,
                  height: 48,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    borderRadius: Arcane.controlRadius,
                    color: cs.brass.withValues(alpha: .085),
                    border: Border.all(color: cs.brass.withValues(alpha: .30)),
                  ),
                  child: Text(
                    app.name.trim().characters.take(1).toString().toUpperCase(),
                    style: Arcane.display(25).copyWith(color: cs.brass),
                  ),
                ),
              ),
              const SizedBox(width: 17),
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
    return SignalBuilder(
      builder: (context) {
        final apps = vm.applications.where((a) => a.pinned).toList();
        const muted = Color(0xffbbcadb);
        if (apps.isEmpty) {
          final first = vm.applications.isEmpty;
          return Align(
            alignment: Alignment.centerLeft,
            child: Pressable(
              onPressed: first ? () => _edit(context) : onManage,
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(LucideIcons.plus, size: 16, color: muted),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      first ? 'Add a quick tool' : 'Pin tools to Home',
                      style: const TextStyle(
                        color: Arcane.imageInk,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          );
        }
        return Wrap(
          spacing: 12,
          runSpacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            const Text(
              'Quick tools',
              style: TextStyle(color: muted, fontSize: 14),
            ),
            for (final app in apps.take(5))
              Pressable(
                onPressed: () => runAction(context, () => vm.launch(app)),
                tooltip: '${app.name}\n${app.path}',
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Flexible(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 180),
                        child: Text(
                          app.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Arcane.imageInk,
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    const Icon(
                      LucideIcons.arrowUpRight,
                      color: muted,
                      size: 14,
                    ),
                  ],
                ),
              ),
            if (apps.length > 5)
              ArcaneMenu<ApplicationEntity>(
                tooltip: 'More pinned tools',
                choices: [
                  for (final app in apps.skip(5)) MenuChoice(app, app.name),
                ],
                onSelected: (app) => runAction(context, () => vm.launch(app)),
                child: Text(
                  '+${apps.length - 5} more',
                  style: const TextStyle(color: Arcane.imageInk),
                ),
              ),
            Pressable(
              onPressed: onManage,
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
              child: const Text(
                'Manage',
                style: TextStyle(
                  color: Arcane.gold,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        );
      },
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

  final programFocus = FocusNode();
  bool missingProgram = false;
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
      width: 480,
      title: widget.application.id == null ? 'Add tool' : 'Edit tool',
      onSave: saving ? null : _store,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ArcaneFormItem(
            stacked: true,
            label: 'Name',
            child: ArcaneInput(controller: nameCtrl, autofocus: true),
          ),
          ArcaneFormItem(
            stacked: true,
            label: 'Description',
            child: ArcaneInput(controller: descCtrl, placeholder: 'Optional'),
          ),
          ArcaneFormItem(
            stacked: true,
            label: 'Program',
            child: ArcaneInput(
              controller: pathCtrl,
              focusNode: programFocus,
              errorText: missingProgram ? 'Choose a program' : null,
              onChanged: (value) {
                if (missingProgram && value.trim().isNotEmpty) {
                  setState(() => missingProgram = false);
                }
              },
              trailing: ArcaneIconButton(
                tooltip: 'Choose a program',
                onPressed: _pickPath,
                icon: const Icon(LucideIcons.folderOpen),
              ),
            ),
          ),
          if (GetIt.instance<YamlStore>().sessionOnly)
            const Text('Read-only folder. Changes apply to this session only.'),
        ],
      ),
    );
  }

  void _pickPath() async {
    final result = await FilePicker.platform.pickFiles();
    if (!mounted || result == null) return;
    setState(() {
      pathCtrl.text = result.files.single.path!;
      missingProgram = false;
    });
  }

  void _store() async {
    if (saving) return;
    if (pathCtrl.text.trim().isEmpty) {
      setState(() => missingProgram = true);
      programFocus.requestFocus();
      return;
    }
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
    programFocus.dispose();
    nameCtrl.dispose();
    descCtrl.dispose();
    pathCtrl.dispose();
    super.dispose();
  }
}
