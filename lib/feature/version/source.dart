import 'dart:io';
import 'dart:isolate';

import 'package:arcane_launcher/core/portable_paths.dart';
import 'package:arcane_launcher/core/task_process.dart';
import 'package:arcane_launcher/core/task_queue.dart';
import 'package:arcane_launcher/feature/installation/checkout.dart';
import 'package:arcane_launcher/feature/modules/requirements.dart';
import 'package:arcane_launcher/feature/modules/selection.dart';
import 'package:arcane_launcher/schema/server.dart';
import 'package:path/path.dart' as p;

import 'files.dart';

class Checkout {
  Checkout(this.head, this.branch, this.origin, this.changes, this.problem);

  final String head, branch, origin, changes;
  final String? problem;
  bool get dirty => changes.isNotEmpty;
  String get identity => taskDigest([origin, branch]);

  Json get record => {
    'commit': head,
    'branch': branch,
    'repository': redact(origin),
    'dirty': dirty,
    'status': taskDigest(changes),
  };
}

class SourceState {
  SourceState(
    this.core,
    this.modules,
    this.content,
    this.selection,
    this.layout,
    this.roots,
    this.selected,
    this.instance,
  );
  final Checkout core;
  final Map<String, Json> modules;
  final String content, layout;
  final String? selection;
  final Map<String, String> roots;
  final ModuleRows? selected;
  final String instance;
  List<String> problems({bool local = true}) =>
      moduleProblems(modules, {...core.record, if (!local) 'commit': remote});
  String? remote, pause;
  int ahead = 0, behind = 0;
  bool get safe => remote != null && pause == null;
  String get digest =>
      taskDigest([instance, core.record, content, modules, selection]);
  String get trust => taskDigest([core.identity, modules, selection]);
  String get revision => taskDigest([digest, remote]);
  Iterable<String> get enabled =>
      modules.keys.where((id) => modules[id]!['enabled']);
  void requireBuildable({required bool local}) {
    if (!local && remote == null) {
      throw StateError('Check the tracked origin first.');
    }
    if (core.problem != null) throw StateError(core.problem!);
    final issues = problems(local: local);
    if (issues.isNotEmpty) throw StateError(issues.join('\n'));
    for (final entry in modules.entries) {
      final m = entry.value;
      if (m['enabled'] != true) continue;
      if (m['problem'] != null || (!local && m['dirty'] == true)) {
        throw StateError(
          '${entry.key} · ${m['problem'] ?? 'Build local changes explicitly.'}',
        );
      }
    }
  }
}

/// All remote refs and objects belong to the launcher. Never fetch into,
/// switch, reset or refresh the index of the developer's checkout.
class SourceRepository {
  SourceRepository(this.server, this.git, this.context)
    : paths = instanceRoot(server);
  final ServerEntity server;
  final String git;
  final PortablePaths paths;
  final TaskContext context;

  Future<String> _git(String cwd, List<String> args, {bool optional = false}) =>
      runTool(
        context,
        git,
        [
          '--no-optional-locks',
          '-c',
          'core.fsmonitor=false',
          '-c',
          'core.hooksPath=NUL',
          '-c',
          'protocol.ext.allow=never',
          ...args,
        ],
        directory: cwd,
        quiet: true,
        allowMissing: optional,
        captureLimit: 1024 * 1024,
        environment: const {
          'GIT_TERMINAL_PROMPT': '0',
          'GCM_INTERACTIVE': 'Never',
          'GIT_NO_LAZY_FETCH': '1',
        },
        timeout: const Duration(minutes: 10),
      );

