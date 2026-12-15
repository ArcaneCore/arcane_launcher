import 'dart:io';
import 'dart:isolate';

import 'package:arcane_launcher/core/portable_paths.dart';
import 'package:arcane_launcher/core/service_process.dart';
import 'package:arcane_launcher/core/task_queue.dart';
import 'package:arcane_launcher/feature/environment/dependencies.dart';
import 'package:arcane_launcher/feature/environment/environment_manager.dart';
import 'package:arcane_launcher/feature/instance/instance_repository.dart';
import 'package:arcane_launcher/feature/service/service_manager.dart';
import 'package:arcane_launcher/feature/version/builder.dart';
import 'package:arcane_launcher/feature/version/candidate.dart';
import 'package:arcane_launcher/feature/version/database.dart';
import 'package:arcane_launcher/feature/version/files.dart';
import 'package:arcane_launcher/feature/version/source.dart';
import 'package:arcane_launcher/schema/server.dart';
import 'package:path/path.dart' as p;

import 'checkout.dart';
import 'configuration.dart';
import 'database.dart';
import 'destination.dart';
import 'extraction.dart';

class Setup {
  Setup(this.server, this.source, Map<String, InstallSource> modules)
    : modules = Map.unmodifiable(modules);
  final ServerEntity server;
  final InstallSource source;
  final Map<String, InstallSource> modules;
  Json get inputs => {
    'name': server.name,
    'root': server.root,
    'url': source.url,
    'branch': source.branch,
    if (server.catalog != null) 'catalog': server.catalog!.toJson(),
    'modules': {
      for (final m in modules.entries) m.key: [m.value.url, m.value.branch],
    },
  };
  String get id => server.id!;
  List<int> get ports => [
    server.mysqlPort!,
    server.authPort!,
    server.worldPort!,
  ];
  void validate() {
    if (server.name.trim().isEmpty || server.root.isEmpty) {
      throw StateError('Enter a name and destination.');
    }
    source.validate();
    final binding = server.catalog;
    if (binding != null &&
        (binding.repository != source.url || binding.branch != source.branch)) {
      throw StateError(
        'Catalog definition and installation source do not match.',
      );
    }
    final names = <String>{};
    for (final m in modules.entries) {
      if (!RegExp(r'^[a-zA-Z0-9_-]+$').hasMatch(m.key) ||
          !names.add(m.key.toLowerCase())) {
        throw StateError(
          'Use distinct module folder names with letters, numbers, - or _.',
        );
      }
      m.value.validate();
    }
    if (ports.toSet().length != 3 || ports.any((p) => p < 1 || p > 65535)) {
      throw StateError('Choose three different ports between 1 and 65535.');
    }
  }

  factory Setup.create({
    required String name,
    required String root,
    required InstallSource source,
    CatalogBinding? catalog,
    Map<String, InstallSource> modules = const {},
    String client = '',
    List<int> ports = const [3306, 3724, 8085],
    String? id,
  }) {
    final paths = PortablePaths(root);
    final s = ServerEntity(
      id: id ?? InstanceRepository.newId(),
      root: paths.root,
      name: name,
      mode: InstanceMode.source,
      sourcePolicy: 'managed',
      catalog: catalog,
      adapter: 'azerothcore',
      sourcePath: paths.inside('code'),
      buildPath: paths.inside('.arcane/workspace/local/build'),
      mysqlConfig: paths.inside('database/my.ini'),
      mysqlData: paths.inside('database/data'),
      mysqlPort: ports[0],
      authPort: ports[1],
      realmList: ports[1] == 3724 ? '127.0.0.1' : '127.0.0.1:${ports[1]}',
      worldPort: ports[2],
      clientPath: client,
      authServerPath: paths.inside('core/authserver.exe'),
      worldServerPath: paths.inside('core/worldserver.exe'),
      authServerConfig: paths.inside('core/configs/authserver.conf'),
      worldServerConfig: paths.inside('core/configs/worldserver.conf'),
      authServerLog: paths.inside('core/Auth.log'),
      worldServerLog: paths.inside('core/Server.log'),
    );
    return Setup(s, source, modules);
  }

