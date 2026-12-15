# P9 配置管理增强验收记录

2026-12-15 · Windows x64 · 基于 `1348911` 的本地工作区 · 对应[路线图](development_roadmap.md) P9 和 R11。

## 操作入口

- **Alt+3 → Configuration** 选择 World Server 或 Auth Server。**Alt+2 → Modules → Configs** 打开模块活动文件。三个入口共用[配置编辑器](../lib/widget/config_form.dart)。
- **Basic** 展示有可靠说明的常用项。**Full** 展示键名、说明、行号、类型、来源、范围和模板外标记。点 **中文** 切换字段语言。搜索支持原键、注释、中英文名称与说明。点行号进入 **Source**，查看原文前会提示明文风险。
- **Ctrl+S** 打开脱敏差异，核对实例与文件后选择 **Confirm save**。切换实例或关闭模块面板会在当前会话保留草稿。刷新图标提供比较和放弃操作。关闭整个启动器前请保存。
- **Templates** 只读对比主配置及模块的本地模板，预览新增文件、默认值、注释、模板外键和疑似改名。**Apply changes** 确认整批补齐。已有值保持原样。单项恢复按钮只把模板值写入草稿。目录中的建议默认值不会写入文件。

## 验收覆盖

| 场景 | 验证方式 |
| --- | --- |
| 原文、键与行号 | [配置管理测试](../test/config_management_test.dart)使用首行带 BOM 的赋值，混合 CRLF 与 LF、缩进、引号内的注释字符、行内注释、重复键、未知字段及末尾无换行。无编辑时逐字节比对，再将击杀倍率从 `1` 改为 `2.5`，只替换对应字面值 |
| 元数据与类型 | 加载实际本地 v1 目录，验证版本、适配器、模块归属、翻译、冲突回退、布尔、整数、小数、枚举、范围与更新位。替换世界服模块模板或让两个已编译模块声明同一模板后拒绝同步 |
| 用户操作与保密 | [视图测试](../test/config_views_test.dart)检查中文搜索、开关与数字输入、源码错误跨视图保留、取消保存、恢复单项、外部改写后比较及重载、非法 UTF-8 只读。敏感字段和[服务日志](../test/service_log_test.dart)使用测试凭据验证遮蔽 |
| 实例隔离 | [主界面](../test/launcher_shell_test.dart)和[模块窗口](../test/module_widget_test.dart)覆盖键盘保存与文件确认。A 的草稿在活动实例为 B 时拒绝写入，切回 A 后只能保存原目标。删除、外部改写及以相同字节和修改时间重建文件都会触发冲突 |
| 锁与恢复 | 用实际打开的 Windows 文件句柄阻止预检。第二个文件替换前注入故障，验证第一个原件和备份字节相同，清单记录最后成功目标。模拟回滚前发生第三方改写，保留现场和待恢复标记，拦截之后的写入 |
| 服务端约束 | 验证默认 `DataDir` 建议、空日志目录、Appender 与覆盖路径、自定义 SQL 引用保留。只有两份活动配置都使用相同的 `127.0.0.1`、已登记端口、同一实例内存在的认证库目录，且 World 更新位已启用时才提供独立确认。样本使用临时目录，未连接用户数据库 |

## 复现

```powershell
flutter analyze --no-pub
flutter test --no-pub --reporter expanded --concurrency=2 --dart-define=ARCANE_PREVIEW=true --dart-define=ARCANE_PREVIEW_DIR=build/phase9-ui --dart-define=ARCANE_BUILD_SMOKE=true --dart-define=ARCANE_LIVE_CATALOGUE=true
flutter build windows --release --no-pub
```

静态分析通过，170 项测试全部通过。配置管理新增 14 项模型、目录和文件测试及 4 项界面测试。全量回归包括实际 CMake 和 MSVC 小型项目构建、官方目录 HTTPS 联调及 78 张界面截图。截图输出到 `build/phase9-ui/`，新增中文基础视图、源码问题、保存预览、冲突比较和模板审计 5 个样本。

完整演练需要 Windows x64、Git、CMake、MSVC 和 Windows SDK。离线运行时去掉 `ARCANE_LIVE_CATALOGUE`。

## 发布包

Windows x64 Release 归档 `build/ArcaneLauncher-P9-windows-x64.zip` 共 18,701,000 字节。按本次 CMake 安装清单和两个 EXE 打包，共 23 项，逐项 SHA-256 一致。旧版本留下的空 `native_assets.json` 不在本次安装清单中。解压到独立空目录，从其他工作目录启动，窗口标题为 Arcane Launcher，响应正常，关闭后退出码为 0。

归档 SHA-256 为 `404263BCB24D70D9BEA1CBC805F81FDE6346FB9C1D0C56FEDC1F31BA248F8164`。

## 恢复与边界

配置备份在实例的 `backups/config-*/`。备份可能包含明文，限制访问并与公开的程序归档分开存放。出现 `.arcane/operations/config.json` 时，先停服并依照[恢复步骤](config_management.md#模板审计与同步)核对备份和磁盘状态。人工核对完成前请勿清除记录或回退程序。

对于没有部署回执的导入实例，需要用户确认相邻模板适配当前版本。无法核对模块归属时保留文本编辑。疑似改名只提示，不搬移用户值。真实断电恢复、任意历史备份选择和整机迁移留给 P10。回退到 P8 前先保存草稿、完成未决操作，保留实例、配置和备份。P8 无法解析新增的配置元数据字段，请同时保留可供旧版使用的目录快照。
