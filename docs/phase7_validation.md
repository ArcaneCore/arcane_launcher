# P7 资源目录与扩展源管理验收记录

2026-12-15 · Windows x64 10.0.26200 · Flutter 3.50.3 · Dart 3.14.3 · Git 2.56.1.windows.2

基于启动器提交 `76d02da` 的本地工作区，未创建提交。对应[路线图](development_roadmap.md) P7 和 [R09](product_requirements.md)。本阶段支持发现资源、选择模拟器及单独确认便携依赖。批量管理模块与配置编辑增强分别在 P8、P9 实施。

## 操作与边界

1. 打开 **Settings → Extension sources**。内置 Arcane Catalog 提供 AzerothCore 和六项编译依赖。首次使用 AzerothCore Catalogue 时选择 **Refresh → Check source → Save snapshot**。启动时只加载本地状态，未缓存时显示联网提示。
2. 选择 **Add source**。本地目录需包含 `catalog.yaml`。HTTPS 可指定静态索引或以斜线结尾的目录。Git 接受 HTTPS 地址或本地仓库，选择分支或完整的 40 位小写提交。Git 读取使用 Environment 的共享 Git 工具。可直接使用[两文件示例](catalog_design.md#最小扩展源示例)。
3. 选择 **Check source** 查看规范地址、条目差异、内容摘要、变更的仓库、分支和下载地址。选择 **Add & enable** 或 **Save snapshot** 后生效。相同地址复用登记，其他来源无法占用已有 ID。删除前检查关联实例和待完成的安装。移除只改变登记，不删除实例、原始目录或历史快照。
4. 在 **Resources** 按类型和关键词筛选。打开详情查看来源、作者、默认分支、主题、星标数及同一仓库的其他定义。收录没有兼容性保证。工具、Lua、SQL 和模块资料仅供查阅。便携依赖需独立核验发布者与摘要，再选择 **Review install**。安装后按需在 Environment 选择目录。系统安装仍使用内置的固定安装器。
5. 在 **Install from source → Choose emulator** 选择定义。手动修改仓库或分支会解除本次选择。**Fetch & review** 先获取源码，显示实际提交和启用模块。确认 **Build instance** 后复核本地内容再编译。安装记录与实例档案保存来源键、原始仓库、分支和定义摘要。
6. 更新目录不会改写已有实例的仓库。来源缺失、禁用、仓库或受信分支改变时，原授权下的自动构建暂停。在 **Source & paths → Build options** 关闭自动准备，检查实际工作区后可重新授权。该授权仅适用于确认过的工作区与模块。

## 校验和存储

[读取层](../lib/feature/catalog/transport.dart)按文件索引读取，HTTPS 拒绝重定向和带凭据的地址。Git 使用临时裸仓库、浅获取和普通 blob，不检出工作树或递归拉取子模块。[解析器](../lib/feature/catalog/manifest.dart)限制每个 YAML 文件 512 KiB，单个快照 8 MiB，最多 512 个文件含索引，结构深度上限 16。Git 传输包本身不计入清单文件大小限制。官方 JSON 使用[独立适配器](../lib/feature/catalog/official.dart)，仅提供仓库资料。

[目录管理器](../lib/feature/catalog/catalog_manager.dart)先把校验通过的原始文件集合写入 `cache/catalog/<摘要>.json`，再通过 YamlStore 事务切换 `config/sources.yaml` 指向的快照。摘要覆盖按读取顺序编码的相对路径和原始字节。启动后复核摘要并重新解析。单个缓存损坏提示刷新，登记文件损坏时保留文件并限制目录写入。来源与授权独立存放，现有服务不依赖目录加载。

## 实测结果

```powershell
flutter analyze --no-pub
curl.exe --fail --silent --show-error --max-time 30 https://raw.githubusercontent.com/azerothcore/azerothcore.github.io/master/data/catalogue.json -o build/phase7-catalogue.json
flutter test --no-pub --reporter expanded --concurrency=2 --dart-define=ARCANE_PREVIEW=true --dart-define=ARCANE_PREVIEW_DIR=build/phase7-ui --dart-define=ARCANE_BUILD_SMOKE=true --dart-define=ARCANE_CATALOGUE_SAMPLE=build/phase7-catalogue.json --dart-define=ARCANE_LIVE_CATALOGUE=true
flutter build windows --release --no-pub
```

静态分析通过。141 项测试全部通过，生成 67 张界面截图。离线复测时去掉 `ARCANE_LIVE_CATALOGUE`，没有本地官方样本时也去掉 `ARCANE_CATALOGUE_SAMPLE`。编译演练需具备本机 Windows 工具链。

| 样本与预期 | 实测 |
| --- | --- |
| [目录测试](../test/catalog_test.dart)验证同一份本地和 HTTPS 清单 | 文档示例两种读取方式的快照摘要一致。真实官方 HTTPS 刷新、落盘和重载通过。独立样本共 308 条分类记录，合并为 294 个仓库 |
| Git 分支、固定修订与边界 | 临时仓库读取提交中的内容，保留工作树改动。索引指向符号链接时拒绝更新。按提交重新读取通过 |
| 中断、损坏和并发写入 | 截断索引、错误摘要、未知适配器、路径穿越、无效 CMake 参数、重复项、循环或缺失依赖、取消及断网均未替换已发布目录。外部修改登记文件后拒绝陈旧写入。损坏缓存可重新获取 |
| 运行中服务与信任 | 模拟 MySQL 保持运行。分支变更后自动轮询跳过该实例，直接发起自动任务也在构建前受阻 |
| [界面测试](../test/catalog_widget_test.dart) | 已验证添加预览、搜索、引用提示、移除、同名选择、手动编辑及深浅主题。含 480 × 400 和 1.5 倍字号 |
| [新建安装](../test/installation_test.dart) | 独立 Git 仓库、模块和真实 CMake 小工程的提交预览与编译通过。过期确认被拒绝。模拟服务验证和恢复后，登记实例保留来源 |
| Windows x64 Release | `build/ArcaneLauncher-P7-windows-x64.zip` 包含安装清单及两个 EXE，共 23 项。逐项 SHA-256 核对通过。解压到独立空目录、从其他工作目录启动，Arcane Launcher 窗口响应正常，正常关闭退出码 0 |

归档 SHA-256 为 `E90D10E04323E66569B427185B003602E8BFE4003B43076D01EB1B5238EA533D`。

## 限制与回退

未对公网第三方 Git 源、第三方安装包或玩家实例执行实机安装。真实远程联调用官方 HTTPS 索引，Git 演练使用本地仓库。未发布独立远程 Arcane 目录。

回退前完成未决安装与恢复，停服并退出。保留 `config/`、`storage/`、`cache/catalog/`、实例和备份，再还原 P6 程序、服务宿主、DLL 与 data 目录。P6 不认识扩展源绑定，避免用旧版本改写带有这些字段的实例。
