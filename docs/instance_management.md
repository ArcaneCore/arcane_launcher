# 实例与服务管理

[文档索引](README.md) · [目录规则](directory_structure.md) · [更新策略](update_strategy.md)

覆盖 R01、R02、R03、R04、R08。

## 实例身份

实例是服务进程、配置、数据、候选版本和备份的归属单位。使用创建时生成的稳定 ID。改名、换盘或切换活动项不改变 ID。以下 `acore-main` 为简写示例。

```yaml
schema_version: 1
active_id: acore-main
instances:
  - id: acore-main
    root: instances/AzerothCore
    location: internal
  - id: acore-test
    root: 'E:/Servers/Test'
    location: external
```

`config/instances.yaml` 只登记位置和选择。通常由实例下的 `.arcane/instance.yaml` 保存详情。外部安装不便写入时，在 `storage/profiles/<id>/` 保存同格式记录，路径基准仍为实例根。若两处都有记录，以索引明确选中的位置为准，冲突时提示选择，禁止静默合并。

### 源码实例示例

```yaml
schema_version: 1
id: acore-main
name: AzerothCore
adapter: azerothcore
definition: arcane/emulators/azerothcore-wotlk
mode: source
source_policy: managed
repository:
  url: https://github.com/azerothcore/azerothcore-wotlk.git
  branch: master
paths:
  source: code
  build: build
  runtime: core
  mysql_data: database/data
  client: client/Wow.exe
services:
  mysql:
    port: 3306
    executable: database/mysql-8.4.4/bin/mysqld.exe
  auth:
    port: 3724
    executable: core/authserver.exe
    config: core/configs/authserver.conf
    log: core/Auth.log
  world:
    port: 8085
    executable: core/worldserver.exe
    config: core/configs/worldserver.conf
    log: core/Server.log
client:
  realm_list: '127.0.0.1'
  clear_cache: true
build:
  configuration: RelWithDebInfo
  parallel: auto
  targets: [world, auth, tools]
update:
  auto_check: true
  auto_fetch: true
  auto_build: true
  auto_deploy: false
```

示例使用实例内的 MySQL 程序。使用共享程序时改为按 `libraries/` 中的版本标识解析，数据目录仍独立。端口是示例，导入时读取实际配置并核对，不强制写回默认值。`auto_deploy` 固定为 `false`，拒绝开启无人部署的定义或配置。

`mode` 可取 `source` 或 `prebuilt`。`source_policy` 仅源码实例适用，可选 `managed`、`developer`。策略变更只调整后续任务，不切分支、不改文件。预编译实例不提供转换功能。只有客户端的旧记录仍可单独启动游戏，不强制补全本地服务。

## 三个建档入口

| 入口 | 校验和写入规则 |
| --- | --- |
| 源码安装 | 选择新目录、定义、仓库、分支与客户端。预览组件和下载来源后执行[首次安装](build_system.md)。非空目录改走导入检查 |
| 本地预编译包 | 用户自备本地文件，首版提案支持 ZIP。先检查条目、展开大小、目标路径冲突，再解压到新目录。只读探测，不执行包内安装脚本。失败保留原归档 |
| 已有目录 | 选择根目录，生成探测报告。源码工程、运行目录都能独立识别。确认后登记映射，无需重新安装。没有源码的实例直接按预编译管理 |

移除实例默认只注销登记。展示该操作会保留的内容，包括源码、归档、数据库、备份和外部引用。正在部署或恢复时阻止注销。复制目录造成 ID 重复时，先让用户选“重新定位原实例”或“登记为副本”，副本分配新 ID 并检查共享路径及端口。

## 既有 AzerothCore 导入演练

以 `D:\Simulators\AzerothCore` 为参考。先读取已有明确映射，再检查已知布局，最后才做限深扫描。相比当前 [ServerDiscovery](../lib/util/server_discovery.dart) 的首次命中规则，新方案应排除 `build/`、`backups/`、`.arcane/workspace/`、`staging/`、缓存以及其他实例。多个有效候选一并列出。

