import 'dart:io';

import 'package:arcane_launcher/core/portable_paths.dart';
import 'package:arcane_launcher/core/task_queue.dart';
import 'package:arcane_launcher/feature/environment/dependencies.dart';
import 'package:arcane_launcher/feature/environment/dependency_installer.dart';
import 'package:arcane_launcher/platform/windows/toolchain.dart';
import 'package:arcane_launcher/schema/server.dart';
import 'package:arcane_launcher/util/yaml_store.dart';
import 'package:arcane_launcher/view_model/server_view_model.dart';
import 'package:signals/signals.dart';

class EnvironmentManager {
  EnvironmentManager(this.store, this.servers, this.queue, this.installer);
  final YamlStore store;
  final ServerViewModel servers;
  final TaskQueue queue;
  final DependencyInstaller installer;
  static const shared = '.launcher';
  static const scan = 'Check environment';
  final _results = signal(<(String, Component), ToolResult>{});
  final _preferences = signal(<String, Map<Component, String>>{});
  String? warning;

  String get target {
    final server = servers.activeServer;
    return server.mode == InstanceMode.source && server.adapter == 'azerothcore'
        ? server.id!
        : shared;
  }

  ServerEntity _server(String id) {
    if (id == shared) return ServerEntity(id: id, name: 'Shared environment');
    final server = servers.servers
        .where(
          (s) =>
              s.id == id &&
              s.mode == InstanceMode.source &&
              s.adapter == 'azerothcore',
        )
        .firstOrNull;
    if (server == null) {
      throw StateError('The source instance is no longer registered.');
    }
    return server.copyWith();
  }

  String name(String id) => _server(id).name;
  ToolResult? result(String id, Component component) =>
      _results.value[(id, component)];
  String preference(String id, Component component) =>
      _preferences.value[id]?[component] ?? '';
  bool busy(String id) =>
      queue.tasks.any((t) => t.active && t.instanceId == id);
  int? get space => installer.available(store.paths.root);

  Future<void> load() async {
    await queue.restore();
    try {
      final data = await store.read(YamlStore.environment);
      if (data == null) return;
      _preferences.value = {
        for (final entry in (data['paths'] as Map).entries)
          entry.key as String: {
            for (final choice in (entry.value as Map).entries)
              Component.values.byName(choice.key as String): store.paths.decode(
                choice.value,
              ),
          },
      };
    } catch (e) {
      warning = 'Cannot read environment paths. ${redact('$e')}';
    }
  }

  Future<void> choose(String id, Component component, String directory) async {
    if (warning != null) throw StateError(warning!);
    if (busy(id)) {
      throw StateError('Wait for this environment check or install to finish.');
    }
    final next = {..._preferences.value};
    final choices = <Component, String>{...?next[id]};
    if (directory.isEmpty) {
      choices.remove(component);
    } else {
      choices[component] = PortablePaths.absolute(directory);
    }
    if (choices.isEmpty) {
      next.remove(id);
    } else {
      next[id] = choices;
    }
    await store.commit({
      YamlStore.environment: {
        'schema_version': 1,
        'paths': {
          for (final entry in next.entries)
            entry.key: {
              for (final choice in entry.value.entries)
                choice.key.name: store.paths.encode(choice.value),
            },
        },
      },
    });
    _preferences.value = next;
    _results.value = {..._results.value}..remove((id, component));
  }

  Component? componentFor(TaskRecord task) => Component.values
      .where((c) => task.operation == 'Install ${c.title}')
      .firstOrNull;
  bool canRetry(TaskRecord task) =>
      task.status.finished &&
      task.status != TaskStatus.succeeded &&
      (task.operation == scan || componentFor(task) != null);

  TaskRecord retry(TaskRecord original) {
    if (!canRetry(original)) throw StateError('This task cannot be retried.');
    return start(
      original.instanceId,
      component: componentFor(original),
      retryOf: original.id,
    );
  }

  String _digest(ServerEntity server, Component? component) => taskDigest([
    server.id,
    server.name,
    server.root,
    server.mysqldPath,
    component?.name,
    for (final c in Component.values)
      [
        c.name,
        preference(server.id!, c),
        c.definition.version,
        for (final package in c.definition.packages) package.key,
      ],
  ]);

  TaskRecord start(
    String id, {
    Component? component,
    File? local,
    String? retryOf,
  }) {
    final target = _server(id);
    final digest = _digest(target, component);
    final def = component?.definition;
    return queue.submit(
      instanceId: id,
      instanceName: target.name,
      operation: component == null ? scan : 'Install ${component.title}',
      digest: digest,
      confirm: def != null,
      retryOf: retryOf,
      resources: {
        'environment:$id',
        if (def != null) ...[
          for (final p in def.packages) 'package:${p.key}',
          if (def.system) 'visual-studio',
        ],
      },
      run: (context) async {
        if (_digest(_server(id), component) != digest) {
          throw StateError(
            'Environment inputs changed. Review the target and start again.',
          );
        }
        if (def != null) {
          final value = await installer.install(def, context, local: local);
          _record(id, def.component, value, context);
          return;
        }
        var missing = 0;
        for (final c in Component.values) {
          context.step('Checking ${c.title}');
          ToolResult value;
          try {
            value = await installer.tools.find(
              c,
              context,
              instance: target.root,
              mysql: target.mysqldPath,
              selected: preference(id, c),
            );
          } on TaskCancelled {
            rethrow;
          } catch (error) {
            value = ToolResult('', '', error: redact('$error'));
          }
          context.check();
          _record(id, c, value, context);
          if (!value.ready) missing++;
        }
        context.step(
          missing == 0
              ? 'All components ready'
              : '$missing missing or incompatible · review Environment',
        );
      },
    );
  }

  void _record(
    String id,
    Component component,
    ToolResult value,
    TaskContext context,
  ) {
    context.log(
      '${component.title} · ${value.error ?? value.version} · ${value.path}',
    );
    _results.value = {..._results.value, (id, component): value};
  }
}
