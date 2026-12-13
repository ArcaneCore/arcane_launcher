# P1 便携化与实例管理验收记录

2026-12-13 · Windows x64 10.0.26200 · Flutter 3.50.3 · Dart 3.14.3

本次验证基于 `7b97227` 上的工作区变更，未创建提交。范围按[开发路线](development_roadmap.md)的 P1 划分，覆盖 R01 的启动器本地状态与 R02 的已有目录导入、登记和切换。源码安装和本地包安装向导在 P6。

## 使用和存储

- 整体解压 Windows 发布目录，从任意起始位置运行 `arcane_launcher.exe`。默认路径由[路径服务](../lib/core/portable_paths.dart)从可执行文件定位。开发构建也使用生成的 EXE 所在目录。
- 首次启动有旧数据时显示预览。若旧文件在原快捷方式的起始目录，使用 **Settings → Servers → Import legacy settings** 选择该目录。确认才写入便携配置。没有活动项时需要在预览中指定默认实例。Windows 旧主题读取原程序标识 `com.example/arcane_launcher` 下的偏好文件，不再调用会创建目录的偏好插件。
- **Settings → Servers → Add Server** 只读扫描已有目录。检查候选、日志、数据库和客户端后保存。可以仅登记客户端。源码项目默认使用 developer 策略，缺少源码按预编译模式登记。导入不执行脚本、下载、编译或初始化数据库。
- [实例仓储](../lib/feature/instance/instance_repository.dart)使用 `config/instances.yaml` 记录稳定 ID、根、资料位置和活动选择。导入时读取已有 `.arcane/instance.yaml` 映射，登记后统一把资料保存在启动器的 `storage/profiles/<id>/instance.yaml`，避免改变被导入的目录。注销保留资料和原目录。遇到仍在使用的副本 ID 可重新定位或另建 ID。注销后再次导入时保留旧资料，另分配 ID。
- 主题和快捷方式分别使用 `config/settings.yaml` 与 `config/applications.yaml`。索引和工具相对启动器根，服务路径相对实例根。位于启动器内、实例外的共享路径标为 `launcher`，外部绝对引用标为 `external`。换盘前在 **Settings → Portable paths** 查看缺失或外部路径。关闭服务和启动器后复制整个文件夹，在 Servers 和 Apps 中重新选择外部位置。
- 客户端缓存清理需在实例中勾选。启动器仅控制当前会话创建的进程。切换选择不会停服，日志面板的历史快照不参与就绪判断。

## 可复现验证

在仓库根目录执行以下命令。本机已缓存依赖。

```powershell
flutter pub get --offline
flutter analyze --no-pub
flutter test --no-pub --reporter expanded
flutter build windows --release --no-pub
```

| 用例 | 预期与实测 |
| --- | --- |
| [样本 A 与存储](../test/portable_state_test.dart) | 通过。旧 YAML 与偏好样本未被改写。中文、空格、重复 ID、目录去重、无默认项、空文件、错误格式和重复确认均覆盖。将 C 盘临时树复制到 D 盘构建目录，移走原树、改变工作目录、重新创建依赖并加载状态，内部引用、主题及活动 ID 有效。外部客户端和工具可重新绑定。 |
| [故障与恢复](../test/portable_state_test.dart) | 通过。目录联接越界写入被拒绝。用普通文件占用资料目录使迁移中断，已写文件回滚，重试成功。模拟遗留操作日志，启动时恢复原索引。更高版本只读，过期写入受阻。只读会话用模拟状态验证。 |
| [样本 B](../test/instance_import_test.dart) 与[通用发现](../test/server_discovery_test.dart) | 通过。正式程序优先，构建、备份及其他实例被排除，多个候选可以改选。日志基准为运行目录。识别嵌套 MySQL、端口、Git 分支与一个 Git 模块及两个本地模块。模板标注待创建，已部署版本未知。扫描、登记和重新导入前后逐个比较原文件字节。 |
| [实例隔离](../test/instance_runtime_test.dart) | 通过。模拟同名进程。A 启动过程中切到 B，只启动 A 的客户端，停止 B 不影响 A，配置草稿不能跨实例写入。历史就绪行不会启动客户端。 |
| [桌面组件](../test/instance_widget_test.dart) | 通过。取消预览不登记、不改原目录。已保存的选择、路径报告和客户端编辑入口可用。 |

完整回归共 34 项通过，包含原有配置文档、表单和组件测试。静态检查无问题。Windows x64 Release 构建通过。测试使用本地夹具和模拟进程，未执行外部 `setup.ps1`，未启动实际服务、修改真实数据库或加载真实安装进行导入。

本次本地发布包为 `build/ArcaneLauncher-P1-windows-x64.zip`，按 Windows 安装清单加启动器 EXE 打包。共 24 项，逐项 SHA-256 比对通过，不含用户配置、数据库和旧构建残留的 SQLite DLL。压缩包 SHA-256 为 `8B1828E7DDBF84A783687FD7C2FC797B68B94602F4FA74F1341B47BB60B0157D`。

## 限制与回退

独立断网样机、真实只读卷、系统运行库缺失、真实服务换盘后的 SQL 与 MySQL 绝对路径、重启后的进程归属及正常停服未验证。路径报告只覆盖登记的文件和目录。Windows 进程重新识别、端口归属和优雅退出仍属于 P2，部署与恢复验证在后续阶段。

启动器自有 YAML 在替换前保存相邻的 `.bak`。存在 `config/pending.json` 时，启动器检查记录并回滚未完成的写入。发现目标被外部修改时保留现场并报错。人工回退前先关闭服务及启动器并保存整个便携目录的副本。可在独立目录用旧程序和原有 YAML 恢复旧版启动器设置。旧版无法读取后续新增的便携配置。启动器设置备份不包含数据库和用户编辑的服务配置。
