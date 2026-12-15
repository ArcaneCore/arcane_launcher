import 'dart:io';

import 'package:arcane_launcher/core/task_queue.dart';
import 'package:arcane_launcher/feature/catalog/catalog.dart';
import 'package:arcane_launcher/feature/catalog/catalog_manager.dart';
import 'package:arcane_launcher/feature/catalog/catalog_panel.dart';
import 'package:arcane_launcher/feature/environment/dependencies.dart';
import 'package:arcane_launcher/feature/environment/environment_dialog.dart';
import 'package:arcane_launcher/feature/environment/task_tile.dart';
import 'package:arcane_launcher/feature/modules/requirements.dart';
import 'package:arcane_launcher/feature/version/candidate.dart';
import 'package:arcane_launcher/feature/version/files.dart';
import 'package:arcane_launcher/page/setting/component/server.dart';
import 'package:arcane_launcher/schema/server.dart';
import 'package:arcane_launcher/theme/arcane_theme.dart';
import 'package:arcane_launcher/util/server_discovery.dart';
import 'package:arcane_launcher/widget/controls.dart';
import 'package:arcane_launcher/widget/form_item.dart';
import 'package:arcane_launcher/widget/input.dart';
import 'package:arcane_launcher/widget/page_layout.dart';
import 'package:file_picker/file_picker.dart';
import 'package:get_it/get_it.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:path/path.dart' as p;
import 'package:signals/signals_flutter.dart';

import 'checkout.dart';
import 'destination.dart';
import 'installation_manager.dart';
import 'wizard_layout.dart';

enum SetupMode {
  source('Install from source', [
    'Source & location',
    'Environment',
    'Modules & build',
    'Game client',
    'Review installation',
    'Ready',
  ]),
  zip('Local ZIP', ['Package & location', 'Review archive', 'Review paths']),
  existing('Import directory', ['Server directory', 'Review paths']),
  client('Add client only', []),
  manual('Enter paths manually', []);

  const SetupMode(this.title, this.steps);
  final String title;
  final List<String> steps;
}

class InstallationWizard extends StatefulWidget {
  const InstallationWizard({super.key, this.initial, this.playerbots = false});
  final SetupMode? initial;
  final bool playerbots;
  @override
  State<InstallationWizard> createState() => _InstallationWizardState();
}

class _InstallationWizardState extends State<InstallationWizard> {
  final manager = GetIt.instance<InstallationManager>();
  final catalog = GetIt.instance<CatalogManager>();
  CatalogBinding? binding;
  Json? checkout;
  late final env = manager.environment;
  late final vm = env.servers;
  late SetupMode? mode = widget.initial;
  int index = 0;
  final fields = <String, TextEditingController>{};
  int modules = 0;
  String? error;
  TaskRecord? task;
  bool waiting = false;
  LocalPackage? package;
  Setup? draft;
  Candidate? candidate;
  ServerDiscoveryResult? report;
  int? space;
  bool unpacked = false;
  bool locked = false;

  @override
  void initState() {
    super.initState();
    reset();
    if (widget.playerbots) {
      binding = null;
      ctrl('name').text = 'Playerbots';
      ctrl('root').text = env.queue.paths.inside('instances/Playerbots');
      ctrl('url').text = botsCore;
      ctrl('branch').text = botsBranch;
      modules = 1;
      ctrl('module0').text = 'mod-playerbots';
      ctrl('repo0').text =
          'https://github.com/mod-playerbots/mod-playerbots.git';
      ctrl('ref0').text = 'master';
    }
  }

  void reset() {
    for (final c in fields.values) {
      c.clear();
    }
    final initial = {
      'name': 'AzerothCore',
      'mysql': '3306',
      'auth': '3724',
      'world': '8085',
      'root': mode == SetupMode.source
          ? env.queue.paths.inside('instances/AzerothCore')
          : '',
    };
    initial.forEach((key, value) => ctrl(key).text = value);
    modules = 0;
    bind(catalog.lookup('arcane/emulators/azerothcore-wotlk')!);
    checkout = null;
    index = 0;
    error = null;
    task = null;
    package = null;
    draft = null;
    candidate = null;
    report = null;
    space = null;
    unpacked = false;
    locked = false;
  }