  factory Setup.read(Json data) {
    final result = Setup.create(
      name: data['name'],
      root: data['root'],
      source: InstallSource(data['url'], data['branch']),
      catalog: data['catalog'] == null
          ? null
          : CatalogBinding.read(data['catalog']),
      id: data['id'],
      client: data['client'],
      ports: List<int>.from(data['ports']),
      modules: {
        for (final m in (data['modules'] as Map).entries)
          m.key: InstallSource(m.value[0], m.value[1]),
      },
    );
    result.server.mysqldPath = data['mysql'];
    return result;
  }
}

class InstallationManager {
  InstallationManager(
    this.environment,
    this.services, {
    this.runner,
    this.database,
  });
  final EnvironmentManager environment;
  final ServiceManager services;
  final ExtractRunner? runner;
  final InitialDatabase Function(ServerEntity)? database;
  TaskQueue get queue => environment.queue;
  static const shared = EnvironmentManager.shared;
  static const marker = '.arcane/installation.json';
  static const folder = 'storage/installations';

  String _receipt(String path) =>
      '$folder/${taskDigest(PortablePaths.key(path))}.json';
  Json? saved(String path) {
    final record = readJson(queue.paths, _receipt(path));
    if (record == null) return null;
    final root = PortablePaths(path);
    // An atomic directory rename may have completed just before a crash.
    // Verify the saved identities again before executing any binaries.
    if (record['publishing'] == true &&
        Directory(root.inside('core')).existsSync()) {
      record['runtime'] = true;
    }
    if (record['stagedDatabase'] != null &&
        Directory(root.inside('database')).existsSync()) {
      record['database'] ??= record['stagedDatabase'];
    }
    return record;
  }

  Iterable<Json> get pending sync* {
    final dir = Directory(queue.paths.inside(folder));
    if (!dir.existsSync()) return;
    for (final file in dir.listSync(followLinks: false).whereType<File>()) {
      if (!file.path.endsWith('.json')) continue;
      final data = readJson(
        queue.paths,
        relative(file.path, queue.paths.root),
      )!;
      if (!environment.servers.servers.any((s) => s.id == data['id'])) {
        yield data;
      }
    }
  }

  void _available(String path) {
    checkedFolder(path);
    final key = PortablePaths.key(path);
    for (final s in environment.servers.servers) {
      if (s.root.isEmpty) continue;
      final existing = PortablePaths.key(s.root);
      if (existing == key ||
          p.isWithin(existing, key) ||
          p.isWithin(key, existing)) {
        throw StateError(
          'Choose a separate folder outside registered instances.',
        );
      }
    }
  }

  void _ports(Setup setup) {
    setup.validate();
    for (final port in setup.ports) {
      if (services.platform.listeners(port).isNotEmpty) {
        throw StateError(
          'TCP $port is in use. Choose a different port. No process was stopped.',
        );
      }
    }
  }

  int? preflight(Setup setup) {
    final path = setup.server.root;
    _available(path);
    _ports(setup);
    final record = saved(path);
    if (record != null) {
      final previous = Setup.read(record);
      requireMatch(previous.id, setup.id, 'Installation ID');
      requireMatch(
        taskDigest(previous.inputs),
        taskDigest(setup.inputs),
        'Installation source',
      );
      requireMatch(
        readJson(instanceRoot(setup.server), marker)?['id'],
        setup.id,
        'Installation directory',
      );
    }
    return checkDestination(path, 1024 * 1024 * 1024, resume: record != null);
  }

  TaskRecord _submit(
    ServerEntity s,
    String action,
    Object inputs,
    TaskWork work,
  ) => queue.submit(
    instanceId: s.id!,
    instanceName: s.name,
    operation: action,
    digest: taskDigest(inputs),
    resources: {
      'source:${taskDigest(PortablePaths.key(s.root))}',
      'environment:${s.id}',
      if (action == 'Build new instance' || action == 'Review new checkout')
        'environment:$shared',
    },
    run: work,
  );

  TaskRecord unpack(LocalPackage package) {
    final s = ServerEntity(
      root: package.root,
      id: InstanceRepository.newId(),
      name: p.basename(package.root),
    );
    return _submit(s, 'Unpack local ZIP', [s.root, package.digest], (
      ctx,
    ) async {
      _available(s.root);
      await services.maintenance(s, () => package.unpack(ctx));
    });
  }

