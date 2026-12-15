import 'dart:async';
import 'dart:io';

import 'package:arcane_launcher/core/service_process.dart';
import 'package:arcane_launcher/feature/instance/instance_repository.dart';
import 'package:arcane_launcher/feature/shell/launcher_shell.dart';
import 'package:arcane_launcher/page/setting/component/migration.dart';
import 'package:arcane_launcher/schema/server.dart';
import 'package:arcane_launcher/theme/arcane_theme.dart';
import 'package:arcane_launcher/util/server_discovery.dart';
import 'package:arcane_launcher/view_model/server_view_model.dart';
import 'package:arcane_launcher/widget/controls.dart';
import 'package:arcane_launcher/widget/dialog/confirm_dialog.dart';
import 'package:arcane_launcher/widget/dialog/form_dialog.dart';
import 'package:arcane_launcher/widget/dialog/panel.dart';
import 'package:arcane_launcher/widget/form_item.dart';
import 'package:arcane_launcher/widget/input.dart';
import 'package:arcane_launcher/widget/menu.dart';
import 'package:arcane_launcher/widget/page_layout.dart';
import 'package:arcane_launcher/widget/run_action.dart';
import 'package:arcane_launcher/widget/switch.dart';
import 'package:file_picker/file_picker.dart';
import 'package:get_it/get_it.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:signals/signals_flutter.dart';

/// Open the instance editor on the field that triggered the setup action.
enum ServerField {
  name('name'),
  directory('root'),
  client('client_path'),
  mysql('mysqld_path', advanced: true),
  auth('auth_server_path', advanced: true),
  world('world_server_path', advanced: true),
  mysqlConfig('mysql_config', advanced: true),
  authConfig('auth_server_config', advanced: true),
  worldConfig('world_server_config', advanced: true);

  const ServerField(this.field, {this.advanced = false});
  final String field;
  final bool advanced;

  static ServerField service(ServiceKind kind, {bool config = false}) =>
      switch (kind) {
        ServiceKind.mysql => config ? mysqlConfig : mysql,
        ServiceKind.auth => config ? authConfig : auth,
        ServiceKind.world => config ? worldConfig : world,
      };
}

Future<void> showServerEditor(
  BuildContext context, {
  ServerEntity? server,
  bool clientOnly = false,
  ServerField focus = ServerField.name,
}) => showPanel<void>(
  context: context,
  builder: (_) => ServerForm(
    server: server ?? ServerEntity(local: !clientOnly),
    focus: focus,
  ),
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
            Align(
              alignment: Alignment.centerLeft,
              child: Wrap(
                spacing: 12,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  ArcaneButton(
                    tone: ButtonTone.primary,
                    onPressed: () => openWizard(context),
                    child: const Text('Add instance'),
                  ),
                  if (!vm.repository.migrated)
                    ArcaneButton(
                      onPressed: () => showMigration(context),
                      child: const Text('Import legacy settings'),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 14),
            if (instances.isEmpty)
              const EmptyState(
                LucideIcons.layers,
                'No instances registered',
                message:
                    'Import an existing directory or add a client manually.',
              ),
            for (final s in instances) ...[
              const SizedBox(height: 6),
              ActionRow(
                selected: s.active,
                leading: Icon(
                  s.active ? LucideIcons.circleCheck : LucideIcons.server,
                  color: s.active
                      ? Arcane.of(context).colorScheme.primary
                      : null,
                ),
                title: Text(
                  '${s.name} · ${s.local ? (s.mode == InstanceMode.source ? 'Source' : 'Prebuilt') : 'Remote'}',
                ),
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
                trailing: ArcaneIconButton(
                  semanticLabel: 'Unregister',
                  icon: const Icon(LucideIcons.trash2),
                  onPressed: () => showPanel<void>(
                    context: context,
                    builder: (context) => ArcaneConfirmDialog(
                      title: 'Unregister ${s.name}?',
                      confirmLabel: 'Unregister',
                      content: 'Only the registration will be removed. Programs, source, databases, backups, external files and the saved profile will be kept.',
                      onConfirm: () => vm.destroy(s),
                    ),
                  ),
                ),
              ),
            ],
          ],
        );
      },
    );
  }
}

