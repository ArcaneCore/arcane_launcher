import 'dart:convert';
import 'dart:io';

import 'package:arcane_launcher/core/task_queue.dart';
import 'package:arcane_launcher/feature/environment/environment_manager.dart';
import 'package:arcane_launcher/util/yaml_store.dart';
import 'package:path/path.dart' as p;
import 'package:signals/signals.dart';

import 'catalog.dart';
import 'manifest.dart';
import 'transport.dart';

class CatalogPreview {
  CatalogPreview._(this.previous, this.next, this._snapshot);
  final CatalogSource? previous;
  final CatalogSource next;
  final CatalogSnapshot _snapshot;
  Map<String, CatalogResource> get before => previous?.resources ?? const {};
  late final added = next.resources.keys.toSet().difference(
    before.keys.toSet(),
  );
  late final removed = before.keys.toSet().difference(
    next.resources.keys.toSet(),
  );
  late final changed = next.resources.keys
      .where(
        (k) =>
            before.containsKey(k) &&
            next.resources[k]!.digest != before[k]!.digest,
      )
      .toSet();

  Iterable<String> get addresses sync* {
    for (final key in {...added, ...changed, ...removed}) {
      final a = before[key], b = next.resources[key];
      String? repo(CatalogResource? r) => r?.repository == null
          ? null
          : '${r!.repository} ${r.branch ?? ""}'.trim();
      if (repo(a) != repo(b)) {
        yield '$key · Repository\n${repo(a) ?? "—"} → ${repo(b) ?? "—"}';
      }
      if (a?.download != b?.download) {
        yield '$key · Download\n${a?.download ?? "—"} → ${b?.download ?? "—"}';
      }
      if (a?.dependency?.package.sha256 != b?.dependency?.package.sha256) {
        yield '$key · SHA-256\n${a?.dependency?.package.sha256 ?? "—"} → ${b?.dependency?.package.sha256 ?? "—"}';
      }
    }
  }
}

class CatalogManager {
  CatalogManager(this.environment, {CatalogDownload? download})
    : transport = download == null
          ? CatalogTransport(environment)
          : CatalogTransport(environment, download: download);

  final EnvironmentManager environment;
  final CatalogTransport transport;
  YamlStore get store => environment.store;
  TaskQueue get queue => environment.queue;
  static const taskTarget = '.catalog';
  final _sources = signal<List<CatalogSource>>([
    CatalogSource.bundled,
    CatalogSource.official,
  ]);
  List<CatalogSource> get sources => _sources.value;
  CatalogSource? source(String id) =>
      sources.where((s) => s.id == id).firstOrNull;
  String? warning;
  bool _writing = false;

  Iterable<CatalogEntry> get entries sync* {
    for (final s in sources.where((s) => s.enabled)) {
      for (final r in s.resources.values) {
        yield CatalogEntry(s, r);
      }
    }
  }

  CatalogEntry? lookup(String key) {
    final split = key.indexOf('/');
    if (split < 1) return null;
    final s = source(key.substring(0, split));
    final resource = s?.resources[key.substring(split + 1)];
    return s != null && s.enabled && resource != null
        ? CatalogEntry(s, resource)
        : null;
  }

  /// Includes the registration and tracking ref, never a display name.
  /// A changed origin or branch requires a new automation approval.
  String? authority(String key) {
    final entry = lookup(key);
    if (entry == null || entry.resource.kind != ResourceKind.emulators) {
      return null;
    }
    final s = entry.source;
    return taskDigest([
      key,
      s.type.name,
      _address(s),
      s.ref,
      entry.resource.repository,
      entry.resource.branch,
    ]);
  }

  Object _address(CatalogSource s) => p.isAbsolute(s.address)
      ? store.paths.entry('path', s.address)
      : s.address;

  File _file(String digest) {
    if (!RegExp(r'^[a-f0-9]{64}$').hasMatch(digest)) {
      throw const FormatException('Invalid cache digest.');
    }
    return File(store.paths.inside('cache/catalog/$digest.json'));
  }

