# UUFlow

When you access a Mac from your phone, you can expand one window to fill the screen. Connect from a laptop and you get a regular Mac desktop sized for that display. **Install UUFlow on the Mac you want to access.** The phone, tablet or computer you connect from only needs UU Remote for these features.

UUFlow is a third-party macOS menu bar app. UU Remote handles the connection and video. UUFlow creates a display on the Mac, moves windows and restores the layout when the session ends. For now, install from source. There is no public binary release.

[中文](README.md)　[日本語](README.ja.md)　[Development](docs/development.md)　[How it works](docs/how-it-works.md)

## Choose a display

| Connecting from | Choose on the Mac | What you get |
| --- | --- | --- |
| Phone | Phone display | Pick a window in the App Library, scroll by touch and enlarge text as needed |
| Tablet | Tablet display | A touch workspace fitted to the tablet |
| Another computer | Computer display | A regular desktop with an on-demand App Library in the menu bar |
| Any device using the existing monitor | Always bypass (始终旁路) | The original display arrangement |

**The keyboard features below are in development builds and await testing on real devices.** See [device roles](docs/product.md) and the [roadmap](ROADMAP.md#current-goals).

Open Screens to check the controller, display and keyboard mode. A temporary choice lasts for this session. Key remapping requires a separate helper. Controller shortcut routing and trackpad support are pending.

## Install from source

Use macOS 14 or later, Xcode with Swift 6 and a working UU Remote installation on the Mac. Display and touch features work independently of Karabiner.

```bash
git clone https://github.com/YuukiAS/UUFlow.git
cd UUFlow
scripts/uuflow check
```

Between sessions, run `scripts/uuflow install`. It closes running instances and installs and opens `/Applications/UUFlow.app`. During migration, the installer removes `/Applications/Snug.app` once the new app starts successfully. Use `scripts/uuflow app` to build only.

## First connection

1. Grant Accessibility access on the Mac. Open UUFlow in the menu bar and choose Settings (设置…) and Screens (屏幕). Reopening the app also takes you to settings.
2. Select an existing display or add one (添加屏幕…). Choose the device type, orientation and model. Give the display a recognizable name and enable it.
3. Connect through UU Remote. While connected, find the device in 控制端规则 and assign the display. An unassigned device uses the existing monitor. Give devices distinct names so they don’t share a rule.
4. Select the named display in UU Remote. Check the UUFlow menu on the Mac to see which display is being streamed. UUFlow remembers the rule by exact device name.

Each connection gets at most one virtual display. If a rule makes it the main display for the session, UUFlow restores the previous main display and arrangement before removing it. It preserves physical display resolution, HiDPI and refresh rate.

### Troubleshooting

- **Only the existing monitor appears.** Check for one matching device name and an enabled display. Bind a renamed device again. Missing or ambiguous names and disabled or deleted displays leave the existing layout in place.
- **A window is on another display.** On the computer display, open App Library (App 资源库) from the menu bar and choose 放到这块屏 for that window.
- **Taps land in the wrong place after a change in aspect ratio.** Switch displays in UU Remote and switch back.
- **The session is waiting to reconnect.** The grace period lasts 15 seconds. During that time, choose 立即结束本次远程 from the menu bar to start restoring windows immediately.

## Development commands

```text
scripts/uuflow check             Build and run tests
scripts/uuflow app               Build build/UUFlow.app
scripts/uuflow install           Safely install and open /Applications/UUFlow.app
scripts/uuflow dist              Build a locally signed and notarized UUFlow DMG
scripts/uuflow remote-check uu   Run the UU Remote compatibility check
```

## Permissions and data

UUFlow reads the local UU Remote accessibility interface and streaming logs to identify devices and displays. Accessibility also supports moving windows and touch input. Optional window capture requires screen recording permission. On first launch, UUFlow tries to enable launch at login. Change this in General (通用).

Settings and window recovery records remain in `~/Library/Application Support/Snug`. UUFlow does not check for or download upstream updates at launch. Use `scripts/uuflow remote-check uu` for diagnostics and redact device names and personal data before sharing output. See [Development](docs/development.md) for signing, packaging and migration.

## Upstream and license

UUFlow builds on [Snug](https://github.com/zephyr4123/snug) and the earlier [UUyc-companion](https://github.com/aoyamashou/UUyc-companion). See [LICENSE](LICENSE) for the MIT license, copyright and attribution.
