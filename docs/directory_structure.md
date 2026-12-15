# 目录结构与便携化

[文档索引](README.md) · [实例管理](instance_management.md) · [编译与部署](build_system.md)

## 便携化验收场景

在 Windows x64 上正常停止实例和 MySQL，退出启动器，将 `D:\Arcane` 整体复制到 `E:\Games\Arcane`。从工作目录不同的快捷方式打开。断网且未安装编译工具时，应能找到目录内的实例、设置、工具、模块记录和备份，并启动运行依赖齐全的现有服务。测试前确认副本的数据库和端口不会与原实例冲突。

外部客户端、外部实例、用户自行选择的工具和系统组件需要单独检查。迁移前列出这些引用，迁移后提供重新定位。复制一个仍在写入的数据库目录不构成可用备份。

打开 **Alt+2 → Backups & recovery → Move** 检查当前实例的操作记录、SQL、MySQL 和数据路径。**Check portable paths** 汇总实例、个人工具和依赖的外部引用。迁移时保留 `backups/` 与 `.arcane/operations/`，缺少清单或回执时启动器无法确认历史恢复点。见 [P10 换盘演练](phase10_validation.md)。

## 启动器根目录

```text
Arcane/
├── ArcaneLauncher.exe            名称示意，根目录以实际 EXE 为准
├── flutter_windows.dll
├── data/                         Flutter 运行资源
├── config/
│   ├── settings.yaml             主题、语言、默认行为
│   ├── instances.yaml            实例索引与选中 ID
│   ├── applications.yaml         外部工具
│   ├── environment.yaml          编译环境首选目录
│   └── sources.yaml              扩展源、启用状态及有效快照摘要
├── instances/                    默认实例根
├── tools/                        按版本存放 Git、CMake 等
├── libraries/                    按组件、版本、架构区分共享只读文件
├── storage/
│   ├── tasks/                    每项环境任务的 JSON 记录
│   ├── locks/                    任务所有权及并发资源锁
│   ├── versions/                 各实例的自动构建授权和版本证据
│   └── profiles/                 外部实例无法写入元数据时的本地记录
├── cache/                        下载、资源目录缓存及临时文件
└── logs/                         启动器日志
```

以 `Platform.resolvedExecutable` 所在目录确定根。[YamlStore](../lib/util/yaml_store.dart) 和资源目录使用路径服务。迁移时保留 `cache/catalog/`，断网时仍可根据 `config/sources.yaml` 的摘要读取已确认的目录。便携路径报告包含本地扩展源和本地 Git 仓库。

启动器管理的持久化数据全部归入便携目录。迁移 [SharedPreferenceUtil](../lib/util/shared_preference_util.dart) 中的主题与深色选项后，日常读写使用 `settings.yaml`。根目录不可写时说明失败路径，保留只读查看和重新定位，不静默切换到用户系统目录。

## 源码实例布局

```text
instances/AzerothCore/
├── .arcane/
│   ├── instance.yaml             实例参数
│   ├── modules.yaml              期望的模块清单
│   ├── deployment.json           已部署清单
│   ├── operations/               未完成操作与恢复记录
│   ├── cmake/                    启动器生成的依赖路径文件
│   ├── workspace/
│   │   ├── local/                本地源码快照及构建目录
│   │   ├── remote/               远程源码快照及构建目录
│   │   ├── objects/              隔离的核心 Git 对象
│   │   └── modules/              逐次获取的 Git 模块副本
│   ├── staging/<buildId>/        候选文件与 manifest.json
│   └── logs/
├── code/                         用户可编辑的 Git 工作区，含 modules/
├── build/                        本地手动编译缓存
├── core/
│   ├── authserver.exe
│   ├── worldserver.exe           同目录放运行库
│   ├── configs/                   含 modules/
│   ├── data/                      maps、vmaps、mmaps、dbc、Cameras
│   ├── tools/                     提取工具和 dbimport
│   └── sql-source/                已部署版本的 SQL 根
│       ├── data/sql/
│       └── modules/<name>/data/sql/
├── database/                     独立 my.ini、数据目录与数据库日志
├── client/                       可选的本地客户端
└── backups/<backupId>/           程序、配置、数据库与清单
```

