# Arcane Launcher 桌面设计规范

Windows x64 · 全应用界面规范

玩家打开窗口后，应当立刻知道要启动哪个实例、现在能做什么。维护者应当能单独查看日志、编辑配置和核验路径。两类任务共享同一个实例和任务队列。安装流程见[交互规格](docs/ui_design.md)和 [P6 验收记录](docs/phase6_validation.md)。

## 1. 先比较实际布局

| 参考 | 采纳的原则 | 在 Arcane 的处理 |
| --- | --- | --- |
| [Marcelo 的 Game Launcher](https://dribbble.com/shots/25178265-Game-Launcher-Home) | 主画面形成连续的空间，选择和管理动作退到边缘 | 背景从顶栏延展到状态区。插画焦点在右边，标题和启动动作落在左侧暗部 |
| [STAPE 的 Reign of Revolution 启动器](https://dribbble.com/shots/26861155-Game-Launcher-For-Game-Reign-of-Revolution) | 突出一个主要动作，用较弱的按钮承载次要任务 | 暖金色启动按钮与启动选项连成一组，切换实例使用次级按钮 |
| [GameHub 游戏库](https://dribbble.com/shots/27155163-GameHub-Esports-Game-Launcher-Game-Library-UI-UX-Design) | 以选择对象为首要任务时，多对象视图有价值 | 实例可能共用同一游戏和版本。选择器使用名称、路径、版本和搜索，不为每个实例虚构封面 |
| [Battle.net](https://news.blizzard.com/en-gb/article/23583668/welcome-to-the-new-battle-net) | 让用户快速回到经常使用的对象 | 将常用程序放到首页底部，保留独立的工具管理页 |
| [Rana Shazar Sarkhall 的游戏设置页](https://dribbble.com/shots/26558450-Daily-UI-Challenge-007-Game-Settings) | 在同一游戏场景内打开设置，保留方位感 | 导航和风景固定在窗口，次级页面使用独立的阅读面板，弹窗标题延续当前主题的插画 |
| [VS Code 设置编辑器](https://code.visualstudio.com/docs/configure/settings) | 搜索、范围与实际设置值分层 | 文件选项、章节目录、字段编辑彼此独立。目录从用户的配置文件读取 |

评审时比较过首页同时展示日志和右栏、首页只展示启动与状态这两种结构。前者把日志限制在不足半个窗口中，工具少时右栏会留下整列空白。采用后一种结构后，控制台可以独占工作区，首页仍能直接控制单项服务。代价是看实时输出需打开 **Service logs** 或按 **Alt+6**。

可复用的参考方法见 [Stringers](https://github.com/komako-workshop/stringers)、[awesome-design-md](https://github.com/VoltAgent/awesome-design-md) 和 [extract-taste](https://github.com/ibelick/skills/blob/main/skills/extract-taste/SKILL.md)。设计审查以 [Apple 的布局原则](https://developer.apple.com/design/human-interface-guidelines/layout) 和 [Google 的自适应导航](https://developer.android.com/develop/ui/views/layout/build-responsive-navigation) 为依据。第三方作品只用于比较，项目没有打包这些作品的素材。

## 2. 页面和组件

- **Home** 在空实例时提供导入已有目录、本地 ZIP 和源码安装三个入口，也可以登记远程客户端或预览旧设置。选定实例后，按顺序呈现名称、版本与地址、启动和切换操作。底部最多直接显示五个固定工具，其余工具进入菜单。服务区同时显示名称、状态和启停操作。没有服务程序时，提供统一设置入口和日志入口。没有固定工具时，提供添加或固定工具的操作。
- **Add instance** 使用[独立全窗口向导](lib/feature/installation/wizard_layout.dart)，沿用首页场景、标志、标题和金色操作。宽窗并列显示步骤和表单。窄窗收起步骤列表，在标题栏显示当前进度。关闭向导返回原页面，后台任务继续执行。
- **Console** 以服务为选择单位。宽窗用左侧服务列表，窄窗用顶部切换按钮。切换页面、切换服务和窗口缩放时保留暂停快照。实例或日志路径变化时重建对应的日志视图。
- **Source & paths / Instance info** 区分源码构建和已有安装。源码页并排展示版本操作和实例信息，窄窗顺排。路径支持展开、复制、检查和重新定位。
- **Configuration** 分开管理世界服和登录服草稿。章节、搜索、修改计数和保存始终可达。无效值不能被其他筛选条件掩盖后误保存。
- **External tools** 用连续列表显示文件名、路径、可用性和动作。移除快捷方式前确认。**Settings** 将外观和实例登记分开，环境检查、便携路径、快捷键和许可独立打开。
- **Activity** 从右侧打开。展示服务操作和跨会话任务，保留实际操作目标、进度、重试与取消入口。未知进度只显示当前步骤。

参考 [shadcn/ui 的组件源码](https://github.com/shadcn-ui/ui/tree/main/apps/v4/registry/new-york-v4/ui) 中输入组、按钮组和弹窗的职责划分。项目直接使用 Flutter，文本编辑、选择和系统语义保留平台能力。

| 交互 | 项目实现 | 规则 |
| --- | --- | --- |
| 指针和键盘 | [Pressable 与按钮](lib/widget/controls.dart) | 同一回调负责点击、Enter 和空格。焦点环绘制在热区内部，禁用后不响应 |
| 文本与表单 | [输入框](lib/widget/input.dart)、[表单字段](lib/widget/form_item.dart) | 输入区、文件按钮、清空操作共用边框。保留键盘焦点，校验错误紧邻字段 |
| 选择与切换 | [菜单](lib/widget/menu.dart)、[开关](lib/widget/switch.dart) | 菜单根据可用高度向上或向下展开，方向键跳过禁用项，Esc 取消 |
| 模态窗口 | [面板](lib/widget/dialog/panel.dart)、[编辑对话框](lib/widget/dialog/form_dialog.dart) | 标题、滚动主体、固定操作区。保存位于末端，危险确认优先聚焦取消 |
| 主题与反馈 | [桌面主题](lib/theme/arcane_theme.dart) | 成功提示短暂出现，重要错误和可复制的详情放入面板。保留旧配置的 19 种强调色，新配置默认使用 Arcane gold |

## 3. 视觉与交互检查

- 所有页面共用[月夜雪山](asset/frost.png)和[日照石门](asset/gateway.png)。切换页面时保持导航、场景裁切和标题起点稳定。操作放在相应内容附近，右上方保留月亮或石门的轮廓。
- 深色阅读面板从 `#122238` 过渡到 `#071220`，浅色面板从 `#FBF8F1` 过渡到 `#F6F1E8`。浮层使用不透明底色。弹窗的标题、主体、操作区分开排版。主体可以滚动，主要操作保持可见。任务抽屉和弹窗打开时将背景轻微虚化。
- 导航、品牌和主要操作使用 `#FFD590`，按钮文字为 `#21190F`。用户选择的强调色用于焦点、选择和切换状态。危险操作明确写出将移除的对象，回车默认取消。兼容已保存的 Arcane blue 和自定义色值。
- 所有页面标题、区域标题和对话框标题使用 Georgia。控件和正文使用 Segoe UI，中文回退到 Microsoft YaHei UI。日志、路径和标识符使用 Consolas，计数与时长使用等宽数字。桌面图标、顶栏和关于窗口使用同一枚 A 标志。
- 宽窗按首页的 6.2% 留出左右边距，最高 108 个逻辑像素，管理页内容最大宽度 1440。小于 1050 时边距依次缩减到 32、24、16。章节目录、控制台侧栏、设置侧栏的内容宽度阈值分别为 855、895、810，随字号缩放。
- 短配置文件按内容收起面板，大文件保留章节目录和可滚动列表。工具列表滚动时，搜索和添加入口保持可见。实例编辑按宽度切换单列和双列。漏填实例名或程序路径时，就地显示错误并将焦点移回对应输入框。
- 小控件、外框、嵌套分段的圆角分别为 7、12、5。悬停与焦点反馈为 120 毫秒，对话框为 170 毫秒，任务抽屉为 180 毫秒。遵循系统减少动画选项，页面切换直接完成。
- 评审要检查真实任务、键盘路径、控件边界和对齐。禁止为填满空白而添加虚假统计、虚构用户、三张功能卡片、装饰性眉题、紫色渐变、发光文字、脉冲图标、表情符号、成排重复图标和长篇引导文案。
- 方法参考 [taste-skill](https://github.com/Leonxlnx/taste-skill)、[Impeccable](https://github.com/pbakaus/impeccable)、[Emil 的设计工程](https://github.com/emilkowalski/skills)、[界面细节](https://github.com/jakubkrehel/make-interfaces-feel-better) 和 [Vercel 的交互规范](https://vercel.com/design/guidelines)。

## 4. 验证和截图

按照 [Polish Your Product](https://aiforui.dev/polish) 的顺序，先投入长名称、大配置、缺失文件和失败状态，再检查加载、窗口缩放、动效和操作细节。目标平台是 Windows 桌面，使用 Flutter 渲染截图和本机窗口核验。

```powershell
flutter analyze --no-pub
flutter test --no-pub --reporter expanded --concurrency=2 --dart-define=ARCANE_PREVIEW=true --dart-define=ARCANE_PREVIEW_DIR=build/arcane-ui --dart-define=ARCANE_BUILD_SMOKE=true
flutter build windows --release --no-pub
```

[桌面测试](test/desktop_design_test.dart)和[主窗口测试](test/launcher_shell_test.dart)使用临时目录。服务器、运行状态、PID、工具和日志来自测试夹具。截图写入 `build/arcane-ui`，不打包到应用中。

| 检查 | 复核截图 |
| --- | --- |
| 空实例、只读、两套主题、启动选项 | `empty`、`unconfigured`、`home`、`light`、`launch-menu` |
| 服务页暂停后缩小，再切回原窗口 | `console`、`console-compact` |
| 长中英文名称、125% 和 150% 缩放 | `scale-1.25`、`scale-1.5`、`scale-1.0` |
| 说明只关联对应字段，窄窗仍可筛选和保存 | `sections`、`config`、`minimum-config` |
| 构建选项、环境检查和任务 | `source`、`build-options`、`environment`、`activity` |
| 登记实例、工具、弹窗与设置 | `instances`、`new-instance`、`new-small`、`tools`、`new-tool`、`settings` |
| 实例详情、实例表单和路径 | `instance`、`edit-instance`、`advanced`、`missing-name`、`portable-paths` |
| 工具、移除确认和错误反馈 | `tools-empty`、`missing-program`、`edit-tool`、`remove-tool`、`unregister` |
| 辅助窗口和两种外观 | `shortcuts`、`about`、`licenses`、`activity-empty`、`settings-light`、`accents` |
| 全窗口安装向导 | `setup`、`source-setup`、`source-light`、`setup-small`、`zip-review`、`directory`、`report`、`extract` |
| 安装、构建与任务复核 | `review-install`、`review-build`、`environment-check`、`task-activity`、`task-log`、`missing-dependency` |

### 全应用验收 · 2026-12-15

- 静态分析通过，112 项自动测试全部通过。测试包含 Windows 构建样本、最小窗口 480 × 400、125% 与 150% 缩放、键盘编辑和确认取消。测试生成 55 张界面截图。
- 解压 Windows x64 发布包并逐项比对 24 个文件的 SHA-256。包内仅有安装清单中的文件和两个可执行文件。测试数据、配置和截图均未打包。
- 在 Windows 实机检查了标题栏图标、旧设置预览与取消、首页、设置、关于、开源许可。测试夹具里的 `licenses` 显示空状态，发布包中使用真实许可清单。每个包在列表中只出现一次，共享声明保留所有相关包名。
- 服务状态、安装确认和部署相关的界面测试使用隔离数据。未安装依赖工具、连接玩家数据库或启动真实游戏。

### 上一版 Windows 验收 · 2026-12-13

- Flutter 静态分析通过。全量回归含 Windows CMake 样本，共 110 项通过。较早一次并发运行时，环境包校验用例的下载计数与预期不符。单独执行和后续限制并发的完整回归均通过，未更改校验逻辑。
- Windows x64 Release 使用单独解压目录。构建清单及两个可执行文件共 24 项，与解压内容逐一核对 SHA-256。测试实例和配置仅放在额外的验证目录，不随包分发。
- 实机检查了中英文实例名、客户端设置、服务列表与历史日志、配置章节、实例搜索、弹窗取消和深浅色原生标题栏。设置客户端时焦点落在客户端路径，单项服务设置直接展开并定位服务程序。窗口夹具另行确认了 650 × 470 下配置路径的焦点和可见性。
- 在 Windows 窗口验证了 Alt+3、Alt+6、Tab 和 Esc。Ctrl 组合键通过 Flutter 键盘事件测试。桌面自动化发送 Ctrl 组合键时，单独的 Flutter 窗口也出现了合成按键标识 `0x1600000000` 和未命中快捷键的情况，参见 [Windows 自动化输入问题](https://github.com/openai/codex/issues/43575)。未用实体键盘核实 Ctrl 组合键。
- 日志与实例使用独立测试数据。没有连接玩家数据库、执行实际部署、启动真实游戏或安装系统依赖。