  Future<Checkout> _checkout(String dir) async {
    final root = PortablePaths(dir);
    final meta = root.inside('.git');
    if (FileSystemEntity.typeSync(meta) == FileSystemEntityType.notFound) {
      return Checkout('', '', '', '', null);
    }
    Future<String> gitRead(List<String> args, {bool optional = false}) =>
        _git(dir, args, optional: optional);
    final top = await gitRead(['rev-parse', '--show-toplevel']);
    requireMatch(PortablePaths.key(top), PortablePaths.key(dir), 'Git root');
    final head = await gitRead(['rev-parse', '--verify', 'HEAD']);
    final branch = await gitRead([
      'symbolic-ref',
      '--quiet',
      '--short',
      'HEAD',
    ], optional: true);
    final url = await gitRead([
      'config',
      '--get',
      'remote.origin.url',
    ], optional: true);
    final changes = await gitRead([
      'status',
      '--porcelain=v1',
      '--untracked-files=all',
      '--ignore-submodules=none',
    ]);
    final admin = PortablePaths(
      await gitRead(['rev-parse', '--absolute-git-dir']),
    );
    final blocked =
        [
          'MERGE_HEAD',
          'REBASE_HEAD',
          'CHERRY_PICK_HEAD',
          'REVERT_HEAD',
          'rebase-merge',
          'rebase-apply',
          'sequencer',
          'index.lock',
        ].any(
          (f) =>
              FileSystemEntity.typeSync(admin.inside(f)) !=
              FileSystemEntityType.notFound,
        );
    final conflicts = (await gitRead(['ls-files', '-u'])).isNotEmpty;
    return Checkout(
      head,
      branch,
      url,
      changes,
      blocked || conflicts
          ? 'Resolve conflicts or finish the Git operation in $dir first.'
          : null,
    );
  }

