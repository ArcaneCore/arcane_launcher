import 'dart:io';
import 'dart:isolate';

import 'package:arcane_launcher/core/portable_paths.dart';
import 'package:arcane_launcher/core/task_queue.dart';
import 'package:arcane_launcher/schema/server.dart';

import 'files.dart';

const tools = [
  'map_extractor',
  'vmap4_extractor',
  'vmap4_assembler',
  'mmaps_generator',
  'dbimport',
];
const libraries = [
  'libmysql.dll',
  'libcrypto-3-x64.dll',
  'libssl-3-x64.dll',
  'legacy.dll',
];

enum BuildTarget {
  all('All targets'),
  world('World'),
  auth('Auth'),
  utilities('Tools');

  const BuildTarget(this.title);
  final String title;
  bool get hasWorld => this == all || this == world;
  bool get hasAuth => this == all || this == auth;
  bool get hasTools => this == all || this == utilities;
  bool get server => hasWorld || hasAuth;
  List<String> get binaries => [
    if (hasWorld) 'worldserver',
    if (hasAuth) 'authserver',
    if (hasTools) ...tools,
  ];

  Set<String> get requiredFiles => {
    for (final bin in binaries)
      '${tools.contains(bin) ? 'tools/' : ''}$bin.exe',
    if (hasAuth) 'configs/authserver.conf.dist',
    if (hasWorld) 'configs/worldserver.conf.dist',
    if (hasTools) ...[
      'tools/mmaps-config.yaml.dist',
      'configs/dbimport.conf.dist',
      for (final lib in libraries) 'tools/$lib',
    ],
    if (server) ...libraries,
  };

  bool allows(String path) =>
      requiredFiles.contains(path) ||
      hasWorld &&
          (path == 'libsidecar.dll' ||
              RegExp(r'^configs/modules/[\w.-]+\.conf\.dist$')
                  .hasMatch(path)) ||
      server && sqlPath(path);
}

bool sqlPath(String path) => RegExp(
  r'^sql-source/(?:modules/[\w-]+/)?data/sql/.+\.sql$',
  caseSensitive: false,
).hasMatch(path);

class Candidate {
  Candidate._(this.manifest);
  final Json manifest;
  String get id => manifest['build'];
  String get input => manifest['input'];
  String get hash => taskDigest(manifest);
  String get commit => manifest['commit'];
  BuildTarget get target => BuildTarget.values.byName(manifest['target']);
  Hashes get files => Hashes.from(manifest['files']);
  String get folder => '.arcane/staging/$id';
  String get label =>
      '${target.title} · ${manifest['mode']} · ${commit.isEmpty ? 'working tree' : commit.substring(0, 10)} · ${manifest['created']}';

  Json deployment(
    ServerEntity s, {
    Json? previous,
    Hashes retained = const {},
  }) => {
    'instance': s.id,
    'build': id,
    'input': input,
    'files': {...retained, ...files},
    'manifest': hash,
    'targets': {
      ...?previous?['targets'],
      for (final name in target.binaries)
        name: {
          'build': id,
          'commit': commit,
          'mode': manifest['mode'],
          'snapshot': manifest['snapshot'],
          'coreSnapshot': manifest['coreSnapshot'],
          'manifest': hash,
        },
    },
    'modules': target.hasWorld ? manifest['modules'] : previous?['modules'],
  };

  static Candidate read(ServerEntity s, String id) {
    final paths = instanceRoot(s);
    final data = readJson(
      paths,
      '.arcane/staging/${checkedId(id)}/manifest.json',
    );
    if (data == null || data['instance'] != s.id || data['build'] != id) {
      throw StateError('Missing or mismatched candidate.');
    }
    return Candidate._(data);
  }

  static List<Candidate> list(ServerEntity s) {
    final dir = Directory(instanceRoot(s).inside('.arcane/staging'));
    if (!dir.existsSync()) return [];
    final items = <Candidate>[];
    for (final child
        in dir.listSync(followLinks: false).whereType<Directory>()) {
      final id = relative(child.path, dir.path);
      if (!File(PortablePaths(child.path).inside('manifest.json'))
          .existsSync()) {
        continue;
      }
      items.add(read(s, id));
    }
    return items
      ..sort((a, b) => b.manifest['created'].compareTo(a.manifest['created']));
  }

  static Future<List<Candidate>> history(ServerEntity s) =>
      Isolate.run(() => list(s));

  Future<void> verify(ServerEntity s) async {
    final root = instanceRoot(s);
    final disk = read(s, id);
    requireMatch(disk.hash, hash, 'Candidate manifest');
    final actual = await inspectTree(root.inside('$folder/files'));
    requireMatch(hashMap(actual), hashMap(files), 'Candidate files');
    validate(target, actual);
  }

  static void validate(BuildTarget target, Hashes files) {
    if (!files.keys.toSet().containsAll(target.requiredFiles) ||
        files.keys.any((name) => !target.allows(name) || name.contains('\\')) ||
        files.keys.map((e) => e.toLowerCase()).toSet().length != files.length ||
        (target.server &&
            !files.keys.any(
              (name) => name.startsWith('sql-source/data/sql/'),
            )) ||
        files.containsValue(emptyHash)) {
      throw StateError(
        'Candidate incomplete or outside approved target scope.',
      );
    }
  }

  static const emptyHash =
      'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855';
}

Future<Json?> verifiedDeployment(ServerEntity s) => Isolate.run(() {
  final root = instanceRoot(s);
  final record = readJson(root, deploymentFile);
  if (record == null) return null;
  if (record['instance'] != s.id) {
    throw StateError('Deployment belongs to another instance.');
  }
  for (final e in Hashes.from(record['files']).entries) {
    requireMatch(fileHash(root, 'core/${e.key}'), e.value, 'Deployed ${e.key}');
  }
  return record;
});
