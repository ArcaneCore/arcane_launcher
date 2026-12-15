# P6 安装向导验收记录

2026-12-15 · Windows x64 10.0.26200 · Flutter 3.50.3 · Dart 3.14.3 · Visual Studio 18 · MySQL 8.4.4

基于启动器提交 `8a3299e` 的本地工作区，未创建提交。范围对应[路线图](development_roadmap.md)的 P6 以及 R02、R05、R08、R11 的初装部分。完整配置编辑增强仍属于 P9。

## 入口与使用

空首页直接提供三个入口。已有实例时，按 **Ctrl+N**、选择 **Switch instance → Add instance** 或打开 **Settings → Instances → Add instance**。向导独占当前窗口，沿用首页场景、字体、主题和金色主按钮。窄窗把步骤和进度放进表单标题，操作区固定。关闭或按 Esc 返回原页面。手动登记、仅登记客户端及旧设置迁移仍可单独使用。

| 操作 | 行为与确认 |
| --- | --- |
| **Install from source** | 选择 AzerothCore 的 HTTPS 或本地 Git 仓库、分支、空目录及三个端口。检查磁盘、权限和共享工具链。可单独复检或确认补装组件。按需指定模块目录、仓库和分支。**Build instance** 会运行所选源码的构建逻辑，只使用可信来源。 |
| **Review setup** | 构建完成后，选择与 Data 目录同级的客户端程序。预览提交、模块、文件、数据库、客户端和端口。**Confirm installation** 开始提取和初装。三项服务通过就绪检查后正常停止，选择 **Register & go home** 登记并激活。 |
| **Local ZIP** | 核对路径、文件数、解压量及 SHA-256。**Extract ZIP** 解压到新目录。检查程序和配置后选择 **Register package**。始终按预编译管理。不会运行归档脚本、安装编译环境或启动服务。取消登记保留已解压文件和原包。 |
| **Import directory** | 只读探测实例路径、配置、数据库、日志、源码及模块。修正歧义，检查外部路径，按可用模式选择管理方式。**Confirm import** 只写启动器档案。相同根目录不能重复登记。 |
| **Extract data** | 在 **Instance info** 或 **Source & paths** 选择全部或部分数据。先停止世界服。仅使用实例自带的匹配工具，缺少工具时提示补齐。 |

## 数据保护与继续

- [安装管理器](../lib/feature/installation/installation_manager.dart)固定实例和输入，复用任务队列与服务维护锁。**Activity** 显示进度、耗时、取消和日志。关闭向导后任务可以继续。退出启动器后重新进入 **Install from source → Resume**，核对当前阶段再继续。安装完成前保持目录原位，并保留启动器的 `storage/installations/` 与实例的 `.arcane/`。缺客户端时可保留已构建候选，不写正式程序和数据库。
- [ZIP 检查](../lib/feature/environment/package_cache.dart)限制 100,000 个条目，本地包展开上限 64 GiB。支持存储和 Deflate。拒绝越界、Windows 特殊文件名、路径冲突、链接、加密条目和本地包中的启动器元数据。输出逐项校验长度和 CRC，再复核归档摘要和空目录。摘要只用于判断文件是否改变，用户仍需确认包的来源。
- [数据提取](../lib/feature/installation/extraction.dart)按选择运行基础提取、VMap 提取和组装、MMap 生成。工具在独立工作目录执行。单独生成 mmaps 会复制现有 maps 和 vmaps。仅替换已验证的数据集。旧数据保存在 `backups/extract-<taskId>/`，中断记录位于 `.arcane/extraction.json`。发生中断时，先在 **Extract data** 核验并恢复上次数据。无法确认摘要时保留现场。
- [配置生成](../lib/feature/installation/configuration.dart)只创建缺失文件，保留模板格式和模块默认值。初装只绑定本机。认证库由 Auth 更新，角色和世界库由 World 更新。已有配置发生外部改动时停止并提示核验。安装期间不改客户端，日后点击 Play 时按实例设置处理登录地址。
- [MySQL 初始化](../lib/feature/installation/database.dart)仅在新建的空暂存数据目录执行，初始化时禁用网络。为管理员和服务用户分别生成随机凭据。服务用户仅获得三个本地库权限。凭据保存在 `database/admin.cnf`、`database/service.cnf` 及相关服务配置中，须妥善保护整个实例和备份。重试核对数据库标识、配置摘要、监听者、实际目录、端口、账户和库名。意外存在的数据库会阻止初始化。未完成启动验证时，可先停止经核实属于该次安装的进程。

## 验证结果

```powershell
flutter analyze --no-pub
flutter test --no-pub --reporter expanded --concurrency=2 --dart-define=ARCANE_PREVIEW=true --dart-define=ARCANE_PREVIEW_DIR=build/phase6-ui --dart-define=ARCANE_BUILD_SMOKE=true
flutter build windows --release --no-pub
```

