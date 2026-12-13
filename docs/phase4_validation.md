# P4 环境管理与任务系统验收记录

2026-12-13 · Windows x64 10.0.26200 · Flutter 3.50.3 · Dart 3.14.3

基于 P3 提交 `1fcd75f` 的本地工作区。对应[开发路线](development_roadmap.md)的 P4、[产品需求](product_requirements.md)的 R05 和[环境准备](build_system.md)。

## 使用与边界

- 打开 **Settings → Environment**，选择 **Check environment**。AzerothCore 源码实例使用自己的首选目录，并检查已有 `deps-portable/`、`tools/`、MySQL 路径和 `database/mysql-*/`。其余场景检查共享环境。导入、切页和启动游戏均不触发工具检测。检查会运行现有 Git、CMake 和 Visual Studio 工具，只对可信目录操作。
- 用 **Choose folder** 指定安装根目录。首选目录不兼容时继续检查实例、启动器共享目录和系统安装。界面列出版本、实际路径、可用空间、包大小和提权提示。**Portable paths** 列出外部或缺失的首选目录，以及本次会话检测到的外部依赖。
- 缺失时选择 **Review install** 或 **Local package**，核对目标、文件、来源及 SHA-256。每个组件独立确认、安装与重试。本地包须与清单匹配，离线安装 Boost 时把 `innoextract-1.9-windows.zip` 放在安装包旁。MySQL 仅准备程序和开发文件。启动器不创建数据库、改配置或替换已有服务。
- **Activity** 或 **Ctrl+J** 可查看任务 ID、实例、步骤、耗时、确定的下载进度和日志。启动等待仍使用 P2 的取消逻辑。环境任务等待确认时不占用资源锁，执行前再次检查实例与输入摘要。切换实例不改变既有任务的目标。

## 验证过的 Windows x64 组件

[内置清单](../lib/feature/environment/dependencies.dart)固定包名、下载地址、字节数、SHA-256、处理方式及必要文件。下列版本是本阶段实测快照。后续源码版本的兼容性仍需按具体构建验证。

| 组件 | 发布来源和检查结果 |
| --- | --- |
| Git | [MinGit 2.56.1.2](https://github.com/git-for-windows/git/releases/tag/v2.56.1.windows.2) 解包，检查签名、x64 和实际版本输出 |
| CMake | [Kitware 4.3.3](https://github.com/Kitware/CMake/releases/tag/v4.3.3) 解包，检查签名、版本和 Visual Studio 生成器 |
| Visual Studio | [微软 Build Tools 17.14.46 清单](https://github.com/microsoft/winget-pkgs/blob/master/manifests/m/Microsoft/VisualStudio/2022/BuildTools/17.14.46/Microsoft.VisualStudio.2022.BuildTools.installer.yaml) 对应的引导程序通过摘要和 Authenticode 验证。使用 vswhere 找到本机 MSVC 14.51.36231、MSBuild 18.7.1.23011 和 Windows SDK 10.0.26100.0，编译并链接包含 Windows 头文件和 C++ 标准库的 x64 程序 |
| Boost | [1.85.0 VC143 x64](https://sourceforge.net/projects/boost/files/boost-binaries/1.85.0/) 由校验后的 [innoextract 1.9](https://constexpr.org/innoextract/) 提取。未运行 Boost 安装器。检查头文件版本及 filesystem、program_options、iostreams、regex 库 |
| OpenSSL | [FireDaemon 3.5.10 LTS ZIP](https://www.firedaemon.com/download-firedaemon-openssl) 提取 x64 与 ssl 目录，检查头文件版本、导入库、运行库和 legacy provider。也识别已有的 VC/x64/MD 布局 |
| MySQL | [Oracle 8.4.4 ZIP](https://downloads.mysql.com/archives/community/) 检查开发文件、运行库、客户端、服务端和 mysqldump，未启动任何数据库进程 |

## 持久化与取消

[队列](../lib/core/task_queue.dart)默认最多同时运行两个任务。依赖必须成功，同一实例的环境任务及相同安装包串行。跨进程竞争同一便携目录中的锁时提示稍后重试。任务记录写入 `storage/tasks/<id>.json`，操作日志写入 `logs/tasks/<id>.log`，约 64 KiB 轮换并保留上一份。重启时只将已无所有者的未完成记录标记为中断，不自动执行或继承安装批准。重试关联原 ID，重新解析当前定义和首选目录。

[下载器](../lib/feature/environment/package_cache.dart)限制 HTTPS 重定向、长度和超时。下载到独立的 `.part`，校验通过才发布到 `cache/downloads/`。重新使用缓存前复核摘要。未实现断点续传。哈希计算、ZIP 解压和签名检查在独立 isolate 执行。取消时中止下载或可终止进程，等待正在进行的散列或解压结束并清理临时输出，保留通过校验的完整缓存。

[安装器](../lib/feature/environment/dependency_installer.dart)在 `cache/staging/<id>/` 检查必要文件后，以目录重命名发布到 `tools/` 或 `libraries/`。发布及复检时暂不接受取消。复检失败时撤回本次发布。系统安装需单独确认，交给 [Windows 安装接口](../lib/platform/windows/installer.dart)后，在微软窗口内取消。系统组件可能需要额外下载和重启。

## 复现

```powershell
flutter analyze --no-pub
flutter test --no-pub --reporter expanded
flutter build windows --release --no-pub
dart tool/windows_environment_smoke.dart --online
```

[Windows 环境验证](../tool/windows_environment_smoke.dart)也可将 `--online` 换成一个或多个存放清单原名文件的本地目录。两种模式都在中文、空格临时目录中执行并清理。五个便携包的在线获取、解包、发布和复检通过，本地包复跑通过。引导程序仅检查摘要和签名。

- [队列测试](../test/task_queue_test.dart)覆盖并发互斥、依赖失败、取消、等待确认、中断恢复、未知格式保护和脱敏。
- [环境测试](../test/environment_test.dart)覆盖损坏缓存、无可信摘要、签名失败、下载或验证中取消、空间不足、越界 ZIP、缺少必要文件、复检失败回退、跨实例和路径持久化。
- [界面测试](../test/environment_widget_test.dart)覆盖检测、确认与取消、任务重试、查看日志、迁移报告和窄窗共享环境。

## 发布结果

静态检查无问题，全部 84 项测试通过，Windows x64 Release 构建成功。按安装清单加上启动器和服务宿主制作 `build/ArcaneLauncher-P4-windows-x64.zip`，共 27 项，逐项比对 SHA-256 通过。发布包不包含测试包、个人配置或数据库。归档 SHA-256 为 `D2CFDAD479111EA1FAEA4F925AB2AA192400C7857678DD7D206B8ECC856FD7B3`。

## 未验证范围与回退

- 未在空白系统执行 UAC 提权、完整 Visual Studio 安装、重启或卸载。安装器返回成功但工具仍缺失的情形使用测试替身验证。未编译模拟器或操作真实服务与数据库。
- 强制结束进程或断电可能留下独立的暂存目录或部分下载，重启后不会作为有效安装或缓存使用。排除其他进程占用后，可以按中断任务 ID 核对残留。系统级变更须通过 Visual Studio Installer 检查。
- 回退前结束任务、正常停服并退出，备份便携目录。恢复匹配的 P3 程序、宿主、DLL 和 `data/`，保留用户配置及实例。P3 忽略新增的环境首选项、任务记录及工具缓存，不会撤销系统级安装。
