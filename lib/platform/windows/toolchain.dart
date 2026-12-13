import 'dart:io';
import 'dart:typed_data';

import 'package:arcane_launcher/core/portable_paths.dart';
import 'package:arcane_launcher/core/task_process.dart';
import 'package:arcane_launcher/core/task_queue.dart';
import 'package:arcane_launcher/feature/environment/dependencies.dart';
import 'package:path/path.dart' as p;

class ToolResult {
  const ToolResult(this.path, this.version, {this.error});
  final String path, version;
  final String? error;
  bool get ready => error == null;
}

List<String> _folders(String path, {String prefix = ''}) {
  final dir = Directory(path);
  if (!dir.existsSync()) return [];
  return dir
      .listSync(followLinks: false)
      .whereType<Directory>()
      .map((d) => d.path)
      .where((path) => p.basename(path).toLowerCase().startsWith(prefix))
      .toList()
    ..sort((a, b) => b.compareTo(a));
}

class WindowsToolchain {
  WindowsToolchain(this.paths);
  static void verifyExecutable(File file) => _assertX64(file);
  final PortablePaths paths;

  Future<ToolResult> find(
    Component component,
    TaskContext context, {
    String instance = '',
    String mysql = '',
    String selected = '',
  }) async {
    final def = component.definition;
    final options = <String>{};
    if (selected.isNotEmpty) options.add(selected);
    if (instance.isNotEmpty && component != Component.msvc) {
      final deps = p.join(instance, 'deps-portable');
      if (component == Component.mysql) {
        if (mysql.isNotEmpty) options.add(p.dirname(p.dirname(mysql)));
        options.addAll(
          _folders(p.join(instance, 'database'), prefix: 'mysql-'),
        );
      }
      options.addAll(_folders(deps, prefix: component.name));
      options.addAll(
        _folders(p.join(instance, 'tools'), prefix: component.name),
      );
    }
    if (!def.system) options.add(paths.inside(def.location));
    String? failure;
    Future<ToolResult?> probe(Iterable<String> candidates) async {
      for (final candidate in candidates) {
        context.check();
        if (!Directory(candidate).existsSync()) {
          if (candidate == selected) {
            context.log('Preferred folder not found · $selected');
          }
          continue;
        }
        try {
          return await inspect(component, candidate, context);
        } on TaskCancelled {
          rethrow;
        } catch (e) {
          context.log('Skipped $candidate · $e');
          failure ??= redact('$e');
        }
      }
      return null;
    }

    final local = await probe(options);
    if (local != null) return local;
    if (Platform.isWindows) {
      final system = await _system(component, context);
      final match = await probe(system.difference(options));
      if (match != null) return match;
    }
    return ToolResult(
      selected,
      '',
      error: failure ?? 'Missing · ${component.requirement}',
    );
  }

  Future<Set<String>> _system(Component component, TaskContext context) async {
    final env = Platform.environment;
    final program = env['ProgramFiles']!;
    final x86 = env['ProgramFiles(x86)']!;
    if (component == Component.msvc) {
      final vswhere = p.join(
        x86,
        'Microsoft Visual Studio',
        'Installer',
        'vswhere.exe',
      );
      if (!File(vswhere).existsSync()) return {};
      final output = await runTool(context, vswhere, [
        '-products',
        '*',
        '-requires',
        'Microsoft.VisualStudio.Component.VC.Tools.x86.x64',
        '-version',
        '[17.0,)',
        '-property',
        'installationPath',
        '-utf8',
      ]);
      return output.split(RegExp(r'[\r\n]+')).where(p.isAbsolute).toSet();
    }
    if (component == Component.git || component == Component.cmake) {
      final name = component == Component.git ? 'Git' : 'CMake';
      final found = {p.join(program, name)};
      for (final path in (env['PATH'] ?? '').split(';')) {
        if (!p.isAbsolute(path) ||
            !File(p.join(path, '$name.exe')).existsSync()) {
          continue;
        }
        found.add(p.dirname(path));
        found.add(path);
      }
      return found;
    }
    final key = switch (component) {
      Component.boost => 'BOOST_ROOT',
      Component.mysql => 'MYSQL_ROOT',
      _ => 'OPENSSL_ROOT_DIR',
    };
    return {
      if (env[key] != null && p.isAbsolute(env[key]!)) env[key]!,
      if (component == Component.mysql)
        ..._folders(p.join(program, 'MySQL'), prefix: 'mysql server'),
      if (component == Component.openssl) ...[
        p.join(program, 'OpenSSL-Win64'),
        p.join(program, 'FireDaemon OpenSSL 3'),
      ],
      if (component == Component.boost)
        ..._folders(p.join(p.rootPrefix(program), 'local'), prefix: 'boost'),
    };
  }