  Future<SourceState> inspect({
    ModuleRows? desired,
    bool managing = false,
  }) async {
    final code = paths.inside('code');
    if (!File(paths.inside('code/CMakeLists.txt')).existsSync()) {
      throw StateError('Missing code/CMakeLists.txt');
    }
    final core = await _checkout(code);
    final baseline = fileHash(paths, moduleFile);
    final selected = desired ?? readModules(paths);
    final cache = File(paths.inside('build/CMakeCache.txt'));
    final disabled = <String>{};
    if (selected == null && cache.existsSync()) {
      for (final line in cache.readAsLinesSync()) {
        final entry = RegExp(r'^MODULE_([\w-]+):STRING=(?:disabled|none)$')
            .firstMatch(line);
        if (entry != null) disabled.add(entry[1]!.toUpperCase());
      }
    }
    final files = await inspectTree(code, source: true, moduleRoots: const {});
    final modules = <String, Json>{};
    final roots = <String, String>{};
    final dir = Directory(paths.inside('code/modules'));
    final native = <String>{};
    if (dir.existsSync()) {
      for (final entry in dir.listSync(followLinks: false)) {
        final id = p.basename(entry.path);
        if (entry is Link) throw StateError('Linked module · $id');
        if (entry is Directory && !id.startsWith('.')) native.add(moduleId(id));
      }
    }
    final ids = {...native, ...?selected?.keys}.toList()..sort();
    if (ids.map((key) => key.toLowerCase()).toSet().length != ids.length) {
      throw StateError('Duplicate module names. Check folder casing.');
    }
    for (final id in ids) {
      context.check();
      final spec = selected?[id];
      final path = spec == null
          ? paths.inside('code/modules/$id')
          : moduleRoot(paths, id, spec);
      final enabled = selected == null
          ? Directory(p.join(path, 'src')).existsSync() &&
                !disabled.contains(id.toUpperCase())
          : spec?['enabled'] == true;
      final location = spec?['path'] ?? 'code/modules/$id';
      if (!Directory(path).existsSync()) {
        if (enabled && !managing) throw StateError('Missing module · $id');
        modules[id] = {
          ...?spec,
          'path': location,
          'enabled': enabled,
          'problem': 'Missing module',
          'digest': '',
          'templates': <String>[],
          'sql': <String>[],
        };
        continue;
      }
      final checkout = await _checkout(path);
      final type = checkout.head.isEmpty ? 'local' : 'git';
      final members = await inspectTree(path, source: true);
      final prefixed = {
        for (final f in members.entries) 'modules/$id/${f.key}': f.value,
      };
      final digest = hashMap(prefixed);
      String? problem = checkout.problem;
      if (!Directory(PortablePaths(path).inside('src')).existsSync() ||
          members.isEmpty) {
        problem = 'Missing C++ module sources in src/';
      }
      if (spec != null &&
          ((spec['source'] != null && spec['source'] != type) ||
              (spec['repository'] != null &&
                  spec['repository'] != checkout.origin) ||
              (spec['commit'] != null && spec['commit'] != checkout.head) ||
              (spec['resolved'] != null && spec['resolved'] != checkout.head) ||
              (spec['branch'] != null && spec['branch'] != checkout.branch) ||
              (spec['managed'] != null &&
                  (checkout.dirty ||
                      spec['digest'] != null && spec['digest'] != digest)))) {
        problem = 'Module source or pinned revision changed';
      }
      if (native.contains(id) && location != 'code/modules/$id') {
        final original = paths.inside('code/modules/$id');
        final originalGit = await _checkout(original);
        final originalFiles = await inspectTree(original, source: true);
        final guard = taskDigest([
          originalGit.record,
          hashMap({
            for (final f in originalFiles.entries)
              'modules/$id/${f.key}': f.value,
          }),
        ]);
        if (originalGit.dirty ||
            originalGit.head.isEmpty ||
            originalGit.origin != checkout.origin ||
            guard != spec?['original']) {
          problem =
              'Local directory takes precedence. Review code/modules/$id.';
        }
      }
      if (enabled) {
        roots[id] = path;
        files.addAll(prefixed);
      }
      final templates = <String>[], sql = <String>[];
      for (final name in members.keys) {
        if (RegExp(r'^conf/[\w.-]+\.conf\.dist$').hasMatch(name)) {
          templates.add(
            p.basename(name).substring(0, p.basename(name).length - 5),
          );
        } else if (name.endsWith('.conf.dist') && name.startsWith('conf/')) {
          problem = 'Unsupported template location · $name';
        }
        if (name.startsWith('data/sql/') &&
            name.toLowerCase().endsWith('.sql')) {
          sql.add(p.basename(name));
        }
      }
      modules[id] = {
        ...checkout.record,
        'source': type,
        'enabled': enabled,
        'problem': problem,
        'digest': digest,
        'path': location,
        'templates': templates,
        'sql': sql,
        if (spec?['catalog'] != null) 'catalog': spec!['catalog'],
        if (spec?['rules'] != null) 'rules': spec!['rules'],
      };
    }
    requireMatch(fileHash(paths, moduleFile), baseline, 'Module selection');
    final state = SourceState(
      core,
      modules,
      hashMap(files),
      baseline,
      taskDigest([files.keys.toList(), roots.keys.toList()]),
      roots,
      selected,
      taskDigest([server.id, paths.root]),
    );
    state.pause = core.problem;
    if (core.dirty) state.pause ??= 'Local changes · review and build locally.';
    for (final e in modules.entries) {
      final m = e.value;
      if (m['enabled'] != true) continue;
      if (m['problem'] != null || m['dirty'] == true) {
        state.pause ??= 'Review changes in ${e.key}.';
      }
      if (selected?[e.key]?['digest'] != null &&
          selected![e.key]!['digest'] != m['digest']) {
        state.pause ??=
            'Local module changed · ${e.key}. Review before automatic preparation.';
      }
    }
    if (core.branch.isEmpty || core.origin.isEmpty) {
      state.pause ??= 'No tracked origin or detached HEAD.';
    } else {
      final remote = await _git(code, [
        'config',
        '--get',
        'branch.${core.branch}.remote',
      ], optional: true);
      final merge = await _git(code, [
        'config',
        '--get',
        'branch.${core.branch}.merge',
      ], optional: true);
      if (remote != 'origin' || merge != 'refs/heads/${core.branch}') {
        state.pause ??= 'Branch does not track the matching origin branch.';
      }
    }
    return state;
  }

  String _mirror(Checkout repo) => paths.inside(
    '.arcane/workspace/objects/${repo.identity.substring(0, 16)}',
  );

  Future<String> moduleHead(InstallSource source) async {
    source.validate();
    final ref = 'refs/heads/${source.branch}';
    final result = await _git(paths.root, [
      'ls-remote',
      '--heads',
      '--',
      source.url,
      ref,
    ]);
    final parts = result.split(RegExp(r'\s+'));
    if (parts.length != 2 ||
        parts[1] != ref ||
        !RegExp(r'^[0-9a-f]{40}$').hasMatch(parts.first)) {
      throw StateError('Cannot resolve module branch · ${source.branch}');
    }
    return parts.first;
  }

