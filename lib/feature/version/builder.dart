import 'dart:io';
import 'dart:isolate';
import 'dart:math';

import 'package:arcane_launcher/core/portable_paths.dart';
import 'package:arcane_launcher/core/task_process.dart';
import 'package:arcane_launcher/core/task_queue.dart';
import 'package:arcane_launcher/feature/environment/dependencies.dart';
import 'package:arcane_launcher/platform/windows/installer.dart';
import 'package:arcane_launcher/platform/windows/toolchain.dart';
import 'package:path/path.dart' as p;

import 'candidate.dart';
import 'files.dart';
import 'source.dart';

typedef BuildTools = Map<Component, ToolResult>;

class BuildRequest {
  const BuildRequest({
    required this.local,
    this.target = BuildTarget.all,
    this.clean = false,
    this.regenerate = false,
    this.jobs = 4,
  });
  final BuildTarget target;
  final bool local, clean, regenerate;
  final int jobs;
  static const _options = {
    'SCRIPTS': 'static',
    'MODULES': 'static',
    'TOOLS_BUILD': 'all',
  };
  static const definition = {
    'system': 'cmake',
    'configuration': 'RelWithDebInfo',
    'options': _options,
  };
  Json get options => {
    'configuration': definition['configuration'],
    ..._options,
    'WITHOUT_GIT': '1',
  };
}

class CandidateBuilder {
  CandidateBuilder(this.repo, this.chain, this.request);
  final SourceRepository repo;
  final BuildTools chain;
  final BuildRequest request;

  Json get versions => {
    for (final t in chain.entries) t.key.name: t.value.version,
  };
  String get generator => chain[Component.msvc]!.version.contains('MSBuild 18.')
      ? 'Visual Studio 18 2026'
      : 'Visual Studio 17 2022';
  String input(SourceState state) => taskDigest([
    request.local ? 'local' : 'remote',
    request.local ? state.digest : state.remote,
    state.core.identity,
    state.modules,
    request.target.name,
    request.options,
    versions,
    generator,
  ]);