class ServerForm extends StatefulWidget {
  const ServerForm({
    super.key,
    required this.server,
    this.focus = ServerField.name,
    this.report,
    this.layout,
    this.prebuilt = false,
  });
  final ServerDiscoveryResult? report;
  final bool prebuilt;
  final Widget Function(Widget, VoidCallback?)? layout;
  final ServerField focus;
  final ServerEntity server;

  @override
  State<ServerForm> createState() => _ServerFormState();
}

class _ServerFormState extends State<ServerForm> {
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
  final _target = GlobalKey();
  final _nameFocus = FocusNode();
  bool _missingName = false;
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
    preview = widget.report;
    draft = (preview?.server ?? widget.server).copyWith();
    expanded = preview != null || widget.focus.advanced;
    if (widget.focus != ServerField.name) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final target = _target.currentContext;
        if (target != null) Scrollable.ensureVisible(target, alignment: .42);
      });
    }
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
    _nameFocus.dispose();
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
    final content = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _pair(
          _field('name', 'Name', stacked: true),
          _field('version', 'Version', stacked: true),
          left: 2,
        ),
        _field('description', 'Description', stacked: true),
        const Hairline(height: 12),
        if (widget.report == null)
          ArcaneSwitch(
            title: Text(
              'Local services',
              style: Arcane.of(context).textTheme.titleLarge,
            ),
            value: draft.local,
            onChanged: scanning ? null : (v) => setState(() => draft.local = v),
          ),
        const SizedBox(height: 10),
        if (widget.report != null) ...[
          DetailRow('Server directory', draft.root, mono: true),
          if (draft.version.isEmpty) ...[
            const SizedBox(height: 4),
            Text(
              'Deployed version unknown',
              style: Arcane.of(context).textTheme.bodySmall,
            ),
          ],
          const SizedBox(height: 4),
          Text(
            'Registration keeps existing data and configuration. No service will be started or stopped.',
            style: Arcane.of(context).textTheme.bodySmall,
          ),
          const Hairline(height: 18),
        ] else if (draft.local)
          _pair(
            _field(
              'root',
              'Server Directory',
              directory: true,
              scan: true,
              stacked: true,
            ),
            _field(
              'clientDir',
              'Client Directory',
              directory: true,
              scan: true,
              stacked: true,
            ),
          )
        else
          _field(
            'clientDir',
            'Client Directory',
            directory: true,
            scan: true,
            stacked: true,
          ),
        if (scanning)
          Align(
            alignment: Alignment.centerLeft,
            child: CupertinoActivityIndicator(
              color: Arcane.of(context).colorScheme.brass,
            ),
          ),
        if (error != null) Notice(error!, error: true),
        if (draft.local && value('root').isNotEmpty) ...[
          Align(
            alignment: Alignment.centerLeft,
            child: ArcaneButton(
              tone: ButtonTone.quiet,
              flush: true,
              onPressed: scanning
                  ? null
                  : () => _schedule('root', immediate: true),
              child: const Text('Recheck paths'),
            ),
          ),
          Align(
            alignment: Alignment.centerLeft,
            child: CopyText(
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
                if (draft.mysqlPort != null ||
                    draft.authPort != null ||
                    draft.worldPort != null)
                  [
                    if (draft.mysqlPort != null) 'MySQL · ${draft.mysqlPort}',
                    if (draft.authPort != null) 'Auth · ${draft.authPort}',
                    if (draft.worldPort != null) 'World · ${draft.worldPort}',
                  ].join('    '),
              ].join('\n'),
              style: Arcane.code,
            ),
          ),
          if (!widget.prebuilt &&
              preview?.server.mode == InstanceMode.source &&
              widget.server.id == null)
            ArcaneSwitch(
              title: const Text('Manage source'),
              value: draft.mode == InstanceMode.source,
              onChanged: (v) => setState(
                () => draft.mode = v
                    ? InstanceMode.source
                    : InstanceMode.prebuilt,
              ),
            ),
          if (draft.mode == InstanceMode.source)
            ArcaneSwitch(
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
          Align(alignment: Alignment.centerLeft, child: Notice(warning)),
        if (draft.local) ...[
          Align(
            alignment: Alignment.centerLeft,
            child: Semantics(
              expanded: expanded,
              child: ArcaneButton(
                tone: ButtonTone.quiet,
                flush: true,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(expanded ? 'Hide advanced' : 'Advanced'),
                    const SizedBox(width: 5),
                    Icon(
                      expanded
                          ? LucideIcons.chevronUp
                          : LucideIcons.chevronDown,
                      size: 15,
                      color: Arcane.of(context).colorScheme.primary,
                    ),
                  ],
                ),
                onPressed: () => setState(() => expanded = !expanded),
              ),
            ),
          ),
          if (expanded) ...[
            Text(
              'Fallback TCP ports · live configuration takes precedence',
              style: Arcane.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 14),
            LayoutBuilder(
              builder: (context, box) {
                final ports = [
                  _field('mysqlPort', 'MySQL port', stacked: true),
                  _field('authPort', 'Auth port', stacked: true),
                  _field('worldPort', 'World port', stacked: true),
                ];
                if (box.maxWidth <
                    MediaQuery.textScalerOf(context).scale(465)) {
                  return Column(children: ports);
                }
                return Row(
                  spacing: 16,
                  children: [for (final port in ports) Expanded(child: port)],
                );
              },
            ),
            for (final key in labels.keys.where((k) => k != 'client_path'))
              _field(
                key,
                labels[key]!,
                file: key != 'mysql_data',
                directory: key == 'mysql_data',
              ),
          ],
        ],
        const Hairline(height: 16),
        Text('Game client', style: Arcane.of(context).textTheme.titleLarge),
        const SizedBox(height: 10),
        _pair(
          _field('realm', 'Realm List', stacked: true),
          _field('client_path', 'Client Executable', file: true, stacked: true),
          right: 2,
        ),
        ArcaneSwitch(
          checkbox: true,
          title: const Text(
            'Clear the selected client’s Cache folder before launch',
          ),
          value: draft.clearCache,
          onChanged: (v) => setState(() => draft.clearCache = v),
        ),
        const SizedBox(height: Arcane.space8),
        Text(
          vm.repository.store.sessionOnly
              ? 'Read-only folder. Changes apply to this session only.'
              : 'Saving registers the paths in the launcher. No server files will be changed.',
          style: Arcane.of(context).textTheme.bodySmall,
        ),
      ],
    );
    final save = scanning || saving || error != null ? null : _save;
    if (widget.layout != null) return widget.layout!(content, save);
    return ArcaneFormDialog(
      title: widget.server.id == null
          ? 'Add instance'
          : 'Edit ${widget.server.name}',
      width: 736,
      onSave: save,
      action: widget.server.id == null && value('root').isNotEmpty
          ? 'Confirm import'
          : 'Save',
      child: content,
    );
  }

  Widget _pair(Widget first, Widget second, {int left = 1, int right = 1}) =>
      LayoutBuilder(
        builder: (context, box) {
          if (box.maxWidth < MediaQuery.textScalerOf(context).scale(560)) {
            return Column(children: [first, second]);
          }
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(flex: left, child: first),
              const SizedBox(width: 16),
              Expanded(flex: right, child: second),
            ],
          );
        },
      );

  Widget _field(
    String key,
    String label, {
    bool directory = false,
    bool file = false,
    bool scan = false,
    bool stacked = false,
  }) {
    final ctrl = controllers[key]!;
    final options = preview?.candidates[key] ?? [];
    final path = value(key);
    final external =
        (directory || file) && vm.repository.paths.isExternal(path);
    return ArcaneFormItem(
      key: key == widget.focus.field ? _target : null,
      stacked: stacked,
      label: external ? '$label · External' : label,
      child: ArcaneInput(
        controller: ctrl,
        placeholder: key == 'description' || key == 'version'
            ? 'Optional'
            : null,
        autofocus: key == widget.focus.field,
        focusNode: key == 'name' ? _nameFocus : null,
        errorText: key == 'name' && _missingName && ctrl.text.trim().isEmpty
            ? 'Enter an instance name.'
            : null,
        onChanged: scan
            ? (_) => _schedule(key)
            : key == 'name'
            ? (text) {
                if (_missingName && text.trim().isNotEmpty) {
                  setState(() => _missingName = false);
                }
              }
            : null,
        trailing: !directory && !file && options.length <= 1
            ? null
            : Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (options.length > 1)
                    ArcaneMenu<String>(
                      semanticLabel: 'Choose from ${options.length} candidates',
                      width: 480,
                      choices: [
                        for (final item in options) MenuChoice(item, item),
                      ],
                      child: const Icon(LucideIcons.list),
                      onSelected: (item) {
                        selected[key] = item;
                        if (key.endsWith('_server_path')) {
                          selected.remove(key.replaceFirst('_path', '_config'));
                        }
                        _schedule(key, immediate: true, keepSelection: true);
                      },
                    ),
                  if (directory || file)
                    ArcaneIconButton(
                      semanticLabel: 'Choose $label',
                      icon: Icon(
                        directory ? LucideIcons.folder : LucideIcons.fileSearch,
                      ),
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
            } else if (!widget.prebuilt) {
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
              s.catalog = draft.catalog;
              s.clearCache = draft.clearCache;
            } else if (widget.server.id == null) {
              // An embedded profile cannot opt the user into deleting files.
              s.clearCache = false;
            }
            if (widget.prebuilt) s.mode = InstanceMode.prebuilt;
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
              error = e is StateError ? e.message : e.toString();
            });
          }
        }
      },
    );
  }

  Future<void> _save() async {
    if (scanning || saving || error != null) return;
    if (value('name').isEmpty) {
      setState(() => _missingName = true);
      _nameFocus.requestFocus();
      return;
    }
    setState(() => saving = true);
    var committed = false;
    final saved = await runAction(context, () async {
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
        final copy = await showPanel<bool>(
          context: context,
          builder: (context) => ReviewPanel(
            title: const Text('Instance ID already registered'),
            content: Text(
              '${existing.name} uses this ID. Check shared client and database paths and ports before running a copy.',
            ),
            actions: [
              ArcaneButton(
                tone: ButtonTone.quiet,
                autofocus: true,
                onPressed: () => Navigator.pop(context),
                child: const Text('Cancel'),
              ),
              ArcaneButton(
                tone: ButtonTone.quiet,
                onPressed: () => Navigator.pop(context, false),
                child: const Text('Relocate original'),
              ),
              ArcaneButton(
                tone: ButtonTone.quiet,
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
      if (widget.prebuilt) {
        if (![
          server.worldServerPath,
          server.authServerPath,
          server.mysqldPath,
        ].any(
          (path) =>
              path.isNotEmpty &&
              File(vm.repository.paths.resolve(path, base: server.root))
                  .existsSync(),
        )) {
          throw StateError(
            'No server program found. Select an executable in Advanced before registering the package.',
          );
        }
        server.mode = InstanceMode.prebuilt;
        server.sourcePath = server.buildPath = '';
      }
      if (widget.report != null &&
          (server.root.isEmpty || !Directory(server.root).existsSync())) {
        throw StateError('The selected directory moved. Check paths again.');
      }
      await vm.store(
        server,
        register: register,
        activate: widget.layout != null,
      );
      committed = true;
    });
    if (!mounted) return;
    setState(() => saving = false);
    if (saved && committed) {
      if (widget.layout != null) {
        Navigator.pop(context, true);
      } else {
        Navigator.pop(context);
      }
    }
  }
}
