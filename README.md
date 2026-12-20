# UUFlow

用手机远程操作 Mac 时，可以把选中的窗口铺满小屏。换成笔记本连接，同一台 Mac 可以给你一块比例合适的普通桌面。**只需把 UUFlow 装在被远程操作的 Mac 上**，手机、平板和电脑照常用 UU远程 连接。

UUFlow 是第三方 macOS 菜单栏应用。UU远程 负责连接和传输画面，UUFlow 在 Mac 上创建专属屏、移动窗口，结束后恢复原有布局。目前从源码安装，尚无公开的二进制发行版。

[English](README.en.md)　[日本語](README.ja.md)　[开发文档](docs/development.md)　[工作原理](docs/how-it-works.md)

## 选哪种屏幕

| 你想做什么 | 在 Mac 上为这台设备选择 | 连接后看到什么 |
| --- | --- | --- |
| 用手机读网页、回消息 | 手机屏 | 从 App 资源库选窗口，触控滚动，按需放大字号 |
| 用平板操作 Mac 应用 | 平板屏 | 适合平板比例的应用窗口和触控操作 |
| 用另一台电脑办公 | 电脑屏 | 普通 Mac 桌面，按需从菜单栏打开「App 资源库」搬入窗口 |
| 继续看原来的显示器 | 始终旁路 | 保留原有显示布局 |

**以下键盘功能仅见于开发候选，仍待实机验证。** 设备分工见[产品说明](docs/product.md)，进度见[路线图](ROADMAP.md#current-goals)。

连接后，在「屏幕」页查看本次控制端、屏幕和键盘模式。临时选择只影响本次远程。按键转换需要另行接入键盘增强服务。控制端快捷键路由与触控板尚未接入。

## 安装

被控 Mac 需要 macOS 14 或更新版本、带 Swift 6 的 Xcode 和可用的 UU远程。屏幕和触控功能可独立使用，无需 Karabiner。

```bash
git clone https://github.com/YuukiAS/UUFlow.git
cd UUFlow
scripts/uuflow check
```

检查通过后，在没有远程会话时运行 `scripts/uuflow install`。脚本会退出已有实例，安装并打开 `/Applications/UUFlow.app`。从 Snug 迁移时，脚本确认新实例启动后会移除旧的 `/Applications/Snug.app`。只想构建时用 `scripts/uuflow app`。

## 第一次连接

1. 在 Mac 上按欢迎页提示允许「辅助功能」。点菜单栏的 UUFlow，打开「设置…」中的「屏幕」。找不到图标时，重新打开 UUFlow 也能进入设置。
2. 选择已有屏幕或点「添加屏幕…」，选设备类型、方向和型号，确认屏幕已开启。给新屏幕起一个在 UU远程 中容易认出的名字。
3. 从另一台设备用 UU远程 连入。保持连接，在 Mac 的「控制端规则」里找到当前设备，把它绑定到刚才的屏幕。尚未绑定的设备默认沿用原显示器。多台设备同名时，先给它们设置不同的名称，避免共用规则。
4. 在 UU远程 的屏幕列表中选中这块屏。打开 Mac 菜单栏里的 UUFlow，核对正在看的屏幕。以后同名设备连入时，UUFlow 会按保存的规则建屏。

每台设备可以绑定不同的屏幕。一次连接最多创建一块专属屏。临时主屏规则生效时，UUFlow 会在撤屏前先恢复原主屏和排列。创建和撤除虚拟屏时会保护物理屏的分辨率、HiDPI 和刷新率。

### 连接后画面与预期不同

- **只看到原显示器。** 先看「屏幕」页是否识别出唯一的设备名。设备改名后要重新绑定。名称缺失、同时出现多个名称、目标屏已关闭或已删除时，UUFlow 都会旁路。
- **专属屏已建好，窗口还在另一块屏。** 在电脑专属屏的菜单栏打开「App 资源库」，找到窗口并选择「放到这块屏」。
- **改完比例后点按错位。** 在 UU远程 中切到另一块屏再切回来，让画面按新尺寸传输。
- **断开后仍在等待。** UUFlow 留出 15 秒供重连。确定用完时，在等待期间从菜单栏选择「立即结束本次远程」，提前开始还原。

## 开发命令

```text
scripts/uuflow check             构建并运行测试
scripts/uuflow app               构建 build/UUFlow.app
scripts/uuflow install           安全安装并打开 /Applications/UUFlow.app
scripts/uuflow dist              生成本地签名、公证的 UUFlow DMG
scripts/uuflow remote-check uu   UU远程 兼容自检
```

## 权限与数据

UUFlow 在本机读取 UU远程 的辅助功能界面和推流日志，用于识别设备和画面来源。辅助功能权限也用于移动窗口和转换触控操作。可选的窗口截图功能另需录屏权限。首次启动会尝试开启登录启动，可在「通用」中调整。

配置和窗口还原记录沿用 `~/Library/Application Support/Snug`。启动时不会自动检查或下载上游更新。排查识别问题可运行 `scripts/uuflow remote-check uu`，分享输出前请隐去设备名和个人信息。签名、公证、本地打包和旧版权限迁移见[开发文档](docs/development.md)。

## 上游与许可

UUFlow 基于 [Snug](https://github.com/zephyr4123/snug) 与更早的 [UUyc-companion](https://github.com/aoyamashou/UUyc-companion) 发展，沿用 MIT 许可。原作者版权、第三方归属和完整条款见 [LICENSE](LICENSE)。
