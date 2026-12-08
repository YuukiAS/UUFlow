# UUFlow Roadmap

UUFlow 是基于 [zephyr4123/snug](https://github.com/zephyr4123/snug) 继续发展的独立产品。上游提供了成熟的虚拟屏、窗口管理、移动端触控和远控适配基础；UUFlow 在此基础上继续解决多控制端专属屏、控制端识别、输入语义切换和远程电脑操作体验。

项目继续保留上游 MIT 许可、版权与必要的技术致谢，但从这一阶段开始，**用户看到的产品只叫 UUFlow**。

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

# Phase 2：UUFlow 产品化与单一控制端状态源

这是 Phase 1 收口后的下一阶段。

本阶段先完成产品身份和状态源统一，再进入 LOCAL / REMOTE Controller。目标是把现在分散在 UUFlow 与 Local Compute 的“当前控制端是谁”收敛成一个事实源。

## 步骤 1：产品正式改名为 UUFlow — DONE

用户可见产品全面改名：

- App：UUFlow.app
- About / Settings / Welcome / 状态栏：UUFlow
- README / 用户文档：UUFlow
- 安装包、窗口标题和面向用户的提示：UUFlow
- GitHub 仓库继续使用 YuukiAS/UUFlow

内部 Swift target、兼容路径和 bundle identity 暂不做无功能价值的大规模重命名。

### 迁移要求

改名不得造成：

- 现有配置丢失；
- 屏幕身份变化；
- 辅助功能权限无必要失效；
- 还原账丢失；
- 新增一套平行 Application Support 数据目录。

如果 App 文件名从 Snug.app 改为 UUFlow.app 会影响已有授权或安装替换流程，必须先设计一次性迁移和回滚，再切换；不能靠用户反复重新授权来证明改名成功。

2026-11-26 Mac mini 实机迁移完成：bundle ID、原配置、route、screen ID 与还原账均保留；旧 App 只在新 App 成功启动后移除。当前机器使用 ad-hoc 签名，改名后旧 TCC 记录表面开启但实际失效，删除旧条目并重新加入 `UUFlow.app` 一次后已恢复授权。开机启动保持单一 UUFlow 项。

## 步骤 2：移除上游运行时自动更新 — DONE

当前 fork 已经有独立功能，不能再把 zephyr4123/snug 的 release 当成 UUFlow 的可安装“新版本”。

因此正式移除运行时：

- 启动自动检查；
- “检查更新”设置；
- 更新源选择；
- 新版本弹窗；
- 指向上游 zephyr4123/snug 和 dl.zephyrxiang.com/snug 的 update feed；
- 任何会把当前 UUFlow 自动替换成上游 Snug build 的路径。

保留开发阶段真正需要的：

- build；
- check；
- install；
- 本地打包能力。

公开发布 UUFlow 之前，再单独设计 UUFlow 自己的 release / update source；本阶段不为未来发布提前造第二套更新系统。

## 步骤 3：UUFlow 成为唯一控制端状态源

现状存在两套识别：

1. UUFlow 为了设备路由读取当前控制端；
2. Local Compute 的 UUReadState.swift 另外读取 UU executable 固定 offset、解密 plist、读取 Cache.db 并调用私有接口，只为了再次判断 Windows/macOS。

第二套链路已经因为 UU 更新移动二进制常量而真实失效过。

最终应改成：

    UU远程
      ↓
    UUFlow 已有控制端读取
      ↓
    控制端名称 + 平台 / 显式设备绑定
      ↓
    UUFlow 本地状态
      ↓
    Local Compute auto.py
      ↓
    Karabiner windows / mac / off

### 平台来源优先级

优先复用已有能力：

1. 当前 UU 辅助功能树中若存在可靠的平台信息，直接读取；
2. 如当前 UI 已不暴露平台，则复用 Phase 1 已确认的控制端名称绑定，在设备配置中显式声明键盘语义；
3. 不再引入新的 UU binary/private API 识别链。

禁止根据设备名称字符串猜平台。

### 最小本地状态合同

UUFlow 输出无敏感数据的本地状态，至少表达：

- schema version；
- remote 是否为 UU；
- 当前是否存在有效控制端；
- controller name；
- controller platform（如可可靠取得）；
- keyboard mode：windows | mac | off；
- observation timestamp。

必须保证：

- 状态变化及时更新；
- 活跃时有低频新鲜度证明；
- UUFlow 退出、崩溃、辅助功能读取失败、控制端不明确、手机/平板控制或状态过期 → off；
- 不输出 token、device ID、UU 账号、请求头或其他敏感信息。

### 当前键盘语义必须在 UI 中可见

用户不看日志或状态文件，也必须能从 UUFlow 界面知道当前键盘语义是 `windows`、`mac` 还是 `off`。

- 状态展示必须融入现有视觉体系，不单独堆一个突兀的新窗口或大型面板；
- 优先复用设置页现有状态区域、菜单栏状态或其他合适位置；
- 最终位置根据实施 2B 时的实际界面决定，不能只凭代码结构预设；
- 如果仅从代码无法可靠判断布局，先截取当时的 UUFlow 设置页、状态栏和相关页面供审阅，再确定位置；
- UI 只展示状态，不作为键盘控制逻辑的数据源；
- `windows / mac / off` 必须来自同一套 UUFlow controller state，与本地状态合同共享事实源。

Phase 2B 的当前界面参考见 [`docs/images/phase-2b-ui-reference`](docs/images/phase-2b-ui-reference)。这些截图只用于后续判断状态放置位置，不代表 2B 已实现。

## 步骤 4：Local Compute 影子消费，再切生产

跨仓库职责：

### UUFlow

负责：

- UU 控制端识别；
- 平台 / 显式键盘语义映射；
- 本地状态输出；
- 自己的打包、安装和回归。

### Local_Compute_Infrastructure

负责：

- 读取 UUFlow 状态合同；
- windows / mac / off 三态；
- Karabiner 的 uu_remote_active、fallback 与切换顺序；
- Mac mini 机器级安装、回滚和验证记录。

迁移顺序必须是：

1. 先部署 UUFlow 状态 producer；
2. 在 ThinkPad 当前真实会话证明 windows；
3. 在 Neo 真实会话证明 mac；
4. Local Compute 候选读取 UUFlow 状态；
5. 离线与临时验证全部通过；
6. 原子切换 Local consumer；
7. ThinkPad 真人最小验证 Ctrl+A/C/V；
8. Neo 路径确认不会套 Windows 语义；
9. 再退役旧 binary reader。

任一时刻至少保留一条健康识别链。

## 步骤 5：退役旧 UU 二进制 reader

只有新链路真实生产通过后，才从 active runtime 删除：

- UUReadState.swift
- uu-read-state
- 固定二进制 offset
- UU executable 常量读取
- plist 解密
- Cache.db / 私有平台查询链中只服务于旧平台识别的活动代码
- 对应构建与部署逻辑

历史报告保留，明确标注为 retired implementation。

完成后，UU 普通升级不应再因为二进制位置变化单独导致 Ctrl 整族失效。

## Phase 2 完成标准

- 用户可见产品名全部为 UUFlow；
- 上游运行时更新入口完全退出产品；
- UUFlow 是唯一控制端状态源；
- ThinkPad → windows；
- Neo → mac；
- 手机/平板/未知/过期 → off；
- Local Compute 只消费 UUFlow 状态；
- 旧 binary reader 已从 active runtime 退役；
- ThinkPad Ctrl+A/C/V 真人通过；
- Phase 1 屏幕路由和 Dell 恢复没有回归。

---

# Phase 3：macOS Controller LOCAL / REMOTE 键盘模式

Phase 2 完成后开始。

首个真实验证设备仍为 MacBook Neo；Mac mini 作为控制端时复用同一 macOS Controller 行为模型。第一版只做键盘，不做触控板。

## 行为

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

第一批用户意图与 macOS Controller 对齐：应用切换、Space 切换和区域截图。实际验证前不假设 Alt、Win、Ctrl 到远端 macOS 修饰键的最终组合；Windows 的物理组合可以不同，但 REMOTE 到达远端后必须完成同一动作意图。

---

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

## 两个仓库的长期职责

### YuukiAS/UUFlow

产品与远控行为的事实来源：

- 控制端识别；
- 专属屏和路由；
- 移动端触控；
- 电脑屏与临时主屏；
- 控制端键盘语义状态；
- Controller 产品。

### YuukiAS/Local_Compute_Infrastructure

机器配置与部署事实来源：

- Mac mini / Neo / ThinkPad / Legion 的安装状态；
- Karabiner 配置；
- UUFlow 本地状态消费合同；
- 系统级启动、回滚与验收；
- BetterDisplay 等机器环境基线。

Local Compute 不再复制 UUFlow 的控制端识别实现。

---

## 当前实施顺序

1. **整合并冻结 Phase 1 当前本地实现**，确保全部真实验证提交进入主线。
2. **Phase 2 / 产品化**：用户可见名称统一为 UUFlow。
3. **Phase 2 / 更新收口**：移除上游 Snug 运行时更新检查和更新 UI。
4. **Phase 2 / 状态源统一**：UUFlow 输出控制端键盘语义状态。
5. **Phase 2 / 双仓迁移**：Local Compute 影子消费 → 真实验证 → 切生产 → 删除旧 binary reader。
6. **Phase 3**：MacBook Neo LOCAL / REMOTE + Alt+Tab。
7. **Phase 4**：Windows LOCAL / REMOTE。
8. **Phase 5**：MacBook Neo 触控板远端手势。
9. **Phase 6**：Windows 触控板与后续增强。

每一阶段通过自己的真实验收后再进入下一阶段；不为了“顺手”把未来阶段提前塞进当前实现。
