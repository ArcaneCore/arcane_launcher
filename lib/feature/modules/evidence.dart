import 'dart:io';

import 'package:arcane_launcher/feature/version/candidate.dart';
import 'package:arcane_launcher/feature/version/files.dart';
import 'package:arcane_launcher/feature/version/version_manager.dart';
import 'package:arcane_launcher/schema/server.dart';
import 'package:path/path.dart' as p;

import 'selection.dart';

class ModuleEvidence {
  ModuleEvidence();
  ModuleRows? desired;
  String? deployedBuild, candidateBuild;
  final deployed = <String, Json>{}, candidate = <String, Json>{};
  final warnings = <String>[];

  /// Folder discovery, .conf files and CMakeCache.txt never prove that a
  /// particular world binary actually contains a module.
  static Future<ModuleEvidence> read(
    ServerEntity server,
    VersionManager versions,
  ) async {
    final result = ModuleEvidence();
    final root = instanceRoot(server);
    try {
      result.desired = readModules(root);
    } catch (_) {
      result.warnings.add('Selection unavailable. Check .arcane/modules.yaml.');
    }
    try {
      final live = await verifiedDeployment(server);
      final world = live?['targets']?['worldserver'];
      if (world != null) {
        if (!p.equals(
              server.worldServerPath,
              root.inside('core/worldserver.exe'),
            ) ||
            live!['files']['worldserver.exe'] == null ||
            File(root.inside(operationFile)).existsSync()) {
          throw StateError('World binary or deployment is unverified.');
        }
        final id = checkedId(world['build']);
        final proof = Candidate.read(server, id);
        requireMatch(
          proof.hash,
          world['manifest'] ?? (live['build'] == id ? live['manifest'] : null),
          'Deployed build receipt',
        );
        requireMatch(
          proof.files['worldserver.exe'],
          live['files']['worldserver.exe'],
          'World binary',
        );
        result.deployed.addAll(_compiled(proof));
        result.deployedBuild = id;
      }
    } catch (_) {
      result.warnings.add(
        'Deployment unverified. Check the World binary, deployment record and matching build receipt.',
      );
    }
    try {
      for (final c in await Candidate.history(server)) {
        if (!c.target.hasWorld) continue;
        if (c.id == result.deployedBuild) break;
        if (versions.metadata(server.id!, 'candidate-${c.id}')?['hash'] !=
            c.hash) {
          continue;
        }
        await c.verify(server);
        result.candidate.addAll(_compiled(c));
        result.candidateBuild = c.id;
        break;
      }
    } catch (_) {
      result.warnings.add(
        'Candidate unverified. Check the staging files and build receipt.',
      );
    }
    return result;
  }

  static ModuleRows _compiled(Candidate c) {
    final modules = ModuleRows.from(c.manifest['modules']);
    final enabled = {
      for (final e in modules.entries)
        if (e.value['enabled'] == true) e.key: e.value,
    };
    final actual = List<String>.from(c.manifest['compiledModules']);
    if (!c.target.hasWorld ||
        !c.files.containsKey('worldserver.exe') ||
        actual.length != enabled.length ||
        !actual.toSet().containsAll(enabled.keys)) {
      throw StateError('Module build evidence is inconsistent.');
    }
    return enabled;
  }

  String status(String id, Json? current) {
    String describe(String stage, ModuleRows set, String? build) {
      if (build == null) return '$stage unknown';
      final m = set[id];
      if (m == null) return '$stage absent';
      final revision = (m['commit'] as String?)?.isNotEmpty == true
          ? m['commit']
          : m['digest'];
      final text = revision?.toString() ?? 'unknown revision';
      final changed =
          current != null &&
          (current["digest"] != m["digest"] ||
              (current['resolved'] ?? current['commit'] ?? '') != m['commit']);
      return '$stage · ${text.length > 10 ? text.substring(0, 10) : text}${changed ? " · different version" : ""}';
    }

    return [
      if (deployedBuild != null &&
          current?['enabled'] == true &&
          !deployed.containsKey(id))
        'Enable pending',
      if (deployedBuild != null &&
          current?['enabled'] != true &&
          deployed.containsKey(id) &&
          (current != null || desired != null))
        'Removal or disable pending',
      if (candidateBuild != null)
        describe('Candidate', candidate, candidateBuild),
      describe('Deployed', deployed, deployedBuild),
    ].join('\n');
  }
}