  Future<ToolResult> inspect(
    Component component,
    String root,
    TaskContext context,
  ) async {
    final base = PortablePaths(root);
    File require(String relative) {
      final file = File(base.inside(relative));
      if (!file.existsSync() || file.lengthSync() == 0) {
        throw StateError('Missing $relative');
      }
      return file;
    }

    String header(String relative, String pattern) {
      final file = require(relative);
      if (file.lengthSync() > 1024 * 1024) {
        throw FormatException('Invalid $relative');
      }
      final match = RegExp(pattern).firstMatch(file.readAsStringSync());
      if (match == null) {
        throw FormatException('Cannot read version in $relative');
      }
      return match[1]!;
    }

    final def = component.definition;
    context.check();
    String version;
    if (component == Component.git || component == Component.cmake) {
      final git = component == Component.git;
      final exe =
          [...def.files, if (git) 'bin/git.exe', '${component.name}.exe']
              .map((f) => File(base.inside(f)))
              .where((f) => f.existsSync())
              .firstOrNull;
      if (exe == null) throw StateError('Missing ${def.files.first}');
      _assertX64(exe);
      final output = await runTool(context, exe.path, ['--version']);
      final match = RegExp(
        r'^(?:git|cmake) version (\d+)\.(\d+)\.(\d+)(?:\.windows\.(\d+))?',
        caseSensitive: false,
      ).firstMatch(output);
      if (match == null || !output.toLowerCase().startsWith(component.name)) {
        throw StateError('Unknown tool version');
      }
      final major = int.parse(match[1]!);
      final minor = int.parse(match[2]!);
      version = '${match[1]}.${match[2]}.${match[3]}';
      if (git && match[4] != null && match[4] != '1') version += '.${match[4]}';
      if (git ? major != 2 : major < 3 || (major == 3 && minor < 16)) {
        throw StateError('Unsupported $version');
      }
      if (!git) {
        final help = await runTool(context, exe.path, ['--help']);
        if (!RegExp(r'Visual Studio (17 2022|18 2026)').hasMatch(help)) {
          throw StateError('No supported Visual Studio generator');
        }
      }
      return ToolResult(exe.path, version);
    }
    for (final path in def.files) {
      final file = require(path);
      if (path.endsWith('.dll') ||
          (path.endsWith('.exe') && component != Component.msvc)) {
        _assertX64(file);
      }
    }
    switch (component) {
      case Component.boost:
        final code = int.parse(
          header('boost/version.hpp', r'#\s*define\s+BOOST_VERSION\s+(\d+)'),
        );
        if (code < 107800 || code >= 200000) {
          throw StateError('Requires ${component.requirement}');
        }
        final minor = code ~/ 100 % 1000;
        version = '1.$minor.${code % 100}';
        for (final lib in [
          'filesystem',
          'program_options',
          'iostreams',
          'regex',
        ]) {
          require('lib64-msvc-14.3/libboost_$lib-vc143-mt-x64-1_$minor.lib');
        }
      case Component.openssl:
        version = header(
          'include/openssl/opensslv.h',
          r'#\s*define\s+OPENSSL_VERSION_STR\s+"([\d.]+)"',
        );
        if (!version.startsWith('3.')) throw StateError('Requires OpenSSL 3.x');
        final dir = Directory(base.inside('lib/VC/x64/MD')).existsSync()
            ? 'lib/VC/x64/MD'
            : 'lib';
        for (final lib in ['libcrypto', 'libssl']) {
          require('$dir/$lib.lib');
        }
        _assertX64(
          require(
            File(base.inside('bin/legacy.dll')).existsSync()
                ? 'bin/legacy.dll'
                : 'lib/ossl-modules/legacy.dll',
          ),
        );
      case Component.mysql:
        version = header(
          'include/mysql_version.h',
          r'#\s*define\s+MYSQL_SERVER_VERSION\s+"([\d.]+)"',
        );
        if (!version.startsWith('8.')) throw StateError('Requires MySQL 8.x');
      case Component.msvc:
        version = await _compiler(base, context);
      default:
        throw StateError('Unsupported tool');
    }
    context.check();
    return ToolResult(root, version);
  }