  /// An update always lands in a new private checkout. Never fetch, clean,
  /// or reset a user's module, even after they approve a change.
  Future<Json> stageModule(
    String id,
    InstallSource source, {
    String? pin,
    String? previous,
    String? expected,
  }) async {
    source.validate();
    for (final sha in [pin, previous, expected].whereType<String>()) {
      if (!RegExp(r'^[0-9a-f]{40}$').hasMatch(sha)) {
        throw FormatException('Expected a full Git commit · $id');
      }
    }
    final path = managedPath(context.task.id, id);
    final destination = Directory(paths.inside(path));
    if (destination.existsSync()) {
      throw StateError('Module staging folder already exists.');
    }
    destination.parent.createSync(recursive: true);
    context.step('Preparing $id · ${pin ?? source.branch}');
    final temp = destination.parent.createTempSync('.incoming-');
    final dir = temp.path;
    try {
      await _git(paths.root, [
        'clone',
        '--no-local',
        '--no-checkout',
        '--no-recurse-submodules',
        '--template=',
        if (pin == null) ...['--single-branch', '--branch', source.branch],
        '--',
        source.url,
        dir,
      ]);
      if (pin != null) {
        await _git(dir, ['checkout', '--detach', pin]);
      } else {
        await _git(dir, ['checkout', source.branch]);
      }
      final checkout = await _checkout(dir);
      if (checkout.dirty ||
          checkout.problem != null ||
          checkout.branch != (pin == null ? source.branch : '') ||
          (p.isAbsolute(source.url)
              ? !p.equals(source.url, checkout.origin)
              : source.url != checkout.origin)) {
        throw StateError('Unexpected module checkout · $id');
      }
      if (pin != null || expected != null) {
        requireMatch(checkout.head, pin ?? expected, 'Module commit · $id');
      }
      if (previous != null && previous != checkout.head && pin == null) {
        final base = await _git(dir, [
          'merge-base',
          previous,
          checkout.head,
        ], optional: true);
        requireMatch(base, previous, 'Module history · $id');
      }
      context.check();
      if (Directory(paths.inside(path)).existsSync()) {
        throw StateError('Module staging folder changed.');
      }
      temp.renameSync(destination.path);
      return {
        'id': id,
        'path': path,
        'managed': context.task.id,
        'source': 'git',
        'repository': checkout.origin,
        'resolved': checkout.head,
        if (pin == null) 'branch': source.branch else 'commit': pin,
        'auto_update': false,
        'enabled': true,
      };
    } finally {
      final incoming = Directory(paths.inside(relative(dir, paths.root)));
      if (incoming.existsSync()) await incoming.delete(recursive: true);
    }
  }

  Future<void> checkRemote(SourceState state, {String? previous}) async {
    final repo = state.core;
    if (repo.branch.isEmpty || repo.origin.isEmpty) return;
    final url = Uri.tryParse(repo.origin);
    if (!p.isAbsolute(repo.origin) &&
        (url == null ||
            !['https', 'ssh', 'file'].contains(url.scheme) ||
            url.query.isNotEmpty ||
            url.userInfo.contains(':'))) {
      throw StateError(
        'Use a local path, HTTPS or SSH URL without embedded credentials.',
      );
    }
    final mirror = _mirror(repo);
    Directory(mirror).createSync(recursive: true);
    if (!File(p.join(mirror, 'HEAD')).existsSync()) {
      await _git(mirror, ['init', '--bare']);
    }
    Future<String> fetch(String from, String ref) async {
      await _git(mirror, [
        'fetch',
        '--no-recurse-submodules',
        '--no-tags',
        '--no-auto-maintenance',
        '--',
        from,
        ref,
      ]);
      final commit = await _git(mirror, [
        'rev-parse',
        '--verify',
        'FETCH_HEAD^{commit}',
      ]);
      if (!RegExp(r'^[0-9a-f]{40,64}$').hasMatch(commit)) {
        throw const FormatException('Invalid Git commit');
      }
      await _git(mirror, ['update-ref', 'refs/heads/pin-$commit', commit]);
      return commit;
    }

    final remote = await fetch(repo.origin, 'refs/heads/${repo.branch}');
    final local = await fetch(server.sourcePath, 'HEAD');
    requireMatch(local, repo.head, 'Local HEAD');
    final counts = (await _git(mirror, [
      'rev-list',
      '--left-right',
      '--count',
      '$local...$remote',
    ])).split(RegExp(r'\s+'));
    state.ahead = int.parse(counts.first);
    state.behind = int.parse(counts.last);
    if (state.ahead > 0) {
      state.pause ??= state.behind > 0
          ? 'Local and remote histories diverged.'
          : 'Unpublished local commits.';
    }
    if (previous != null && previous != remote) {
      if (!RegExp(r'^[a-f0-9]{40,64}$').hasMatch(previous) ||
          await _git(mirror, [
                'merge-base',
                previous,
                remote,
              ], optional: true) !=
              previous) {
        state.pause =
            'Upstream history changed. Review and approve a new baseline.';
      }
    }
    state.remote = remote;
  }

