# P10 恢复与发布验证

2026-12-15 · Windows x64 · 基于 `681c1e1` 的工作区，对应[路线图](development_roadmap.md) P10 和[产品需求](product_requirements.md) R01 至 R12。

**范围**　本轮在同一台 Windows 电脑的两个盘符和独立临时目录内演练。独立 Windows 样机验收保留为发布前检查项。演练使用隔离的服务、构建工程和数据库，没有启动或改写玩家实例。

## 使用方法

1. **Alt+2 → Backups & recovery** 打开当前本地实例。先保存或放弃草稿，正常停止服务。**History** 按时间列出恢复点、类型、大小、文件数量和可识别的版本。列表读取元数据，打开预览时再核对实际文件摘要。旧版无回执或无法识别的目录保留在原处。
2. **Back up configs** 备份实例内的 World、Auth 和相邻模块活动配置。**Server & database** 适用于可核实的 AzerothCore 布局，包含程序、配套 SQL、模板、配置、模块及部署记录、独占 MySQL 数据目录。需先确认没有外部写入方、外置表空间或独立密钥。未能证明归属时停止操作。外部引用、开发仓库、游戏客户端、地图和日志需另行保管。
3. 选择恢复点，检查实例、时间、文件增删、脱敏配置差异和涉及的库。**Confirm restore** 会保留当前现场。整库恢复会覆盖该 MySQL 下的所有库，恢复点之后的新角色、交易等不会自动合并。完成后服务保持停止。核对后从首页启动。
4. 中断后回到 **History** 复核未完成的恢复、配置写入或部署。数据提取中断时使用 **Extract data → Restore**。启动器不会自行重放数据库迁移。第三方又修改过的文件、归属不明或备份校验失败时应保留现场并单独检查。
5. **Storage** 默认不选中任何内容。可选择有完整证据的旧备份、较早候选、未改动的受管构建缓存和已校验的内置依赖下载包。**Review cleanup** 逐项列出路径、大小与删除影响，再次确认才删除。各类最新恢复点、仍有关联的部署、保留候选、来源不明或夹带额外文件的目录受保护。清理共享下载可能令其他实例下次安装时需要重新下载。
6. **Move** 检查固定 SQL、MySQL 和数据路径以及未完成操作。**Check portable paths** 汇总外部客户端、个人工具和运行依赖。先正常停服、退出启动器，再复制整个便携目录。外部路径要单独重定位。不要同时启动原目录与使用相同数据库或端口的副本。

## 恢复依据

[恢复管理器](../lib/feature/recovery/recovery.dart)使用任务队列和跨启动器的实例维护锁。提交前复查实例、路径、进程、磁盘空间、文件与备份摘要。取消预览不会替换文件。文件清单仅允许已识别的目标，链接和越界路径会阻止操作。配置备份和数据目录可能包含明文凭据，请限制访问。

| 目录或记录 | 用途 |
| --- | --- |
| `backups/<操作 ID>/manifest.json` | P5 部署前的文件及配套数据库，复核原操作回执和旧 SQL 依赖 |
| `backups/config-*/changes.json` | P9 配置原件、修改前后摘要、可能需要撤回的新增文件 |
| `backups/extract-*/data.json` | P10 起为单独提取时留下的旧数据集记录来源、原目录和摘要。缺少清单的旧副本保留 |
| `backups/snapshot-*/manifest.json` | 手动或恢复前的安全副本，配套回执保存在 `.arcane/operations/`。数据库替换还会保留移出的目录。空间预检含安全副本和重新暂存开销 |
| `.arcane/operations/restore.json` | 未完成恢复，引用目标、安全副本、身份与阶段。校验成功后记录为 `recovered-<操作 ID>.json` 并清除待处理标记 |

[恢复过程](../lib/feature/recovery/restore.dart)记录每批写入和数据库替换进度。重启后目标必须仍与原件或已批准的恢复内容一致。半份临时数据库会移到 `incomplete-*` 留存，从通过校验的备份重新暂存。校验失败不会显示成功。程序仅核对文件、数据库目录及配置的一致性，业务数据是否正确仍需启动验证。

## 本机演练与覆盖