  TaskRecord build(Setup input, {bool previewOnly = false, String? reviewed}) {
    final setup = Setup(input.server.copyWith(), input.source, input.modules);
    final s = setup.server;
    if (s.catalog != null && !previewOnly && reviewed == null) {
      throw StateError('Review the catalog checkout before building.');
    }
    final tools = {
      for (final c in Component.values) c: environment.result(shared, c),
    };
    if (tools.values.any((e) => e?.ready != true)) {
      throw StateError('Check all build tools first.');
    }
    return _submit(
      s,
      previewOnly ? 'Review new checkout' : 'Build new instance',
      [setup.inputs, reviewed],
      (ctx) async {
        preflight(setup);
        final chain = BuildTools.from(tools);
        for (final c in Component.values) {
          ctx.step('Rechecking ${c.title}');
          final found = await environment.installer.tools.find(
            c,
            ctx,
            selected: environment.preference(shared, c),
          );
          if (!found.ready ||
              found.path != chain[c]!.path ||
              found.version != chain[c]!.version) {
            throw StateError(
              '${c.title} changed. Check the environment again.',
            );
          }
        }
        s.mysqldPath = p.join(
          chain[Component.mysql]!.path,
          'bin',
          'mysqld.exe',
        );
        final path = s.root;
        final previous = saved(path);
        if (previous?['build'] != null) {
          throw StateError('Already built. Resume the installation preview.');
        }
        if (previous == null) {
          checkDestination(path, 0);
          Directory(path).createSync(recursive: true);
          saveJson(instanceRoot(s), marker, {'id': s.id});
        }
        final root = instanceRoot(s);
        final progress = <String, dynamic>{
          ...?previous,
          ...setup.inputs,
          'id': setup.id,
          'client': s.clientPath,
          'ports': setup.ports,
          'mysql': s.mysqldPath,
        };
        void checkpoint() => saveJson(queue.paths, _receipt(path), progress);
        checkpoint();
        final git = chain[Component.git]!.path;
        for (final e in {
          'code': setup.source,
          for (final m in setup.modules.entries)
            'code/modules/${m.key}': m.value,
        }.entries) {
          if (!Directory(root.inside(e.key)).existsSync()) {
            await e.value.clone(ctx, git, root, e.key);
          }
        }
        final repo = SourceRepository(s, git, ctx);
        ctx.step('Checking source and module identities');
        final state = await repo.inspect();
        void check(String url, String branch, InstallSource expected) {
          final local = p.isAbsolute(expected.url);
          if ((local ? !p.equals(url, expected.url) : url != expected.url) ||
              branch != expected.branch) {
            throw StateError(
              'Repository or branch changed. Check the checkout before retrying.',
            );
          }
        }

        check(state.core.origin, state.core.branch, setup.source);
        for (final m in setup.modules.entries) {
          final actual = state.modules[m.key];
          if (actual == null || actual['enabled'] != true) {
            throw StateError('Missing module sources · ${m.key}');
          }
          check(actual['repository'], actual['branch'], m.value);
        }
        if (state.core.dirty ||
            state.modules.values.any((m) => m['dirty'] == true)) {
          throw StateError(
            'Unexpected local changes in new checkout. Inspect the source directory.',
          );
        }
        final proof = {
          'digest': state.digest,
          'commit': state.core.head,
          'modules': {
            for (final name in state.enabled) name: state.modules[name],
          },
        };
        if (previewOnly) {
          progress['checkout'] = proof;
          checkpoint();
          ctx.step('Review exact commits before building');
          return;
        }
        if (reviewed != null) {
          requireMatch(
            taskDigest(proof),
            reviewed,
            'Reviewed checkout and modules',
          );
        }
        final candidate = (await CandidateBuilder(
          repo,
          chain,
          const BuildRequest(local: true),
        ).build(state))!;
        progress.addAll({'build': candidate.id, 'hash': candidate.hash});
        checkpoint();
      },
    );
  }