  Future<Candidate?> build(
    SourceState state, {
    bool automatic = false,
    bool Function(Candidate candidate)? validReceipt,
    void Function()? checkApproval,
  }) async {
    final ctx = repo.context;
    final s = repo.server;
    final paths = repo.paths;
    final target = request.target;
    state.requireBuildable(local: request.local);
    if (automatic &&
        (!state.safe || request.local || s.sourcePolicy != 'managed')) {
      throw StateError('Automatic preparation paused.');
    }
    final digest = input(state);
    if (automatic) {
      ctx.step('Checking deployed version and candidates');
      if ((await verifiedDeployment(s))?['input'] == digest) {
        ctx.step('Already deployed');
        return null;
      }
      for (final c in Candidate.list(s)) {
        if (c.input != digest || validReceipt?.call(c) == false) continue;
        try {
          await c.verify(s);
          ctx.step('Verified candidate already available');
          return c;
        } on StateError {
          ctx.log('Invalid candidate · ${c.id}');
        }
      }
    }
    if ((freeBytes(paths.root) ?? 0) < 1024 * 1024 * 1024 &&
        Platform.isWindows) {
      throw StateError('Check available build space. At least 1 GiB required.');
    }
    final id = ctx.task.id;
    final stage = '.arcane/staging/$id';
    final mode = request.local ? 'local' : 'remote';
    ctx.step('Snapshotting $mode source and modules');
    final source = await repo.snapshot(state, local: request.local);
    final snapshotFiles = await inspectTree(source, source: true);
    final initial = hashMap(snapshotFiles);
    final coreSnapshot = hashMap({
      for (final f in snapshotFiles.entries)
        if (!RegExp(r'^modules/[^/]+/').hasMatch(f.key)) f.key: f.value,
    });
    final key = taskDigest([
      source,
      generator,
      versions,
      request.options,
      state.enabled.toList(),
      for (final c in Component.values) chain[c]!.path,
    ]).substring(0, 16);
    final workspace = '.arcane/workspace/$mode';
    final index = '$workspace/build/$key.json';
    final saved = readJson(paths, index);
    final cache = request.regenerate || saved == null
        ? id
        : checkedId(saved['cache']);
    final build = paths.inside('$workspace/build/$cache');
    // Never adopt pre-existing or modified files as generated cache content.
    final knownCache =
        !Directory(build).existsSync() ||
        saved?['cacheHash'] != null &&
            hashMap(await inspectTree(build)) == saved!['cacheHash'];
    final prefix = paths.inside('$stage/install');
    final config = paths.inside('.arcane/cmake/$id.cmake');
    final cmake = chain[Component.cmake]!.path;
    final args = request.options;
    final jobs = request.jobs.clamp(1, min(16, Platform.numberOfProcessors));
    final moduleOptions = {
      for (final e in state.modules.entries)
        'MODULE_${e.key.toUpperCase()}': e.value['enabled']
            ? 'static'
            : 'disabled',
    };
    final settings = {
      'CMAKE_INSTALL_PREFIX': prefix,
      'CMAKE_GENERATOR_INSTANCE': chain[Component.msvc]!.path,
      'GIT_EXECUTABLE': chain[Component.git]!.path,
      'BOOST_ROOT': chain[Component.boost]!.path,
      'Boost_ROOT': chain[Component.boost]!.path,
      'OPENSSL_ROOT_DIR': chain[Component.openssl]!.path,
      'MYSQL_ROOT_DIR': chain[Component.mysql]!.path,
      'MYSQL_INCLUDE_DIR': p.join(chain[Component.mysql]!.path, 'include'),
      'MYSQL_LIBRARY': p.join(
        chain[Component.mysql]!.path,
        'lib',
        'libmysql.lib',
      ),
    };
    final script = File(config);
    script.parent.createSync(recursive: true);
    script.createSync(exclusive: true);
    script.writeAsStringSync(
      [
        for (final entry in settings.entries)
          'set(${entry.key} [==[${_cmakePath(entry.value)}]==] CACHE ${entry.key == 'GIT_EXECUTABLE' || entry.key == 'MYSQL_LIBRARY'
              ? 'FILEPATH'
              : entry.key == 'CMAKE_GENERATOR_INSTANCE'
              ? 'INTERNAL'
              : 'PATH'} "" FORCE)',
        'set(Boost_NO_SYSTEM_PATHS ON CACHE BOOL "" FORCE)',
        'set(Boost_USE_STATIC_LIBS ON CACHE BOOL "" FORCE)',
      ].join('\n'),
    );
    final output = PortablePaths(build);
    final options = {
      for (final e in args.entries)
        if (e.key != 'configuration') e.key: e.value,
      ...moduleOptions,
    };
    Future<void> run(List<String> arguments) async {
      checkApproval?.call();
      await runTool(
        ctx,
        cmake,
        arguments,
        directory: source,
        environment: {'CMAKE_BUILD_PARALLEL_LEVEL': '$jobs'},
        timeout: const Duration(hours: 4),
        streamLog: true,
      );
    }

    final cacheFile = File(output.inside('CMakeCache.txt'));
    if (cacheFile.existsSync()) {
      _checkCache(
        cacheFile,
        source,
        generator,
        options,
        settings,
        previous: paths.inside(
          '.arcane/staging/${checkedId(saved?['build'])}/install',
        ),
      );
    }
    ctx.step('Configuring $generator · x64');
    await run([
      '-S',
      source,
      '-B',
      build,
      '-G',
      generator,
      '-A',
      'x64',
      '-C',
      config,
      for (final e in options.entries) '-D${e.key}:STRING=${e.value}',
    ]);
    void validate() {
      _checkCache(cacheFile, source, generator, options, settings);
      paths.inside('$stage/install');
      if (target.hasWorld) _checkModules(output, state.enabled);
    }

    validate();
    saveJson(paths, index, {'cache': cache, 'build': id});
    ctx.step('Compiling ${target.title} · $jobs jobs');
    await run([
      '--build',
      build,
      '--config',
      args['configuration'],
      '--parallel',
      '$jobs',
      if (request.clean) '--clean-first',
      '--target',
      ...target.binaries,
    ]);
    validate();
    ctx.step('Staging binaries, runtime, templates and SQL');
    final files = paths.inside('$stage/files');
    final hashes = await _stageInWorker(
      output,
      source,
      files,
      chain,
      target,
      state.enabled.toList(),
    );
    Candidate.validate(target, hashes);
    if (target.hasWorld) {
      for (final id in state.enabled) {
        final module = state.modules[id]!;
        for (final conf in module['templates']) {
          if (!hashes.containsKey('configs/modules/$conf.dist')) {
            throw StateError('Missing staged template · $id · $conf');
          }
        }
        final staged = hashes.keys.where(
          (key) => key.startsWith('sql-source/modules/$id/data/sql/'),
        );
        if (staged.length != module['sql'].length) {
          throw StateError('Incomplete module SQL · $id');
        }
      }
    }
    ctx.step('Verifying inputs after compilation');
    requireMatch(
      hashMap(await inspectTree(source, source: true)),
      initial,
      'Build snapshot',
    );
    requireMatch(
      (await repo.inspect()).digest,
      state.digest,
      'Developer source or modules',
    );
    requireMatch(
      hashMap(await inspectTree(files)),
      hashMap(hashes),
      'Staged files',
    );
    final cacheHash = knownCache ? hashMap(await inspectTree(build)) : null;
    if (cacheHash != null) {
      saveJson(paths, index, {
        'cache': cache,
        'build': id,
        'cacheHash': cacheHash,
      });
    }
    ctx.commit('Sealing candidate · services unchanged');
    saveJson(paths, '$stage/manifest.json', {
      'instance': s.id,
      'build': id,
      'cache': cache,
      'cacheHash': cacheHash,
      'created': DateTime.now().toUtc().toIso8601String(),
      'mode': mode,
      'target': target.name,
      'input': digest,
      'source': state.core.record,
      'commit': request.local ? state.core.head : state.remote,
      'localDigest': state.digest,
      'snapshot': initial,
      'coreSnapshot': coreSnapshot,
      if (target.hasWorld) 'compiledModules': state.enabled.toList(),
      'modules': state.modules,
      'toolchain': versions,
      'generator': generator,
      'options': options,
      'configuration': args['configuration'],
      'files': hashes,
      'sqlDigest': hashMap({
        for (final e in hashes.entries)
          if (sqlPath(e.key)) e.key: e.value,
      }),
      'templatesDigest': hashMap({
        for (final e in hashes.entries)
          if (e.key.endsWith('.dist')) e.key: e.value,
      }),
      'baseline': fileHash(paths, deploymentFile),
    });
    return Candidate.read(s, id);
  }

  String _cmakePath(String path) {
    if (path.contains(']==]') || path.contains(';')) {
      throw const FormatException('Unsupported CMake path');
    }
    return path.replaceAll(r'\', '/');
  }

  static void _checkCache(
    File file,
    String source,
    String generator,
    Json options,
    Map<String, String> settings, {
    String? previous,
  }) {
    final content = file.readAsLinesSync();
    final cache = <String, String>{};
    for (final line in content) {
      final m = RegExp(r'^([^:#/]+):[^=]+=(.*)$').firstMatch(line);
      if (m != null) cache[m[1]!] = m[2]!;
    }
    requireMatch(cache['CMAKE_GENERATOR'], generator, 'Generator');
    requireMatch(cache['CMAKE_GENERATOR_PLATFORM'], 'x64', 'Platform');
    for (final entry in options.entries) {
      requireMatch(cache[entry.key], entry.value, entry.key);
    }
    requireMatch(
      cache['CMAKE_CACHEFILE_DIR']?.replaceAll(r'\', '/').toLowerCase(),
      file.parent.path.replaceAll(r'\', '/').toLowerCase(),
      'Build directory',
    );
    for (final entry in {
      ...settings,
      'CMAKE_HOME_DIRECTORY': source,
      if (previous != null) 'CMAKE_INSTALL_PREFIX': previous,
    }.entries) {
      if (!p.equals(cache[entry.key] ?? '', entry.value)) {
        throw StateError(
          'Unsafe CMake cache · ${entry.key}. Regenerate the project.',
        );
      }
    }
  }

  static void _checkModules(PortablePaths build, Iterable<String> expected) {
    final project = File(build.inside('src/server/apps/worldserver.vcxproj'));
    final text = project.readAsStringSync().replaceAll('&quot;', '"');
    final matches = RegExp(r'AC_MODULES_LIST="([^"]*)"').allMatches(text);
    if (matches.isEmpty && expected.isNotEmpty) {
      throw StateError('Missing module evidence.');
    }
    for (final match in matches) {
      final actual = match[1]!.split(',').where((e) => e.isNotEmpty).toList()
        ..sort();
      requireMatch(
        actual.join(','),
        (expected.toList()..sort()).join(','),
        'Generated module list',
      );
    }
  }

  static Future<Hashes> _stageInWorker(
    PortablePaths output,
    String source,
    String files,
    BuildTools chain,
    BuildTarget target,
    List<String> enabled,
  ) => Isolate.run(
    () => _stage(
      output,
      PortablePaths(source),
      PortablePaths(files),
      chain,
      target,
      enabled,
    ),
  );

  /// Copy only approved outputs. No global INSTALL or module install script
  /// can pull stale, unrelated binaries out of an incremental cache.
  static Hashes _stage(
    PortablePaths build,
    PortablePaths source,
    PortablePaths dest,
    BuildTools chain,
    BuildTarget target,
    List<String> enabled,
  ) {
    final bin = PortablePaths(build.inside('bin/RelWithDebInfo'));
    void copy(PortablePaths root, String from, String to) {
      final file = File(dest.inside(to));
      file.parent.createSync(recursive: true);
      file.createSync(exclusive: true);
      File(root.inside(from)).copySync(file.path);
    }

    for (final exe in target.binaries) {
      final folder = tools.contains(exe) ? 'tools/' : '';
      copy(bin, '$exe.exe', '$folder$exe.exe');
      WindowsToolchain.verifyExecutable(File(dest.inside('$folder$exe.exe')));
    }
    for (final name in target.requiredFiles.where(
      (name) => name.startsWith('configs/'),
    )) {
      copy(bin, name, name);
    }
    if (target.hasTools) {
      copy(bin, 'mmaps-config.yaml', 'tools/mmaps-config.yaml.dist');
    }
    final ssl = PortablePaths(chain[Component.openssl]!.path);
    final mysql = PortablePaths(chain[Component.mysql]!.path);
    for (final folder in [
      if (target.server) '',
      if (target.hasTools) 'tools/',
    ]) {
      for (final lib in libraries) {
        if (lib == 'libmysql.dll') {
          copy(mysql, 'lib/$lib', '$folder$lib');
        } else {
          copy(
            ssl,
            lib == 'legacy.dll' && !File(ssl.inside('bin/$lib')).existsSync()
                ? 'lib/ossl-modules/$lib'
                : 'bin/$lib',
            '$folder$lib',
          );
        }
      }
    }
    if (target.hasWorld && File(bin.inside('libsidecar.dll')).existsSync()) {
      copy(bin, 'libsidecar.dll', 'libsidecar.dll');
    }
    if (target.server) {
      for (final folder in ['', for (final id in enabled) 'modules/$id/']) {
        final dir = Directory(source.inside('${folder}data/sql'));
        if (!dir.existsSync() && folder.isNotEmpty) continue;
        for (final f
            in dir
                .listSync(recursive: true, followLinks: false)
                .whereType<File>()) {
          final name = relative(f.path, source.root);
          if (name.toLowerCase().endsWith('.sql')) {
            copy(source, name, 'sql-source/$name');
          }
        }
      }
    }
    if (target.hasWorld) {
      for (final id in enabled) {
        final dir = Directory(source.inside('modules/$id/conf'));
        if (!dir.existsSync()) continue;
        for (final f in dir.listSync(followLinks: false).whereType<File>()) {
          if (f.path.endsWith('.conf.dist')) {
            copy(
              source,
              relative(f.path, source.root),
              'configs/modules/${p.basename(f.path)}',
            );
          }
        }
      }
    }
    return tree(dest.root);
  }
}
