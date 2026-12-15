import 'dart:convert';

import 'package:arcane_launcher/core/task_queue.dart';
import 'package:arcane_launcher/feature/environment/dependencies.dart';
import 'package:arcane_launcher/feature/installation/checkout.dart';
import 'package:arcane_launcher/feature/version/builder.dart';
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:yaml/yaml.dart';

import 'catalog.dart';
import 'official.dart';

typedef ReadCatalogFile = Future<List<int>> Function(String path, int limit);

const maxCatalogBytes = 8 * 1024 * 1024;
const maxCatalogFiles = 512;
final _sha = RegExp(r'^[a-f0-9]{64}$');
final _id = RegExp(r'^[a-z0-9][a-z0-9-]{0,79}$');

Never _fail(String message) => throw FormatException(message);

String catalogId(dynamic value) {
  if (value is! String || !_id.hasMatch(value)) _fail('Invalid catalog ID.');
  return value;
}

String catalogPath(dynamic value) {
  if (value is! String ||
      value.length > 240 ||
      value
          .split('/')
          .any(
            (part) =>
                !RegExp(r'^[a-zA-Z0-9_-][a-zA-Z0-9_.-]*$').hasMatch(part) ||
                part.endsWith('.') ||
                RegExp(
                  r'^(con|prn|aux|nul|com[0-9]|lpt[0-9])(\.|$)',
                  caseSensitive: false,
                ).hasMatch(part),
          )) {
    _fail('Unsafe relative catalog path.');
  }
  return value;
}

Uri catalogHttps(dynamic value) {
  final uri = value is String ? Uri.tryParse(value) : null;
  if (uri == null ||
      uri.scheme != 'https' ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty ||
      uri.hasQuery ||
      uri.hasFragment ||
      (value as String).contains(RegExp(r'[\s\\\x00-\x1f]'))) {
    _fail('Use an HTTPS address without credentials, query or fragment.');
  }
  return uri;
}

String _text(dynamic value, String field) {
  if (value is! String ||
      value.trim().isEmpty ||
      value.length > 4096 ||
      value.contains(
        RegExp(r'[\x00-\x08\x0b\x0c\x0e-\x1f\u202a-\u202e\u2066-\u2069]'),
      )) {
    _fail('Invalid $field.');
  }
  return value;
}

void _label(dynamic value, String field) {
  if (value is Map && value.isNotEmpty) {
    for (final entry in value.entries) {
      if (!RegExp(r'^[a-z]{2}(_[A-Z]{2})?$').hasMatch(entry.key)) {
        _fail('Invalid language.');
      }
      _text(entry.value, field);
    }
  } else {
    _text(value, field);
  }
}

Fields _map(dynamic value, String field, String allowed) {
  if (value is! Fields) _fail('Expected $field.');
  final keys = allowed.split(' ');
  for (final key in value.keys) {
    if (!keys.contains(key)) {
      _fail('Unsupported field in $field · ${redact(key)}');
    }
  }
  return value;
}

List<String> _strings(dynamic value, String field) {
  if (value is! List) _fail('Expected a list for $field.');
  return [for (final s in value) _text(s, field)];
}

void _version(Fields doc) {
  if (doc['schema_version'] is! int || doc['schema_version'] != 1) {
    _fail('Unsupported schema version. Only v1 can be enabled.');
  }
}

Fields _yaml(List<int> bytes) {
  var budget = 24000;
  final seen = Set<Object>.identity();
  dynamic convert(dynamic node, int depth) {
    if (depth > 16 || --budget < 0) {
      _fail('Catalog structure too large or deep.');
    }
    if ((node is Map || node is List) && !seen.add(node)) {
      _fail('YAML aliases are unsupported.');
    }
    if (node is Map) {
      return <String, dynamic>{
        for (final e in node.entries)
          _text(e.key is int ? e.key.toString() : e.key, 'key'): convert(
            e.value,
            depth + 1,
          ),
      };
    }
    if (node is List) return [for (final e in node) convert(e, depth + 1)];
    return node;
  }

  try {
    final doc = convert(loadYaml(utf8.decode(bytes)), 0);
    if (doc is Fields) return doc;
  } on YamlException {
    // Never echo an untrusted YAML line into the task log.
    _fail('Malformed YAML or duplicate key.');
  } on StackOverflowError {
    _fail('Catalog structure too deep.');
  }
  _fail('Expected a YAML document.');
}

/// Cache the exact, bounded inputs. On restart they must pass the same parser
/// as a new source. Cached JSON can never supply pre-validated build objects.
class CatalogSnapshot {
  CatalogSnapshot._(this.data, this.files);
  final CatalogData data;
  final Map<String, String> files;
  late final String digest = taskDigest(files);

