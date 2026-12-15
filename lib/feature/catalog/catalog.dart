import 'dart:convert';

import 'package:arcane_launcher/core/task_queue.dart';
import 'package:arcane_launcher/feature/environment/dependencies.dart';
import 'package:arcane_launcher/feature/installation/checkout.dart';
import 'package:arcane_launcher/feature/version/builder.dart';

typedef Fields = Map<String, dynamic>;

enum SourceType {
  bundled('Built-in'),
  official('AzerothCore Catalogue'),
  local('Local folder'),
  https('HTTPS'),
  git('Git');

  const SourceType(this.label);
  final String label;
  bool get external => this != bundled && this != official;
}

const catalogueUrl =
    'https://raw.githubusercontent.com/azerothcore/azerothcore.github.io/master/data/catalogue.json';

enum ResourceKind { emulators, dependencies, modules, tools, configs, locales }

class CatalogResource {
  CatalogResource(this.kind, this.data, {this.dependency});
  final ResourceKind kind;
  final Fields data;
  final Dependency? dependency;

  String get key => '${kind.name}/${data["id"]}';
  String get name => _label(data['name'] ?? data['id']);
  String get description => _label(data['description'] ?? '');
  String? get repository => data['repository']?['url'];
  String? get branch => data['repository']?['branch'];
  String? get download => dependency?.package.url;
  String? get repositoryKey {
    final url = repository;
    if (url == null) return null;
    final uri = Uri.parse(url);
    final path = uri.path.replaceFirst(RegExp(r'(\.git)?/$|\.git$'), '');
    return '${uri.authority}${uri.host == "github.com" ? path.toLowerCase() : path}';
  }

  static String _label(dynamic field) => field is Map
      ? field['en_US'] ?? field['zh_CN'] ?? field.values.first
      : field;

  late final String searchable = '$key ${jsonEncode(data)}'.toLowerCase();
  late final String digest = taskDigest(data);
}

class CatalogData {
  CatalogData(this.id, this.name, this.resources);
  final String id, name;
  final Map<String, CatalogResource> resources;

  static final bundled = CatalogData('arcane', 'Arcane Catalog', {
    'emulators/azerothcore-wotlk': CatalogResource(ResourceKind.emulators, {
      'schema_version': 1,
      'id': 'azerothcore-wotlk',
      'name': 'AzerothCore',
      'adapter': 'azerothcore',
      'platforms': ['windows-x64'],
      'game': {'expansion': 'wotlk', 'version': '3.3.5a', 'build': 12340},
      'repository': {'url': InstallSource.official, 'branch': 'master'},
      'build': BuildRequest.definition,
      'dependencies': [for (final c in Component.values) c.name],
    }),
    for (final d in dependencies.values)
      'dependencies/${d.component.name}': CatalogResource(
        ResourceKind.dependencies,
        dependencyFields(d),
        dependency: d,
      ),
  });

  static Fields dependencyFields(Dependency d) => {
    'schema_version': 1,
    'id': d.component.name,
    'name': d.component.title,
    'component': d.component.name,
    'version': d.version,
    'platform': 'windows',
    'architecture': 'x64',
    'toolset': 'vc143',
    'url': d.package.url,
    'sha256': d.package.sha256,
    'bytes': d.package.bytes,
    'type': d.type.name,
    'folder': d.folder,
    'files': d.files,
    'space_mib': d.spaceMiB,
  };
}

class CatalogSource {
  const CatalogSource({
    required this.id,
    required this.type,
    required this.address,
    this.ref = '',
    this.enabled = true,
    this.data,
    this.digest,
    this.revision,
    this.updated,
    this.warning,
  });

  static final bundled = CatalogSource(
    id: 'arcane',
    type: SourceType.bundled,
    address: 'Arcane Launcher',
    data: CatalogData.bundled,
  );
  static const official = CatalogSource(
    id: 'azerothcore',
    type: SourceType.official,
    address: catalogueUrl,
  );

  final String id, address, ref;
  final SourceType type;
  final bool enabled;
  final CatalogData? data;
  final String? digest, revision, warning;
  final DateTime? updated;
  String get name => data?.name ?? (type.external ? id : type.label);
  Map<String, CatalogResource> get resources => data?.resources ?? const {};

  CatalogSource withEnabled(bool value) => CatalogSource(
    id: id,
    type: type,
    address: address,
    ref: ref,
    enabled: value,
    data: data,
    digest: digest,
    revision: revision,
    updated: updated,
    warning: warning,
  );
}

class CatalogEntry {
  CatalogEntry(this.source, this.resource);
  final CatalogSource source;
  final CatalogResource resource;
  String get key => '${source.id}/${resource.key}';
  bool matches(String query) => query
      .toLowerCase()
      .trim()
      .split(RegExp(r'\s+'))
      .every(
        (word) =>
            key.contains(word) ||
            resource.searchable.contains(word) ||
            source.name.toLowerCase().contains(word) ||
            source.id.contains(word),
      );
}