  Future<String> _compiler(PortablePaths vs, TaskContext context) async {
    final msvc = File(
      vs.inside('VC/Auxiliary/Build/Microsoft.VCToolsVersion.default.txt'),
    ).readAsStringSync().trim();
    if (!RegExp(r'^14\.[3-9]\d\.\d+$').hasMatch(msvc)) {
      throw StateError('Unsupported MSVC toolset');
    }
    final tools = vs.inside('VC/Tools/MSVC/$msvc');
    final cl = p.join(tools, 'bin', 'Hostx64', 'x64', 'cl.exe');
    _assertX64(File(cl));
    final msbuild = await runTool(
      context,
      vs.inside('MSBuild/Current/Bin/MSBuild.exe'),
      ['-nologo', '-version'],
    );
    final sdk = p.join(
      Platform.environment['ProgramFiles(x86)']!,
      'Windows Kits',
      '10',
    );
    final version = _folders(p.join(sdk, 'Include'), prefix: '10.')
        .map(p.basename)
        .where(
          (v) =>
              File(p.join(sdk, 'Include', v, 'um', 'Windows.h')).existsSync() &&
              File(p.join(sdk, 'Lib', v, 'um', 'x64', 'kernel32.lib'))
                  .existsSync(),
        )
        .firstOrNull;
    if (version == null) throw StateError('Missing x64 Windows SDK');
    final temp = Directory(paths.inside('cache/probes'));
    await temp.create(recursive: true);
    final work = await temp.createTemp('cpp-');
    try {
      await File(p.join(work.path, 'probe.cpp')).writeAsString(
        '#include <windows.h>\n#include <vector>\nint main(){ std::vector<DWORD> v{GetCurrentProcessId()}; return v.empty(); }\n',
      );
      await runTool(context, cl, [
        '/nologo',
        '/EHsc',
        '/MT',
        '/I${p.join(tools, 'include')}',
        for (final dir in ['ucrt', 'shared', 'um', 'winrt'])
          '/I${p.join(sdk, 'Include', version, dir)}',
        'probe.cpp',
        '/link',
        '/machine:x64',
        '/LIBPATH:${p.join(tools, 'lib', 'x64')}',
        for (final dir in ['ucrt', 'um'])
          '/LIBPATH:${p.join(sdk, 'Lib', version, dir, 'x64')}',
        'kernel32.lib',
      ], directory: work.path);
      _assertX64(File(p.join(work.path, 'probe.exe')));
      return 'MSVC $msvc · MSBuild $msbuild · SDK $version';
    } finally {
      await Directory(paths.inside('cache/probes/${p.basename(work.path)}'))
          .delete(recursive: true);
    }
  }
}

void _assertX64(File file) {
  final reader = file.openSync();
  try {
    final header = reader.readSync(64);
    if (header.length == 64 && header[0] == 77 && header[1] == 90) {
      reader.setPositionSync(
        ByteData.sublistView(header).getUint32(60, Endian.little),
      );
      final pe = reader.readSync(6);
      if (pe.length == 6 &&
          ByteData.sublistView(pe).getUint32(0, Endian.little) == 0x4550 &&
          pe[4] == 0x64 &&
          pe[5] == 0x86) {
        return;
      }
    }
    throw StateError('Expected x64 PE · ${p.basename(file.path)}');
  } finally {
    reader.closeSync();
  }
}
