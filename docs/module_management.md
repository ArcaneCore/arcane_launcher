# 模块市场与本地模块

[文档索引](README.md) · [扩展源协议](catalog_design.md) · [构建与部署](build_system.md)

P8 覆盖 R07、R09、R10，支持 AzerothCore 静态 C++ 模块。[验收记录](phase8_validation.md)列出实际测试和限制。

按 **Alt+2 → Modules** 进入模块管理。首次使用 **Market** 时，可到 **Settings → Extension sources** 刷新官方目录或添加本地扩展源。源码实例使用独立的 `code/` 目录。**My modules → Inspect modules** 只检查本地文件。选择新增、更新、启停或移除操作后，进入 **Changes** 撤销单项或集中复核。**Configs** 只显示世界服配置旁 `modules/` 中已有的活动配置文件。

## 从发现到生效

用户可以从市场选择、输入 Git 地址、登记本地目录，也可以在导入实例时识别已有模块。市场提供搜索、来源、说明和兼容提示。实例页展示期望状态、构建证据与生效状态。

[AzerothCore 模块安装说明](https://www.azerothcore.org/wiki/installing-a-module)要求重新配置 CMake 并编译，部分模块还提供 SQL 或额外手工步骤。因此“已下载”“本次准备加入”和“已部署”要明确区分。

| 状态 | 证据 | 可用动作 |
| --- | --- | --- |
| 目录已发现 | `code/modules/<name>/` 存在并满足适配器识别规则 | 查看来源、补录信息 |
| 计划启用或禁用 | 用户确认的期望清单与部署清单有差异 | 撤销、批量检查、开始构建 |
| 已编入候选 | 本次工程实际模块列表与产物摘要均通过校验 | 查看变更、确认部署 |
| 已部署 | 已部署世界服文件摘要匹配成功部署清单 | 查看配置、更新、计划禁用 |
| 状态未知或不一致 | 只有配置、缓存、旧构建记录，或 EXE 被替换 | 重新检查证据，保留文件 |

世界服正在运行时，可再根据本次启动日志或运行信息展示加载结果。运行期的功能开关和构建时是否包含模块分别显示。预编译实例可浏览市场和编辑已存在的模块配置，不提供源码安装、编译或转换入口。

## 两种清单

### 扩展源里的模块描述

下面用拍卖行模块说明兼容性字段。冲突规则来自参考安装中两个模块共用配置文件的情形，仍需随具体模块版本验证。

```yaml
schema_version: 1
id: mod-ah-bot-plus
name:
  zh_CN: 拍卖行机器人增强版
  en_US: AH Bot Plus
repository:
  url: https://github.com/NathanHandley/mod-ah-bot-plus.git
compatibility:
  adapters: [azerothcore]
conflicts: [mod-ah-bot]
installation:
  type: source_module
  rebuild: world
configuration:
  - mod_ahbot.conf
database:
  contains_sql: true
```

同源模块依赖用 `dependencies: [mod-example]` 表示，引用的条目必须存在。添加到计划时将其解析为仓库身份。手工事项使用 `manual_steps` 文本列表。复核时展示步骤、配置模板和 SQL 文件，不执行说明中的命令。

`compatibility` 支持 `adapters`、`repository`、`branch` 和可选的完整 `commit`。可选的 `verified` 对象包含 `core_commit`、`module_commit`、`toolchain` 和 `date`，同时必须指定测试过的核心仓库与分支。只有两个工作区均无修改且实际提交匹配时才会标出来源报告的验证记录。其余状态分为条件匹配但未验证、不兼容、信息不足。来源声明不授予构建权限。

### 实例里的 `.arcane/modules.yaml`

以下示例表达用户希望下一次构建包含哪些模块。实际编入情况由候选及部署清单记录。样例启用值只示意期望状态。

```yaml
schema_version: 1
modules:
  - id: mod-ah-bot-plus
    source: git
    repository: https://github.com/NathanHandley/mod-ah-bot-plus.git
    path: code/modules/mod-ah-bot-plus
    enabled: true
    auto_update: false
  - id: mod-quest-talents
    source: local
    path: code/modules/mod-quest-talents
    enabled: true
  - id: mod-range-loot
    source: local
    path: code/modules/mod-range-loot
    enabled: true
```

Git 模块可记录跟踪分支或固定提交。**Check updates** 检查所有未固定的跟踪分支，单个模块也可用 **Check update**。检查不会切换版本。选择 **Update** 后在预览中验证快进关系和所选提交。**Pin commit** 固定当前版本，**Track branch** 可重新选择分支。核心更新继续使用已批准的副本。固定提交与自动跟随互斥。

保存时使用兼容 YAML 的 JSON 格式。新增的 Git 副本位于 `.arcane/workspace/modules/<任务 ID>/<模块名>/`。清单保存 `managed`、`resolved`、`digest`，以及选择的目录条目标识和规则。已有 Git 目录经独立更新后保留原工作树，后续修改原目录会阻止旧副本遮盖修改。外部本地模块使用 `registered` 和路径引用。已发现的模块可以在市场详情中明确关联描述。移除扩展源不会重写已保存的选择。

## 计划与执行

1. **扫描。** 核验模块实际根目录和 Git 顶层目录。位于核心仓库内部并不表明模块有独立仓库。识别被核心 Git 忽略的本地模块，不能仅依靠核心的 Git 状态。
2. **解析要求。** 检查适配器、核心来源、目标分支、模块依赖、冲突、相同配置文件名和 SQL 影响。缺失依赖列入预览，循环依赖与已知不兼容项阻止执行。有手动步骤的模块明确提示。
3. **批量选择。** 以实例为单位列出新增、更新、启用、禁用、保留和需手工处理的条目。用户可取消单项。通过检查后，**Save plan** 仅记录选择。**Build World** 或 **Build all** 保存并发起一次构建。选择变化后需重新批准后台构建。
4. **准备源码。** 只将启用的目录复制到隔离工作区，保留核心自带的模块构建文件。复制本地模块时检查路径边界和复制前后摘要。未提交修改遵循[更新决策表](update_strategy.md)。
5. **生成与校验。** 将选定模块映射到适配器支持的 `MODULE_<大写目录名>` 选项，重新生成 CMake 工程。依据本次实际配置和构建记录核对启用列表，检查残留模块、缺少模板和重复 SQL。失败时停止，保留当前服务。
6. **部署。** 将世界服、模块依赖、模板与匹配 SQL 放入同一候选。预览配置差异，确认后执行配套备份与部署。只有验证新程序后才更新实际状态。

## 典型冲突

- **专用核心。** [Playerbots 项目说明](https://github.com/mod-playerbots/mod-playerbots#installation)要求其配套 Fork 的 `Playerbot` 分支。对标准核心显示不兼容和原因，可以单独创建新源码实例，不能静默更换用户仓库。
- **共用配置。** `mod-ah-bot` 与 `mod-ah-bot-plus` 可能共用 `mod_ahbot.conf`。不能同时启用。切换前备份旧模板、活动文件与相关数据库，逐项核对差异，避免直接覆盖。
- **本地开发。** `mod-quest-talents` 与 `mod-range-loot` 在参考目录中是本地目录。缺少来源信息时保留原目录，后台构建不可因为远程没有它们就剔除。
- **禁用与卸载。** 禁用先进入构建计划。卸载默认只从清单解除关联，已部署的静态模块需重新构建部署后才退出。文件清理单独预览，仅限确认归属的受管副本。保留用户源码、配置、数据表和备份，不自动执行反向 SQL。

## 验收

同时选择两个模块只产生一个世界服构建任务。模拟模块编译失败时，已部署清单与 EXE 不变。将同名本地目录放入导入样本，验证未被仓库内容替换。用旧 CMake 缓存、被替换的 EXE 及仍存在的配置文件，验证界面不会误报已安装。