| 发现项 | 应显示的结果 |
| --- | --- |
| `core/worldserver.exe` 和 `core/authserver.exe` | 以 `core/` 为工作目录，优先使用 `core/configs/*.conf`。只有模板时标记待创建 |
| `Appender.Server`、`Appender.Auth` 和空 `LogsDir` | 按该布局识别 `core/Server.log`、`core/Auth.log`，不假设所有日志位于 `configs/` |
| `database/mysql-8.4.4/bin/mysqld.exe` | 检查配套数据目录、端口和实例身份，保留原位置，不初始化 |
| `code/.git`、`code/CMakeLists.txt`、`build/CMakeCache.txt` | 显示源码来源、分支和构建缓存位置。程序缺少可核验的版本信息时显示未知 |
| `code/modules/` | 发现一个独立 Git 仓库和两个本地目录，已编入状态需由构建清单或运行证据确认 |
| 客户端与遗留脚本 | 识别用户指定的客户端。保留 `setup.ps1` 及历史备份，不运行脚本 |

首次导入运行中的环境只探测，不接管未知进程。既有源码用户建议先用 `developer` 策略，用户可以选择托管。若实例暂不能确认数据库、SQL 根或模块来源，只限制依赖这些信息的操作，仍可查看配置与日志。

## 服务生命周期

```text
已停止 → 启动中 → 就绪 → 停止中 → 已停止
           │         │         │
           └────── 失败或超时 ──┘
无法证明归属 → 仅观察，保留进程
```

1. 一键启动先固定实例 ID，校验可执行文件、服务配置、端口和互斥操作。已就绪的同实例服务复用，其他进程占用端口时显示冲突。
2. 启动 MySQL，检查目标进程拥有监听端口并能连接到预期数据目录。外部数据库只验证连接，不随实例停止。
3. 按适配器确定的顺序启动登录服和世界服。涉及数据库迁移时明确唯一的认证库更新者并串行启动。记录启动时的日志偏移，结合进程存活、端口归属与本次就绪信号。旧日志中的 ready 行无效。
4. 必需服务全部就绪后才启动客户端。若用户选择单独启动客户端，只检查客户端条件。先按设置处理指定缓存、更新登录地址，等待文件操作完成。保留其他指令，写入失败时提示原因。
5. 停服时先正常关闭世界服和登录服，等待退出并刷新数据，再关闭本实例独占的数据库。超时保留进程及数据，显示阻塞项。不要用进程名批量结束程序。

### 归属、日志与错误处理

P2 由[服务管理器](../lib/feature/service/service_manager.dart)固定实例与启动输入。[Windows 宿主](../windows/runner/service_host.cpp)保留子进程句柄、标准输入及输出管道。[系统探测](../lib/platform/windows/windows_services.dart)用实例、服务、路径、数据目录和端口定位该宿主，再检查进程创建时间、PID、程序路径和监听者。PID 复用或证据不足时不得发送停止操作。已验证场景及限制见 [P2 验收记录](phase2_validation.md)。

使用有超时和取消机制的等待任务，退出事件立即取消对应等待。启动失败列出已启动服务和失败步骤，不停止原本在运行的服务。日志按实例和服务增量读取，处理截断、轮换、编码及文件缺失。限制界面内存，保留打开原日志的入口。

## 验收

- 两个实例使用同一 MySQL 程序和不同数据目录。切至 B 后停止 A，B 的进程和日志保持不变。
- 现有目录中同时存在正式版、旧备份及编译输出。导入选中正式程序，取消导入后原目录文件摘要不变。
- 世界服在启动中退出，旧日志包含成功行。一键启动显示失败，不打开客户端，也不无限等待。
- 预编译实例可以编辑配置、启动工具和查看模块资料。执行层同样拒绝源码操作。
