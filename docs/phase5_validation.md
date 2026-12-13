# P5 源码更新与部署验收记录

2026-12-13 · Windows x64 10.0.26200 · Flutter 3.50.3 · Dart 3.14.3 · Git 2.56.1.windows.2 · CMake 4.3.3

基于 P4 提交 `05ed48b` 的本地工作区。对应[开发路线](development_roadmap.md)的 P5 和[产品需求](product_requirements.md)的 R06、R07、R12。

## 使用

1. 在已有的 AzerothCore 源码实例中打开 **Source & paths → Versions**。本阶段支持独立的 `code/` 和 `core/` 布局。预编译实例和通用适配器没有构建入口。导入不会授权运行构建脚本。
2. **Inspect local** 离线检查当前目录。**Check updates** 还会把同名的 origin 分支和本地 HEAD 获取到独立的 Git 仓库。显示分支、提交、领先和落后数量、变化文件、上次成功检查时间、候选及已核验的部署记录。无法确认部署时显示未知。检查失败保留原候选。
3. 在 **Build options** 选择全部、世界服、登录服或工具，可选清理重编、重新生成工程和并行数。**Build local code** 包含当前工作树和本地模块。**Prepare remote** 固定本次检查的远端提交，沿用经确认的本机模块副本。核对代码来源、模块和摘要后选择 **Build candidate**。进度及日志见 **Activity**。
4. 使用托管策略的实例通过干净检查后，可单独确认 **Enable automatic preparation**。按所选间隔检查，可设置服务运行期间延后。开发者策略或未授权实例不自动构建。更换来源、模块变化、工作树不干净、游离 HEAD、无跟踪分支、冲突、分叉和历史改写都会暂停自动推进。重新检查及授权前需核对原因。已部署或已有校验通过的相同候选会跳过重复构建。
5. **Review deployment** 核对实例、构建摘要、服务和 PID、数据库、模板键差异、配置改动、SQL 及备份范围。首次接管时，若原配置依赖 `code/` 或 SourceDirectory 为空，须自行确认该源码目录确实包含旧程序的配套 SQL。无法确认时取消。只有 **Confirm deployment** 发起发布。新远端提交不会替换已选候选。
6. 有未完成操作时先检查 **Activity**，正常停止剩余服务，再到 **Source & paths → Review recovery**。确认恢复点、数据库和数据损失区间后执行 **Confirm recovery**。恢复后服务保持停止，核对现场后再启动。

## 文件和事务边界

- [源码检查](../lib/feature/version/source.dart)使用 Git 只读状态查询，不在开发仓库执行 fetch、切换、合并或暂存。独立的 Git 模块核验顶层目录。存在 `.arcane/modules.yaml` 时按清单核对路径、来源、分支和指定提交，缺失启用项会中止。未提供清单时按 `modules/*/src` 和已有缓存的显式禁用项准备。实际启用列表还要匹配本次生成的世界服工程。
- [构建器](../lib/feature/version/builder.dart)在 `.arcane/workspace/{local,remote}/` 下分别管理快照和 CMake 缓存。本地文件集合不变时只刷新变化文件。条件变化时使用新的构建目录，保留原有 `build/`。只运行配置和目标编译，按白名单复制 EXE、运行库、配置模板和 SQL，避免全局安装带入旧目标。第三方 CMake 代码仍有当前用户的系统权限，仅对可信源授权。
- [候选清单](../lib/feature/version/candidate.dart)保存在 `.arcane/staging/<buildId>/manifest.json`。构建完成后生成，带源码、模块、目标、工具版本、选项、文件 SHA-256 和 SQL、模板摘要。启动器的 `storage/versions/` 保留构建回执、上次远程检查及独立授权。保留目录和回执才能再次预览。候选或正式文件摘要不符会阻止发布。
- [预览](../lib/feature/version/plan.dart)和[发布](../lib/feature/version/deployment.dart)分离。确认后重新加锁核对计划。服务器更新正常停止 World、Auth 和 MySQL，按操作 ID 在 `backups/` 内备份被替换文件、旧 SQL、模板、活动配置、模块清单、旧部署记录和完整数据库。未列入变更的客户端、地图、日志与用户配置保留。只改已预览的 SourceDirectory，将服务绑定到 `./sql-source`。模板审计仅给出键名，不自动增补默认值或改数据库更新职责。
- [数据库冷备份](../lib/feature/version/database.dart)限已有本地独占的 `database/.../data`、同一实例内的 my.ini 和三个可辨认的本机库。核对服务归属和端口，停库后检查数据文件占用，复制前后比较源目录和备份摘要。必须确认无外部写入方、外置表空间或独立密钥依赖。整库恢复会同时还原该 MySQL 下所有库。外部或已知共用数据库不支持部署。单服务更新须能确认保留程序来自相同提交和快照，且共享 SQL 与 DLL 不变。工具单独部署不操作服务和数据库。
- `.arcane/operations/pending.json` 先记录意图，再切换文件。备份不完整不发布。迁移前的部分替换按新旧摘要撤回。启动验证前标记 SQL 可能已执行，核对新日志、端口归属与就绪状态，成功后恢复原有运行集合并提交 `.arcane/deployment.json`。不确定时禁止普通启动和配置保存，不自动重试迁移。确认恢复后将失败文件及迁移后的数据保留在原备份的 `rescue/` 下，校验还原结果后归档操作记录。

