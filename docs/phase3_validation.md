# P3 新界面与导航架构验收记录

2026-12-13 · Windows x64 10.0.26200 · Flutter 3.50.3 · Dart 3.14.3

基于 P2 提交 `a4b5936` 的本地工作区。对应[开发路线](development_roadmap.md)的 P3、[界面设计](ui_design.md)和 R02 至 R04 中的日常运行范围。保留英文界面，测试数据包含中英文实例名和路径。

## 当前交付

| 入口 | 行为 |
| --- | --- |
| 顶栏 | 从任何页面搜索并切换实例，按名称、模式、版本、目录或连接地址筛选。可新增实例、查看跨实例操作，活动角标显示进行中数量。 |
| Home | 无实例时可导入已有目录、添加客户端或在尚未迁移时预览旧设置。选中实例后可以一键启动，按配置显示独立服务控制和启动菜单。缺少客户端时可重新指定路径。 |
| Service logs | 世界服、登录服、MySQL 分页。暂停或向上滚动时冻结可见快照，回到最新后恢复跟随。保留选中文字、打开原始日志和查看失败详情的入口。 |
| Instance info / Source & paths | 重新检查路径，展开或复制长路径。预编译实例不显示源码、编译、转换、更新或包下载操作。源码实例可查看本地源码路径、构建路径和识别出的分支、模块等信息。检查不执行构建。 |
| Configuration | 按实例 ID、服务种类和文件路径区分内存草稿。换页、换服后可返回原编辑内容。保存前复核活动实例及路径。退出前需自行保存。外部文件冲突比较和差异预览属 P9。 |
| External tools | 搜索、添加、编辑、启动、固定及移除快捷方式。旧记录缺少 `pinned` 时默认固定到首页，取消固定后仍可从工具页运行。移除快捷方式保留程序文件。 |
| Settings | 管理实例、迁移、便携路径、主题、快捷键说明和版本信息。全新设置默认深色及蓝色强调色。保留已有主题偏好，临时只读模式的修改仅本次会话有效。 |

[导航实现](../lib/feature/shell/launcher_shell.dart)使用按需创建的页面、独立焦点范围和自适应侧栏。[操作记录](../lib/model/service_activity.dart)由 [ServiceManager](../lib/feature/service/service_manager.dart) 管理，在窗口内保留全部进行中操作和最近 24 条已结束记录。显示实例名、实例 ID、操作编号、步骤、耗时和结果。记录不存放原始命令行或进程输出。关闭窗口后历史清空，P2 的受管服务仍可按原机制重连。

切换实例不改变正在运行的操作。取消启动时同时核对实例 ID 和操作编号，保留已启动的服务。等待被取消、服务存活但未确认就绪时显示 **Not ready**。进入客户端启动步骤后关闭取消入口。停止服务仍须单独操作。P4 再扩展任务队列和持久化。P5、P6 交付构建部署和完整安装向导。

## 键盘操作

| 按键 | 功能 |
| --- | --- |
| Alt+1 至 Alt+5 | 依次进入首页、实例信息、配置、工具和设置。隐藏页面保留编号且不响应快捷键。 |
| Ctrl+I、Enter | 搜索实例，选择首个匹配项 |
| Ctrl+N、Ctrl+J | 新增实例、打开或收起 Activity |
| Ctrl+F、Ctrl+S | 在配置或工具页筛选，在编辑器内保存 |
| Esc、Tab、Enter | 关闭弹窗、移动焦点、执行焦点操作。移除快捷方式与注销实例默认聚焦取消。 |

## 验证步骤

在已安装依赖的仓库根目录运行。预览命令会把 Flutter 组件渲染保存到 `build/phase3/`。样本的实例、进程、配置和工具均使用临时数据。

```powershell
flutter analyze --no-pub
flutter test --no-pub --reporter expanded
flutter test --no-pub --dart-define=ARCANE_PREVIEW=true --reporter expanded test/launcher_shell_test.dart
flutter build windows --release --no-pub
cmake --build build/windows/x64 --config Release --target arcane_service service_fixture
dart run tool/windows_service_smoke.dart
```

静态检查无问题，全部 66 项测试通过。预览模式的 10 项[界面测试](../test/launcher_shell_test.dart)也单独通过。Windows x64 Release 构建成功。