| 需求 | 证据及边界 |
| --- | --- |
| R01、R04 | [跨盘脚本](../tool/windows_release_drill.ps1)在 D 盘创建带中文、空格和相对路径的 P9 副本。复制至 C 盘临时目录后改名保留原件，解压升级 P10，从不同工作目录启动。验证实例 ID、主题、内部工具、模块配置、数据文件和 P9 恢复点。GUI 子进程限制工具搜索路径，HTTP 和 HTTPS 代理指向不可用的回环端口。[验证进程](../tool/windows_release_smoke.dart)禁用 Dart HTTP 客户端。没有断开整机网络 |
| R02、R03 | [建档](../test/instance_import_test.dart)、[向导](../test/wizard_test.dart)和[服务管理](../test/service_manager_test.dart)覆盖多实例和预编译能力限制。[原生宿主演练](../tool/windows_service_smoke.dart)检查同名进程、端口、重连、World 倒计时和逆序停止。迁移副本上三个原生回环夹具全部就绪并正常退出 |
| R05 至 R07 | [环境](../test/environment_test.dart)、[任务](../test/task_queue_test.dart)、[源码](../test/source_test.dart)与[实际 CMake 构建](../test/build_test.dart)覆盖摘要错误、重试、缓存、候选和开发目录保护。没有在本机重新安装编译器 |
| R08 至 R10 | [安装](../test/installation_test.dart)、[目录](../test/catalog_test.dart)、[模块](../test/module_test.dart)覆盖初装、已有数据保护、独立提取、目录离线快照、官方 HTTPS 接入和多个 C++ 样本的一次构建。自动化测试使用夹具，真实客户端结果见下文 |
| R11 | [配置管理](../test/config_management_test.dart)核对跨实例草稿、文件身份与敏感信息。[恢复测试](../test/recovery_test.dart)验证原始字节、旧备份、损坏配置、占用文件、外部修改、磁盘不足、只清理勾选项及保留用户内容 |
| R12 | [部署历史](../test/deployment_test.dart)从已完成的部署恢复，注入数据库暂存不全及替换后再次中断，验证保留现场、续接、配套恢复和反向恢复。跨盘脚本在文件替换后令 Dart 进程以 73 退出。新进程识别中断、拦截启动、复核并完成恢复，随后再次打开 Release 窗口。磁盘不足通过注入剩余容量模拟 |
| R12 真实数据库 | [MySQL 演练](../tool/windows_database_smoke.dart)校验固定版本 8.4.4 归档，独立初始化，关闭 TCP 与 MySQL X，仅使用随机命名共享内存。历史恢复点校验 179 个文件。认证、角色、世界和模块四库主键由 42 改为 99 并增加列。恢复后重新打开，四库均恢复原列和数值 42，程序版本样本、SQL、模块配置和安全副本一致。演练使用程序文件样本和真实 MySQL |

## 本机真实客户端联调

2026-12-15 在提交 `1afaf38` 上使用同一台 Windows x64 电脑。复制用户提供的客户端运行文件和 33 个 MPQ，单独复制配套的 AzerothCore 服务程序、工具、配置模板与 8,019 个 SQL 文件。仅使用本机回环地址和全新 MySQL 8.4.4 数据目录，未导入玩家数据库、账号配置或已有服务端地图。测试副本预先将语言目录和客户端配置指向本机。

| 验证项 | 实测结果 |
| --- | --- |
| 客户端版本 | 可执行文件 3.3.5.12340。zhCN、enCN 语言包的组件元数据为 13930，认证库包含两种版本，测试 realm 配置为 12340 |
| [数据提取](../lib/feature/installation/extraction.dart) | 分三次提交地图、碰撞、寻路任务，五类数据全部通过校验。共 22,553 个文件，3,321,046,966 字节，无空文件。两个语言目录各有 245 个 DBC 和一份组件说明，另有 5,774 个地图文件、14 个镜头文件、12,493 个 VMAP 目录文件、98 个寻路地图头和 3,682 个寻路分块 |
| [数据库初始化](../lib/feature/installation/database.dart) | AuthServer 注册本地 realm。dbimport 完成后按 `information_schema.tables` 统计认证库 22 张表、角色库 110 张表、世界库 314 张表。初始角色数为 0，生物模板 29,945 条 |
| WorldServer 预检 | 地图和碰撞文件就位后，WorldServer 首次加载耗时 35 秒。控制台创建普通测试账号，正常停服后重启 MySQL 可查到该账号 |
| 登录前恢复 | [恢复管理器](../lib/feature/recovery/recovery.dart)备份 8,680 个文件，共 2,189,389,703 字节。新增一张含数值 91 的测试表并修改 World 配置，恢复后标记表消失、配置摘要一致。三个服务重启后测试账号、realm、角色数和生物模板数均符合预期 |
| 一键启动与登录 | 直接调用首页的 [GameViewModel.startGame](../lib/view_model/game_view_model.dart)，核实启动器持有三个就绪进程并写入根目录 realmlist.wtf，随后启动客户端。用户在客户端登录本地 AzerothCore。创建 1 级侏儒战士 Lumiver，进入寒脊山谷，正常登出返回角色列表。客户端退出码为 0，启动器逆序停止服务 |
| 数据持久化 | 重启 MySQL，查到角色 GUID 1、在线时长 65 秒、离线状态和 5 条物品记录。客户端语言目录已预设为回环地址，本轮未验证含外部地址的语言目录能否自动切换 |
| 带角色恢复 | 另建 8,680 个文件、2,189,387,571 字节的完整恢复点。再次新增测试表、修改 World 配置并还原。重启全部服务后通过 SQL 比对角色身份、种族、职业、等级、地图、区域、坐标、在线时长、登出时间，以及 5 条物品的背包、槽位、实例编号、模板编号和数量。与备份前完全一致，配置摘要一致，测试表不存在。恢复后未再次通过客户端登录 |
| 收尾 | 两次恢复均保留安全副本，回执均为 `verified`，未遗留待恢复标记。停服后确认测试进程数及三个端口的监听数均为 0 |

