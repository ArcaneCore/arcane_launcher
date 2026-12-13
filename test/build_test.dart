import 'dart:io';

import 'package:arcane_launcher/core/portable_paths.dart';
import 'package:arcane_launcher/core/task_queue.dart';
import 'package:arcane_launcher/feature/environment/dependencies.dart';
import 'package:arcane_launcher/feature/version/builder.dart';
import 'package:arcane_launcher/feature/version/candidate.dart';
import 'package:arcane_launcher/feature/version/files.dart';
import 'package:arcane_launcher/feature/version/source.dart';
import 'package:arcane_launcher/platform/windows/toolchain.dart';
import 'package:arcane_launcher/schema/server.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

const project = r'''
cmake_minimum_required(VERSION 3.16)
project(AzerothCore LANGUAGES CXX)
set(out "${CMAKE_BINARY_DIR}/bin/RelWithDebInfo")
file(MAKE_DIRECTORY "${out}/configs")
foreach(name authserver worldserver dbimport)
  file(WRITE "${out}/configs/${name}.conf.dist" "Key = 1")
endforeach()
file(WRITE "${out}/mmaps-config.yaml" "dataDir: ./")
file(WRITE "${CMAKE_BINARY_DIR}/src/server/apps/worldserver.vcxproj" "AC_MODULES_LIST=\"mod-test,\"")
foreach(name authserver worldserver dbimport map_extractor vmap4_extractor vmap4_assembler mmaps_generator)
  add_executable(${name} main.cpp)
  set_target_properties(${name} PROPERTIES RUNTIME_OUTPUT_DIRECTORY "${CMAKE_BINARY_DIR}/bin")
endforeach()
install(CODE "message(FATAL_ERROR \"Global install must not run\")")
''';

void main() {
  test(
    'Windows CMake builds isolated remote and local targets, deduplicates and rejects stale cache',
    () async {
      final root = Directory.systemTemp.createTempSync('P5 Build ');
      final paths = PortablePaths(root.path);
      final queue = TaskQueue(paths);
      addTearDown(() async {
        await queue.dispose();
        await root.delete(recursive: true);
      });
      final s = ServerEntity(
        id: 'lab',
        root: root.path,
        sourcePath: paths.inside('code'),
        sourcePolicy: 'managed',
        adapter: 'azerothcore',
        mode: InstanceMode.source,
      );
      void write(String name, String value) {
        File(paths.inside(name))
          ..createSync(recursive: true)
          ..writeAsStringSync(value);
      }

      write('core/worldserver.exe', 'live');
      write('upstream/CMakeLists.txt', project);
      write('upstream/main.cpp', 'int main(){return 0;}');
      write('upstream/.gitignore', 'modules/\n');
      write('upstream/data/sql/test.sql', 'SELECT 1;');
      for (final name in libraries) {
        write(
          'deps/${name == 'libmysql.dll' ? 'lib' : 'bin'}/$name',
          'runtime fixture',
        );
      }
      final chain = <Component, ToolResult>{};
      Future<TaskRecord> task(TaskWork work) async {
        final t = queue.submit(
          instanceId: 'lab',
          instanceName: 'lab',
          operation: 'build test',
          digest: 'x',
          run: work,
        );
        await queue.wait(t);
        return t;
      }

      final init = await task((ctx) async {
        final env = WindowsToolchain(paths);
        for (final c in Component.values) {
          final result =
              [Component.git, Component.cmake, Component.msvc].contains(c)
              ? await env.find(c, ctx)
              : ToolResult(paths.inside('deps'), 'fixture');
          if (!result.ready) throw StateError('$c ${result.error}');
          chain[c] = result;
        }
      });
      expect(init.error, isNull, reason: queue.log(init));
      final git = chain[Component.git]!.path;
      void run(List<String> args) {
        final r = Process.runSync(git, [
          '-c',
          'user.name=Arcane',
          '-c',
          'user.email=test@example.invalid',
          '-c',
          'commit.gpgSign=false',
          ...args,
        ], workingDirectory: paths.inside('upstream'));
        expect(r.exitCode, 0, reason: r.stderr);
      }

      run(['init', '-b', 'main']);
      run(['add', '.']);
      run(['commit', '-m', 'fixture']);
      run(['clone', paths.inside('upstream'), s.sourcePath]);
      write('code/modules/mod-test/src/mod.cpp', '//local');
      write('code/modules/mod-test/conf/test.conf.dist', 'Test = 42');
      write('code/modules/mod-test/data/sql/module.sql', 'SELECT 2;');
      final index = fileHash(paths, 'code/.git/index');
      Future<TaskRecord> build(BuildRequest request) async {
        return task((ctx) async {
          final repo = SourceRepository(s, git, ctx);
          final state = await repo.inspect();
          if (!request.local) await repo.checkRemote(state);
          final candidate = await CandidateBuilder(
            repo,
            chain,
            request,
          ).build(state, automatic: !request.local);
          await candidate!.verify(s);
        });
      }

      const remote = BuildRequest(local: false);
      final first = await build(remote);
      expect(first.error, isNull, reason: queue.log(first));
      final full = Candidate.read(s, first.id);
      expect(full.files.keys, contains('configs/modules/test.conf.dist'));
      expect(
        full.files.keys,
        contains('sql-source/modules/mod-test/data/sql/module.sql'),
      );
      final second = await build(remote);
      expect(second.error, isNull, reason: queue.log(second));
      expect(Candidate.list(s), hasLength(1));
      write('code/main.cpp', 'int main(){return 42;}');
      const local = BuildRequest(local: true, target: BuildTarget.auth);
      final auth = await build(local);
      expect(auth.error, isNull, reason: queue.log(auth));
      expect(
        Candidate.read(s, auth.id).files.keys,
        isNot(contains('worldserver.exe')),
      );
      write('code/main.cpp', 'int main(){return 43;}');
      final world = await build(
        const BuildRequest(local: true, target: BuildTarget.world),
      );
      expect(world.error, isNull, reason: queue.log(world));
      expect(
        Candidate.read(s, world.id).files.keys,
        isNot(contains('authserver.exe')),
      );
      final utilities = await build(
        const BuildRequest(
          local: true,
          target: BuildTarget.utilities,
          clean: true,
        ),
      );
      expect(utilities.error, isNull, reason: queue.log(utilities));
      expect(
        Candidate.read(s, utilities.id).files.keys,
        everyElement(isNot(endsWith('server.exe'))),
      );
      final cache = File(
        paths.inside('.arcane/workspace/local/build/${auth.id}/CMakeCache.txt'),
      );
      cache.writeAsStringSync(
        cache.readAsStringSync().replaceFirst(
          RegExp(r'CMAKE_INSTALL_PREFIX:PATH=.*'),
          'CMAKE_INSTALL_PREFIX:PATH=${paths.inside('core')}',
        ),
      );
      final bad = await build(local);
      expect(bad.error, contains('Unsafe CMake cache'));
      expect(fileHash(paths, 'code/.git/index'), index);
      expect(
        File(p.join(root.path, 'core/worldserver.exe')).readAsStringSync(),
        'live',
      );
    },
    skip:
        !Platform.isWindows ||
        !const bool.fromEnvironment('ARCANE_BUILD_SMOKE'),
    timeout: const Timeout(Duration(minutes: 5)),
  );
}
