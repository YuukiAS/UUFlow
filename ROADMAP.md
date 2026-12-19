# UUFlow Roadmap

UUFlow 是基于 [zephyr4123/snug](https://github.com/zephyr4123/snug) 继续发展的独立产品。上游提供了成熟的虚拟屏、窗口管理、移动端触控和远控适配基础；UUFlow 在此基础上继续解决多控制端专属屏、控制端识别、输入语义切换和远程电脑操作体验。

项目继续保留上游 MIT 许可、版权与必要的技术致谢，但从这一阶段开始，**用户看到的产品只叫 UUFlow**。

---

## 当前 TODO（2026-12-19）

**已完成**　设备专属屏、自动路由和物理屏恢复已通过 Phase 1 验收。Mac mini 已能通过 Local Compute 手动选键盘模式，按设备自动切换仍待 Phase 2 实现。

| 使用场景 | 接下来做什么 | 进度 |
| --- | --- | --- |
| **[自动切换键盘模式](#keyboard-mode)** | 换电脑控制 Mac 时自动选择 Windows、Mac 或关闭增强，日常操作全程免开终端 | **最高优先级 · Phase 2 待实现** |
| [Windows 远控切输入法](#windows-caps) | 在远端模式下点按 Caps Lock 切换被控 Mac 的输入源 | Phase 4 首批验证 |
| [手机和平板](#touch-workspace) | 先解决连接后久等、切换回弹、底部遮挡，再做任务栏直切和多窗口恢复 | 6 项待办，可独立推进 |
| [快捷键作用在哪台电脑](#shortcut-routing) | 单击 Control 切换本机和远端，先用 Neo 验证 Alt+Tab，再做 Windows | Phase 3–4 待实现 |
| [触控板手势](#trackpad) | 先验证 Mac 能否让一次手势只在目标端生效，再评估 Windows | Phase 5–6 待验证 |

手机和平板日常远控只需安装 UU远程。[安卓直达应用](#android-app)是可选探索。电脑连接时直接使用 macOS 桌面。规划中，屏幕适配、键盘模式和快捷键去向分别设置，例如电脑可以沿用原屏幕，同时使用 Windows 键盘模式。

---

## 产品边界

UUFlow 最终由两部分组成。

### 被控 Mac：UUFlow

安装在 Mac mini / 其他被控 Mac 上，负责：

- 识别当前 UU远程 控制端；
- 为手机、平板、电脑按设备创建对应的专属虚拟屏；
- 按控制端决定创建专属屏或完全旁路；
- 手机、平板的触控、App 资源库和窗口适配；
- 电脑控制端的专属屏、临时主屏与显示恢复；
- 输出当前控制端的本地状态，作为键盘模式的唯一识别来源。

### 电脑控制端：UUFlow Controller

安装在 MacBook / Windows 电脑控制端，只负责本机与远端输入路由：

- LOCAL：快捷键和手势作用于控制端本机；
- REMOTE：选定快捷键和后续手势只作用于远程 Mac；
- 不复制虚拟屏、窗口管理或远控传输；
- 不修改 UU远程 本体。

手机、iPad、Android 平板只使用 UU远程，不安装 Controller。

远程画面和键鼠传输始终由 UU远程 负责；UUFlow 不自建远控协议。

---

## 品牌、兼容与上游边界

### 用户可见名称

后续用户可见内容统一使用 **UUFlow**：

- App 名称；
- 菜单栏、窗口标题、关于页、欢迎页和设置；
- 安装路径和安装包文件名；
- README、ROADMAP 和用户文档；
- 面向用户的状态、错误和日志说明；
- 后续 Controller 名称。

不再在用户界面和普通文档中继续使用 Snug 作为产品名。

### 内部兼容

为降低无价值改名风险，第一轮产品化不机械重命名所有内部源码符号。

可以暂时保留：

- SnugCore、SnugSystem 等内部 Swift target / type；
- 已存在的数据目录或 bundle identity；
- 为兼容旧安装、辅助功能授权、配置与还原记录所需的内部路径。

这些属于实现细节，不应继续暴露给普通用户。

### 上游同步

UUFlow 继续把 zephyr4123/snug 视为上游来源：

- 上游 bug fix 和通用能力继续评估同步；
- UUFlow 自己新增的控制端路由、临时主屏、物理屏恢复、键盘状态源和 Controller 保持独立；
- 不为了方便同步而牺牲已经验证过的 UUFlow 行为；
- 每次同步上游必须通过 UUFlow 自己的完整回归。

---

# Phase 1：设备专属屏与自动路由

**状态：DONE / FROZEN。**

目标是让不同控制端连接同一台 Mac mini 时，自动得到适合自己的屏幕；不需要增强显示的设备保持原有 UU远程 体验。

## 路由原则

UUFlow 复用现有“本机被控中”控制端读取，根据 UU 实际报告的控制端名称决定：

- 绑定到某块屏：只创建对应专属屏；
- 绑定为旁路：不创建 UUFlow 虚拟屏；
- 未识别、未绑定、冲突或目标屏不可用：默认旁路。

不再采用“只要远程中就创建全部 enabled 屏”的旧行为。

UU 后台运行、主界面暂时不可读或“本机被控中”详情收起时，UUFlow 会在后台恢复可读界面并展开本机卡片，再继续使用同一套控制端表格识别。它不增加第二套识别机制，也不根据设备名称猜测平台；读不到、冲突或恢复前仍然安全旁路。

## 已完成设备

### 一加 12

- 实际 UU 名称：一加 12 全网通版
- 专属横屏；
- 自动路由完成；
- 手机触控与移动端行为沿用现有能力。

### iPad Air M1

- 实际 UU 名称：iPad Air 5
- iPad Air 第 5 代 / M1；
- 专属平板横屏；
- 自动路由完成。

### ThinkPad E16

- 实际 UU 名称：THINKPAD-E16
- 专属电脑屏；
- 最终冻结逻辑分辨率：**1280×720**
- 1280×800 已经因 UU 实际画布比例导致明显黑边而淘汰；
- 自动路由完成；
- computer 行为，不做手机/平板触控翻译。

### MacBook Neo

- 实际 UU 名称：MacBook-Neo
- 专属电脑屏：**1408×881**
- 自动路由完成；
- 会话期间启用 mainDuringSession：
  - Neo 专属屏创建后临时成为 Mac mini 主屏；
  - Dock、主工作区和窗口随 macOS 进入 Neo 屏；
  - Neo 断开或换手时先恢复 Dell 主屏与原排列，再撤 Neo 屏；
  - AppConfig.mainScreen 仍为空，不形成常驻虚拟主屏。

### Legion Y9000P

- 实际 UU 名称：LEGION-Y9000P
- 显式旁路；
- 不创建 UUFlow 虚拟屏；
- 不改变 Mac mini 显示拓扑。

## Dell 物理屏保护

Mac mini 当前 Dell 基线：

- 型号：DELL S2725QS
- 逻辑分辨率：1920×1080 HiDPI
- backing：3840×2160
- 刷新率：120Hz
- BetterDisplay mode：115

Phase 1 已经修复物理屏模式错误永久写回的问题。

长期不变量：

> UUFlow 创建、切换、设主屏和撤除虚拟屏，不得把远控期间出现的临时物理屏模式保存成新的长期基线。

## Phase 1 冻结结论

2026-11-26 最终审计确认：

- 一加、iPad、ThinkPad、Neo 四类专属屏路由均已进入主线；
- Legion 显式旁路，未识别、未绑定、冲突和不可用目标均默认旁路；
- Neo `mainDuringSession` 正常，`AppConfig.mainScreen` 保持为空；
- Dell 恢复逻辑保留原物理模式，不把远控期间的临时模式写成新基线；
- 控制端表格收起或 UU 主界面暂时不可读时会恢复同一识别链，不会形成长期错误旁路；
- Phase 1 冻结时 `scripts/uuflow check` 的等价基线为 Swift 498 项、脚本 Python 15 项，零失败。

Phase 1 的产品行为、真实设备验收、自动回归和文档已经一致。本阶段冻结；后续若修改这些能力，必须以本节不变量作为回归基线。

---

<a id="touch-workspace"></a>
# 手机和平板的小屏工作区

这组待办独立于键盘阶段。先修复一加 12 和 iPad Air 5 上的实际使用问题，再扩展窗口管理。以下是验收目标，任务栏形态、手势与容量以真机试用为准。

## 先解决等待、回弹和遮挡

- [ ] **1. 连接后尽快看到能操作的首页。** 实测有时要等约半分钟才出现窗口选择界面，分辨率已经提前适配，耗时来源待定位。分别记录连接、识别控制端、虚拟屏可用、系统枚举到屏幕、首页出现和首次可点击的时间，对照手机和平板录屏确认 UU 实际传来的画面。目标屏可显示时先呈现首页，已就绪的内容可点，其余内容边加载边补齐。冷启动和再次连接都要对比改动前后的耗时。

  排查时注意，`ScreenWindows` 已先显示面板再请求应用目录。`DeskSet.launchWait` 的 30 秒用于点击启动应用后等待窗口。两者都需要与首次连接分开计时。

- [ ] **2. 切完应用就留在目标窗口。** 新会话从首页开始。使用中只在用户主动召回或前台窗口确已消失且没有合适的替代窗口时回首页。切换过程中短暂缺少窗口、应用自行更换窗口、调整分辨率时，保持当前画面或显示轻量进度。启动失败时保留原来的可用界面并提示重试。连续切换终端、浏览器和 ChatGPT，确认选择界面不会自行弹回。

- [ ] **3. 底部内容完整可见，随时能回首页。** 解决 12 月 15 日记录的全屏白条遮挡和入口难找两个问题。优先试用轻量首页入口，点按或从入口上滑即可召回首页。展开任务栏时为内容留出空间，收起后仍能找到入口。在手机和平板上覆盖横屏、安全区和不同缩放，验证终端最后一行、状态栏、浏览器底部按钮都能看清并操作。

## 再让常用应用一键切换

- [ ] **4. 分清任务栏、首页和应用详情。** 任务栏左侧回首页，中间点图标直达最近用过的窗口，当前应用单独高亮。优先保留最近用过的应用，手机先试 3–4 个，平板 6–8 个，当前应用另计。截图开启时保留侧边相机。首页保留搜索，依次展示最近使用、运行中和全部应用。手机优先单列，平板横屏左选应用、右选窗口。从首页启动新应用时显示“正在打开”，窗口就绪后再进入应用。其他窗口、新建、关闭、退出确认、字号与还原集中在应用详情。

- [ ] **5. 同一窗口只在首次进入工作区时搬一次。** 触屏 `Desk` 从单个 `placed` 扩展为多个窗口，按窗口分别保存原屏幕、位置、大小、全屏或最小化状态及字号，另记当前前台窗口。回首页时保留窗口，切回时直接置顶。最近列表淘汰图标只影响显示，仍保留窗口的还原记录。先试用首页沿用当前宽度，目标档位变化时再用 `ScreenFit` 换档并重新铺满。用同一应用的两个窗口和宽度要求不同的应用来回切换，验证原位置记录始终有效、字号没有累加。

- [ ] **6. 同一设备重连后继续操作，换设备或结束时还原。** 15 秒内重新确认是同一控制端、同一块屏时，恢复首页或当前应用、最近列表、窗口和显示档位。控制端暂时不明时沿用 Phase 1 旁路规则，明确换设备时先收好原工作区，再按新绑定处理。分别测试短断、换手和超时结束，防止下一台设备看到上一台的工作区。

  `RemoteSession` 保留会话 15 秒，`AppController.applyPlan()` 仍按当次读到的控制端决定是否撤屏。需验证撤屏后能否恢复工作区。会话结束、用户退出该屏或 UUFlow 正常退出时，按首次记录逐窗还原后再撤屏。保留现有关闭前还原、隐藏或最小化处理、替代窗口跟随、对话框和异常退出恢复。还原失败时保留记录供重试。

## 电脑与公开使用的验收边界

- **电脑直接进桌面。** ThinkPad 和 Neo 继续只做显示适配，连接、切应用和重连时都保持原生桌面，触屏首页与任务栏仅用于触屏工作区。保留 Neo 临时主屏、断开后先恢复 Dell 再撤屏、Legion 旁路。
- **按设备选择体验。** 公开前评估让用户在控制端规则里为带键盘的 iPad、二合一电脑选择触屏工作区或普通桌面。个人设备名和分辨率仅作回归样例。新设备在完成绑定前继续默认旁路，普通 Mac 单装 UUFlow 即可使用显示和触控功能。

<a id="android-app"></a>
## 待验证想法 · 从安卓桌面直达 Mac 应用

以 Gemini 为例，点一加 12 上的专用图标，经 UU 连接已绑定的 Mac mini，直接进入竖屏 Gemini 窗口。普通 UU 入口继续使用原来的横屏工作区。

先验证两件事。用 [UU 官方 Android 接入协议](https://github.com/uuyc-team/uuremote-integration-guide)验证绑定和全屏直连。在真机上试用竖屏显示、触控坐标、中文输入、换行、复制和传图。官方发起远控的参数只指定设备、窗口模式和回调，Mac 仅凭同一个手机名称也无法区分两个入口。体验通过后再评估如何把一次应用选择准确传给对应会话。应用选择缺失、过期或设备不符时按普通连接处理。

---

<a id="keyboard-mode"></a>
# Phase 2：UUFlow 自动键盘状态源

**当前最高优先级，待实现。** 日常连接、换机和结束远控都由 UUFlow 自动处理。识别异常时，用户在「屏幕」页点选本次会话的模式即可恢复。

2026-12-13，Local Compute 已完成 Manual Keeper 第一阶段：Mac mini 当前由用户明确选择 `windows / mac / off`，现有 `session.py` 与 Karabiner 规则继续负责执行；旧 `UUReadState.swift`、UU executable offset、plist、Cache.db 和私有设备 API reader 已退出 active runtime。Phase 2 不再恢复或替代这条旧 reader，而是在 Manual Keeper 之上增加 UUFlow 自动状态源。

本阶段只解决一件事：

> UUFlow 根据已经存在的远程会话与控制端信息自动决定 `windows / mac / off`，Local Compute 继续执行现有键盘后端。

本阶段不重写现有 Karabiner 规则，不把 fallback 改成长期开启，不实现新的原生键盘后端，也不让 UUFlow 安装依赖 Karabiner。

## 2.1 控制端绑定增加键盘语义

扩展现有 `ControllerBinding`：

```text
controller name
→ screen
→ mainDuringSession
→ keyboardMode: windows | mac | off
```

控制端名称继续使用 UU 实际给出的原文并精确匹配。键盘语义与屏幕路由属于同一条控制端绑定，但两者可以独立取值；例如显式旁路屏幕的电脑控制端仍可使用 `windows` 键盘语义。

第一次遇到新控制端时：

- 若控制端名称能在 UU 当前设备列表中唯一对应，且设备图标的 AXDescription 能可靠给出 `windows` 或 `macos`，可用它建立 Windows/Mac 默认语义；
- 平台信息缺失、重复或冲突时保持 `off`，由用户在“控制端规则”里选择一次；
- 后续优先使用已经保存的精确控制端绑定，不依赖平台图标持续存在；
- 禁止根据设备名称字符串猜平台。

手机和平板默认键盘语义为 `off`，除非以后有单独产品需求。

## 2.2 当前会话的自动状态与人工覆盖

不增加跨会话持久的全局 keyboard policy。

每个新 `RemoteSession` 默认进入“自动”。当前会话允许用户临时选择：

```text
自动 / Windows / Mac / 不接管
```

人工选择只覆盖当前远程会话。15 秒重连窗口仍属于同一次会话，因此覆盖继续保留；`RemoteSession.ended` 后清除人工覆盖，下次会话重新从“自动”开始。

自动状态只需要表达：

- 当前有效模式：`windows | mac | off`；
- 当前模式是否因为控制端证据暂时丢失而沿用；
- 当前确认的控制端名称（如有）。

无需为此再建立一套复杂、持久的状态机配置。

## 2.3 自动判断规则

键盘语义与屏幕路由的风险不同。屏幕路由在控制端名字不明确时继续旁路；键盘模式在同一会话里“暂时看不清”时需要保持最后确认结果，避免一次 AX 抖动把整组快捷键清零。

规则冻结为：

| 当前观测 | 键盘处理 |
| --- | --- |
| 单一、已绑定控制端 | 立即使用其 `keyboardMode` |
| 单一、新控制端，平台可可靠判定 | 使用 Windows/Mac 默认语义，并进入可保存的控制端规则 |
| 单一、新控制端，平台无法可靠判定 | `off`，提示用户选择一次 |
| 控制端名称暂时读不到，但远程会话仍存在 | 保持本次会话最后确认模式，标记为“沿用” |
| 多行陈旧控制端，仍包含最后确认的控制端 | 保持最后确认模式，标记为“沿用” |
| 多行控制端且最后确认控制端已经不在其中 | `off`，等待信息重新收敛 |
| 本次会话从未确认过模式且控制端不明确 | `off` |
| 明确读到另一台已绑定控制端 | 立即切换到新控制端保存的模式 |
| 15 秒重连窗口内 | 保持当前模式 |
| `RemoteSession.ended` | `off`，清除沿用状态与人工覆盖 |

“识别失败”和“会话结束”必须保持为两个不同事件：前者可以沿用已确认模式，后者必须回到 `off`。

## 2.4 UUFlow → Local Compute 状态合同

UUFlow 原子写一个无敏感信息的小型本地 JSON。最小字段：

```json
{
  "schema_version": 1,
  "episode_active": true,
  "effective_mode": "windows",
  "held": false,
  "controller_name": "THINKPAD-E16",
  "updated_at": 0
}
```

约定：

- 状态变化立即写；
- 活跃期间每 5 秒刷新一次心跳；
- Local Compute helper 每 1–2 秒读取即可；
- 状态文件缺失、损坏、schema 不支持或超过 20 秒未刷新时，helper 执行 `off`；
- helper 启动后先检查状态新鲜度，再决定是否应用模式；
- UUFlow 正常退出时主动写 `episode_active=false, effective_mode=off`；
- UUFlow 崩溃或完全卡死时，心跳停止，helper 最迟在 20 秒失效门槛后回到 `off`；
- 不输出 token、device ID、UU 账号、请求头或其他凭据。

因此两类故障固定为：

```text
控制端识别暂时失败，但 UUFlow 仍活着
→ 心跳继续
→ 同一会话保持最后确认模式

UUFlow 整体失活
→ 心跳停止
→ 20 秒后 Local Compute helper → off
```

## 2.5 Local Compute 后端边界

Mac mini 继续使用已经验收的：

```text
session.py off
session.py mac
session.py windows
```

以及现有 fallback / `uu_remote_active` 切换顺序。

Phase 2 只把 Manual Keeper 的“用户手动状态源”替换为“UUFlow 自动状态源 + 当前会话人工覆盖”。现有 193 条 UU 相关 Karabiner 规则不重写，`session.py` 不重构，fallback 不改成长期开启。

Karabiner 仍是可选 backend。没有 Karabiner 的普通 Mac 仍可完整使用 UUFlow 的专属屏、路由、触控、临时主屏和控制端识别；界面只显示：

```text
键盘语义：Windows / Mac / 不接管
键盘增强：未安装
```

未来若产品需要无 Karabiner 的通用键盘增强，再单独设计 native keyboard backend，本阶段不提前复制一套快捷键规则。

## 2.6 UI

在设置的「屏幕」页顶部显示当前会话状态和临时选择，在「控制端规则」保存每台设备的键盘模式。菜单栏只显示结果。界面和本地状态文件读取同一份会话状态。实施时对照[现有设置页和菜单栏截图](docs/images/phase-2b-ui-reference/README.md)核对布局。

远程状态区至少能看到：

```text
THINKPAD-E16 · 远程中
正在看「ThinkPad」
键盘：Windows
```

证据暂时丢失时显示：

```text
键盘：Windows · 自动识别暂不可用
```

控制端规则中显示并允许编辑每台设备保存的：

```text
Windows / Mac / 不接管
```

当前会话提供轻量的：

```text
自动 / Windows / Mac / 不接管
```

键盘增强服务失效时标明「键盘增强：暂不可用」，屏幕和触控继续工作。

## 2.7 实施顺序

1. 给 `ControllerBinding` 增加向后兼容的 `keyboardMode`。
2. 增加当前会话键盘状态、沿用语义和人工 override。
3. 在现有 AX 控制端读取基础上补平台读取；平台只用于新设备默认值，已绑定设备优先使用 binding。
4. 实现本地状态文件、5 秒心跳和 UI，但 Local Compute 暂时继续 Manual Keeper。
5. 用 ThinkPad 验证 `windows`，Neo 验证 `mac`，手机/iPad 验证 `off`。
6. Local Compute helper 改为消费 UUFlow 状态文件，继续调用原 `session.py`。
7. 验证控制端证据暂时丢失时保持模式；明确换控制端时重新判断；`.ended` 后 `off`；UUFlow 心跳超过 20 秒后 `off`。
8. ThinkPad 真人验收 `Ctrl+A/C/V`，Neo 验收 Mac 语义。
9. 确认 Manual Keeper CLI 只作为故障保底，不再承担日常模式选择。
10. 再改变 UU executable 版本、SHA 或内部布局，证明键盘状态完全不受影响。

## Phase 2 完成标准

首要验收是全程无需打开 iTerm2。用 ThinkPad 连接后直接使用 Windows 快捷键，换 Neo 后直接使用 Mac 快捷键，再换回 ThinkPad，最后结束会话并确认增强关闭。另测识别暂失时用鼠标在「屏幕」页切换模式、恢复自动，以及下次新会话默认自动。命令行工具 `uu-keyboard` 仅保留为应急入口。

- UUFlow 是当前远程会话和控制端键盘语义的唯一自动状态源；
- 已绑定设备按精确名称稳定得到 `windows / mac / off`；
- 新设备无法可靠分类时安全进入 `off` 并可由用户选择一次；
- 同一会话的短时 AX/界面读取失败不会清掉已经确认的键盘模式；
- 明确换到另一台控制端时不会错误继承上一台设备的模式；
- 15 秒重连窗口保持模式，`RemoteSession.ended` 清空模式与人工 override；
- 本地状态 5 秒心跳、20 秒失效合同通过；
- Local Compute 只消费 UUFlow 状态并继续使用现有 `session.py` / Karabiner backend；
- 没有 Karabiner 的 Mac 仍可正常安装和使用全部非键盘增强能力；
- ThinkPad `Ctrl+A/C/V` 真人通过，Neo 的 Mac 语义通过；
- Phase 1 屏幕路由、Neo 临时主屏和 Dell 恢复零回归；
- UU executable 版本、SHA、binary offset、plist、Cache.db 和私有 API 均不再参与键盘模式判断。

---

<a id="shortcut-routing"></a>
# Phase 3：macOS Controller LOCAL / REMOTE 键盘模式

Phase 2 完成后开始。

首个真实验证设备仍为 MacBook Neo；Mac mini 作为控制端时复用同一 macOS Controller 行为模型。第一版只做键盘，不做触控板。

## 冻结的模式语义

### LOCAL

- 选定的系统级快捷键作用于控制端本机；
- 普通键盘输入和未纳入 Controller 的快捷键保持原系统与 UU 行为；
- LOCAL 只控制选定系统动作，UU 窗口里的普通输入仍可照常进入远端。

### REMOTE

- 选定的系统级快捷键只作用于远程 Mac；
- 控制端本机不能同时消费同一次快捷键；
- Controller 运输的是“切换窗口”“切换 Space”“区域截图”等动作意图，底层键码允许按控制端平台和远端系统分别实现。

## LOCAL / REMOTE 切换键

2026-12-08 冻结采用 **单独点按 Control** 作为会话内 LOCAL / REMOTE 切换动作。

- 只有 Control 按下后未与其他键组成快捷键、随后单独松开时才切换模式；
- `Ctrl+C`、`Ctrl+Option+←/→` 等组合继续把 Control 当普通修饰键；
- 新 UU 会话从 LOCAL 开始；
- 切换状态只在当前会话有效，不跨会话持久化；
- 每次切换给出轻量的“本机”或“远端 · <目标设备>”状态提示，菜单栏可保留常驻状态。

### 安全恢复

以下情况自动回到 LOCAL：

- UU远程 不在前台；
- 远程会话结束；
- Controller 退出；
- Controller 异常；
- 当前远端状态无法可靠确认。

## 第一项技术门槛：Alt+Tab

先只验证：

> REMOTE 模式下能否阻止控制端本机消费应用切换动作，并让同一用户意图稳定到达 Mac mini，由 Mac mini 上现有 AltTab 处理。

Neo 继续作为首验设备。Mac mini 作为控制端时在同一 macOS Controller 能力稳定后复用，不另建第二套键盘路由。

通过 Alt+Tab 技术门后，再把第一批动作扩到：

- 应用切换；
- 上一个 / 下一个 Space；
- 区域截图到远端剪贴板；
- 轻量状态提示与快速回到 LOCAL。

不修改 UU远程 本体，不先做复杂配置界面，也不把“自动选择 UU 显示标签”列为本阶段目标。

## 2026-12-08 Mac mini 临时兼容方案

在 Controller 上线前，Mac mini 作为 UU 控制端时先由 Local Compute 对实体 Keychron 做三个窄范围 UU 前台修复：

- `Command+Tab` / `Shift+Command+Tab` 继续走既有 AltTab 状态机；
- `Ctrl+Option+←/→` 继续执行 Mac mini 本机 Space 切换；
- `Option+Shift+S` 继续执行 Mac mini 本机区域截图到剪贴板。

这些临时分支必须限定实体 Keychron 与 UU 前台，不得扩大到远端软件输入，因此 ThinkPad、Legion、Neo → Mac mini 的既有 `windows / mac / off` 入站语义保持不变。

Controller 接管这些动作后，应从 UU远程 的静态“仅控制端响应快捷键”中撤掉对应动作，由 LOCAL / REMOTE 状态决定本机或远端归属；静态白名单只作为 Controller 上线前的临时兼容层。

---

# Phase 4：Windows LOCAL / REMOTE 键盘模式

Phase 3 稳定后，把同一行为模型带到 ThinkPad / Legion。

目标：

- LOCAL：选定的系统级快捷键作用于 Windows 本机；
- REMOTE：同一用户意图只作用于远程 Mac；
- 单独点按 Control 继续作为会话内 LOCAL / REMOTE 切换动作；
- `Ctrl+C` 等正常 Control 组合保持原修饰键语义；
- 会话结束、Controller 退出或异常时恢复 LOCAL。

复用 Phase 3 的模式语义、动作意图、状态提示和恢复规则。Windows 底层按自己的稳定机制实现，不为了跨平台统一代码引入重量级框架。

除下方的输入源切换外，第一批动作还包括应用切换、Space 切换和区域截图。实际验证前不假设 Alt、Win、Ctrl 到远端 macOS 修饰键的最终组合；Windows 的物理组合可以不同，但 REMOTE 到达远端后必须完成同一动作意图。

<a id="windows-caps"></a>
## Windows 首批验证 · 用 Caps Lock 切换远端输入源

Mac mini 实体键盘能用 Caps Lock 切换输入源。此前 ThinkPad 经 UU 远控时，Mac mini 端未收到可用于切换的 Caps Lock 事件。Phase 2 决定如何解释已收到的按键，这里由 Windows 控制端处理“切换远端输入源”这个动作。保留 Mac 本机的 ABC、中文输入法和实体键盘设置。

- [ ] 先用 ThinkPad 验证。UU 在前台且处于 REMOTE 时，点按一次 Caps Lock 让 Mac mini 切换一次输入源，再按一次能从 ABC 切回原中文输入法。检查按键长按和自动重复时是否发生多次切换。
- [ ] 验收时确认 Windows 本机大小写状态保持原值。回到 LOCAL、切出 UU 或断开连接后，Caps Lock 恢复 Windows 原有行为。单击 Control 仍负责切换本机与远端，普通 Ctrl 组合和 Mac mini 实体键盘行为保持原样。

---

<a id="trackpad"></a>
# Phase 5：macOS 触控板远端手势

只有 Phase 3 键盘模式稳定后开始。

第一批目标：

- 三指左右 → 远程 Mac Space；
- 三指上 → 远程 Mission Control；
- 三指下 → 远程 App Exposé。

LOCAL 下保持 Neo 本机 macOS 手势。

REMOTE 下同一手势只作用于远程 Mac，本机不能同时执行。

先做独立技术验证。若公开接口只能观察、不能可靠阻止本机动作，再单独评估更底层实现；实验性路径不得直接进入日常版本。

---

# Phase 6：Windows 触控板与后续增强

只有 macOS 触控板方案证明实际价值后，再评估 Windows Precision Touchpad。

重点确认：

- 能否区分三/四指系统手势；
- REMOTE 能否阻止 Windows 本机动作；
- 能否稳定转成远程 Mac 系统操作；
- Controller 异常退出后能否可靠恢复。

无法稳定满足时，Windows 保留键盘 Controller，不为了功能对称引入脆弱实现。

---

# 两个仓库的长期职责

## YuukiAS/UUFlow

产品与远控行为的事实来源：

- 控制端识别；
- 专属屏和路由；
- 移动端触控；
- 电脑屏与临时主屏；
- 控制端键盘语义状态；
- Controller 产品。

## YuukiAS/Local_Compute_Infrastructure

机器配置与部署事实来源：

- Mac mini / Neo / ThinkPad / Legion 的安装状态；
- Karabiner 配置；
- UUFlow 本地状态消费合同；
- 系统级启动、回滚与验收；
- BetterDisplay 等机器环境基线。

Local Compute 不再复制 UUFlow 的控制端识别实现。

---

# 当前实施顺序

[小屏工作区](#touch-workspace)可独立推进，先解决首次等待、切换回弹和底部白条。以下顺序仅适用于键盘与触控板。

1. **Phase 2：UUFlow 自动键盘状态源**——把已完成的 Manual Keeper 从日常手动切换升级为按控制端自动选择 `windows / mac / off`。
2. **Phase 3：macOS Controller LOCAL / REMOTE**——先解决 Neo / Mac 控制端的本机与远端快捷键归属，首个技术门槛是 Alt+Tab。
3. **Phase 4：Windows Controller LOCAL / REMOTE**——在 ThinkPad / Legion 上验证远端输入源切换、应用切换、Space 和截图。
4. **Phase 5：macOS 触控板远端手势**——键盘 Controller 稳定后再做。
5. **Phase 6：Windows 触控板与后续增强**——只有前一阶段证明有实际价值再推进。

Phase 1、产品改名和上游运行时更新收口已经完成，不再列入待办。每一阶段通过自己的真实验收后再进入下一阶段；不为了“顺手”提前实现后续阶段。
