import 'dart:async';
import 'dart:io';

import 'package:arcane_launcher/feature/instance/instance_repository.dart';
import 'package:arcane_launcher/page/setting/component/migration.dart';
import 'package:arcane_launcher/schema/server.dart';
import 'package:arcane_launcher/theme/arcane_theme.dart';
import 'package:arcane_launcher/util/server_discovery.dart';
import 'package:arcane_launcher/view_model/server_view_model.dart';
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

Future<void> showServerEditor(
  BuildContext context, {
  ServerEntity? server,
  bool clientOnly = false,
}) => showDialog<void>(
  context: context,
  builder: (_) =>
      _ServerForm(server: server ?? ServerEntity(local: !clientOnly)),
);

class ServersPage extends StatelessWidget {
  const ServersPage({super.key});

  @override
  Widget build(BuildContext context) {
    final vm = GetIt.instance<ServerViewModel>();

    return SignalBuilder(
      builder: (context) {
        final instances = vm.servers;
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(LucideIcons.folderPlus),
              title: const Text('Add instance'),
              subtitle: const Text(
                'Import an existing directory or add a client manually',
              ),
              onTap: () => showServerEditor(context),
            ),
            if (!vm.repository.migrated)
              ListTile(
                leading: const Icon(LucideIcons.fileInput),
                title: const Text('Import legacy settings'),
                subtitle: const Text(
                  'Select the folder containing servers.yaml or applications.yaml',
                ),
                onTap: () => showMigration(context),
              ),
            const Divider(),
            for (final s in instances)
              ListTile(
                leading: Icon(
                  s.active ? LucideIcons.circleCheck : LucideIcons.server,
                ),
                title: Text('${s.name} · ${s.local ? s.mode.name : 'Remote'}'),
                subtitle: Text(
                  [
                    if (s.description.isNotEmpty) s.description,
                    if (s.version.isNotEmpty) s.version,
                    if (s.root.isNotEmpty) ...[
                      if (!Directory(s.root).existsSync())
                        'Missing · select to relocate',
                      vm.repository.paths.isExternal(s.root)
                          ? 'External'
                          : 'Portable',
                      s.root,
                    ],
                    if (s.clientPath.isNotEmpty &&
                        !File(s.clientPath).existsSync())
                      'Client missing',
                  ].join(' · '),
                ),
                onTap: () => showServerEditor(context, server: s),
                trailing: IconButton(
                  tooltip: 'Unregister',
                  icon: const Icon(LucideIcons.trash2),
                  onPressed: () => showDialog<void>(
                    context: context,
                    builder: (context) => ArcaneConfirmDialog(
                      title: 'Unregister ${s.name}?',
                      content: 'Only the registration will be removed. Programs, source, databases, backups, external files and the saved profile will be kept.',
                      onConfirm: () => vm.destroy(s),
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

class _ServerForm extends StatefulWidget {
  const _ServerForm({required this.server});
  final ServerEntity server;

  @override
  State<_ServerForm> createState() => _ServerFormState();
}

class _ServerFormState extends State<_ServerForm> {
  static const labels = {
    'mysqld_path': 'Mysqld',
    'mysql_config': 'MySQL Config',
    'mysql_data': 'MySQL Data',
    'world_server_path': 'World Server',
    'world_server_config': 'World Server Config',
    'world_server_log': 'World Server Log',
    'auth_server_path': 'Auth Server',
    'auth_server_config': 'Auth Server Config',
    'auth_server_log': 'Auth Server Log',
    'client_path': 'Client Executable',
  };
  final vm = GetIt.instance<ServerViewModel>();
  final controllers = <String, TextEditingController>{};
  final selected = <String, String>{};
  late ServerEntity draft;
  late bool expanded;
  bool scanning = false;
  bool saving = false;
  int generation = 0;
  Timer? debounce;
  String? error;
  ServerDiscoveryResult? preview;

  @override
  void initState() {
    super.initState();
    draft = widget.server.copyWith();
    expanded = draft.id != null;
    final initial = {
      'name': draft.name,
      'version': draft.version,
      'description': draft.description,
      'realm': draft.realmList,
      'root': draft.root,
      'clientDir': '',
      'mysqlPort': draft.mysqlPort?.toString() ?? '',
      'authPort': draft.authPort?.toString() ?? '',
      'worldPort': draft.worldPort?.toString() ?? '',
      ...draft.paths,
    };
    for (final item in initial.entries) {
      controllers[item.key] = TextEditingController(text: item.value);
    }
  }

  @override
  void dispose() {
    debounce?.cancel();
    for (final ctrl in controllers.values) {
      ctrl.dispose();
    }
    super.dispose();
  }

  String value(String field) => controllers[field]!.text.trim();

  @override
  Widget build(BuildContext context) {
    final source = preview?.source;
    return ArcaneFormDialog(
      title: widget.server.id == null
          ? 'Add instance'
          : 'Edit ${widget.server.name}',
      onSave: _save,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _field('name', 'Name'),
          _field('version', 'Version'),
          _field('description', 'Description'),
          SwitchListTile(
            title: const Text('Local services'),
            value: draft.local,
            onChanged: scanning ? null : (v) => setState(() => draft.local = v),
          ),
          if (draft.local)
            _field('root', 'Server Directory', directory: true, scan: true),
          _field('clientDir', 'Client Directory', directory: true, scan: true),
          if (scanning) const LinearProgressIndicator(),
          if (error != null)
            Text(
              error!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          if (draft.local && value('root').isNotEmpty) ...[
            TextButton.icon(
              onPressed: scanning
                  ? null
                  : () => _schedule('root', immediate: true),
              icon: const Icon(LucideIcons.refreshCw),
              label: const Text('Recheck paths'),
            ),
            Align(
              alignment: Alignment.centerLeft,
              child: Text(
                [
                  '${draft.adapter} · ${draft.mode.name}',
                  if (draft.sourcePath.isNotEmpty &&
                      draft.mode == InstanceMode.source)
                    'Source · ${draft.sourcePath}',
                  if (draft.mode == InstanceMode.source &&
                      source != null &&
                      source.origin.isNotEmpty)
                    source.origin,
                  if (draft.mode == InstanceMode.source &&
                      source != null &&
                      source.branch.isNotEmpty)
                    'Branch · ${source.branch}',
                  if (draft.mode == InstanceMode.source &&
                      draft.buildPath.isNotEmpty)
                    'Build cache · ${draft.buildPath}',
                  if (source != null)
                    for (final module in source.modules.entries)
                      '${module.key} · ${module.value}',
                  if (draft.mysqlPort != null) 'MySQL · ${draft.mysqlPort}',
                  if (draft.authPort != null) 'Auth · ${draft.authPort}',
                  if (draft.worldPort != null) 'World · ${draft.worldPort}',
                ].join('\n'),
              ),
            ),
            if (preview?.server.mode == InstanceMode.source &&
                widget.server.id == null)
              SwitchListTile(
                title: const Text('Manage source'),
                value: draft.mode == InstanceMode.source,
                onChanged: (v) => setState(
                  () => draft.mode = v
                      ? InstanceMode.source
                      : InstanceMode.prebuilt,
                ),
              ),
            if (draft.mode == InstanceMode.source)
              SwitchListTile(
                title: const Text('Managed source policy'),
                subtitle: const Text(
                  'Off keeps the developer policy. Import never changes your checkout.',
                ),
                value: draft.sourcePolicy == 'managed',
                onChanged: (v) => setState(
                  () => draft.sourcePolicy = v ? 'managed' : 'developer',
                ),
              ),
          ],
          for (final warning in preview?.warnings ?? <String>[])
            Align(
              alignment: Alignment.centerLeft,
              child: Text(
                warning,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
          if (draft.local) ...[
            ListTile(
              leading: Icon(
                expanded ? LucideIcons.chevronUp : LucideIcons.chevronDown,
              ),
              title: const Text('Advanced'),
              onTap: () => setState(() => expanded = !expanded),
            ),
            if (expanded) ...[
              const Text(
                'Fallback TCP ports · live configuration takes precedence',
              ),
              _field('mysqlPort', 'MySQL port'),
              _field('authPort', 'Auth port'),
              _field('worldPort', 'World port'),
              for (final key in labels.keys.where((k) => k != 'client_path'))
                _field(
                  key,
                  labels[key]!,
                  file: key != 'mysql_data',
                  directory: key == 'mysql_data',
                ),
            ],
          ],
          _field('realm', 'Realm List'),
          _field('client_path', 'Client Executable', file: true),
          CheckboxListTile(
            title: const Text(
              'Clear the selected client’s Cache folder before launch',
            ),
            value: draft.clearCache,
            onChanged: (v) => setState(() => draft.clearCache = v == true),
          ),
          const SizedBox(height: Arcane.space8),
          Text(
            vm.repository.store.sessionOnly
                ? 'Read-only folder. Changes apply to this session only.'
                : 'Saving registers the paths in the launcher. No server files will be changed.',
          ),
          FilledButton(
            onPressed: scanning || saving || error != null ? null : _save,
            child: Text(
              widget.server.id == null && value('root').isNotEmpty
                  ? 'Confirm import'
                  : 'Save',
            ),
          ),
        ],
      ),
    );
  }

  Widget _field(
    String key,
    String label, {
    bool directory = false,
    bool file = false,
    bool scan = false,
  }) {
    final ctrl = controllers[key]!;
    final options = preview?.candidates[key] ?? [];
    final path = value(key);
    final external =
        (directory || file) && vm.repository.paths.isExternal(path);
    return ArcaneFormItem(
      label: external ? '$label · External' : label,
      child: Row(
        children: [
          Expanded(
            child: ArcaneInput(
              controller: ctrl,
              autofocus: key == 'name',
              onChanged: scan ? (_) => _schedule(key) : null,
            ),
          ),
          if (options.length > 1)
            PopupMenuButton<String>(
              tooltip: 'Choose from ${options.length} candidates',
              icon: const Icon(LucideIcons.list),
              itemBuilder: (_) => [
                for (final item in options)
                  PopupMenuItem(value: item, child: Text(item)),
              ],
              onSelected: (item) {
                selected[key] = item;
                if (key.endsWith('_server_path')) {
                  selected.remove(key.replaceFirst('_path', '_config'));
                }
                _schedule(key, immediate: true, keepSelection: true);
              },
            ),
          if (directory || file)
            IconButton(
              tooltip: 'Choose $label',
              icon: Icon(directory ? LucideIcons.folder : LucideIcons.ellipsis),
              onPressed: () async {
                final path = directory
                    ? await FilePicker.platform.getDirectoryPath()
                    : (await FilePicker.platform.pickFiles())
                          ?.files
                          .single
                          .path;
                if (!mounted || path == null) return;
                setState(() => ctrl.text = path);
                if (scan) _schedule(key, immediate: true);
              },
            ),
        ],
      ),
    );
  }

  void _schedule(
    String field, {
    bool immediate = false,
    bool keepSelection = false,
  }) {
    debounce?.cancel();
    final request = ++generation;
    if (!keepSelection) {
      if (field == 'clientDir') {
        selected.remove('client_path');
      } else {
        selected.clear();
      }
    }
    setState(() {
      scanning = true;
      error = null;
    });
    debounce = Timer(
      immediate ? Duration.zero : const Duration(milliseconds: 400),
      () async {
        try {
          final input = vm.repository.paths.resolve(value('root'));
          final clientOnly =
              (field == 'clientDir' || field == 'client_path') &&
              input == draft.root;
          final root = clientOnly ? '' : input;
          final client = vm.repository.paths.resolve(value('clientDir'));
          ServerEntity? mapped;
          if (root.isNotEmpty) {
            if (!Directory(root).existsSync()) {
              throw StateError('Choose an existing server directory.');
            }
            if (widget.server.id != null) {
              // Rebase instance-relative paths while retaining explicit overrides.
              mapped = vm.repository.parseProfile(
                vm.repository.profile(widget.server),
                root,
              );
            } else {
              mapped = await vm.repository.embedded(root);
            }
          }
          if (!mounted || request != generation) return;
          final result = await GetIt.instance<ServerDiscovery>().discover(
            serverDir: root,
            clientDir: client,
            mapped: mapped,
            selected: Map.of(selected),
            otherRoots: vm.servers.map((s) => s.root),
          );
          if (!mounted || request != generation) return;
          final s = result.server;
          setState(() {
            scanning = false;
            if (clientOnly) {
              controllers['client_path']!.text = s.clientPath;
              if (preview != null) {
                preview!.candidates['client_path'] =
                    result.candidates['client_path'] ?? [];
              } else {
                preview = result;
              }
              return;
            }
            preview = result;
            expanded = true;
            if (widget.server.id != null) {
              s.mode = widget.server.mode;
              s.id = widget.server.id;
            }
            final keepClient =
                client.isEmpty &&
                draft.root.isEmpty &&
                value('client_path').isNotEmpty;
            if (keepSelection) {
              s.mode = draft.mode;
              s.sourcePolicy = draft.sourcePolicy;
              s.clearCache = draft.clearCache;
            } else if (widget.server.id == null) {
              // An embedded profile cannot opt the user into deleting files.
              s.clearCache = false;
            }
            draft = s.copyWith();
            controllers['mysqlPort']!.text = s.mysqlPort?.toString() ?? '';
            controllers['authPort']!.text = s.authPort?.toString() ?? '';
            controllers['worldPort']!.text = s.worldPort?.toString() ?? '';
            if (value('name').isEmpty) controllers['name']!.text = s.name;
            if (mapped != null && widget.server.id == null) {
              controllers['description']!.text = s.description;
              controllers['version']!.text = s.version;
            }
            controllers['realm']!.text = s.realmList;
            for (final item in s.paths.entries) {
              if (item.key == 'client_path' && keepClient) continue;
              controllers[item.key]!.text = item.value;
            }
          });
        } catch (e) {
          if (mounted && request == generation) {
            setState(() {
              scanning = false;
              error = e.toString();
            });
          }
        }
      },
    );
  }

  Future<void> _save() async {
    if (scanning || saving || error != null) return;
    setState(() => saving = true);
    var committed = false;
    final saved = await runAction(context, () async {
      if (value('name').isEmpty) throw StateError('Enter an instance name.');
      final server = draft.copyWith(
        root: vm.repository.paths.resolve(value('root')),
        name: value('name'),
        version: value('version'),
        description: value('description'),
        realmList: value('realm'),
        mysqldPath: value('mysqld_path'),
        authServerPath: value('auth_server_path'),
        authServerConfig: value('auth_server_config'),
        authServerLog: value('auth_server_log'),
        worldServerPath: value('world_server_path'),
        worldServerConfig: value('world_server_config'),
        worldServerLog: value('world_server_log'),
        clientPath: value('client_path'),
      );
      server.mysqlConfig = value('mysql_config');
      server.mysqlData = value('mysql_data');
      int? port(String field) {
        if (value(field).isEmpty) return null;
        final number = int.tryParse(value(field));
        if (number == null || number < 1 || number > 65535) {
          throw StateError('Enter a TCP port between 1 and 65535.');
        }
        return number;
      }

      server.mysqlPort = port('mysqlPort');
      server.authPort = port('authPort');
      server.worldPort = port('worldPort');
      var register = widget.server.id == null;
      final existing = vm.servers.where((s) => s.id == server.id).firstOrNull;
      if (register &&
          existing != null &&
          InstanceRepository.identity(existing) !=
              InstanceRepository.identity(server)) {
        final copy = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('Instance ID already registered'),
            content: Text(
              '${existing.name} uses this ID. Check shared client and database paths and ports before running a copy.',
            ),
            actions: [
              TextButton(
                autofocus: true,
                onPressed: () => Navigator.pop(context),
                child: const Text('Cancel'),
              ),
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('Relocate original'),
              ),
              TextButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('Register copy'),
              ),
            ],
          ),
        );
        if (copy == null) return;
        if (copy) server.id = null;
        register = copy;
      }
      await vm.store(server, register: register);
      committed = true;
    });
    if (!mounted) return;
    setState(() => saving = false);
    if (saved && committed) Navigator.pop(context);
  }
}