获取 Git 模块或准备构建时才创建相应工作区。迁移时保留 `.arcane/modules.yaml` 及引用的受管副本，外部本地模块需另外保留并核对路径。预编译实例不生成 `code/`、`build/`、后台源码或候选构建目录。导入外部安装时记录真实路径，保留现有 `deps-portable/` 和 `database/mysql-<version>/data/` 布局。

## 路径规则

| 数据 | 基准与解析 |
| --- | --- |
| `config/instances.yaml`、`applications.yaml` 内的内部路径 | 相对启动器根，示例 `instances/AzerothCore` |
| `instance.yaml` 的服务、配置、数据库和客户端路径 | 相对实例根，示例 `core/configs/worldserver.conf` |
| `modules.yaml` 的本地模块路径 | 相对实例根，示例 `code/modules/mod-range-loot` |
| 服务端配置内的相对路径 | 由适配器按该服务实际工作目录解析，AzerothCore 默认 `core/` |
| 明确由用户选择的外部路径 | 单独标记 `external`，存绝对路径并列入迁移报告，找不到时重新绑定 |
| 远程清单内的资源路径 | 限定在该源的索引根，不能授权访问本机任意目录 |

保存内部路径统一使用 `/`，调用 Windows 工具时转换为平台路径。含空格、中文和不同盘符的路径均要测试。写入、替换、解包或清理前解析实际边界，检查分隔符、盘符、父级跳转、链接与目录联接。用户外部引用不授予递归清理权限。只清理由当前操作创建、且仍位于预期父目录的临时对象。

## 迁移与共享

1. **扫描旧配置。** 从用户确认的原目录只读加载 `servers.yaml`、`applications.yaml` 和旧主题。原始文件保留，生成迁移预览。按旧 ID 与规范化路径去重，记录迁移版本，重复启动不重复导入。
2. **转换引用。** 内部路径改为相对路径，外部路径保留标记。保留现有名称、客户端、登录地址、日志覆盖和活动选择。无活动项时提示确认默认实例。
3. **写入并验证。** 对启动器自有文件先备份，同目录写临时文件、解析校验、替换，再重读。多个文件按操作记录提交，失败恢复旧索引。未完成的迁移可继续或撤销。
4. **换机后检查。** 校验新根目录、外部引用、进程锁、可用空间、工具和依赖，重新解析服务路径。已在运行的其他实例只读探测。出现旧绝对路径时预览修正，不批量改写用户配置。

共享已校验的 Git、CMake、Boost、OpenSSL、MySQL 程序和下载缓存。版本并存，更新不覆盖仍被引用的目录。数据库数据、运行配置、模块源码、构建缓存和备份按实例隔离。首版地图与 DBC 默认独立。清理页只将可重新获取的内容列为缓存，未提交源码、唯一候选、操作日志与备份不能随缓存删除。

## 需要在 Windows 样机上验证的边界

- 本次样本的 `build/revision.h` 包含原机器的源码、MySQL 客户端、CMake 和构建目录绝对路径。部署时准备匹配 SQL，验证 `SourceDirectory`、`MySQLExecutable` 对运行时查找的实际影响。导入实例无法确定 SQL 来源时先报告，禁止擅自使用远端最新版。
- [CMake 缓存文档](https://cmake.org/cmake/help/book/mastering-cmake/chapter/CMake%20Cache.html)说明缓存包含完整路径。根路径、生成器、工具集或依赖版本改变时生成新的构建目录。保留用户的旧构建文件，未经确认不删除。
- [微软的 MSVC 安装说明](https://learn.microsoft.com/en-us/cpp/overview/acquire-msvc?view=msvc-170)提供构建工具安装路径。首期在目标机检测 MSVC 和 Windows SDK，缺失时申请系统级安装。免安装编译工具链尚未验证，不能承诺复制目录后立即编译。
- 私有 Git 凭据和机器绑定授权单独处理。迁移报告提示哪些操作需重新认证。便携包中的数据库、配置和备份可能含有私密信息，不自动打包上传。
