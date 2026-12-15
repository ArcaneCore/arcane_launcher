import 'dart:io';

import 'package:arcane_launcher/core/portable_paths.dart';
import 'package:arcane_launcher/core/task_queue.dart';
import 'package:arcane_launcher/feature/catalog/catalog.dart';
import 'package:arcane_launcher/feature/installation/checkout.dart';
import 'package:arcane_launcher/feature/version/candidate.dart';
import 'package:arcane_launcher/feature/version/files.dart';
import 'package:arcane_launcher/feature/version/source.dart';
import 'package:arcane_launcher/feature/version/version_manager.dart';
import 'package:path/path.dart' as p;

import 'requirements.dart';
import 'selection.dart';

enum ModuleAction {
  add,
  register,
  enable,
  disable,
  remove,
  update,
  pin,
  track,
  describe,
}

String displayModulePath(Json row) {
  final path = row['path'];
  return path is Map ? path['path'] : path;
}

class ModuleChange {
  const ModuleChange(
    this.action, {
    this.source,
    this.directory,
    this.entry,
    this.commit,
  });
  final ModuleAction action;
  final InstallSource? source;
  final String? directory, commit;
  final CatalogEntry? entry;
  List<Object?> get inputs => [
    action.name,
    source?.url,
    source?.branch,
    directory,
    entry?.key,
    entry?.resource.digest,
    commit,
  ];
}

class ModulePlan {
  ModulePlan(this.instance, this.before, this.state, this.rows, this.actions)
    : approval = taskDigest([before.digest, rows, state.digest]);
  final String instance, approval;
  final ModuleRows rows;
  final SourceState before, state;
  final Map<String, ModuleChange> actions;

  List<String> get problems => [
    if (state.core.problem != null) state.core.problem!,
    ...state.problems(),
  ];

  Iterable<String> get summary sync* {
    for (final id in {...state.modules.keys, ...actions.keys}) {
      final previous = before.modules[id];
      final m = state.modules[id] ?? previous;
      final action = actions[id]?.action.name ?? 'keep';
      yield '$action · $id · ${action == "remove"
          ? "source retained"
          : m?["enabled"] == true
          ? "enabled"
          : "disabled"}';
      if (m == null) continue;
      if (previous != null && previous['commit'] != m['commit']) {
        yield 'Previous commit · ${previous["commit"]}';
      }
      if (previous?['enabled'] == true &&
          (action == 'remove' || m['enabled'] != true)) {
        yield 'Requires redeployment. Live configuration and database tables stay in place.';
        if (previous!['sql'].isNotEmpty) {
          yield 'Prior SQL · ${previous["sql"].join(", ")}';
        }
      }
      yield [
        m["catalog"] ?? m["source"],
        m["repository"],
        m["branch"],
        m["commit"],
      ].whereType<String>().where((v) => v.isNotEmpty).join(' · ');
      yield '${displayModulePath(m)}\nSHA-256 ${m["digest"]}';
      if (m['enabled'] != true) continue;
      if (m['dirty'] == true) yield 'Includes local changes in $id';
      yield assessModule(id, m, state.core.record).status.title;
      if (m['templates'].isNotEmpty) {
        yield 'Configuration · ${m["templates"].join(", ")}';
      }
      if (m['sql'].isNotEmpty) yield 'SQL · ${m["sql"].join(", ")}';
      for (final step in m['rules']?['manual_steps'] ?? []) {
        yield 'Manual step · $step';
      }
    }
  }
}

Json moduleRules(CatalogEntry entry) {
  final data = entry.resource.data;
  final requires = <String, String>{};
  for (final String ref in data['dependencies'] ?? []) {
    if (ref.startsWith('dependencies/')) continue;
    final key = ref.startsWith('modules/') ? ref : 'modules/$ref';
    final dependency = entry.source.resources[key];
    if (dependency?.repository == null) {
      throw StateError('Missing dependency · $key');
    }
    requires[key] = repositoryIdentity(dependency!.repository!);
  }
  return {
    for (final key in [
      'compatibility',
      'configuration',
      'database',
      'conflicts',
      'manual_steps',
    ])
      if (data.containsKey(key)) key: data[key],
    if (requires.isNotEmpty) 'requires': requires,
  };
}

class ModuleManager {
  ModuleManager(this.versions);
  final VersionManager versions;
  TaskQueue get queue => versions.queue;

  Future<T> _run<T>(
    String id,
    String title,
    Object input,
    Future<T> Function(SourceRepository) work,
  ) async {
    late T result;
    final task = versions.moduleTask(id, title, input, (repo) async {
      result = await work(repo);
    });
    await queue.wait(task);
    if (task.status != TaskStatus.succeeded) {
      throw StateError(task.error ?? 'Cancelled.');
    }
    return result;
  }

