# P8 模块管理验收记录

2026-12-15 · Windows x64 10.0.26200 · Flutter 3.50.3 · Dart 3.14.3 · Git 2.56.1.windows.2

以 `1f8dfe0` 为基线的本地工作区，未创建提交。对应[路线图](development_roadmap.md) P8 及 R07、R09、R10。首批目标是使用独立 `code/` 目录的 AzerothCore 静态 C++ 模块。

## 入口与操作

- **Alt+2 → Modules → Market** 从已启用的 P7 快照读取列表。首次使用在 **Settings → Extension sources** 刷新。支持按仓库、名称、中文介绍搜索，按兼容状态筛选，点列表右侧图标加入比较。详情列出来源、要求、冲突、模板、SQL 和手工步骤。遇到 [Playerbots 专用核心](https://github.com/mod-playerbots/mod-playerbots#installation)不匹配时可打开预填的新实例向导，原实例仓库不变。
- **My modules → Inspect modules** 核对本地目录、Git 顶层、提交、修改和内容摘要。可独立检查更新、固定当前提交、重新选择分支、添加 Git 仓库或登记独立本地目录。扫描后可在市场详情对相同 Git 仓库或用户明确选择的本地模块附加说明。已确认的描述和兼容规则保留在实例中。
- **Changes** 可逐项撤销。选择复核时获取独立 Git 副本，确认提交、启停、保留、移除、依赖、配置和数据库影响。**Save plan** 保存期望清单。**Build World** 或 **Build all** 保存并只提交一个构建任务。变更后重新核对自动准备授权。编译失败保留已保存的选择，可在此直接复核重试。
- 在 **Source & paths → Review deployment** 复核候选和备份范围，再独立确认部署。世界服单目标发布需已有相同核心提交和核心文件摘要的认证服，且共享库与核心 SQL 匹配。早期版本缺少这些证据、首次部署或核心变更时选择 **Build all**。部署预览列出模块 SQL 和缺失的活动配置。只为缺失的模块配置复制模板，保留原有值。
- **Disable** 或 **Remove** 都要重新构建、部署后才会改变运行程序。原始目录、配置、数据库表和备份保留。需要回收空间时使用 **Clean unused** 单独复核。仅处理有本启动器记录、已解除引用且全目录摘要未变的 Git 副本。
- **Configs** 可编辑与 World 配置相邻的 `modules/*.conf`。不写入 `.dist` 模板。预编译实例只提供市场浏览和配置编辑。

## 数据与验证

[模块管理器](../lib/feature/modules/module_manager.dart)与[版本管理器](../lib/feature/version/version_manager.dart)共用每实例的任务锁和构建回执。预览、确认与构建复核已有输入及拟启用来源。`.arcane/modules.yaml` 保存期望状态，`.arcane/workspace/modules/` 保存独立 Git 副本。提交前核验原清单摘要，再通过临时文件替换。[构建器](../lib/feature/version/builder.dart)核对生成工程模块列表，记录编译目标、模块提交、模板和 SQL。模块管理页[分别核对](../lib/feature/modules/evidence.dart)候选文件和部署清单中的 World 文件。旧缓存、仅存的配置或无法核实的旧清单不会推导出已部署状态。

```powershell
flutter pub get --offline
flutter analyze --no-pub
flutter test --no-pub --reporter expanded --concurrency=2 --dart-define=ARCANE_PREVIEW=true --dart-define=ARCANE_PREVIEW_DIR=build/phase8-ui --dart-define=ARCANE_BUILD_SMOKE=true --dart-define=ARCANE_LIVE_CATALOGUE=true
flutter build windows --release --no-pub
```

静态分析通过。152 项测试全部通过，生成 73 张界面截图，其中模块相关 6 张。离线复测时去掉 `ARCANE_LIVE_CATALOGUE`。编译演练需要 Windows x64、Git、CMake、MSVC 和 Windows SDK。

| 验收项 | 样本及实际结果 |
| --- | --- |
| [兼容性与依赖](../test/module_test.dart) | 核心仓库和分支、提交验证记录、重命名的冲突仓库、缺失依赖、循环、模板缺失、同名配置和重复 SQL 均有断言。冲突时未写清单，不能发起构建 |
| Git 更新与本地保护 | 独立临时仓库验证快进、完整提交固定、检查后远端提交变化、原工作树和索引不变。预览后修改旧副本或外部目录、外部改写清单都会中止。清理跳过被修改的副本 |
| 批量构建和失败隔离 | CMake 与 MSVC 实际编译两个含 C++ 源码的测试模块，只提交一个 World 任务且日志仅一次 World 编译。核验两套模板和 SQL。向一个模块注入编译错误，原部署记录与 EXE 摘要不变，没有新增已封存候选 |
| 状态证据 | 测试夹具写入已部署清单并核对程序摘要。替换世界服 EXE 后，即使仍有 CMake 缓存及配置，界面使用的状态模型仍返回部署未知 |
| [部署预览与切换](../test/deployment_test.dart) | 隔离文件树与模拟服务先完成全目标发布，再以同核心发布 World 模块变化。核心不匹配时受阻。认证服及已有配置未变，新增配置和 SQL 进入正式副本，旧 SQL 留有备份 |
| [模块界面](../test/module_widget_test.dart) | 检查中文搜索、说明、撤销、Playerbots 新实例入口、仅保存计划、预编译能力限制、实际保存配置、外部修改与跨实例保护。覆盖 1280 × 720、480 × 400、深浅主题和 1.5 倍字号 |

## 发布与回退

Windows Release 归档 `build/ArcaneLauncher-P8-windows-x64.zip` 共 24 项，仅包含 CMake 安装清单和两个 EXE。逐项 SHA-256 校验通过。解压到独立空目录，从不同工作目录启动，窗口标题 Arcane Launcher，响应正常，正常关闭退出码 0。

归档 SHA-256 为 `C367A92B48B0DF72E58FD0AA0691F54D63C44E619EE4197E2A91DE52D15D3475`。

真实联网验证使用官方目录。模块 Git、CMake 编译、部署和故障用独立测试仓库、测试工程及隔离夹具。未编译或运行公网第三方模块，未对玩家实例或真实数据库执行模块迁移。来源报告的验证结果不代表当前机器实际通过了该版本的编译和上线验证。

回退前先完成未决部署、恢复及安装，正常停服并退出。保留整个实例、`storage/`、`config/` 及备份。恢复 P7 程序、服务宿主、DLL 和 data 目录后，P7 无法解析 P8 的独立副本或外部模块引用，勿用旧版对这些实例发起构建。回退运行环境需使用对应的程序、配置、SQL 和数据库配套备份。
