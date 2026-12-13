# 资源目录与第三方扩展源

[文档索引](README.md) · [模块管理](module_management.md) · [配置元数据](config_management.md)

覆盖 R09、R10、R11。以下清单是格式提案，未发布远程源。

## 两个仓库的分工

`arcane_launcher` 发布内置适配器、执行器、数据解析和能力限制。规划中的 `arcane_catalog` 提供默认资源索引、依赖版本、模拟器定义、兼容性记录和本地化信息。维护者可以用相同格式自建源。静态文件即可工作，无需中心 API。项目不维护 `arcane_builds`，资源索引也不分发预编译服务端。

[AzerothCore Catalogue](https://www.azerothcore.org/catalogue) 按 GitHub 主题收录模块、工具、Lua 和 SQL。网站仓库提供[预生成目录文件](https://raw.githubusercontent.com/azerothcore/azerothcore.github.io/master/data/catalogue.json)及[生成工作流](https://github.com/azerothcore/azerothcore.github.io/blob/master/.github/workflows/update-catalogue.yml)。采用单独的解析器适配这些数据，避免将官网内部结构当作 Arcane 的稳定协议。

| 来源 | 提供的信息 | 使用边界 |
| --- | --- | --- |
| 官方 Catalogue | 名称、作者、仓库、简介、默认分支、主题、热度等 | 可搜索和展示，收录不代表已验证 |
| Arcane 默认源 | 定义、依赖、配置元数据、中文介绍、兼容记录 | 只能声明启动器支持的能力 |
| 第三方 Git 或 HTTPS 源 | 自定义 Fork、资源描述、兼容规则 | 用户显式添加与启用，逐源记录来源 |
| 本地目录 | 开发调试和离线定义 | 只读指定根下的文件，更新可手动刷新 |

## 建议目录

```text
arcane_catalog/
├── catalog.yaml
├── emulators/
│   └── azerothcore-wotlk/
│       ├── emulator.yaml
│       └── build.yaml
├── dependencies/
│   ├── boost.yaml
│   ├── mysql.yaml
│   └── openssl.yaml
├── modules/azerothcore/
│   └── mod-ah-bot-plus.yaml
├── tools/
├── configs/azerothcore/
│   ├── worldserver.yaml
│   └── authserver.yaml
├── locales/
│   ├── zh_CN/
│   └── en_US/
└── schemas/
```

Git、CMake 等工具可按相同规则增加依赖定义。`tools/` 用于可发现的外部应用资料，与构建依赖区分。实际资源通过索引枚举，不通过远端目录扫描推断。

## 最小扩展源示例

以下示例只注册一个模拟器。维护者可以先将两个文件放入本地目录试验，后续再扩展索引。`sourceId` 由启动器登记，实例按 `sourceId/kind/id` 引用，如 `arcane/emulators/azerothcore-wotlk`。

```yaml
schema_version: 1
id: arcane
name: Arcane Catalog
resources:
  - kind: emulators
    id: azerothcore-wotlk
    path: emulators/azerothcore-wotlk/emulator.yaml
```

```yaml
schema_version: 1
id: azerothcore-wotlk
name: AzerothCore
adapter: azerothcore
platforms: [windows-x64]
game:
  expansion: wotlk
  version: '3.3.5a'
  build: 12340
repository:
  url: https://github.com/azerothcore/azerothcore-wotlk.git
  branch: master
capabilities:
  modules: true
  extraction: true
  configuration: true
  database: true
build:
  system: cmake
  configuration: RelWithDebInfo
  options:
    SCRIPTS: static
    MODULES: static
    TOOLS_BUILD: all
```

`id` 在同源同类内唯一，使用小写 ASCII 字母、数字、短横线。条目 ID 必须匹配文件。`kind` 首期可识别 `emulators`、`dependencies`、`modules`、`tools`、`configs`、`locales`。构建选项可内联，较长时由 `build_file` 引用同目录文件，二者互斥。未知格式主版本只读提示，不执行。

### 示例如何扩展到自己的 Fork

1. 创建独立索引，使用自己的源 ID 和资源 ID。选用内置 `azerothcore` 适配器，设置实际仓库、分支与支持的平台。
2. 只声明适配器已实现的功能和参数。若构建步骤发生根本变化，显示暂不支持，并提供通用运行管理入口。
3. 在“设置 → 扩展源”添加本地目录。验证索引、查看差异、确认启用，再在新建实例中选择定义。已有实例不会随同名条目改变。
4. 发布为 Git 仓库或 HTTPS 静态索引时，记录稳定版本及摘要。仓库和下载地址的变更要在更新预览中单列。

### 依赖描述

每条依赖记录包含组件、版本、平台、架构、适用工具集、下载来源、SHA-256、归档类型和预期相对文件。安装方式只能从内置处理器中选择。缺少可信摘要、架构不符或不支持的安装器不得进入自动安装。共享目录按解析后的版本和内容区分，来源更新不会就地替换现有依赖。

## 同步与冲突处理

1. **登记。** 显示规范化地址、类型、分支或固定修订。外部源即使自称 `arcane` 也不能覆盖内置身份。同一地址重复添加时复用已有记录。日志中隐藏凭据。
2. **暂存。** Git 解析到具体提交，HTTPS 获取快照并记录内容摘要，本地目录读取文件清单。限制响应大小、文件数量和解析深度。清单路径拒绝上级穿越、绝对路径和越界链接。
3. **验证。** 核对格式版本、唯一键、引用、适配器、枚举和取值范围。依赖缺失、循环引用或索引损坏时保留上一次有效快照，显示来源及失败项。
4. **合并展示。** 官方记录按仓库身份关联补充说明。默认源可提供译文和验证记录，第三方补充需标明出处。同一仓库的不同来源或不一致的兼容声明可并列查看。不能按显示名或最后刷新时间覆盖绑定。
5. **发布缓存。** 通过校验的快照原子切换，保留成功时间、修订号和来源。离线浏览使用缓存，未缓存资源提示联网。删除源前列出引用者，保留已部署程序和本地配置。

## 信任与权限

浏览索引、下载工具、构建第三方代码是三个独立动作。允许显示某个源不等于允许它指定的代码在本机运行。首次构建展示仓库、分支、固定提交和模块，确认信任的范围。仓库身份、主机或受信分支改变后暂停自动编译，需重新核验。用户可撤销授权。

远程定义不能提供命令字符串、任意 CMake 参数、安装前后脚本、系统路径或数据库连接值。只允许内置适配器认可的参数及枚举。构建项目本身仍可能执行代码，隔离的源码目录只能防止工作树混用，不能当作安全沙箱。工具、Lua 和 SQL 首期可展示来源和说明，不因浏览、刷新或添加源自动运行。

## 验收

同一模拟器由两个源定义时可并列选择，移除一个不改变另一个的实例。用截断索引、无效摘要、未知适配器、越界路径和离线环境测试，均保留已运行服务与最后有效目录。为受信仓库更换来源后，自动构建应停在重新确认之前。
