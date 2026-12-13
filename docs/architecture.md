# 技术架构

[文档索引](README.md) · [产品需求](product_requirements.md) · [任务与构建](build_system.md)

## 分层与依赖

沿用 Flutter、Dart、Signals、GetIt 和 MVVM。启动器负责业务流程，调用 Git、CMake、MSVC 和数据库工具。首期由 Windows 实现系统能力，`setup.ps1` 不随产品运行。

```mermaid
flowchart TD
  UI["Flutter 页面"] --> VM["按功能组织的 ViewModel"]
  VM --> UC["实例与任务服务"]
  UC --> AD["内置模拟器适配器"]
  UC --> RE["实例与目录仓储"]
  AD --> PL["构建、提取或部署计划"]
  PL --> EX["任务执行器"]
  UC --> EX
  EX --> IO["Git / CMake / 文件 / 下载 / 数据库"]
  EX --> WIN["Windows 进程与工具链"]
  RE --> FS["YAML / JSON / SQLite"]
```

一次“更新并编译”由实例服务固定实例和输入，适配器生成步骤，执行器按依赖运行，仓储保存候选清单。页面订阅事件。切换页面、切换活动实例、关闭进度弹层都不改变任务目标。

## P3 导航和操作归属

[LauncherShell](../lib/feature/shell/launcher_shell.dart) 维护窗口、活动页面、各页焦点和任务抽屉。[LauncherSection](../lib/feature/shell/navigation.dart) 同时决定导航项和快捷键是否可用。页面首次访问时创建，之后留在同一个 `IndexedStack`。未显示的页面退出焦点遍历，缩窄侧栏保留现有编辑器。

实例选择由 [ServerViewModel](../lib/view_model/server_view_model.dart) 持有。首页随实例 ID 切换，日志视图按实例、服务和路径隔离。配置页在实例或文件路径变化时重建，[ConfigViewModel](../lib/view_model/config_view_model.dart) 按实例 ID 和路径保存未提交的内存草稿。写入前再次核对当前实例和配置路径。

[ServiceManager](../lib/feature/service/service_manager.dart) 独立于页面生命周期。[Activity](../lib/feature/shell/activity_panel.dart) 同时订阅服务会话记录和 [TaskQueue](../lib/core/task_queue.dart)。服务启动按实例 ID 和操作编号取消，环境任务按任务 ID 取消。切换页面不会重启或停止服务。

P4 使用每任务一份版本化 JSON 和有界文本日志。启动时检查任务所有权锁，失去所有者的未完成任务标为中断。历史不包含可执行命令或可复用的批准信息。[EnvironmentManager](../lib/feature/environment/environment_manager.dart) 按当前内置定义重新创建重试任务。下载、解包和发布边界见 [P4 验收记录](phase4_validation.md)。

## 代码组织提案

| 位置 | 责任 | 现有迁移起点 |
| --- | --- | --- |
| `lib/feature/` | home、instance、installation、version、marketplace、module、environment、config、backup、application、task、setting 等页面和用例 | [页面](../lib/page/)、[ViewModel](../lib/view_model/) |
| `lib/emulator/` | 适配器接口、AzerothCore 实现和通用运行适配器 | [自动发现](../lib/util/server_discovery.dart) 与外部部署脚本的行为 |
| `lib/core/` | 路径、存储、任务、Git、CMake、下载、日志和进程接口 | [YAML](../lib/util/yaml_store.dart)、[进程工具](../lib/util/process_util.dart) |
| `lib/platform/windows/` | 进程句柄、启动时间、文件占用、工具链检测、系统通知 | 现有 Windows 分支逐步迁入 |
| `lib/shared/`、`lib/theme/` | 公共组件、通用值对象和主题 | [组件](../lib/widget/) 与 [主题](../lib/theme/) |
| `lib/di.dart` | 装配实现、管理生命周期 | [现有注册](../lib/di.dart) |

每次迁移一个可独立验收的用例。保留原页面到对应功能可替换为止。GetIt 在装配入口解析依赖，领域服务通过构造参数取得接口，以便用临时目录、假进程和假时钟测试。

## 适配器与定义

**内置适配器**决定能做什么，例如识别程序、生成构建参数、检查产物、定位 SQL、准备停服与健康检查。**资源定义**选择适配器，提供仓库、分支和受支持的选项。远程 YAML 无法注册新 Dart 类、指定 shell 命令或扩大本地授权。