  Future<CatalogData> _cached(String digest, SourceType type) async {
    final file = _file(digest);
    if (await file.length() > maxCatalogBytes * 2) {
      throw const FormatException('Oversized cache.');
    }
    final files = (jsonDecode(await file.readAsString()) as Map)
        .cast<String, String>();
    if (taskDigest(files) != digest) {
      throw const FormatException('Invalid cache digest.');
    }
    final parsed = await CatalogSnapshot.read(
      (path, _) async => base64.decode(files[path]!),
      official: type == SourceType.official,
    );
    if (parsed.digest != digest) {
      throw const FormatException('Unexpected cached files.');
    }
    return parsed.data;
  }

  /// No network requests or source-folder reads during startup. A bad snapshot
  /// only disables that source. A broken registry never blocks service control.
  Future<void> load() async {
    final loaded = <CatalogSource>[CatalogSource.bundled];
    try {
      final doc = await store.read(YamlStore.sources);
      if (doc == null) {
        _sources.value = [CatalogSource.bundled, CatalogSource.official];
        warning = null;
        return;
      }
      for (final row in (doc['sources'] as List).cast<Document>()) {
        final type = SourceType.values.byName(row['type'] as String);
        final id = catalogId(row['id']);
        if (type == SourceType.bundled ||
            (id == 'azerothcore') != (type == SourceType.official) ||
            loaded.any((s) => s.id == id)) {
          throw const FormatException('Duplicate or reserved source.');
        }
        final ref = row['ref'] as String? ?? '';
        final raw = row['address'];
        final address = CatalogTransport.normalize(
          type,
          raw is Map ? store.paths.readEntry('path', raw) : raw as String,
          ref,
        );
        final digest = row['digest'] as String?;
        CatalogData? data;
        String? issue;
        if (digest != null) {
          try {
            data = await _cached(digest, type);
            if (data.id != id) throw const FormatException();
          } catch (_) {
            data = null;
            issue = 'Cache unavailable or damaged. Refresh this source to repair it.';
          }
        }
        loaded.add(
          CatalogSource(
            type: type,
            id: id,
            address: address,
            ref: ref,
            enabled: row['enabled'] as bool,
            digest: digest,
            revision: row['revision'] as String?,
            data: data,
            warning: issue,
            updated: row['updated'] == null
                ? null
                : DateTime.parse(row['updated'] as String),
          ),
        );
      }
      if (!loaded.any((s) => s.type == SourceType.official)) {
        loaded.insert(1, CatalogSource.official);
      }
      _sources.value = List.unmodifiable(loaded);
      warning = null;
    } catch (_) {
      warning = 'Cannot read config/sources.yaml. Check the file or restore its backup before changing sources.';
    }
  }

  bool _same(String a, String b) => p.isAbsolute(a)
      ? p.equals(a, b)
      : a.replaceFirst(RegExp(r'/$'), '') == b.replaceFirst(RegExp(r'/$'), '');

  Future<CatalogPreview> refresh(CatalogSource source) =>
      preview(source.type, source.address, ref: source.ref);

  Future<CatalogPreview> preview(
    SourceType type,
    String input, {
    String ref = '',
  }) async {
    final address = CatalogTransport.normalize(type, input, ref);
    final previous = sources
        .where((s) => s.type == type && _same(s.address, address))
        .firstOrNull;
    late CatalogPreview result;
    final task = queue.submit(
      instanceId: taskTarget,
      instanceName: previous?.id ?? type.label,
      operation: 'Check catalog',
      resources: {'catalog'},
      digest: taskDigest([type.name, address, ref]),
      run: (ctx) async {
        final (snapshot, revision) = await transport.fetch(
          type,
          address,
          ref,
          ctx,
        );
        ctx.check();
        final id = snapshot.data.id;
        if ((previous != null && previous.id != id) || source(id) != previous) {
          throw StateError(
            'Source ID "$id" is reserved or already registered. Use a unique catalog ID.',
          );
        }
        result = CatalogPreview._(
          previous,
          CatalogSource(
            type: type,
            address: address,
            ref: ref,
            id: id,
            data: snapshot.data,
            digest: snapshot.digest,
            revision: revision,
            updated: DateTime.now().toUtc(),
            enabled: previous?.enabled ?? true,
          ),
          snapshot,
        );
        ctx.step(
          '${snapshot.data.resources.length} resources validated · review changes',
        );
      },
    );
    await queue.wait(task);
    if (task.status != TaskStatus.succeeded) {
      throw StateError(task.error ?? 'Catalog check cancelled.');
    }
    return result;
  }

