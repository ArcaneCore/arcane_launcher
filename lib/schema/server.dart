enum InstanceMode { source, prebuilt }

/// Installation evidence. Refreshing a catalog must never rewrite a checkout.
class CatalogBinding {
  const CatalogBinding(this.key, this.repository, this.branch, this.digest);
  final String key, repository, branch, digest;

  Map<String, String> toJson() => {
    'key': key,
    'repository': repository,
    'branch': branch,
    'digest': digest,
  };

  factory CatalogBinding.read(Map data) => CatalogBinding(
    data['key'],
    data['repository'],
    data['branch'],
    data['digest'],
  );
}

class ServerEntity {
  String? id;
  String root;
  String adapter;
  InstanceMode mode;
  String sourcePolicy;
  CatalogBinding? catalog;
  String sourcePath;
  String buildPath;
  String mysqlData;
  String mysqlConfig;
  int? mysqlPort;
  int? authPort;
  int? worldPort;
  String name;
  String description;
  String version;
  bool local;
  String realmList;
  String mysqldPath;
  String worldServerPath;
  String worldServerConfig;
  String worldServerLog;
  String authServerPath;
  String authServerConfig;
  String authServerLog;
  String clientPath;
  bool clearCache;
  bool active;

  ServerEntity({
    this.id,
    this.root = '',
    this.adapter = 'generic',
    this.mode = InstanceMode.prebuilt,
    this.sourcePolicy = 'developer',
    this.catalog,
    this.sourcePath = '',
    this.buildPath = '',
    this.mysqlData = '',
    this.mysqlConfig = '',
    this.mysqlPort,
    this.authPort,
    this.worldPort,
    this.name = '',
    this.description = '',
    this.version = '',
    this.local = true,
    this.realmList = '127.0.0.1',
    this.mysqldPath = '',
    this.worldServerPath = '',
    this.worldServerConfig = '',
    this.worldServerLog = '',
    this.authServerPath = '',
    this.authServerConfig = '',
    this.authServerLog = '',
    this.clientPath = '',
    this.clearCache = false,
    this.active = false,
  });

  factory ServerEntity.fromMap(Map<String, Object?> map) {
    return ServerEntity(
      id: map['id']?.toString(),
      name: map['name'] as String? ?? '',
      description: map['description'] as String? ?? '',
      version: map['version'] as String? ?? '',
      local: map['local'] == null || map['local'] == 1 || map['local'] == true,
      realmList: map['realm_list'] as String? ?? '127.0.0.1',
      mysqldPath: map['mysqld_path'] as String? ?? '',
      worldServerPath: map['world_server_path'] as String? ?? '',
      worldServerConfig: map['world_server_config'] as String? ?? '',
      worldServerLog: map['world_server_log'] as String? ?? '',
      authServerPath: map['auth_server_path'] as String? ?? '',
      authServerConfig: map['auth_server_config'] as String? ?? '',
      authServerLog: map['auth_server_log'] as String? ?? '',
      clientPath: map['client_path'] as String? ?? '',
      active: map['active'] == 1 || map['active'] == true,
    );
  }

  Map<String, String> get paths => {
    'mysqld_path': mysqldPath,
    'world_server_path': worldServerPath,
    'world_server_config': worldServerConfig,
    'world_server_log': worldServerLog,
    'auth_server_path': authServerPath,
    'auth_server_config': authServerConfig,
    'auth_server_log': authServerLog,
    'client_path': clientPath,
    'mysql_data': mysqlData,
    'mysql_config': mysqlConfig,
    'source': sourcePath,
    'build': buildPath,
  };

  ServerEntity copyWith({
    String? id,
    String? root,
    InstanceMode? mode,
    String? name,
    String? description,
    String? version,
    bool? local,
    String? realmList,
    String? mysqldPath,
    String? worldServerPath,
    String? worldServerConfig,
    String? worldServerLog,
    String? authServerPath,
    String? authServerConfig,
    String? authServerLog,
    String? clientPath,
    bool? active,
  }) {
    return ServerEntity(
      id: id ?? this.id,
      root: root ?? this.root,
      adapter: adapter,
      mode: mode ?? this.mode,
      sourcePolicy: sourcePolicy,
      catalog: catalog,
      sourcePath: sourcePath,
      buildPath: buildPath,
      mysqlData: mysqlData,
      mysqlConfig: mysqlConfig,
      mysqlPort: mysqlPort,
      authPort: authPort,
      worldPort: worldPort,
      name: name ?? this.name,
      description: description ?? this.description,
      version: version ?? this.version,
      local: local ?? this.local,
      realmList: realmList ?? this.realmList,
      mysqldPath: mysqldPath ?? this.mysqldPath,
      worldServerPath: worldServerPath ?? this.worldServerPath,
      worldServerConfig: worldServerConfig ?? this.worldServerConfig,
      worldServerLog: worldServerLog ?? this.worldServerLog,
      authServerPath: authServerPath ?? this.authServerPath,
      authServerConfig: authServerConfig ?? this.authServerConfig,
      authServerLog: authServerLog ?? this.authServerLog,
      clientPath: clientPath ?? this.clientPath,
      clearCache: clearCache,
      active: active ?? this.active,
    );
  }
}