| 契约提案 | 输入 | 输出与约束 |
| --- | --- | --- |
| `discover` | 用户选择的根目录 | 候选路径、证据、警告，只读 |
| `capabilities` | 适配器、定义、实例模式和环境 | 能力及不可用原因，执行时再次判断 |
| `planBuild` | 固定的源码与模块输入、构建参数 | 依赖图、工作目录、预期文件，仅源码实例可用 |
| `planDeployment` | 候选清单、已部署清单、配置差异 | 影响服务、文件清单、数据库范围和恢复要求 |
| `probeServices` | 实例 ID、进程与端口信息 | 归属、运行状态和就绪证据 |
| `planExtraction` | 客户端、工具清单和目标数据集 | 分步提取与校验计划 |

实际能力取内置实现、所选定义、实例模式的交集。机器缺组件时可以提供安装引导。`generic` 只按已确认路径管理运行能力，未经适配的构建和数据库管理不可用。AzerothCore 的兼容 Fork 可复用 `azerothcore`。遇到新的构建体系需要扩展内置实现。

## 所有权与持久化

| 对象 | 生命周期与唯一标识 | 权威记录 |
| --- | --- | --- |
| 启动器设置、实例索引、快捷方式 | 一份便携目录 | `config/*.yaml` |
| 实例及模块期望状态 | 稳定 `instanceId` | `instance.yaml`、`modules.yaml` |
| 构建输入与产物 | 一次构建一个 `buildId` | 候选目录的 `manifest.json` |
| 实际部署内容 | 实例与部署修订号 | `deployment.json` 和文件核验 |
| 部署中断与备份 | `operationId`、`backupId` | 实例内操作日志与备份清单 |
| 运行中的服务 | 实例 ID、服务名、PID 与启动时间 | 当前系统观测，重启时重新探测 |
| 任务历史、目录检索 | 可重建的查询数据 | 建议使用便携 SQLite，损坏后可重建索引 |

SQLite 是实现提案。配置、可恢复的备份和未决部署不能只存在数据库缓存里。实例索引损坏时能根据实例元数据重新登记。每份持久化格式包含版本标识，遇到未知的更高版本时只读并提示升级。

## 任务与并发

每个任务固定 `taskId`、`instanceId`、操作类型、输入摘要、依赖、资源锁和日志位置。ViewModel 只发起操作、订阅状态、展示可用动作。进程退出、超时和取消都必须释放锁并且只产生一次终态。

| 状态 | 下一步 |
| --- | --- |
| queued | 校验输入和依赖，取得锁后进入 running |
| running | 完成、失败、等待用户或请求取消，记录最后成功步骤 |
| waitingForUser | 等待信任、缺失资料或明确确认。恢复时重新验证输入并获取锁 |
| cancelling | 停止可取消的子任务，检查临时文件与副作用 |
| succeeded / failed / cancelled | 保持历史，重试创建新任务并关联原任务 |
| interrupted | 异常退出后核对操作日志，按阶段重试或进入恢复流程 |

后台构建产出候选即为任务成功，部署是独立的新任务。等待确认期间不持有影响日常启动的锁。确认关联具体实例、候选清单摘要和部署计划，输入变化使确认失效。

- 同一工作区只允许一个写任务。共享下载按来源、版本、架构和内容摘要去重，完成校验后发布到共享缓存。
- 部署、恢复、初始化、正式数据发布持有实例独占写锁，排斥服务启动、配置写入及其他发布。后台准备仅操作自己的目录。
- 多个实例若引用同一客户端，修改登录地址和处理缓存时按解析后的客户端根目录串行。发现共用数据目录时禁止同时启动两个数据库进程。
- 跨启动器进程也要检查锁和目标文件。界面禁用按钮不能替代执行前的检查。长时下载和子进程输出异步消费，重度散列或大批量解析移出 UI 线程。

## 失败边界

统一向界面返回实例、阶段、错误原因、已发生的写入、恢复入口和脱敏日志位置。进程输出与磁盘日志按长度限制和轮换策略读取。用户配置、远程仓库地址中的凭据、数据库密码不进入事件、任务索引或诊断导出。

首个架构验证用例为同时运行两个同名测试进程。对 A 发起停止后立即切换至 B，正确结果是仅 A 收到退出请求，B 的状态及日志保持独立。详见[实例管理](instance_management.md)与[更新恢复流程](update_strategy.md)。
