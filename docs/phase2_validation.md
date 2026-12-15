# P2 Windows 服务管理与进程生命周期验收记录

2026-12-13 · Windows x64 10.0.26200 · Flutter 3.50.3 · Dart 3.14.3 · MSVC 19.51

本次以 `7b97227` 上已有的 P1 工作区为基础，未创建提交。范围为[开发路线](development_roadmap.md)中的样本 C 和 R03、R04 的服务、客户端与日志部分。沿用现有首页，P3 再调整导航与布局。

## 使用与运行边界

- 保留 `arcane_launcher.exe` 同目录下的 `arcane_service.exe`。启动器每启动一个服务就启动一个独立的[宿主](../windows/runner/service_host.cpp)。关闭窗口后，宿主继续持有子进程句柄、世界服输入管道、端口及数据或日志路径锁，并消费两个输出流。没有安装系统服务，也没有按进程名结束程序的入口。
- 在 **Settings → Servers → Advanced** 选择正式配置和已初始化的 MySQL 数据目录。实时配置中的端口优先，然后使用保存的端口，最后回退到 3306、3724、8085。端口重复、路径缺失、配置模板或两个 AzerothCore 配置都明确启用认证库更新时，启动预检会阻止一键启动。认证库对应掩码值 1。需要更新全部三库时，可自行核对是否适合使用登录服 1、世界服 6。启动器不自动改动掩码。参见 [Auth 配置](https://raw.githubusercontent.com/azerothcore/azerothcore-wotlk/master/src/server/apps/authserver/authserver.conf.dist)与 [World 配置](https://raw.githubusercontent.com/azerothcore/azerothcore-wotlk/master/src/server/apps/worldserver/worldserver.conf.dist)。
- **Play** 固定实例与目标，按 MySQL、登录服、世界服顺序等待已配置的服务。就绪要求受管进程存活、监听者唯一且属于该进程、本次启动收到就绪信号。MySQL 还要收到协议握手。打开客户端前再次检查服务。**Launch Client** 单独执行客户端流程。共享客户端目录的启动操作互斥。
- **Cancel Startup** 取消等待并阻止后续步骤。已启动服务和原来运行的服务均保留，重试时复用可核验的进程。启动后每个服务最多等待就绪 3 分钟。进程退出会中断依赖它的等待。单独开关走同一套检查。
- **Stop All Services** 等待世界服、登录服、MySQL 依次退出。世界服通过输入管道接收 `server shutdown 1`（P6 修正，部分 AzerothCore 版本拒绝零秒延时）。登录服使用独立隐藏控制台，在核对控制台成员后发送 Ctrl+Break。MySQL 使用与该进程对应的 Windows 关闭事件。单项等待上限 30 秒，超时或退出异常即停止后续操作，不强制结束。已知其他实例正在使用该本机数据库端口时也会阻止停库。实现依据见 [AzerothCore 登录服](https://raw.githubusercontent.com/azerothcore/azerothcore-wotlk/master/src/server/apps/authserver/Main.cpp)、[Windows 控制台事件](https://learn.microsoft.com/en-us/windows/console/generateconsolectrlevent)和 [MySQL 8.4 源码](https://raw.githubusercontent.com/mysql/mysql-server/8.4/sql/mysqld.cc)。
- 重新打开启动器时，[Windows 探测](../lib/platform/windows/windows_services.dart)根据实例 ID、服务、端口、根目录、程序、配置、数据和日志路径定位同一登录会话中的宿主。核对 PID、创建时间、可执行文件路径与 IPv4 / IPv6 监听者，复用该次进程的就绪标记。**Observe only** 表示不能确认归属，悬停可看原因，点击刷新。未启动过的外部进程不会被接管。关闭宿主或更改映射会导致无法重连。移动目录前先正常停服。
- [日志](../lib/core/service_log.dart)按服务分开处理标准输出、标准错误和文件追加。每次文件读取最多 64 KiB，界面保留最近 500 行，每行最多 4096 个字符。处理 UTF-8 跨块和无效字节。文件 ID 或末尾内容变化时重新定位，替换文件首段仅供显示。暂停、滚动回看和选择复制均不会更改就绪检测。Windows 可用记事本打开配置的原始日志，原始文件可能含敏感值。

## 可复现验证

在仓库根目录执行以下命令。Windows 集成测试使用[专用夹具](../windows/tests/service_fixture.cpp)、临时中文路径和动态回环端口。测试程序单独编译到 `build/windows/x64/tests/Release`，随时可以重新构建。

```powershell
flutter pub get --offline
flutter analyze --no-pub
flutter test --no-pub --reporter expanded
flutter build windows --release --no-pub
cmake --build build/windows/x64 --config Release --target arcane_service service_fixture
dart run tool/windows_service_smoke.dart
```

| 验证范围 | 预期与实测 |
| --- | --- |
| [服务编排](../test/service_manager_test.dart) | 通过。全量预检、依赖顺序、端口冲突、模拟 PID 复用、数据目录互斥、外部数据库握手、阻止误停共享库、取消与进程创建交叉、超时保留与重试、异常退出中断、逆序停服。 |
| [实例和客户端](../test/instance_runtime_test.dart) | 通过。切换不会重定向服务或客户端，历史就绪行不能触发客户端。启动失败后重新启动一次，单独启动客户端保留其他指令，只清理指定缓存。 |
| [日志](../test/service_log_test.dart)与[桌面组件](../test/instance_widget_test.dart) | 通过。文件缺失、截断重写、同长度轮换、跨块中文和换行、无效字节、超长行、敏感字段隐藏、暂停和跨实例切换。 |
| [Windows 进程集成](../tool/windows_service_smoke.dart) | 通过。每种服务运行两个同名 EXE，模拟 MySQL 共享同一程序并分离数据目录。拒绝重复数据目录与不匹配的重连。逐个正常退出，另一个进程保持存活。另起 Dart 进程启动世界服并退出，在原测试进程中重连并通过原输入管道停服。三服务联合运行时验证就绪、重新创建服务管理器后复用 PID、逆序退出。 |

静态检查无问题。完整回归 54 项通过。Windows x64 Release 构建通过。本地发布包 `build/ArcaneLauncher-P2-windows-x64.zip` 取自安装清单与两个必要的 EXE。共 25 项，逐项 SHA-256 比对通过，未包含用户配置、模拟服务或旧 SQLite DLL。压缩包 SHA-256 为 `7E1C6286B3C3D3B2350043EC7B2D896305006EE9C4A01CCFF3D9FE2AC09C80FE`。

## 未验证项和回退

- 未运行真实 AzerothCore、MySQL、客户端或外部脚本。未验证真实停服刷盘、权限受限的独立样机、实际 PID 复用或其他 Fork 的控制台行为。未修改真实数据库。Windows 以外的平台只保留本次会话子进程管理，本次未构建。
- 受管 MySQL 通过显式 `--datadir`、`--port` 和 [`--no-monitor`](https://dev.mysql.com/doc/refman/8.4/en/restart.html) 绑定启动输入和实际监听进程，要求版本支持相关选项。数据库检查只读取握手，不发送账号密码、不执行 SQL，未查询 `@@datadir` 或验证数据库用户权限。使用外部数据库时留空 mysqld 程序路径，按服务配置识别数据库地址。共享数据库保护覆盖当前管理器已识别的本机依赖，无法推断外部应用的所有连接。
- 重连后可继续读取已配置的文件日志。之前的控制台输出不回放。若启动器在就绪前退出且后续缺少新的文件就绪信号，需要检查状态后正常停服再重试。缺少预期标记或关闭世界服控制台的自定义版本可能超时。
- 回退前用 P2 停止所有受管服务，确认进程已退出后备份整个便携目录。使用保留的 P1 发布目录与原有配置重新启动。P1 无法连接 P2 宿主。此次未升级实例文件格式，启动器配置备份不包含数据库或服务自身启动时执行的迁移。