  Future<String> snapshot(SourceState state, {required bool local}) async {
    final folder = local ? 'local' : 'remote';
    final key = local
        ? state.layout
        : taskDigest([state.remote, state.modules]);
    final name = '.arcane/workspace/$folder/source/${key.substring(0, 20)}';
    final source = paths.inside(name);
    final marker = '$name.sha256';
    if (Directory(source).existsSync()) {
      final existing = await inspectTree(source, source: true);
      final previous = hashMap(existing);
      requireMatch(
        previous,
        File(paths.inside(marker)).readAsStringSync(),
        'Cached snapshot',
      );
      if (local && previous != state.content) {
        await _refreshFiles(
          server.sourcePath,
          source,
          existing,
          state.content,
          state.roots,
        );
        File(paths.inside(marker))
            .writeAsStringSync(state.content, flush: true);
      }
      return source;
    }
    final temp = paths.inside('$name-${context.task.id}');
    if (local) {
      final copy = await inspectTree(
        server.sourcePath,
        source: true,
        copyTo: temp,
        moduleRoots: state.roots,
      );
      requireMatch(hashMap(copy), state.content, 'Local source');
    } else {
      await _git(paths.root, [
        'clone',
        '--no-local',
        '--no-checkout',
        '--single-branch',
        '--branch',
        'pin-${state.remote}',
        '--',
        _mirror(state.core),
        temp,
      ]);
      await _git(temp, ['checkout', '--detach', state.remote!]);
      requireMatch(
        await _git(temp, ['rev-parse', 'HEAD']),
        state.remote,
        'Remote source',
      );
      final modules = Directory(PortablePaths(temp).inside('modules'));
      if (modules.existsSync() &&
          modules.listSync(followLinks: false).any((e) => e is! File)) {
        throw StateError(
          'Remote includes module directories. Review and build locally.',
        );
      }
      for (final id in state.enabled) {
        context.check();
        final dest = PortablePaths(temp).inside('modules/$id');
        final copy = await inspectTree(
          state.roots[id]!,
          source: true,
          copyTo: dest,
        );
        requireMatch(
          hashMap({
            for (final f in copy.entries) 'modules/$id/${f.key}': f.value,
          }),
          state.modules[id]!['digest'],
          'Module $id',
        );
      }
    }
    final hash = hashMap(await inspectTree(temp, source: true));
    if (local) requireMatch(hash, state.content, 'Copied source');
    Directory(temp).renameSync(source);
    File(paths.inside(marker)).writeAsStringSync(hash, flush: true);
    return source;
  }
}

/// Preserve unchanged timestamps for incremental MSBuild. Changing the set
/// of files selects a fresh cache instead of pruning a previous snapshot.
Future<void> _refreshFiles(
  String code,
  String source,
  Hashes previous,
  String expected,
  Map<String, String> moduleRoots,
) => Isolate.run(() {
  final from = PortablePaths(code);
  final to = PortablePaths(source);
  final current = tree(code, source: true, moduleRoots: moduleRoots);
  requireMatch(hashMap(current), expected, 'Local tree');
  for (final e in current.entries) {
    if (previous[e.key] == e.value) continue;
    final file = File(to.inside(e.key));
    final temp = File(to.inside('${e.key}.arcane-tmp'));
    temp.createSync(exclusive: true);
    try {
      final parts = e.key.split('/');
      final path = parts.first == 'modules' && parts.length > 2
          ? PortablePaths(moduleRoots[parts[1]]!)
                .inside(parts.skip(2).join('/'))
          : from.inside(e.key);
      File(path).copySync(temp.path);
      temp.setLastModifiedSync(DateTime.now());
      temp.renameSync(file.path);
    } finally {
      if (temp.existsSync()) temp.deleteSync();
    }
  }
  requireMatch(
    hashMap(tree(source, source: true)),
    expected,
    'Incremental snapshot',
  );
});