静态分析无问题，125 项测试全部通过。生成 63 张界面截图，包含[向导测试](../test/wizard_test.dart)的 8 张。验证了 1440 × 1000、1280 × 720、480 × 400、深浅主题、字号放大、键盘、关闭和取消、旧目录无损登记、已保存构建恢复、混有源码的 ZIP 强制预编译管理。

[安装测试](../test/installation_test.dart)通过独立 Git 仓库、可选模块和真实 CMake、MSVC 小工程验证空目录建档。测试夹具模拟五类有效输出、数据库和进程，注入端口冲突、残缺目录、损坏 CRC、工具缺失、取消、外部改写、重命名后的记录中断、验证失败与重试。确认旧文件受到保护，重试不重复初始化，不在服务验证前提交部署记录。

### Windows 实机样本

[源码演练](../tool/windows_source_smoke.dart)和[数据库演练](../tool/windows_install_smoke.dart)均使用独立临时目录。复现时先将下列 PowerShell 变量设为可信本地 Git 仓库、各依赖目录及已固定摘要的归档路径。最后一个源码演练参数是尚不存在的绝对输出路径。省略它只验证候选。数据库演练的第二个参数可省略，此时只验证 MySQL。

```powershell
dart tool/windows_source_smoke.dart $repo master $boost $openssl $mysql $newOutput
dart tool/windows_install_smoke.dart $mysqlZip $newOutput
```

| 样本 | 实测 |
| --- | --- |
| 本地 AzerothCore `1aea2d10804eb0c0b94e825a394e6724bb2ecffd` | 临时克隆、完整 RelWithDebInfo 编译及候选核验通过。含 Auth、World、五个工具、运行库、模板和 8,019 个 SQL 文件，共 8,038 个文件。未修改原仓库。 |
| 真实 map_extractor | 空测试客户端没有语言数据，工具返回 0。启动器检查到缺失 Map.dbc，拒绝发布。原 DBC 和客户端内容保留。 |
| 隔离 MySQL 和真实 Auth | 使用 P4 固定摘要的 MySQL 包，随机回环端口。验证生成配置、独立账户、认证服就绪、实际数据目录与本地 realm。正常停服后再次启停数据库，重复初始化被拒绝。 |
| 完整 SQL 导入 | 实测 dbimport 对带空格的绝对配置路径报错。改用程序工作目录下的相对配置路径后导入成功，核实认证库 account、角色库 characters 和世界库 creature_template 三张表。此演练单独调用 dbimport，向导中的日常更新职责仍由 Auth 和 World 分担。 |
| 发布包 | `build/ArcaneLauncher-P6-windows-x64.zip` 包含此次 CMake 安装清单和两个 EXE，共 23 项。逐文件比较 SHA-256 通过。解压到独立目录打开，窗口标题为 Arcane Launcher，响应正常，正常关闭退出码为 0。未打包服务端、测试库、截图或本地用户配置。 |

归档 SHA-256 为 `A2B656E774AE12D1223CF145276577B6E3C3FE26608FF01794AEE0C6DAC16AEF`。

### World 停服修复

首包宿主发送 `server shutdown 0`。本机 AzerothCore 的 `cs_server.cpp` 中，`HandleServerShutDownCommand` 对非正延时返回 `LANG_BAD_VALUE`，世界服继续运行。修正后的[服务宿主](../windows/runner/service_host.cpp)发送 `server shutdown 1`，并检查管道是否写入完整指令。30 秒等待上限和超时保护保留。

[Windows 夹具](../windows/tests/service_fixture.cpp)模拟拒绝零秒并继续监听。[集成演练](../tool/windows_service_smoke.dart)验证一秒倒计时、同名服务隔离、关闭启动器后重连和三服务逆序停止。静态分析、125 项自动化测试及 Release 构建通过，未对玩家实例执行停服。

修复包 `build/ArcaneLauncher-P6-world-fix-windows-x64.zip` 共 24 项，逐项 SHA-256 核对通过。归档 SHA-256 为 `3B5DEB745CCF6C2065D48AC99F2C393871F0F0CE9D4600F16C86F3D91E43B78C`。旧宿主会在启动器退出后继续工作。升级前先正常停服，再退出启动器并更新程序，保留原有配置和数据。下次启动 World 时使用新的 `arcane_service.exe`。

### 限制与回退

未使用真实游戏客户端提取全量数据，未运行携带有效地图的真实 World 或登录游戏。未执行玩家实例变更、全新系统工具安装、物理断电、系统级 DPI 切换或公网 Fork 联调。源码与 ZIP 均由用户指定，第三方程序仍以当前用户权限运行。

回退前先完成未决安装、提取恢复和部署恢复，正常停服并退出。保留便携配置、实例、任务记录与备份，再还原 P5 版本的启动器、服务宿主、DLL 和 data 目录。P5 无法继续 P6 的未完成任务。注销仅移除登记，保留实例文件。