  Future<SourceState> scan(String id) =>
      _run(id, 'Inspect modules', [], (repo) => repo.inspect(managing: true));

  Future<Map<String, String>> updates(
    String id,
    SourceState baseline, {
    String? only,
  }) => _run(id, 'Check module updates', [baseline.digest, only], (repo) async {
    final state = await repo.inspect(managing: true);
    requireMatch(state.digest, baseline.digest, 'Scanned modules');
    final result = <String, String>{};
    for (final e in state.modules.entries) {
      if (only != null && only != e.key) continue;
      final row = e.value;
      if (row['source'] != 'git' ||
          state.selected?[e.key]?['commit'] != null ||
          (row['branch'] ?? '') == '' ||
          (row['repository'] ?? '') == '') {
        continue;
      }
      repo.context.step('Checking ${e.key} · ${row["branch"]}');
      result[e.key] = await repo.moduleHead(
        InstallSource(row['repository'], row['branch']),
      );
    }
    return result;
  });

  Json _native(String id, Json m) => {
    'id': id,
    'path': 'code/modules/$id',
    'source': m['source'],
    'enabled': m['enabled'],
    if (m['source'] == 'git') ...{
      if (m['repository'] != '') 'repository': m['repository'],
      if (m['branch'] != '') 'branch': m['branch'],
      'resolved': m['commit'],
      'auto_update': false,
    },
  };

  Future<ModulePlan> preview(
    String id,
    SourceState scanned,
    Map<String, ModuleChange> pending,
  ) {
    final changes = Map<String, ModuleChange>.unmodifiable(pending);
    return _run(
      id,
      'Review module changes',
      [
        scanned.digest,
        {for (final e in changes.entries) e.key: e.value.inputs},
      ],
      (repo) async {
        final before = await repo.inspect(managing: true);
        requireMatch(
          before.digest,
          scanned.digest,
          'Core or modules since inspection',
        );
        final rows = <String, Json>{
          for (final e in before.modules.entries)
            if (before.selected == null || before.selected!.containsKey(e.key))
              e.key: {...(before.selected?[e.key] ?? _native(e.key, e.value))},
        };
        for (final e in changes.entries) {
          final name = moduleId(e.key);
          final change = e.value;
          final old = before.modules[name];
          final add =
              change.action == ModuleAction.add ||
              change.action == ModuleAction.register;
          if (add &&
              before.modules.keys.any(
                (id) => id.toLowerCase() == name.toLowerCase(),
              )) {
            throw StateError(
              'Existing module folder · $name. Keep it or choose a different name.',
            );
          }
          if (!add && old == null) throw StateError('Inspect $name first.');
          final entry = change.entry;
          if (entry != null &&
              (entry.resource.kind != ResourceKind.modules ||
                  versions.catalog?.lookup(entry.key)?.resource !=
                      entry.resource)) {
            throw StateError('Market listing changed. Review it again.');
          }
          final prior = old == null
              ? <String, dynamic>{}
              : rows[name] ?? _native(name, old);
          Json row = {...prior};
          switch (change.action) {
            case ModuleAction.remove:
              rows.remove(name);
              continue;
            case ModuleAction.disable:
            case ModuleAction.enable:
              row['enabled'] = change.action == ModuleAction.enable;
            case ModuleAction.describe:
              if (entry == null ||
                  old!['source'] == 'git' &&
                      repositoryIdentity(old['repository']) !=
                          entry.resource.repositoryKey) {
                throw StateError('Repository identity mismatch · $name');
              }
            case ModuleAction.register:
              final path = PortablePaths.absolute(change.directory!);
              row = {
                'id': name,
                'path': repo.paths.encode(path),
                'registered': true,
                'source': 'local',
                'enabled': true,
              };
              moduleRoot(repo.paths, name, row);
              if (!Directory(path).existsSync() ||
                  FileSystemEntity.isLinkSync(path) ||
                  FileSystemEntity.typeSync(
                        p.join(path, '.git'),
                        followLinks: false,
                      ) !=
                      FileSystemEntityType.notFound) {
                throw StateError(
                  'Choose an existing local module without Git metadata or links.',
                );
              }
            case ModuleAction.pin:
              if (old!['source'] != 'git' ||
                  old['dirty'] == true ||
                  old['problem'] != null) {
                throw StateError('Pin a clean Git checkout.');
              }
              row['commit'] = old['commit'];
              row['auto_update'] = false;
            case ModuleAction.track:
            case ModuleAction.update:
            case ModuleAction.add:
              if (old != null &&
                  (old['source'] != 'git' ||
                      old['dirty'] == true ||
                      old['problem'] != null ||
                      change.action == ModuleAction.update &&
                          prior['commit'] != null)) {
                throw StateError(
                  'Review local changes, conflicts or pin · $name',
                );
              }
              final source =
                  change.source ??
                  InstallSource(old!['repository'], old['branch']);
              if (old != null &&
                  repositoryIdentity(old['repository']) !=
                      repositoryIdentity(source.url)) {
                throw StateError('Cannot switch repository identity · $name');
              }
              if (entry != null &&
                  repositoryIdentity(source.url) !=
                      entry.resource.repositoryKey) {
                throw StateError('Unexpected catalog repository · $name');
              }
              final updating = change.action == ModuleAction.update;
              final staged = await repo.stageModule(
                name,
                source,
                pin: add ? change.commit : null,
                expected: updating ? change.commit : null,
                previous: updating ? old!['commit'] : null,
              );
              await _receipt(repo, staged);
              row = {
                ...staged,
                if (old != null) 'enabled': old['enabled'],
                if (old != null && prior['managed'] == null)
                  'original': taskDigest([
                    {
                      for (final key in [
                        'commit',
                        'branch',
                        'repository',
                        'dirty',
                        'status',
                      ])
                        key: old[key],
                    },
                    old['digest'],
                  ]),
                for (final key in [
                  'original',
                  'rules',
                  'catalog',
                  'definition',
                ])
                  if (prior.containsKey(key)) key: prior[key],
              };
          }
          if (entry != null) {
            row.addAll({
              'catalog': entry.key,
              'definition': entry.resource.digest,
              'rules': moduleRules(entry),
            });
          }
          rows[name] = row;
        }
        repo.context.step('Checking dependencies, templates and SQL');
        final state = await repo.inspect(desired: rows, managing: true);
        requireMatch(state.selection, before.selection, 'Module selection');
        for (final e in rows.entries) {
          final module = state.modules[e.key]!;
          if (module['problem'] == null) e.value['digest'] = module['digest'];
        }
        return ModulePlan(id, before, state, rows, changes);
      },
    );
  }

