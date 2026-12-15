import 'package:arcane_launcher/feature/catalog/catalog.dart';
import 'package:arcane_launcher/model/config_document.dart';
import 'package:arcane_launcher/schema/server.dart';

final _private = RegExp(
  r'databaseinfo|connection|dsn|credential|account|username|user$|password|passwd|pwd|token|secret|api[._-]?key|private[._-]?key|access[._-]?key|auth[._-]?key|webhook',
  caseSensitive: false,
);
final _connection = RegExp(
  r';\d+;[^;]*;[^;]*;|://[^/\s]*@|(?:password|token|secret)\s*[:=]',
  caseSensitive: false,
);
bool sensitive(String key, [String value = '']) =>
    _private.hasMatch(key) || _connection.hasMatch(value);
String safeValue(ConfigEntry entry) =>
    sensitive(entry.key, entry.value) ? '••••••' : entry.value;

String safeComment(ConfigEntry e) {
  if (sensitive(e.key, e.value)) return '';
  final text = [...e.comments, e.inlineComment].join('\n').trim();
  return sensitive(text, text) ? '' : text;
}

String _localized(dynamic text, String language) {
  if (text is String) return text;
  if (text is! Map) return '';
  return text[language] ??
      text[language.split('_').first] ??
      text['en_US'] ??
      text['en'] ??
      '';
}

class ConfigField {
  const ConfigField(this.source, this.data);
  final String source;
  final Fields data;
  String? get type => data['type'];
  bool get basic => data['basic'] == true && data['description'] != null;
  String name(String language) => _localized(data['name'], language);
  String description(ConfigEntry e, String language) {
    final label = _localized(data['description'], language);
    if (label.isNotEmpty) return label;
    final comment = safeComment(e);
    if (comment.isEmpty) return '';
    return e.description.isNotEmpty
        ? e.description
        : comment.replaceAll(RegExp(r'^[#;]\s*', multiLine: true), '').trim();
  }

  bool matches(ConfigEntry e, String query) =>
      query.isEmpty ||
      '${e.key} ${safeComment(e)} ${data["name"]} ${data["description"]} ${data["category"]}'
          .toLowerCase()
          .contains(query);

  String get constraints => [
    if (data['min'] != null) '≥ ${data["min"]}',
    if (data['max'] != null) '≤ ${data["max"]}',
    if (data['values'] != null) data['values'].join(' / '),
    if (data['flags'] != null) ...[
      for (final f in (data['flags'] as Map).entries) '${f.key} ${f.value}',
    ],
  ].join(' · ');

  String? validate(String text) {
    final value = text.trim();
    if (type == 'boolean' && value != '0' && value != '1') {
      return 'Enter 0 or 1';
    }
    if (type == 'integer' || type == 'bitmask' || type == 'decimal') {
      final n = type == 'decimal'
          ? double.tryParse(value)
          : int.tryParse(value, radix: 10);
      if (n == null || !n.isFinite) {
        return type == 'decimal' ? 'Enter a number' : 'Enter a whole number';
      }
      if ((data['min'] != null && n < data['min']) ||
          (data['max'] != null && n > data['max'])) {
        return 'Outside range · $constraints';
      }
      if (type == 'bitmask') {
        var mask = 0;
        for (final flag in (data['flags'] as Map).keys) {
          mask |= int.parse(flag);
        }
        if ((n.toInt() & ~mask) != 0) return 'Unsupported flag · $constraints';
      }
    }
    if (data['values'] != null &&
        !(data['values'] as List).any((v) => '$v' == value)) {
      return 'Choose a listed value';
    }
    return null;
  }
}

class ConfigFields {
  ConfigFields();
  final _fields = <String, ConfigField>{};
  ConfigField operator [](String key) =>
      _fields[key] ?? const ConfigField('File', {});

  /// Module definitions require a verified owner. A filename alone cannot
  /// establish which third-party module produced it.
  factory ConfigFields.forFile(
    ServerEntity server,
    String document,
    Iterable<CatalogEntry> sources, {
    String? module,
  }) {
    final result = ConfigFields();
    final main = document == 'worldserver' || document == 'authserver';
    if (!main && module == null) return result;
    if (main &&
        server.adapter == 'azerothcore' &&
        (server.version.isEmpty || server.version == '3.3.5a')) {
      for (final item in _builtIn(document == 'worldserver').entries) {
        result._fields[item.key] = ConfigField('AzerothCore', item.value);
      }
    }
    final seen = <String>{};
    for (final entry in sources) {
      final d = entry.resource.data;
      if (!entry.source.enabled ||
          entry.resource.kind != ResourceKind.configs ||
          d['adapter'] != server.adapter ||
          d['document'] != document ||
          d['module'] != module ||
          (d['version'] != null && d['version'] != server.version)) {
        continue;
      }
      for (final field in (d['fields'] as Fields).entries) {
        final old = result[field.key];
        final data = field.value as Fields;
        if (!seen.add(field.key) ||
            (old.type != null && old.type != data['type'])) {
          result._fields[field.key] = const ConfigField(
            'Conflicting definitions',
            {},
          );
          continue;
        }
        result._fields[field.key] = ConfigField(entry.key, {
          ...old.data,
          ...data,
          for (final label in ['name', 'description'])
            if (old.data[label] is Map && data[label] is Map)
              label: <String, dynamic>{...old.data[label], ...data[label]},
        });
      }
    }
    return result;
  }