  static Future<CatalogSnapshot> read(
    ReadCatalogFile read, {
    bool official = false,
  }) async {
    final files = <String, String>{};
    final names = <String>{};
    var remaining = maxCatalogBytes;

    Future<Fields> document(String name, [dynamic sha]) async {
      catalogPath(name);
      if (!names.add(name.toLowerCase()) || names.length > maxCatalogFiles) {
        _fail('Duplicate path or too many files · $name');
      }
      final limit = official ? remaining : remaining.clamp(0, 512 * 1024);
      final bytes = await read(name, limit);
      if (bytes.isEmpty || bytes.length > limit) {
        _fail('Invalid file size · $name');
      }
      if (sha != null &&
          (sha is! String ||
              !_sha.hasMatch(sha) ||
              sha256.convert(bytes).toString() != sha)) {
        _fail('SHA-256 mismatch · $name');
      }
      remaining -= bytes.length;
      files[name] = base64.encode(bytes);
      try {
        if (official) return jsonDecode(utf8.decode(bytes)) as Fields;
        return _yaml(bytes);
      } on FormatException catch (e) {
        _fail('$name · ${e.message}');
      } on TypeError {
        _fail('Invalid document · $name');
      }
    }

    if (official) {
      return CatalogSnapshot._(
        parseOfficial(await document('catalogue.json')),
        files,
      );
    }
    final index = _map(
      await document('catalog.yaml'),
      'catalog.yaml',
      'schema_version id name resources',
    );
    _version(index);
    final id = catalogId(index['id']);
    final name = _text(index['name'], 'catalog name');
    final rows = index['resources'];
    if (rows is! List || rows.isEmpty || rows.length >= maxCatalogFiles) {
      _fail('Expected 1–${maxCatalogFiles - 1} resources.');
    }
    final resources = <String, CatalogResource>{};
    for (final item in rows) {
      final row = _map(item, 'resource index', 'kind id path sha256');
      final kind = ResourceKind.values
          .where((k) => k.name == row['kind'])
          .firstOrNull;
      if (kind == null) _fail('Unsupported resource kind.');
      final key = '${kind.name}/${catalogId(row["id"])}';
      if (resources.containsKey(key)) _fail('Duplicate resource · $key');
      final path = catalogPath(row['path']);
      try {
        if (row.containsKey('sha256') && row['sha256'] == null) {
          _fail('Missing SHA-256.');
        }
        final data = await document(path, row['sha256']);
        _version(data);
        if (data['id'] != row['id']) _fail('Resource ID does not match index.');
        if (kind == ResourceKind.emulators && data.containsKey('build_file')) {
          final file = catalogPath(data.remove('build_file'));
          if (data.containsKey('build') || file.contains('/')) {
            _fail('Use inline build or one adjacent build_file.');
          }
          final build = await document(
            p.posix.normalize(p.posix.join(p.posix.dirname(path), file)),
          );
          if (build.containsKey('schema_version')) {
            _version(build);
            build.remove('schema_version');
          }
          data['build'] = build;
        }
        resources[key] = _resource(kind, data);
      } on FormatException catch (e) {
        _fail('$key · $path · ${e.message}');
      }
    }
    _references(resources);
    return CatalogSnapshot._(
      CatalogData(id, name, resources),
      Map.unmodifiable(files),
    );
  }
}

void _references(Map<String, CatalogResource> resources) {
  final done = <String>{};
  final visiting = <String>{};
  void visit(String key) {
    if (done.contains(key)) return;
    if (!visiting.add(key)) _fail('Circular dependency · $key');
    final resource = resources[key];
    if (resource == null) _fail('Missing dependency · $key');
    for (final ref in _strings(
      resource.data['dependencies'] ?? [],
      'dependencies',
    )) {
      final kind = resource.kind == ResourceKind.modules
          ? 'modules'
          : 'dependencies';
      final target = ref.contains('/') ? ref : '$kind/$ref';
      if (!target.startsWith('dependencies/') &&
          !(resource.kind == ResourceKind.modules &&
              target.startsWith('modules/'))) {
        _fail('Invalid dependency · $key');
      }
      visit(target);
    }
    visiting.remove(key);
    done.add(key);
  }

  for (final key in resources.keys) {
    visit(key);
  }
}

