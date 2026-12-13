import 'dart:io';

import 'package:arcane_launcher/schema/application.dart';
import 'package:arcane_launcher/util/process_util.dart';
import 'package:arcane_launcher/util/yaml_store.dart';
import 'package:signals/signals.dart';

class ApplicationViewModel {
  ApplicationViewModel(this._store, this._process);

  final _apps = signal<List<ApplicationEntity>>([]);
  final YamlStore _store;
  final ProcessUtil _process;

  List<ApplicationEntity> get applications => _apps.value;

  Future<void> fetch() async {
    final data = await _store.read(YamlStore.applications);
    if (data == null) {
      _apps.value = [];
      return;
    }
    final apps = [
      for (final row in (data['applications'] as List).cast<Document>())
        ApplicationEntity.fromMap({
          ...row,
          'path': _store.paths.readEntry('path', row),
        }),
    ];
    if (apps.map((a) => a.id).toSet().length != apps.length ||
        apps.any((a) => a.id == null)) {
      throw const FormatException('Duplicate or missing shortcut ID');
    }
    _apps.value = apps;
  }

  Future<void> start(int index) => launch(applications[index]);

  Future<void> launch(ApplicationEntity app) async {
    final path = app.path;
    if (!await File(path).exists()) {
      throw StateError('Locate $path in External tools.');
    }
    await _process.startHidden(path);
  }

  Future<void> togglePin(ApplicationEntity app) =>
      store(ApplicationEntity.fromMap({...app.toMap(), 'pinned': !app.pinned}));

  Future<void> store(ApplicationEntity application) async {
    application.path = _store.paths.resolve(application.path.trim());
    if (application.path.isEmpty) {
      throw const FormatException('Choose a program');
    }
    if (application.id == null) {
      application.id = nextId(applications);
      await _save([...applications, application]);
    } else {
      final next = [
        for (final a in applications) a.id == application.id ? application : a,
      ];
      if (_store.sessionOnly) {
        _apps.value = next;
      } else {
        await _save(next);
      }
    }
  }

  Future<void> destroy(ApplicationEntity application) =>
      _save(applications.where((a) => a.id != application.id).toList());

  static int nextId(List<ApplicationEntity> apps) =>
      1 + apps.fold(0, (max, a) => (a.id ?? 0) > max ? a.id! : max);

  Document document(List<ApplicationEntity> apps) => {
    'schema_version': 1,
    'applications': [
      for (final a in apps)
        {...a.toMap(), ..._store.paths.entry('path', a.path)},
    ],
  };

  Future<void> _save(List<ApplicationEntity> next) async {
    await _store.commit({YamlStore.applications: document(next)});
    _apps.value = next;
  }
}