  Candidate review(Setup setup) {
    final s = setup.server;
    preflight(setup);
    final record = saved(s.root)!;
    requireMatch(s.mysqldPath, record['mysql'], 'MySQL program');
    if (!File(s.mysqldPath).existsSync() ||
        !File(p.join(p.dirname(s.mysqldPath), 'mysql.exe')).existsSync()) {
      throw StateError('Check the MySQL client and server programs.');
    }
    if (!File(s.clientPath).existsSync() ||
        !Directory(p.join(p.dirname(s.clientPath), 'Data')).existsSync()) {
      throw StateError(
        'Select the client executable next to Data. Your build is saved.',
      );
    }
    final c = Candidate.read(s, record['build']);
    requireMatch(c.hash, record['hash'], 'Build receipt');
    if (c.target != BuildTarget.all) {
      throw StateError('Expected a complete build.');
    }
    final root = instanceRoot(s);
    if (record['verified'] == true) {
      throw StateError('Already verified. Resume registration.');
    }
    if (readJson(root, operationFile) != null ||
        readJson(root, extractionJournal) != null) {
      throw StateError('Resolve the unfinished operation first.');
    }
    if (record['runtime'] != true &&
        Directory(root.inside('core')).existsSync()) {
      throw StateError(
        'Runtime already exists. Check the installation directory.',
      );
    }
    if (record['database'] == null &&
        Directory(root.inside('database')).existsSync()) {
      throw StateError(
        'Unexpected database directory. No initialization permitted.',
      );
    }
    if (record['runtime'] == true) {
      requireMatch(record['client'], s.clientPath, 'Extracted client');
    }
    if (record['database'] != null) {
      requireMatch(
        taskDigest(record['ports']),
        taskDigest(setup.ports),
        'Installed ports',
      );
      requireMatch(
        record['database'],
        _databaseIdentity(root),
        'Installed database',
      );
    }
    return c;
  }

  String _databaseIdentity(PortablePaths root) =>
      InitialDatabase.identity(PortablePaths(root.inside('database')));

  TaskRecord stopSetup(Setup setup) {
    final record = saved(setup.server.root)!;
    final s = Setup.read(record).server;
    if (s.id != setup.id ||
        record['database'] == null ||
        record['verified'] == true) {
      throw StateError('Check the pending installation first.');
    }
    return _submit(s, 'Stop setup services', s.paths, (ctx) async {
      requireMatch(
        readJson(instanceRoot(s), marker)?['id'],
        s.id,
        'Installation',
      );
      requireMatch(
        record['database'],
        _databaseIdentity(instanceRoot(s)),
        'Database',
      );
      ctx.commit('Stopping only verified services for ${s.name}');
      await services.stop(s);
    });
  }