CatalogResource _resource(ResourceKind kind, Fields doc) {
  const common = 'schema_version id name description dependencies';
  final specific = switch (kind) {
    ResourceKind.emulators =>
      'adapter platforms game repository capabilities build',
    ResourceKind.dependencies => 'component version platform architecture toolset url sha256 bytes type folder files space_mib',
    ResourceKind.modules => 'repository compatibility conflicts installation configuration database manual_steps',
    ResourceKind.tools => 'repository topics',
    ResourceKind.configs => 'adapter document version module fields',
    ResourceKind.locales => 'locale strings',
  };
  _map(doc, kind.name, '$common $specific');
  if (doc.containsKey('name') || kind == ResourceKind.emulators) {
    _label(doc['name'], 'name');
  }
  if (doc.containsKey('description')) _label(doc['description'], 'description');
  if (doc.containsKey('repository') ||
      kind == ResourceKind.emulators ||
      kind == ResourceKind.modules) {
    final repo = _map(doc['repository'], 'repository', 'url branch');
    final uri = catalogHttps(repo['url']);
    if (uri.pathSegments.isEmpty) _fail('Supply a repository path.');
    final branch =
        repo['branch'] ?? (kind == ResourceKind.emulators ? null : 'master');
    InstallSource(repo['url'], _text(branch, 'branch')).validate();
  }
  if ((kind == ResourceKind.emulators || kind == ResourceKind.configs) &&
      doc['adapter'] != 'azerothcore') {
    _fail(
      'Unsupported adapter. Use Import directory for generic service management.',
    );
  }

  switch (kind) {
    case ResourceKind.emulators:
      if (_strings(doc['platforms'], 'platforms').join(',') != 'windows-x64') {
        _fail('Expected windows-x64.');
      }
      if (doc.containsKey('game')) {
        final game = _map(doc['game'], 'game', 'expansion version build');
        if (game['expansion'] != 'wotlk' ||
            game['version'] != '3.3.5a' ||
            game['build'] != 12340) {
          _fail('Expected WotLK 3.3.5a build 12340.');
        }
      }
      if (doc.containsKey('capabilities')) {
        final caps = _map(
          doc['capabilities'],
          'capabilities',
          'modules extraction configuration database',
        );
        if (caps.values.any((v) => v != true)) {
          _fail('Unsupported setup capabilities.');
        }
      }
      if (doc.containsKey('build')) {
        final build = _map(
          doc['build'],
          'build',
          'system configuration options',
        );
        const supported = BuildRequest.definition;
        if (build['system'] != supported['system'] ||
            build.containsKey('configuration') &&
                build['configuration'] != supported['configuration']) {
          _fail('Expected CMake with RelWithDebInfo.');
        }
        final allowed = supported['options'] as Map<String, String>;
        final options = _map(
          build['options'] ?? <String, dynamic>{},
          'CMake options',
          allowed.keys.join(' '),
        );
        for (final e in options.entries) {
          if (e.value != allowed[e.key]) {
            _fail('Unsupported build option · ${e.key}');
          }
        }
      }
    case ResourceKind.dependencies:
      return CatalogResource(kind, doc, dependency: _dependency(doc));
    case ResourceKind.modules:
      if (doc.containsKey('compatibility')) {
        final c = _map(
          doc['compatibility'],
          'compatibility',
          'adapters repository branch commit verified',
        );
        final adapters = _strings(c['adapters'], 'adapters');
        if (adapters.isEmpty ||
            adapters.any(
              (a) => !const {'azerothcore', 'trinitycore'}.contains(a),
            )) {
          _fail('Unsupported adapter.');
        }
        if (c.containsKey('repository')) catalogHttps(c['repository']);
        if (c.containsKey('branch')) {
          InstallSource.validateBranch(_text(c['branch'], 'core branch'));
        }
        void revision(dynamic value) {
          if (!RegExp(r'^[a-f0-9]{40}$').hasMatch(_text(value, 'commit'))) {
            _fail('Expected a full commit.');
          }
        }

        if (c.containsKey('commit')) revision(c['commit']);
        if (c.containsKey('verified')) {
          final proof = _map(
            c['verified'],
            'verified',
            'core_commit module_commit toolchain date',
          );
          if (c['repository'] == null || c['branch'] == null) {
            _fail('Missing tested core or branch.');
          }
          revision(proof['core_commit']);
          revision(proof['module_commit']);
          _text(proof['toolchain'], 'toolchain');
          if (DateTime.tryParse(_text(proof['date'], 'test date')) == null) {
            _fail('Invalid test date.');
          }
        }
      }
      _strings(doc['manual_steps'] ?? [], 'manual_steps');
      if (doc.containsKey('installation')) {
        final spec = _map(doc['installation'], 'installation', 'type rebuild');
        if (spec['type'] != 'source_module' || spec['rebuild'] != 'world') {
          _fail('Unknown installation method.');
        }
      }
      if (doc.containsKey('database') &&
          _map(doc['database'], 'database', 'contains_sql')['contains_sql']
              is! bool) {
        _fail('Expected contains_sql flag.');
      }
      _strings(
        doc['configuration'] ?? [],
        'configuration',
      ).forEach(catalogPath);
      _strings(doc['conflicts'] ?? [], 'conflicts').forEach(catalogId);
    case ResourceKind.tools:
      _strings(doc['topics'] ?? [], 'topics');
    case ResourceKind.configs:
      catalogPath(doc['document']);
      if (doc.containsKey('version')) _text(doc['version'], 'version');
      if (doc.containsKey('module')) catalogId(doc['module']);
      final fields = doc['fields'];
      if (fields is! Fields) _fail('Expected configuration fields.');
      for (final item in fields.entries) {
        if (!RegExp(r'^[\w.-]+$').hasMatch(item.key)) {
          _fail('Invalid configuration key.');
        }
        final meta = _map(
          item.value,
          'field metadata',
          'type category basic name description flags min max values default',
        );
        if (!const {
          'integer',
          'decimal',
          'bitmask',
          'boolean',
          'string',
          'enum',
        }.contains(meta['type'])) {
          _fail('Unsupported field type.');
        }
        if (meta.containsKey('basic') && meta['basic'] is! bool) {
          _fail('Invalid basic flag.');
        }
        if (meta.containsKey('category')) _text(meta['category'], 'category');
        for (final key in ['min', 'max']) {
          if (!meta.containsKey(key)) continue;
          final value = meta[key];
          if (!{'integer', 'decimal', 'bitmask'}.contains(meta['type']) ||
              value is! num ||
              !value.isFinite ||
              (meta['type'] != 'decimal' && value is! int)) {
            _fail('Invalid numeric limit.');
          }
        }
        if (meta.containsKey('min') &&
            meta.containsKey('max') &&
            meta['min'] > meta['max']) {
          _fail('Reversed numeric limits.');
        }
        if (meta.containsKey('default')) {
          final value = meta['default'];
          if (value is String) {
            if (value.isNotEmpty) _text(value, 'default');
          } else if (value is! bool && (value is! num || !value.isFinite)) {
            _fail('Invalid default.');
          }
        }
        if (meta['type'] == 'enum' || meta.containsKey('values')) {
          final list = meta['values'];
          if (list is! List ||
              list.isEmpty ||
              list.length > 256 ||
              list.map((v) => '$v').toSet().length != list.length) {
            _fail('Invalid choices.');
          }
          for (final v in list) {
            if (v is! int) _text(v, 'choice');
          }
        }
        for (final key in ['name', 'description']) {
          if (meta.containsKey(key)) _label(meta[key], key);
        }
        if (meta.containsKey('flags') || meta['type'] == 'bitmask') {
          final flags = meta['flags'];
          if (flags is! Fields || flags.isEmpty || meta['type'] != 'bitmask') {
            _fail('Invalid flags.');
          }
          for (final flag in flags.entries) {
            final bit = int.tryParse(flag.key);
            if (bit == null ||
                '$bit' != flag.key ||
                bit <= 0 ||
                (bit & (bit - 1)) != 0) {
              _fail('Invalid flag.');
            }
            _text(flag.value, 'flag');
          }
        }
      }
    case ResourceKind.locales:
      _text(doc['locale'], 'locale');
      final strings = doc['strings'];
      if (strings is! Fields) _fail('Expected translations.');
      for (final value in strings.values) {
        _text(value, 'translation');
      }
  }
  return CatalogResource(kind, doc);
}

