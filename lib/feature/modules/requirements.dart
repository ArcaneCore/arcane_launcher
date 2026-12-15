import 'package:arcane_launcher/feature/version/files.dart';
import 'package:path/path.dart' as p;

const botsCore = 'https://github.com/mod-playerbots/azerothcore-wotlk.git';
const botsBranch = 'Playerbot';

String repositoryIdentity(String url) {
  if (url.isEmpty) return '';
  if (p.isAbsolute(url)) return p.normalize(url).toLowerCase();
  final normalized = url.replaceFirst(
    RegExp(r'^git@github\.com:'),
    'https://github.com/',
  );
  // The read-only discovery adapter exposes host/path without credentials
  // or a scheme. Match it to the same remote as Git's full origin URL.
  final uri = Uri.tryParse(
    normalized.contains('://') ? normalized : 'https://$normalized',
  );
  if (uri == null || uri.host.isEmpty) return normalized;
  final path = uri.path.replaceFirst(RegExp(r'(\.git)?/?$'), '');
  return '${uri.host}${uri.hasPort ? ":${uri.port}" : ""}${uri.host == "github.com" ? path.toLowerCase() : path}';
}

String moduleId(dynamic name) {
  if (name is! String ||
      !RegExp(r'^[a-zA-Z0-9_-]{1,100}$').hasMatch(name) ||
      RegExp(
        r'^(con|prn|aux|nul|com\d|lpt\d)$',
        caseSensitive: false,
      ).hasMatch(name)) {
    throw const FormatException(
      'Use a valid module folder name with letters, numbers, - or _.',
    );
  }
  return name;
}

bool isPlayerbots(String id, String url) =>
    id.toLowerCase() == 'mod-playerbots' ||
    repositoryIdentity(url) == 'github.com/mod-playerbots/mod-playerbots';

enum Compatibility {
  verified('Verified by source'),
  matches('Requirements match · unverified'),
  incompatible('Incompatible'),
  unknown('Insufficient information');

  const Compatibility(this.title);
  final String title;
}

typedef Assessment = ({Compatibility status, String reason});

Assessment assessModule(
  String id,
  Json item,
  Json core, {
  String adapter = 'azerothcore',
}) {
  final bots = isPlayerbots(id, item['repository'] ?? '');
  final rule = item['rules']?['compatibility'] as Map? ?? {};
  final adapters = rule['adapters'] as List? ?? const ['azerothcore'];
  Assessment blocked(String why) =>
      (status: Compatibility.incompatible, reason: why);
  if (adapter != 'azerothcore' || !adapters.contains(adapter)) {
    return blocked('Requires ${adapters.join(" or ")}.');
  }
  if (bots &&
      (repositoryIdentity(core['repository'] ?? '') !=
              repositoryIdentity(botsCore) ||
          core['branch'] != botsBranch)) {
    return blocked('Playerbots requires $botsCore · $botsBranch.');
  }
  if (rule['repository'] != null &&
      repositoryIdentity(rule['repository']) !=
          repositoryIdentity(core['repository'] ?? '')) {
    return blocked('Requires core ${rule["repository"]}.');
  }
  for (final key in ['branch', 'commit']) {
    if (rule[key] != null && rule[key] != core[key]) {
      return blocked('Requires core $key ${rule[key]}.');
    }
  }
  final evidence = rule['verified'];
  if (evidence != null &&
      evidence['core_commit'] == core['commit'] &&
      evidence['module_commit'] == item['commit'] &&
      item['dirty'] == false &&
      core['dirty'] == false) {
    return (
      status: Compatibility.verified,
      reason:
          '${evidence["toolchain"]} · ${evidence["date"]} · source-reported test',
    );
  }
  if (bots || rule.isNotEmpty) {
    return (
      status: Compatibility.matches,
      reason: 'Review the exact commits and build instructions.',
    );
  }
  return (
    status: Compatibility.unknown,
    reason: 'No compatibility record for this core.',
  );
}

/// Validate the entire effective set, including local modules and modules
/// introduced outside the market. No executable instructions come from rules.
List<String> moduleProblems(Map<String, Json> modules, Json core) {
  final problems = <String>{};
  final owners = <String, String>{};
  final enabled = {
    for (final e in modules.entries)
      if (e.value['enabled'] == true) e.key: e.value,
  };
  final graph = <String, Set<String>>{};
  final aliases = <String, Set<String>>{};
  void claim(String kind, String value, String id) {
    final other = owners.putIfAbsent('$kind/${value.toLowerCase()}', () => id);
    if (other != id) problems.add('$id and $other share $kind · $value');
  }

  for (final e in enabled.entries) {
    final id = e.key, m = e.value;
    final result = assessModule(id, m, core);
    if (result.status == Compatibility.incompatible) {
      problems.add('$id · ${result.reason}');
    }
    if (m['problem'] != null) problems.add('$id · ${m["problem"]}');
    final repo = repositoryIdentity(m['repository'] ?? '');
    if (repo.isNotEmpty) claim('repository', repo, id);
    if (m['path'] != null) claim('directory', m['path'].toString(), id);
    aliases[id] = {
      id.toLowerCase(),
      if (repo.isNotEmpty) p.basename(repo).toLowerCase(),
      if (m['catalog'] != null)
        (m['catalog'] as String).split('/').last.toLowerCase(),
    };
    final configs = List<String>.from(m['templates'] ?? []);
    for (final name in configs) {
      claim('configuration', name, id);
    }
    for (final name in (m['rules']?['configuration'] ?? []) as List) {
      if (!configs.contains(name)) {
        problems.add('$id · missing template $name.dist');
      }
    }
    for (final name in (m['sql'] ?? []) as List) {
      claim('SQL file', name, id);
    }
    if (m['rules']?['database']?['contains_sql'] == true &&
        (m['sql'] as List).isEmpty) {
      problems.add('$id · declared SQL is missing from data/sql.');
    }
  }
  for (final e in enabled.entries) {
    final id = e.key, rules = e.value['rules'] as Map? ?? {};
    final conflicts = <String>{
      ...List<String>.from(rules['conflicts'] ?? []),
      if (aliases[id]!.contains('mod-ah-bot')) 'mod-ah-bot-plus',
      if (aliases[id]!.contains('mod-ah-bot-plus')) 'mod-ah-bot',
    };
    for (final other in enabled.keys.where((key) => key != id)) {
      if (aliases[other]!.intersection(conflicts).isNotEmpty) {
        problems.add('${([id, other]..sort()).join(" and ")} conflict.');
      }
    }
    final edges = graph[id] = <String>{};
    for (final dep in (rules['requires'] as Map? ?? {}).entries) {
      final target = enabled.entries
          .where(
            (other) =>
                repositoryIdentity(other.value['repository'] ?? '') ==
                dep.value,
          )
          .firstOrNull;
      if (target == null) {
        problems.add('$id · requires ${dep.key} · ${dep.value}');
      } else {
        edges.add(target.key);
      }
    }
  }
  final done = <String>{}, visiting = <String>{};
  void visit(String id) {
    if (done.contains(id)) return;
    if (!visiting.add(id)) {
      problems.add('Circular module dependency · $id');
      return;
    }
    for (final key in graph[id]!) {
      visit(key);
    }
    visiting.remove(id);
    done.add(id);
  }

  graph.keys.forEach(visit);
  return problems.toList();
}