  TaskRecord install(Setup input, Candidate approved) {
    final setup = Setup(input.server.copyWith(), input.source, input.modules);
    final s = setup.server;
    return _submit(
      s,
      'Install new instance',
      [setup.inputs, setup.ports, s.clientPath, approved.hash],
      (ctx) => services.maintenance(s, () async {
        ctx.step('Verifying approved candidate');
        final candidate = review(setup);
        requireMatch(candidate.hash, approved.hash, 'Reviewed build');
        await candidate.verify(s);
        final root = instanceRoot(s);
        final record = saved(s.root)!;
        void checkpoint() => saveJson(queue.paths, _receipt(s.root), record);
        final db = database?.call(s) ?? InitialDatabase(s);
        final core = root.inside('core');
        if (record['runtime'] != true) {
          ctx.step('Staging server programs and SQL');
          final temp = root.inside('.arcane/runtime-${ctx.task.id}');
          if (Directory(temp).existsSync()) {
            throw StateError('Staging folder in use.');
          }
          final files = await inspectTree(
            root.inside('${candidate.folder}/files'),
            copyTo: temp,
          );
          requireMatch(
            hashMap(files),
            hashMap(candidate.files),
            'Staged runtime',
          );
          final dest = p.join(temp, 'data');
          final sets = DataSet.values.toSet();
          final extract = Extraction(
            root,
            temp,
            dest,
            s.clientPath,
            sets,
            run: runner,
          );
          await extract.extract(ctx, () async => _ports(setup), initial: true);
          ctx.check();
          if (Directory(root.inside('core')).existsSync()) {
            throw StateError('Runtime folder changed.');
          }
          record.addAll({'publishing': true, 'client': s.clientPath});
          checkpoint();
          Directory(temp).renameSync(core);
          record['runtime'] = true;
          checkpoint();
        }
        await _verifyRuntime(core, candidate.files);
        await Extraction.verifyAll(root.inside('core/data'));
        // Validate the reviewed templates before creating any database.
        initialConfigs(s, candidate, 'preview');
        _ports(setup);
        ctx.commit('Checking private database and configuration');
        if (record['database'] == null) {
          ctx.step('Initializing new local MySQL data');
          await db.create(
            ctx,
            beforePublish: (identity) {
              record.addAll({'stagedDatabase': identity, 'ports': setup.ports});
              checkpoint();
            },
          );
          record.addAll({
            'database': _databaseIdentity(root),
            'ports': setup.ports,
          });
          checkpoint();
        }
        ctx.step('Generating missing configuration files');
        final configs = initialConfigs(s, candidate, db.servicePassword);
        final resume = record['configs'] == true;
        record['configs'] = true;
        checkpoint();
        writeMissing(PortablePaths(core), configs, resume: resume);
        await ColdDatabase.inspect(s);
        _ports(setup);
        try {
          ctx.step('Checking local database identity and credentials');
          await services.start(s, only: ServiceKind.mysql);
          await db.verify(ctx);
          ctx.step('Populating the login database and checking Auth');
          await services.start(s, only: ServiceKind.auth);
          await db.verify(ctx, realm: true);
          ctx.step('Populating World and Characters and checking readiness');
          await services.start(
            s,
            only: ServiceKind.world,
            readinessTimeout: const Duration(minutes: 45),
          );
          if ((await services.running(s, validating: true)).length != 3) {
            throw StateError('Service verification incomplete.');
          }
        } finally {
          await services.stop(s);
        }
        ctx.step('Recording verified installation');
        await _verifyRuntime(core, candidate.files);
        saveJson(root, deploymentFile, {
          ...candidate.deployment(s),
          'created': DateTime.now().toUtc().toIso8601String(),
        });
        record['verified'] = true;
        checkpoint();
      }, recovery: true),
    );
  }

  static Future<void> _verifyRuntime(String core, Hashes hashes) =>
      Isolate.run(() {
        final runtime = PortablePaths(core);
        for (final e in hashes.entries) {
          requireMatch(fileHash(runtime, e.key), e.value, e.key);
        }
      });

  Future<void> register(Setup setup) async {
    final s = setup.server;
    final record = saved(s.root)!;
    if (record['verified'] != true || record['id'] != s.id) {
      throw StateError('Verify services first.');
    }
    requireMatch(
      (await verifiedDeployment(s))?['manifest'],
      record['hash'],
      'Verified installation',
    );
    final root = instanceRoot(s);
    requireMatch(readJson(root, marker)?['id'], s.id, 'Installation');
    requireMatch(record['database'], _databaseIdentity(root), 'Database');
    final stored = Setup.read(record).server;
    requireMatch(stored.root, s.root, 'Instance root');
    await environment.servers.store(stored, register: true, activate: true);
    try {
      File(root.inside(marker)).deleteSync();
      File(queue.paths.inside(_receipt(s.root))).deleteSync();
    } on FileSystemException catch (e) {
      queue.warning = 'Registered. Check setup metadata · ${redact("$e")}';
    }
  }

  TaskRecord extract(
    ServerEntity server,
    Set<DataSet> selection, {
    bool recover = false,
  }) {
    final s = server.copyWith();
    final sets = Set<DataSet>.of(selection);
    return _submit(
      s,
      recover ? 'Restore extracted data' : 'Extract data',
      [s.paths, sets.map((e) => e.name).toList()],
      (ctx) => services.maintenance(s, () async {
        final root = PortablePaths(s.root);
        if (readJson(root, operationFile) != null ||
            readJson(root, restorePending) != null ||
            readJson(root, configPending) != null) {
          throw StateError('Finish the pending deployment first.');
        }
        final plan = await Extraction.fromServer(s, sets, runner: runner);
        Future<void> check() async {
          await services.requireWorldStopped(s);
          final current = await Extraction.fromServer(s, sets);
          requireMatch(current.data, plan.data, 'World DataDir');
        }

        await check();
        if (recover) {
          ctx.commit('Restoring the previous data sets');
          await plan.restore();
        } else {
          await plan.extract(ctx, check);
        }
      }, recovery: recover),
    );
  }
}