  /// Do not turn a contradictory on-disk literal into a switch or a
  /// constrained control. New edits to an originally valid field are checked.
  void checkExisting(ConfigDocument doc) {
    for (final e in doc.entries) {
      if (this[e.key].validate(e.displayValue) != null) {
        _fields[e.key] = const ConfigField('Definition mismatch', {});
      }
    }
  }
}

Map<String, Fields> _builtIn(bool world) {
  Fields field(
    String type,
    String group,
    String en,
    String zh,
    String help,
    String hint, {
    num? min,
    num? max,
    bool basic = true,
  }) => {
    'type': type,
    'category': group,
    'basic': basic,
    'name': {'en_US': en, 'zh_CN': zh},
    'description': {'en_US': help, 'zh_CN': hint},
    if (min != null) 'min': min,
    if (max != null) 'max': max,
  };
  return {
    if (world) ...{
      'RealmID': field(
        'integer',
        'realm',
        'Realm ID',
        '服务器编号',
        'Match the realm list entry.',
        '与登录库中的服务器编号保持一致。',
        min: 1,
      ),
      'PlayerLimit': field(
        'integer',
        'realm',
        'Player limit',
        '玩家人数上限',
        'Maximum number of concurrent players.',
        '限制同时在线的玩家数量。',
      ),
      'MaxPlayerLevel': field(
        'integer',
        'character',
        'Maximum player level',
        '玩家最高等级',
        'Highest level a character can reach.',
        '玩家角色可以达到的最高等级。',
        min: 1,
        max: 255,
      ),
      'DataDir': field(
        'string',
        'paths',
        'Game data',
        '游戏数据目录',
        'Directory containing maps and DBC files.',
        '地图与 DBC 文件所在的目录。',
      ),
      for (final (key, en, zh) in [
        ('XP.Kill', 'Kill XP', '击杀经验'),
        ('XP.Quest', 'Quest XP', '任务经验'),
        ('XP.Explore', 'Exploration XP', '探索经验'),
        ('Drop.Money', 'Money drops', '金钱掉落'),
        for (final (quality, label) in const [
          ('Poor', '粗糙'),
          ('Normal', '普通'),
          ('Uncommon', '优秀'),
          ('Rare', '精良'),
          ('Epic', '史诗'),
          ('Legendary', '传说'),
          ('Artifact', '神器'),
        ])
          ('Drop.Item.$quality', '$quality item drops', '$label物品掉落'),
      ])
        'Rate.$key': field(
          'decimal',
          'rates',
          '$en multiplier',
          '$zh倍率',
          'Scales ${en.toLowerCase()}. A value of 1 keeps the base rate.',
          '调整$zh。设为 1 时使用原倍率。',
          min: 0,
        ),
    },
    (world ? 'WorldServerPort' : 'RealmServerPort'): field(
      'integer',
      'network',
      'Listening port',
      '监听端口',
      'TCP port for incoming connections.',
      '接收连接的 TCP 端口。',
      min: 1,
      max: 65535,
    ),
    'BindIP': field(
      'string',
      'network',
      'Listen address',
      '监听地址',
      'Network interface used by the service.',
      '服务监听的网络接口地址。',
    ),
    'MaxPingTime': field(
      'integer',
      'database',
      'Database ping interval',
      '数据库心跳间隔',
      'Minutes between database pings.',
      '两次数据库心跳之间的分钟数。',
      min: 0,
    ),
    'LogsDir': field(
      'string',
      'paths',
      'Log directory',
      '日志目录',
      'Leave empty to use the working directory.',
      '留空时使用服务工作目录。',
    ),
    'Updates.AutoSetup': field(
      'boolean',
      'database',
      'Automatic setup',
      '自动初始化',
      'Allow initial database setup.',
      '允许服务执行数据库初始化。',
      basic: false,
    ),
    'Updates.EnableDatabases': {
      ...field(
        'bitmask',
        'database',
        'Database updates',
        '数据库更新',
        'Select databases updated on startup.',
        '选择启动时更新的数据库。',
        basic: false,
      ),
      'flags': {
        '1': 'auth',
        if (world) ...{'2': 'characters', '4': 'world'},
      },
    },
  };
}