  TaskRecord apply(ModulePlan plan, {BuildTarget? target}) {
    if (plan.problems.isNotEmpty) throw StateError(plan.problems.join('\n'));
    return versions.applyModules(
      plan.instance,
      plan.rows,
      plan.before.digest,
      plan.approval,
      target: target,
    );
  }

  String _receipts(String id) =>
      'storage/versions/${taskDigest(id)}/module-copies';
  Future<void> _receipt(SourceRepository repo, Json row) async {
    final path = row['path'] as String;
    final files = await inspectTree(repo.paths.inside(path));
    saveJson(
      queue.paths,
      '${_receipts(repo.server.id!)}/${taskDigest(path)}.json',
      {'id': row['id'], 'managed': row['managed'], 'hash': hashMap(files)},
    );
  }

  Future<Map<String, String>> _unused(SourceRepository repo) async {
    final refs = (readModules(repo.paths) ?? {}).values
        .map((e) => e['path'])
        .toSet();
    final root = _receipts(repo.server.id!);
    final dir = Directory(queue.paths.inside(root));
    final copies = <String, String>{};
    if (!dir.existsSync()) return copies;
    for (final receipt in dir.listSync(followLinks: false).whereType<File>()) {
      if (!receipt.path.endsWith('.json')) continue;
      final row = readJson(queue.paths, '$root/${p.basename(receipt.path)}')!;
      final path = managedPath(row['managed'], row['id']);
      if (refs.contains(path) ||
          !Directory(repo.paths.inside(path)).existsSync()) {
        continue;
      }
      final digest = hashMap(await inspectTree(repo.paths.inside(path)));
      if (row['hash'] == digest) copies[path] = digest;
    }
    return copies;
  }

  Future<Map<String, String>> unused(String id) =>
      _run(id, 'Review unused managed copies', [], _unused);

  TaskRecord clean(String id, Map<String, String> approved) {
    final requested = Map<String, String>.unmodifiable(approved);
    return versions.moduleTask(id, 'Clean unused managed copies', requested, (
      repo,
    ) async {
      final allowed = await _unused(repo);
      for (final e in requested.entries) {
        requireMatch(allowed[e.key], e.value, 'Unused copy');
      }
      repo.context.commit('Removing only verified unused Git copies');
      for (final e in requested.entries) {
        final dir = Directory(repo.paths.inside(e.key));
        requireMatch(
          hashMap(await inspectTree(dir.path)),
          e.value,
          'Managed copy',
        );
        if ((readModules(repo.paths) ?? {}).values.any(
          (m) => m['path'] == e.key,
        )) {
          throw StateError('Module in use.');
        }
        await Directory(repo.paths.inside(e.key)).delete(recursive: true);
      }
    });
  }
}