**快速重启修复**　登录前首次恢复后，Auth 已监听本机 3724 并写出 `Added realm`，启动器仍等待新日志直至超时。默认的 `Appender.Auth=2,5,0,Auth.log,w` 会截断日志。若在两次轮询之间写完，日志读取器会将整段内容视为历史。现在[启动计划](../lib/emulator/service_plan.dart)对已有且与跟踪路径匹配的默认 Auth 日志使用子进程环境变量 `AC_APPENDER_AUTH=2,5,0,Auth.log,a`。历史保留在同一文件中，文件会随启动次数增长。[Windows 宿主](../lib/platform/windows/windows_services.dart)保留已有环境变量，磁盘配置不变。修复后重启和一键启动均通过，旧标记仍无法单独触发就绪。见[服务回归测试](../test/service_manager_test.dart)。

## 发布包和检查结果

联调前的 P10 验收通过静态分析和 185 项测试。共输出 85 张界面截图到 `build/phase10-ui/`，[恢复界面测试](../test/recovery_widget_test.dart)覆盖新建、历史、脱敏恢复、清理、迁移、中断提示和 480 × 400 窗口下 1.5 倍字号。

联调前 Windows x64 Release 候选包共 18,773,533 字节。[打包脚本](../tool/package_windows.ps1)按 CMake 安装清单及两个 EXE 收集 24 个文件，逐项 SHA-256 校验通过。归档不含测试服务、用户配置、数据库、备份或截图。

归档 SHA-256 为 `96810FF76D76862DF7B93229BA8C75FDBB02A133E5507FC18A2F3A2A0823B146`。

本次含 Auth 修复的 `build/ArcaneLauncher-P10-windows-x64.zip` 共 18,773,833 字节，23 个运行文件逐项核对通过。归档 SHA-256 为 `49C440EEB178C5F9031D19EFA9A1949AE915CA9B0E02F54A044C6ED1002A814D`。此包不包含客户端、联调脚本、账号或测试实例。修复后静态分析及 185 项本地测试通过。本轮启用 `ARCANE_BUILD_SMOKE`，新增 Auth 重启用例，未启用在线目录测试或重新生成截图。

## 复现

在受信任的 Windows 项目目录中执行。使用本机固定摘要的 MySQL 归档设置 `$mysqlZip`。跨盘脚本需要 P9 便携 ZIP，默认将测试副本放在另一盘的用户临时目录。输出文件已存在时先保留旧归档，再生成新包。

```powershell
flutter analyze --no-pub
flutter test --no-pub --reporter expanded --concurrency=2 --dart-define=ARCANE_PREVIEW=true --dart-define=ARCANE_PREVIEW_DIR=build/phase10-ui --dart-define=ARCANE_BUILD_SMOKE=true --dart-define=ARCANE_LIVE_CATALOGUE=true
flutter build windows --release --no-pub
cmake --build build/windows/x64 --config Release --target service_fixture arcane_service
dart tool/windows_service_smoke.dart
dart tool/windows_database_smoke.dart $mysqlZip --history
./tool/package_windows.ps1
./tool/windows_release_drill.ps1
```

## 独立 Windows 样机待验收

- [ ] 在另一台干净的 Windows x64 样机记录系统、运行库、盘符与安装路径，确认无需编译工具即可启动现有实例。
- [ ] 物理断网，使用不同工作目录打开迁移副本，确认外部引用可重定位、缓存目录可浏览、内部服务可运行。确认实际换机后的 SQL 和 MySQL 路径。
- [ ] 用独立数据副本重复版本升级、恢复中断、配套恢复和查询核对。记录真实断电、磁盘耗尽与恢复行为，避免在玩家实例上执行。
- [ ] 用匹配的客户端数据验证完整提取、真实 World 就绪与登录。复核 Windows 系统缩放、键盘可达性和全新工具链安装。

## 回退

先结束或恢复未决操作，正常停服并退出。保留当前整个便携目录和实例副本。程序回退时一并还原原版 EXE、宿主、DLL 与 data。P9 不处理 P10 的待恢复标记和安全副本，未决恢复必须先在 P10 完成。服务程序和数据库如有变化，先确认对应的完整恢复点，避免单独替换 EXE。