  Future<void> publish(CatalogPreview preview) =>
      _save(preview.previous, preview.next, snapshot: preview._snapshot);
  Future<void> enable(CatalogSource source, bool value) =>
      _save(source, source.withEnabled(value));
  Future<void> remove(CatalogSource source) => _save(source, null);

  /// A source can describe a portable dependency, never replace a pinned
  /// installer or silently change the tool used by existing instances.
  TaskRecord install(CatalogEntry entry) {
    final def = entry.resource.dependency;
    if (def == null ||
        def.system ||
        lookup(entry.key)?.resource != entry.resource) {
      throw StateError('Review a current portable dependency first.');
    }
    return queue.submit(
      instanceId: taskTarget,
      instanceName: entry.key,
      operation: 'Install catalog package · ${def.component.title}',
      digest: entry.resource.digest,
      confirm: true,
      resources: {for (final p in def.packages) 'package:${p.key}'},
      run: (ctx) async {
        if (lookup(entry.key)?.resource != entry.resource) {
          throw StateError('Definition changed. Review the package again.');
        }
        await environment.installer.install(def, ctx);
        ctx.step(
          'Verified · choose ${def.location} in Environment to use this copy.',
        );
      },
    );
  }

  Future<void> _save(
    CatalogSource? old,
    CatalogSource? next, {
    CatalogSnapshot? snapshot,
  }) async {
    final s = next ?? old!;
    if (warning != null) throw StateError(warning!);
    if (_writing ||
        source(s.id) != old ||
        s.type == SourceType.bundled ||
        next == null && !s.type.external ||
        sources.any(
          (other) =>
              other != old &&
              other.type == s.type &&
              _same(s.address, other.address),
        )) {
      throw StateError(
        'Protected source or outdated preview. Review the source again.',
      );
    }
    _writing = true;
    try {
      if (snapshot != null) {
        final file = _file(snapshot.digest);
        await file.parent.create(recursive: true);
        final temp = File(
          '${file.path}.$pid.${DateTime.now().microsecondsSinceEpoch}.tmp',
        );
        await temp.create(exclusive: true);
        try {
          final text = jsonEncode(snapshot.files);
          await temp.writeAsString(text, flush: true);
          if (await temp.readAsString() != text) {
            throw StateError('Cache write verification failed.');
          }
          await temp.rename(_file(snapshot.digest).path);
        } finally {
          if (await temp.exists()) await temp.delete();
        }
      }
      // Immutable blobs first. The journaled registry is the only live pointer.
      final updated = [
        for (final entry in sources)
          if (entry != old) entry else if (next != null) next,
        if (old == null && next != null) next,
      ];
      await store.commit({
        YamlStore.sources: {
          'schema_version': 1,
          'sources': [
            for (final item in updated.where(
              (e) => e.type != SourceType.bundled,
            ))
              {
                'type': item.type.name,
                'id': item.id,
                'address': _address(item),
                'enabled': item.enabled,
                if (item.ref.isNotEmpty) 'ref': item.ref,
                if (item.digest != null) 'digest': item.digest,
                if (item.revision != null) 'revision': item.revision,
                if (item.updated != null)
                  'updated': item.updated!.toUtc().toIso8601String(),
              },
          ],
        },
      });
      _sources.value = List.unmodifiable(updated);
    } finally {
      _writing = false;
    }
  }
}