Dependency _dependency(Fields doc) {
  final c = Component.values
      .where((c) => c.name == doc['component'])
      .firstOrNull;
  if (c == null ||
      doc['platform'] != 'windows' ||
      doc['architecture'] != 'x64' ||
      doc['toolset'] != 'vc143' ||
      doc['type'] != c.definition.type.name) {
    _fail('Unsupported component, architecture, toolset or installer.');
  }
  final version = _text(doc['version'], 'version');
  final sha = _text(doc['sha256'], 'SHA-256');
  final bytes = doc['bytes'];
  final space = doc['space_mib'] ?? c.definition.spaceMiB;
  final url = catalogHttps(doc['url']);
  if (!RegExp(r'^\d{1,6}(\.\d{1,6}){1,3}$').hasMatch(version) ||
      !_sha.hasMatch(sha) ||
      bytes is! int ||
      bytes < 1 ||
      bytes > 4 * 1024 * 1024 * 1024 ||
      space is! int ||
      space < 1 ||
      space > 16384 ||
      url.pathSegments.isEmpty ||
      url.pathSegments.last.contains('/')) {
    _fail('Invalid package version, size, filename or SHA-256.');
  }
  catalogPath(url.pathSegments.last);
  final files = _strings(doc['files'], 'files');
  files.forEach(catalogPath);
  if (files.join('|') != c.definition.files.join('|')) {
    _fail('Unsupported package layout.');
  }
  final folder = doc['folder'] ?? '.';
  if (folder != '.') catalogPath(folder);
  return Dependency(
    c,
    version,
    Package(url.toString(), sha, bytes),
    files,
    type: c.definition.type,
    folder: folder,
    spaceMiB: space,
  );
}