| 样本 | 预期和实测 |
| --- | --- |
| 空实例、只读状态及旧数据 | 验证了空首页提供可用入口、取消新增不写文件、只读主题切换不落盘。原迁移、导入、启动回归通过。 |
| 跨实例任务 | A 启动时切到 B，再进入工具页。Activity 仍能取消 A 的等待，B 保持选中。可从记录回到 A。[服务回归](../test/service_manager_test.dart)另验证过期编号不能取消新操作，26 个后续操作不能挤掉尚在等待的任务。 |
| 配置与快捷工具 | A 改动切换到另一配置及 B 后可恢复。保存只改 A 的文件。工具可新增、筛选、启动、取消固定、重新加载、编辑、重新固定及移除。默认回车取消删除，Tab 后回车才确认。 |
| 服务和日志 | 单项启停、一键游戏、逆序停服、失败详情、跨服务暂停及恢复通过。[长日志测试](../test/instance_widget_test.dart)在滚动回看时整体替换 500 行，原行和屏幕坐标不变，回到最新时显示新输出。 |
| 布局 | 检查 1440 × 1000、1280 × 720、1280 × 720 配 1.25 像素比、1440 × 1000 配 1.5 像素比、520 × 580 配 1.5 倍文字。480 × 400 下验证路径复制、配置搜索、新增和切换弹窗。未报告布局溢出。 |
| [Windows 集成](../tool/windows_service_smoke.dart) | 模拟 MySQL、Auth、World 同名隔离、重连、关闭，启动器退出后世界服输入管道恢复，三服务就绪、复用和逆序退出均通过。 |

## 未验证范围

- 在独立样本目录启动了本阶段的 Windows Release 窗口，查看首页、配置、实例信息与设置，确认鼠标导航、Tab 焦点和 Alt+5 切页。桌面自动化发送 Ctrl 组合键时未能稳定观察到对应操作。上述 Ctrl 快捷键已通过 Flutter 键盘事件测试，仍需实机键盘复核。此后小幅调整的日志布局、搜索回车和取消状态由组件回归及最终构建覆盖。
- 缩放由 Flutter 测试视图模拟。没有更改系统缩放、网络或用户目录权限。只读状态由注入的存储状态模拟。首页资源为本地文件，未进行物理断网或跨显示器拖动测试。
- 未启动真实游戏、数据库或模拟器。首页预览 `home.png`、`light.png` 中的进程号与输出为测试数据。Windows 集成使用临时目录、回环端口与独立的模拟程序。

## 发布与回退

本地发布包 `build/ArcaneLauncher-P3-windows-x64.zip` 共 27 项，按安装清单收集运行文件及首页横幅，另加入 `arcane_launcher.exe` 和 `arcane_service.exe`。逐项 SHA-256 比对通过。未包含用户配置、测试样本和旧版 SQLite DLL。归档 SHA-256 为 `DC43F69D97615B9702CBE41C9D3AF95015E7066F8FDA5014C8D0ED9953FFE7A3`。

回退前保存草稿，逐个实例正常停服并退出，保留完整目录副本。恢复原 P2 程序、宿主、DLL 和 `data/`，保留匹配的便携配置和实例目录。P2 会忽略工具的 `pinned` 字段，重新保存快捷方式可能丢失固定偏好。若要恢复原始设置，请使用升级前的目录副本。回退程序不会撤销手动写入的服务端配置。

## 横幅素材

内置 imagegen 文生图模式，未使用参考图。文件为 [asset/citadel.png](../asset/citadel.png)，首页按可用空间裁切，标题与按钮由 Flutter 单独绘制。原始提示词如下。

```text
Create a single original panoramic fantasy environment painting for a desktop launcher banner, very wide 3:1 landscape. A colossal, finely articulated ancient citadel with spires rises on a steep snowy ridge at the RIGHT third, luminous amber windows and banners, sweeping stone viaduct, layers of jagged alpine peaks and a faint silver moon through windblown clouds. Rich navy and indigo twilight, pale icy blue atmospheric light and a few warm sunlit edges. Dark shadowed pines and atmospheric mountains on the LEFT 45 percent, quiet low contrast space for overlay text. High-end hand-painted RPG key art with bold silhouettes, elegant sharp brushwork, intricate stone details and dramatic depth. Keep focal spires and the viaduct in the middle 60 percent vertically for a wide crop. Edge to edge scenery only, no text, no logo, no UI, no characters, no border or watermark.
```