## 复现与结果

```powershell
flutter analyze --no-pub
flutter test --no-pub --reporter expanded --dart-define=ARCANE_BUILD_SMOKE=true
flutter build windows --release --no-pub
dart tool/windows_database_smoke.dart 'D:\Packages\mysql-8.4.4-winx64.zip'
```

最后一行的 ZIP 路径换成本机归档位置。静态检查无问题。开启 Windows 编译样本后全部 102 项测试通过。未传编译开关时跳过需要完整 Visual Studio 的样本。

| 样本 | 实际结果 |
| --- | --- |
| [独立 Git 仓库](../test/source_test.dart) | 快进、分叉、冲突、改写历史、断网、游离 HEAD、暂存和未跟踪文件、被忽略的本地模块及独立 Git 模块均按保护条件处理。检查工作区、跟踪引用和索引无意外变更 |
| [CMake 和 MSVC](../test/build_test.dart) | 实际生成和编译小型 C++ 多目标工程。全量、世界服、登录服、工具、增量、清理、去重和篡改安装前缀测试通过。安装脚本设为必定失败，构建未调用它 |
| [部署故障](../test/deployment_test.dart) | 在备份、部分文件替换、切换完成、服务验证等阶段注入失败。模拟 SQL 错误、角色和模块变化、损坏备份、过期预览及重启。确认未获验证不提交，配套恢复保留失败现场 |
| [独立 MySQL](../tool/windows_database_smoke.dart) | 使用 P4 固定的本地 ZIP 和临时数据目录，关闭 TCP 与 MySQL X，仅用随机命名的 Windows 共享内存。创建认证、角色、世界、模块四个测试库，正常停库并校验 172 个文件。将主键 42 改为 99 并增加列，停库恢复后重新打开，四个库均恢复原列和数值 42。临时目录已清理 |
| [界面与配置保护](../test/version_widget_test.dart) | 窄窗选项、取消构建授权、切换为预编译实例、部署中写入保护、过期草稿保护通过 |

## 发布包、限制与回退

Windows x64 Release 构建成功。按安装清单及两个程序制作 `build/ArcaneLauncher-P5-windows-x64.zip`，27 个文件逐项核对 SHA-256 通过。归档 SHA-256 为 `413A201B95FBE845C1F1A3E8B1F8CA54568DA812F42970F275064962D3BD892E`。

- 未编译完整 AzerothCore 或运行真实游戏服务。编译样本使用测试运行库文件，部署编排使用模拟进程。真实 MySQL 演练单独验证冷备份和恢复。未执行玩家实例升级、物理断电、磁盘实际耗尽或网络私库认证演练。未验证自定义 Fork、外部表空间、复制或加密存储。
- 取消或中断可留下独立缓存、临时文件或无清单的暂存目录，不会标记为可发布版本。不要删除未完成事务、唯一的候选或配套备份。备份包含敏感配置和完整数据，应按私密资料保管。
- 回退启动器前先用 P5 完成或恢复未决部署，正常停服并退出，备份便携目录和实例。还原 P4 配套程序、服务宿主、DLL 和 `data/`。P4 不识别 P5 的启动拦截和恢复记录。仅替换启动器无法撤销服务端 SQL 或恢复玩家数据。