  void bind(CatalogEntry entry) {
    final r = entry.resource;
    binding = CatalogBinding(entry.key, r.repository!, r.branch!, r.digest);
    ctrl('url').text = r.repository!;
    ctrl('branch').text = r.branch!;
  }

  Future<void> chooseDefinition() async {
    final choice = await showCatalog(context, selectEmulator: true);
    if (mounted && choice != null) setState(() => bind(choice));
  }

  void checkBinding() {
    if (binding != null &&
        (binding!.repository != value('url') ||
            binding!.branch != value('branch'))) {
      setState(() => binding = null);
    }
  }

  @override
  void dispose() {
    for (final c in fields.values) {
      c.dispose();
    }
    super.dispose();
  }

  TextEditingController ctrl(String key) =>
      fields.putIfAbsent(key, TextEditingController.new);
  String value(String key) => ctrl(key).text.trim();
  String path(String key) => env.queue.paths.resolve(value(key));
  void choose(SetupMode? next) => setState(() {
    mode = next;
    reset();
  });
  void go(int step) => setState(() {
    index = step;
    error = null;
    task = null;
  });

  Future<void> perform(Future<void> Function() action) async {
    if (waiting) return;
    setState(() {
      waiting = true;
      error = null;
    });
    try {
      await action();
    } catch (e) {
      if (mounted) {
        setState(() => error = redact(e is StateError ? e.message : '$e'));
      }
    } finally {
      if (mounted) setState(() => waiting = false);
    }
  }

  Future<bool> track(TaskRecord record) async {
    setState(() => task = record);
    await env.queue.wait(record);
    return mounted && record.status == TaskStatus.succeeded;
  }

  Future<void> scan() async {
    final root = path('root');
    if (root.isEmpty || !Directory(root).existsSync()) {
      throw StateError('Choose an existing server directory.');
    }
    if (File(p.join(root, InstallationManager.marker)).existsSync()) {
      throw StateError(
        'This installation is unfinished. Resume it under Install from source.',
      );
    }
    final zip = mode == SetupMode.zip;
    final mapped = zip ? null : await vm.repository.embedded(root);
    final result = await GetIt.instance<ServerDiscovery>().discover(
      serverDir: root,
      clientDir: path('clientDir'),
      mapped: mapped,
      otherRoots: vm.servers.map((s) => s.root),
    );
    final s = result.server;
    s.clearCache = false;
    if (zip) {
      s.mode = InstanceMode.prebuilt;
      s.sourcePath = s.buildPath = '';
      s.description = 'Local ZIP · ${p.basename(package!.path)}';
    }
    if (mounted) {
      report = result;
      go(mode!.steps.length - 1);
    }
  }

  List<int> get ports => [
    for (final key in ['mysql', 'auth', 'world']) int.tryParse(value(key)) ?? 0,
  ];

  Setup setup() {
    final selected = <String, InstallSource>{};
    for (var i = 0; i < modules; i++) {
      final name = value('module$i');
      if (selected.containsKey(name)) {
        throw StateError('Duplicate module · $name');
      }
      selected[name] = InstallSource(value('repo$i'), value('ref$i'));
    }
    final s = Setup.create(
      id: draft?.id,
      name: value('name'),
      root: path('root'),
      source: InstallSource(value('url'), value('branch')),
      catalog: binding,
      modules: selected,
      ports: ports,
      client: path('client'),
    );
    s.server.mysqldPath = draft?.server.mysqldPath ?? '';
    return s;
  }

  Future<void> resume(Json record) async {
    final saved = Setup.read(record);
    final s = saved.server;
    final active = env.queue.tasks
        .where((t) => t.instanceId == s.id && t.active)
        .firstOrNull;
    if (active != null) {
      await track(active);
      if (!mounted) return;
      record = manager.saved(s.root) ?? record;
    }
    draft = Setup.read(record);
    binding = draft!.server.catalog;
    checkout = record['checkout'];
    locked = true;
    final restored = draft!;
    ctrl('root').text = s.root;
    ctrl('name').text = s.name;
    ctrl('client').text = restored.server.clientPath;
    ctrl('url').text = saved.source.url;
    ctrl('branch').text = saved.source.branch;
    for (final (i, key) in ['mysql', 'auth', 'world'].indexed) {
      ctrl(key).text = '${restored.ports[i]}';
    }
    modules = saved.modules.length;
    for (final (i, m) in saved.modules.entries.indexed) {
      ctrl('module$i').text = m.key;
      ctrl('repo$i').text = m.value.url;
      ctrl('ref$i').text = m.value.branch;
    }
    if (record['verified'] == true) {
      go(5);
      return;
    }
    if (record['build'] != null) {
      go(3);
      return;
    }
    space = manager.preflight(restored);
    go(1);
  }

