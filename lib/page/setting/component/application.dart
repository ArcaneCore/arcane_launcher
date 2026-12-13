import 'dart:io';

import 'package:arcane_launcher/core/portable_paths.dart';
import 'package:arcane_launcher/schema/application.dart';
import 'package:arcane_launcher/theme/arcane_theme.dart';
import 'package:arcane_launcher/util/yaml_store.dart';
import 'package:arcane_launcher/view_model/application_view_model.dart';
import 'package:arcane_launcher/widget/dialog/confirm_dialog.dart';
import 'package:arcane_launcher/widget/dialog/form_dialog.dart';
import 'package:arcane_launcher/widget/form_item.dart';
import 'package:arcane_launcher/widget/input.dart';
import 'package:arcane_launcher/widget/run_action.dart';
import 'package:file_picker/file_picker.dart';
import 'package:get_it/get_it.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:signals/signals_flutter.dart';

class ApplicationsPage extends StatelessWidget {
  const ApplicationsPage({super.key});

  @override
  Widget build(BuildContext context) {
    return SignalBuilder(
      builder: (context) {
        final apps = GetIt.instance.get<ApplicationViewModel>().applications;
        return ListView.builder(
          itemBuilder: (context, index) {
            if (index == apps.length) {
              return const _CreateButton();
            }
            return _Tile(application: apps[index]);
          },
          itemCount: apps.length + 1,
        );
      },
    );
  }
}

class _CreateButton extends StatelessWidget {
  const _CreateButton();

  @override
  Widget build(BuildContext context) {
    return ListTile(
      title: const Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [Icon(LucideIcons.plus), Text('Add App')],
      ),
      onTap: () => _create(context),
    );
  }

  void _create(BuildContext context) {
    showDialog(
      context: context,
      builder: (context) => _Form(application: ApplicationEntity()),
    );
  }
}

class _Tile extends StatelessWidget {
  const _Tile({required this.application});

  final ApplicationEntity application;

  @override
  Widget build(BuildContext context) {
    final external = GetIt.instance<PortablePaths>().isExternal(
      application.path,
    );
    final missing = !File(application.path).existsSync();
    return ListTile(
      leading: const Icon(LucideIcons.server),
      subtitle: Text(
        [
          if (application.description.isNotEmpty) application.description,
          if (missing) 'Missing · select to relocate',
          external ? 'External' : 'Portable',
          application.path,
        ].join(' · '),
      ),
      title: Text(application.name),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(LucideIcons.chevronRight),
          IconButton(
            onPressed: () => _destroyDialog(context),
            icon: const Icon(LucideIcons.trash2),
          ),
        ],
      ),
      onTap: () => _edit(context),
    );
  }

  void _edit(BuildContext context) {
    showDialog(
      context: context,
      builder: (context) => _Form(application: application),
    );
  }

  void _destroyDialog(BuildContext context) {
    showDialog(
      context: context,
      builder: (context) => ArcaneConfirmDialog(
        title: 'Delete App',
        content:
            'Are you sure you want to delete this app? This cannot be undone.',
        onConfirm: () =>
            GetIt.instance.get<ApplicationViewModel>().destroy(application),
      ),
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
      title: 'App Details',
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ArcaneFormItem(
            label: 'Name',
            child: ArcaneInput(controller: nameCtrl),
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
                  onPressed: _pickPath,
                  icon: const Icon(LucideIcons.ellipsis),
                ),
              ],
            ),
          ),
          if (GetIt.instance<YamlStore>().sessionOnly)
            const Text('Read-only folder. Changes apply to this session only.'),
          ElevatedButton(onPressed: _store, child: const Text('Save')),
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
    final app = ApplicationEntity();
    app.id = widget.application.id;
    app.name = nameCtrl.text;
    app.description = descCtrl.text;
    app.path = pathCtrl.text;
    final ok = await runAction(
      context,
      () => GetIt.instance.get<ApplicationViewModel>().store(app),
    );
    if (!ok || !mounted) return;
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
