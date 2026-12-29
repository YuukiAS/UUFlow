# Windows 被控端隔离试验

适用于 Windows x64。仅供隔离试验。若系统阻止运行，请停止，不要绕过防护。

完整解压后，在有 callbacks.exe 和 UUFlowHost.exe 的同一个目录打开 cmd。两条命令分别检查输入源样例和两个自有窗口的选择及恢复。

```bat
callbacks.exe --host-frame | UUFlowHost.exe --isolated
callbacks.exe --workspace-frames | UUFlowHost.exe --workspace
```

第一条应显示 `slot=1 input=B` 和 `restored=A applied=1`。第二条应依次显示 `window=2`、`window=1` 和 `restored=1 applied=2`。失败时停止并保留首条错误。

要试不同的画面比例，在第二条命令末尾加一个空格和宽高，例如 `2560x1600`。两个样例编辑框会在 960 × 640 的区域内等比居中。第一行应为 `area=960x600+0+20`，表示内容宽 960、高 600，距左边 0、距上边 20。改用竖屏 `1600x2560` 时应为 `area=400x640+280+0`。两次都应回到窗口 1。只调整样例内容，不更改系统分辨率。

程序只处理管道内的固定样例，结束后自行退出，不接管键盘、改变系统输入法、修改屏幕或移动用户窗口。收到第 4 个有效动作后立即恢复退出。此前如遇停顿，从开始读管道起最多等待 1.5 秒。退出后可移走解压目录。