  Future<void> advance() async {
    if (mode == SetupMode.existing) {
      await scan();
      return;
    }
    if (mode == SetupMode.zip) {
      if (index == 0) {
        package = await LocalPackage.review(path('archive'), path('root'));
        if (mounted) go(1);
      } else {
        if (!unpacked) {
          if (!await track(manager.unpack(package!))) return;
          unpacked = true;
        }
        await scan();
      }
      return;
    }
    switch (index) {
      case 0:
        if (path('root').isEmpty) throw StateError('Choose a destination.');
        draft = setup();
        space = manager.preflight(draft!);
        go(1);
        await track(env.start(InstallationManager.shared));
      case 1:
        if (!ready) {
          await track(env.start(InstallationManager.shared));
        } else {
          go(2);
        }
      case 2:
        draft = setup();
        draft!.validate();
        final reviewing = checkout == null;
        final ok = await track(
          manager.build(
            draft!,
            previewOnly: reviewing,
            reviewed: reviewing ? null : taskDigest(checkout!),
          ),
        );
        if (!mounted) return;
        final record = manager.saved(draft!.server.root);
        if (record != null) {
          locked = true;
          draft = Setup.read(record);
          checkout = ok ? record['checkout'] : null;
        }
        if (ok) go(reviewing ? 2 : 3);
      case 3:
        draft = setup();
        candidate = manager.review(draft!);
        go(4);
      case 4:
        if (await track(manager.install(draft!, candidate!))) go(5);
      case 5:
        await manager.register(draft!);
        if (mounted) Navigator.pop(context, true);
    }
  }

  bool get ready => Component.values.every(
    (c) => env.result(InstallationManager.shared, c)?.ready == true,
  );

  void back() {
    if (index == 0 ||
        index == 5 ||
        locked && (index == 1 || index == 3) ||
        unpacked && index == 1) {
      choose(null);
    } else {
      go(index - 1);
    }
  }

  Widget field(
    String id,
    String label, {
    bool directory = false,
    bool file = false,
    String? hint,
    bool focus = false,
  }) => ArcaneFormItem(
    stacked: true,
    label: label,
    child: ArcaneInput(
      key: ValueKey(id),
      controller: ctrl(id),
      onChanged: id == 'url' || id == 'branch' ? (_) => checkBinding() : null,
      placeholder: hint,
      autofocus: focus,
      trailing: file || directory
          ? ArcaneIconButton(
              semanticLabel: 'Choose $label',
              icon: Icon(
                directory ? LucideIcons.folder : LucideIcons.fileSearch,
              ),
              onPressed: () async {
                final selected = directory
                    ? await FilePicker.platform.getDirectoryPath()
                    : (await FilePicker.platform.pickFiles())
                          ?.files
                          .single
                          .path;
                if (mounted && selected != null) {
                  ctrl(id).text = selected;
                  if (id == 'url') checkBinding();
                }
              },
            )
          : null,
    ),
  );

  Widget portFields() => LayoutBuilder(
    builder: (context, box) {
      final items = [
        field('mysql', 'MySQL port'),
        field('auth', 'Auth port'),
        field('world', 'World port'),
      ];
      return box.maxWidth < MediaQuery.textScalerOf(context).scale(395)
          ? Column(children: items)
          : Row(
              spacing: 14,
              children: [for (final f in items) Expanded(child: f)],
            );
    },
  );

  List<Widget> savedBuilds() {
    try {
      return [
        for (final entry in manager.pending) ...[
          ActionRow(
            leading: const Icon(LucideIcons.history),
            title: Text('Resume ${entry["name"]}'),
            subtitle: Text(
              '${entry["root"]}\n${entry["build"] == null
                  ? "Build pending"
                  : entry["verified"] == true
                  ? "Ready to register"
                  : "Build saved"}',
            ),
            onTap: () => perform(() => resume(entry)),
          ),
          const Hairline(height: 18),
        ],
      ];
    } catch (e) {
      return [
        Notice('Check saved installations · ${redact("$e")}', error: true),
      ];
    }
  }

  Widget picker() => WizardLayout(
    title: 'Add instance',
    steps: const [],
    index: 0,
    next: null,
    action: '',
    content: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final (type, detail, icon) in [
          (
            SetupMode.source,
            'Build AzerothCore and set up a new local server.',
            LucideIcons.gitBranch,
          ),
          (
            SetupMode.zip,
            'Unpack your own server files in an empty folder.',
            LucideIcons.archive,
          ),
          (
            SetupMode.existing,
            'Locate services and keep your existing data.',
            LucideIcons.folderOpen,
          ),
        ]) ...[
          ActionRow(
            leading: Icon(icon, color: Arcane.of(context).colorScheme.brass),
            title: Text(type.title),
            subtitle: Text(detail),
            trailing: const Icon(LucideIcons.chevronRight, size: 18),
            onTap: () => choose(type),
          ),
          const Hairline(height: 12),
        ],
        Align(
          alignment: Alignment.centerLeft,
          child: Padding(
            padding: const EdgeInsets.only(top: 4, left: 6),
            child: Wrap(
              spacing: 14,
              runSpacing: 6,
              children: [
                ArcaneButton(
                  tone: ButtonTone.quiet,
                  onPressed: () => choose(SetupMode.client),
                  child: const Text('Add client only'),
                ),
                ArcaneButton(
                  tone: ButtonTone.quiet,
                  onPressed: () => choose(SetupMode.manual),
                  child: const Text('Enter paths manually'),
                ),
              ],
            ),
          ),
        ),
      ],
    ),
  );

  List<Widget> sourcePage() {
    final s = draft?.server;
    final record = s == null || index < 3 ? null : manager.saved(s.root);
    switch (index) {
      case 0:
        return [
          ...savedBuilds(),
          Container(
            margin: const EdgeInsets.only(bottom: 10),
            decoration: BoxDecoration(
              color: Arcane.of(context).colorScheme.surfaceContainerLow,
              borderRadius: Arcane.controlRadius,
              border: Border.all(
                color: Arcane.of(context).colorScheme.outlineVariant,
              ),
            ),
            child: ActionRow(
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 14,
                vertical: 8,
              ),
              title: const Text('Choose emulator'),
              subtitle: Text(binding?.key ?? 'Custom repository'),
              leading: Icon(
                LucideIcons.library,
                color: Arcane.of(context).colorScheme.brass,
              ),
              trailing: const Icon(LucideIcons.chevronRight, size: 18),
              onTap: chooseDefinition,
            ),
          ),
          field('name', 'Instance name', focus: true),
          field(
            'url',
            'AzerothCore repository',
            directory: true,
            hint: 'HTTPS URL or local Git folder',
          ),
          field('branch', 'Branch'),
          field('root', 'New or empty directory', directory: true),
          portFields(),
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              'Checks disk space, write access, ports and trusted local build tools. No download or installation yet.',
              style: Arcane.of(context).textTheme.bodySmall,
            ),
          ),
        ];
      case 1:
        const id = InstallationManager.shared;
        final busy = env.busy(id);
        return [
          DetailRow(s!.name, s.root, mono: true),
          if (space != null)
            Text('${sizeLabel(space!)} free on destination drive'),
          const Text(
            'Choose trusted tool folders or review individual installers. System changes require separate confirmation.',
          ),
          for (final component in Component.values) ...[
            const Hairline(height: 20),
            EnvironmentComponentRow(
              manager: env,
              id: id,
              component: component,
              enabled: !busy,
            ),
          ],
        ];
      case 2:
        return [
          DetailRow(s!.name, s.root, mono: true),
          if (binding != null)
            DetailRow('Definition', binding!.key, mono: true),
          DetailRow(
            'AzerothCore',
            '${draft!.source.url} · ${draft!.source.branch}',
            mono: true,
          ),
          const Hairline(height: 22),
          if (checkout != null) ...[
            DetailRow('Core commit', checkout!['commit'], mono: true),
            for (final m in (checkout!['modules'] as Map).entries)
              DetailRow(
                m.key,
                '${m.value["repository"]} · ${m.value["branch"]}\n${m.value["commit"] == "" ? m.value["digest"] : m.value["commit"]}',
                mono: true,
              ),
            if ((checkout!['modules'] as Map).isEmpty)
              const Text('No enabled modules.'),
          ] else ...[
            const Text(
              'Optional modules are cloned into code/modules and compiled with this build.',
            ),
            for (var i = 0; i < modules; i++) ...[
              const SizedBox(height: 14),
              if (locked)
                DetailRow(
                  value('module$i'),
                  '${value("repo$i")} · ${value("ref$i")}',
                )
              else ...[
                field('module$i', 'Module folder'),
                field(
                  'repo$i',
                  'Module repository',
                  directory: true,
                  hint: 'HTTPS URL or local Git folder',
                ),
                field('ref$i', 'Module branch'),
              ],
            ],
            if (!locked)
              Wrap(
                spacing: 12,
                children: [
                  ArcaneButton(
                    tone: ButtonTone.quiet,
                    onPressed: () => setState(() {
                      ctrl('ref$modules').text = 'master';
                      modules++;
                    }),
                    child: const Text('Add module'),
                  ),
                  if (modules > 0)
                    ArcaneButton(
                      tone: ButtonTone.quiet,
                      onPressed: () => setState(() => modules--),
                      child: const Text('Remove last module'),
                    ),
                ],
              ),
          ],
          if (checkout == null)
            const Notice(
              'Fetch into the new instance and review the exact commits before compiling.',
            )
          else
            const Notice(
              'Build runs code from these repositories with your account permissions. Continue only if you trust them. Services and databases are prepared later.',
            ),
        ];
      case 3:
        return [
          DetailRow(s!.name, s.root, mono: true),
          const Text(
            'Your build is saved. You can close this window and resume from Install from source.',
          ),
          const SizedBox(height: 18),
          if (record?['runtime'] == true)
            DetailRow('Extracted from', s.clientPath, mono: true)
          else
            field(
              'client',
              'Client executable',
              file: true,
              hint: 'Wow.exe next to Data',
              focus: true,
            ),
          if (record?['database'] == null)
            portFields()
          else if (draft!.ports.any(
            (port) => manager.services.platform.listeners(port).isNotEmpty,
          ))
            ArcaneButton(
              onPressed: () => perform(() async {
                await track(manager.stopSetup(draft!));
              }),
              child: const Text('Stop verified setup services'),
            ),
          const Text(
            'The client is read only. Maps, DBC, cameras, visibility and pathfinding data are stored in the instance. Extraction can take several hours.',
          ),
        ];
      case 4:
        return [
          DetailRow(s!.name, s.root, mono: true),
          DetailRow('Build', candidate!.commit, mono: true),
          DetailRow(
            'Files',
            '${candidate!.files.length} files including server programs, tools, templates and matching SQL',
          ),
          if (modules > 0) DetailRow('Modules', draft!.modules.keys.join(', ')),
          DetailRow('Client', s.clientPath, mono: true),
          DetailRow('Realm on first Play', s.realmList, mono: true),
          DetailRow('MySQL', s.mysqldPath, mono: true),
          DetailRow('Data directory', s.mysqlData, mono: true),
          DetailRow(
            'Local ports',
            'MySQL ${s.mysqlPort}  ·  Auth ${s.authPort}  ·  World ${s.worldPort}',
          ),
          const Hairline(height: 18),
          Text(
            record?['runtime'] == true
                ? 'Reuse the extracted data and verified programs.'
                : 'Extract all five data sets and create core/ with matching programs and SQL.',
          ),
          const SizedBox(height: 8),
          Text(
            record?['database'] != null
                ? 'Verify and reuse this installation’s database. Existing credentials are preserved.'
                : 'Initialize a new private MySQL directory with acore_auth, acore_characters and acore_world. Store random credentials locally in database/.',
          ),
          const SizedBox(height: 8),
          const Text(
            'Generate missing configuration files. Bind to 127.0.0.1. Auth updates the login database. World updates characters and world data. Start and stop all three services to verify setup.',
          ),
        ];
      default:
        return [
          DetailRow(s!.name, s.root, mono: true),
          const Text(
            'MySQL, Auth and World passed verification. Services are stopped. Register this instance to start it from Home.',
          ),
        ];
    }
  }

  List<Widget> body() {
    if (mode == SetupMode.source) return sourcePage();
    if (mode == SetupMode.existing) {
      return [
        field('root', 'Existing directory', directory: true, focus: true),
        field(
          'clientDir',
          'Client directory',
          directory: true,
          hint: 'Optional',
        ),
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Text(
            'Check programs, configuration, logs and data without changing any files. Review paths before registering.',
            style: Arcane.of(context).textTheme.bodySmall,
          ),
        ),
      ];
    }
    if (index == 0) {
      return [
        field('archive', 'Local ZIP file', file: true, focus: true),
        field('root', 'New or empty directory', directory: true),
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Text(
            'Use a trusted Windows server package. Arcane checks the archive before extraction and never runs setup scripts.',
            style: Arcane.of(context).textTheme.bodySmall,
          ),
        ),
      ];
    }
    return [
      DetailRow('Archive', package!.path, mono: true),
      DetailRow('Destination', package!.root, mono: true),
      DetailRow(
        'Contents',
        '${package!.summary.files} ${package!.summary.files == 1 ? "file" : "files"} · ${package!.summary.bytes} bytes unpacked',
      ),
      DetailRow('SHA-256', package!.digest, mono: true),
      Padding(
        padding: const EdgeInsets.only(top: 10),
        child: Text(
          'Files remain in this folder if you cancel registration. Review detected paths next.',
          style: Arcane.of(context).textTheme.bodySmall,
        ),
      ),
    ];
  }

  String get action => switch (mode!) {
    SetupMode.source => [
      'Check environment',
      ready ? 'Continue' : 'Check again',
      checkout == null ? 'Fetch & review' : 'Build instance',
      'Review setup',
      'Confirm installation',
      'Register & go home',
    ][index],
    SetupMode.zip =>
      index == 0
          ? 'Check ZIP'
          : unpacked
          ? 'Check paths'
          : 'Extract ZIP',
    SetupMode.existing => 'Check paths',
    SetupMode.client || SetupMode.manual => 'Save',
  };

  @override
  Widget build(BuildContext context) {
    if (mode == null) return picker();
    final route = mode!;
    if (route == SetupMode.client || route == SetupMode.manual) {
      return ServerForm(
        key: ValueKey(route),
        server: ServerEntity(local: route == SetupMode.manual),
        layout: (form, save) => WizardLayout(
          title: route.title,
          steps: route.steps,
          index: 0,
          content: form,
          back: back,
          action: 'Save',
          next: save,
        ),
      );
    }
    if (index == route.steps.length - 1 && route != SetupMode.source) {
      return ServerForm(
        server: ServerEntity(),
        report: report!,
        prebuilt: route == SetupMode.zip,
        layout: (form, save) => WizardLayout(
          title: route.title,
          steps: route.steps,
          index: index,
          content: form,
          back: back,
          action: route == SetupMode.zip
              ? 'Register package'
              : 'Confirm import',
          next: save,
        ),
      );
    }
    return SignalBuilder(
      builder: (context) {
        final checking = route == SetupMode.source && index == 1;
        final latest = checking
            ? env.queue.tasks
                  .where((t) => t.instanceId == InstallationManager.shared)
                  .firstOrNull
            : task;
        final busy =
            waiting || checking && env.busy(InstallationManager.shared);
        return WizardLayout(
          title: route.title,
          steps: route.steps,
          index: index,
          busy: latest?.active == true,
          error: error,
          action: busy ? 'Working…' : action,
          back: waiting ? null : back,
          next: busy ? null : () => perform(advance),
          content: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (latest != null) ...[
                TaskTile(key: ValueKey(latest.id), manager: env, task: latest),
                const Hairline(height: 18),
              ],
              if (!waiting || checking)
                ...body()
              else if (latest == null)
                const Text('Checking files…'),
            ],
          ),
        );
      },
    );
  }
}
