# 在 Windows 上试用 UUFlow

## 独立隔离版

只想体验托盘时，使用单独交付的 `UUFlowTrial-win-x64.zip`。Windows 构建会将它放入 `Windows-evidence`。本机交叉构建的版本另标为 `UUFlowTrial-cross-x64.zip`，没有 Windows 原生自测记录。先核对交接中的 SHA-256，解压到空目录，保留同目录的图标和许可。在含有 `UUFlowTrial` 子目录的解压目录打开 PowerShell，运行下列命令。遇到系统拦截就停止，不要关闭安全防护。

```powershell
$exe = Resolve-Path .\UUFlowTrial\UUFlowTrial.exe
$test = Start-Process -FilePath $exe.Path -ArgumentList '--self-test' -PassThru
if (!$test.WaitForExit(20000) -or $test.ExitCode -ne 0) { throw 'Tray self-test failed' }
Start-Process -FilePath $exe.Path
```

点击通知区域的 UUFlow，开始隔离试用。查看「本机」和「可切到」的对象，点击「模拟切到远端 Mac」再回到本机。结束试用后退出 UUFlow。此版本不读取连接配置，拒绝 `--pilot`，不启用真实按键转发。退出后即可移走解压目录。不要同时运行两个托盘。

## 完整控制端

先在 [Windows x64 构建记录](https://github.com/YuukiAS/UUFlow/actions/workflows/windows.yml?query=branch%3Acodex%2Fuuflow-g1-g5-20261220) 找到指定提交的成功运行。下载同一次运行的 `UUFlow-win-x64.zip` 和 `Windows-evidence`。把后者解压到同一目录，保留应用压缩包。已有源码目录和旧版试验结果保持原样。试用电脑无需安装 Swift、Git 或开发工具。

## 核对和启动

由 Windows 端执行人员在下载目录打开 PowerShell。将交接中的 40 位提交号填入脚本的 $expected 变量。提交、校验值或文件不符时停止，保留第一条错误。

~~~powershell
& {
$expected = '填入完整提交号'
$ErrorActionPreference = 'Stop'
$zip = 'UUFlow-win-x64.zip'
$report = Get-Content -LiteralPath diagnostics.txt
if ($expected -notmatch '^[0-9a-f]{40}$' -or
    $report -notcontains "candidate=$expected" -or
    $report -notcontains 'unpacked=PASS hooks=off live=untested') { throw 'Wrong build' }
$hash = (Get-FileHash -Algorithm SHA256 -LiteralPath $zip).Hash
if ((Get-Content -LiteralPath "$zip.sha256" -Raw).Trim() -ne "$hash  $zip" -or
    $report -notcontains "sha256=$hash") { throw 'Wrong archive' }
$dest = Join-Path $PWD ('trial-' + [guid]::NewGuid().ToString('N'))
Expand-Archive -LiteralPath $zip -DestinationPath $dest
$exe = Join-Path $dest 'UUFlow\UUFlow.exe'
$p = Start-Process -FilePath $exe -ArgumentList '--self-test' -PassThru
if (!$p.WaitForExit(20000)) { $p.Kill(); throw 'Self-test timeout' }
if ($p.ExitCode -ne 0) { throw "Self-test exit $($p.ExitCode)" }
$tray = Start-Process -FilePath $exe -PassThru
if ($tray.WaitForExit(2000)) { throw "Tray exit $($tray.ExitCode)" }
if ($tray.Path -ne $exe) { throw 'Wrong tray process' }
$tray.Id
}
~~~

隐藏窗口自测通过后会正常启动。点击通知区域的 UUFlow 图标，选择「开始隔离试用」，切到远端再切回本机。结束试用，关闭并重开面板，最后退出。确认本机大写状态显示与系统一致。系统拦截运行时保留提示，不关闭安全防护。

## 交回结果

记录提交号、压缩包校验值、Windows 版本、已有工具链情况、自测退出码、托盘是否可见及实际操作结果。失败时附第一条脱敏错误和复现步骤。日志留在本机，不上传设备名、窗口标题、按键或账号。普通试用不启用转发、不挂钩、不安装服务。真实联调另行确认。

## 双屏指针诊断

**仅在获准的 Windows 复测中使用**。执行人员从同一次成功构建的 Windows-evidence 取出 UUFlowPointer.exe，确认提交号后，用下面的命令核对校验值并启动。日常压缩包不含此工具，托盘不会启动它。

~~~powershell
& {
$ErrorActionPreference = 'Stop'
$expected = '填入完整提交号'
$report = Get-Content -LiteralPath diagnostics.txt
if ($expected -notmatch '^[0-9a-f]{40}$' -or
    $report -notcontains "candidate=$expected" -or
    $report -notcontains 'pointer_state=PASS' -or
    $report -notcontains 'unpacked=PASS hooks=off live=untested') { throw 'Wrong build' }
$tool = 'UUFlowPointer.exe'
$hash = (Get-FileHash -Algorithm SHA256 -LiteralPath $tool).Hash
if ((Get-Content "$tool.sha256" -Raw).Trim() -ne "$hash  $tool" -or
    $report -notcontains "pointer.sha256=$hash") { throw 'Wrong diagnostic' }
& .\UUFlowPointer.exe
if ($LASTEXITCODE -ne 0) { throw "Pointer check exit $LASTEXITCODE" }
}
~~~

**看到表头后**，在 20 秒内把指针从虚拟屏 1 移到屏 2，再移回来。若指针消失，用 Windows 的 Alt+Tab 切出。工具每 100 毫秒检查一次，仅在状态变化时输出相对时间、匿名窗口代号和状态。不记录标题、坐标、按键或输入内容。

**判断结果时**，front 和 hover 分别表示前台窗口和指针下的窗口。字母仅区分 UU 安装目录下程序的根窗口，不能当作远端屏号。observed 包含仅悬停的情况。capture 只检查前台线程中属于该窗口的鼠标捕获。cursor 的 V、H、S 分别表示 Windows 光标可见、隐藏、被系统抑制，问号表示未知。clipped 表示指针活动范围是否受限。这些信息无法单独证明远端画面或远端光标是否正常。

## 复现构建

仅构建机需要 Git、CMake 3.21 以上版本、Visual Studio 2022 的 MSVC x64 组件和 Windows SDK。同步任务分支 `codex/uuflow-g1-g5-20261220`，在指定提交的独立干净工作树中阅读仓库约定和[控制端说明](controller.md)。在构建机的 PowerShell 中单独设置 `$expected` 为该提交的完整 40 位编号，然后运行 `./scripts/controller/windows.ps1 -ExpectedCommit $expected`。保留脚本输出的独立目录和诊断记录。无需更改系统执行策略。

脚本运行路由、托盘回调、身份检查、指针、[触控板](touchpad.md)、隐藏窗口和入站进程测试，核对 x64 架构、静态运行库及导入表。解压后只用系统路径再测一次。压缩包含程序、图标、项目许可证和 C++/WinRT 许可声明。旧 Swift 脚本 `windows-swift.ps1` 保留作迁移核对。

## Windows 被控端隔离试验

构建目录中的 `UUFlowHost.exe` 独立于托盘，不随主包启动。两种模式都只接收匿名管道送来的固定测试会话。控制端在另一个进程中用样例按键生成消息。接收端不会接管键盘、改变系统输入法、改屏或移动用户窗口。

解压构建脚本输出的 `UUFlowHostLab-win-x64.zip`。进入同时包含两个程序的文件夹，在 cmd 中执行以下命令。

```bat
callbacks.exe --host-frame | UUFlowHost.exe --isolated
callbacks.exe --workspace-frames | UUFlowHost.exe --workspace
```

第一条应显示 `slot=1 input=B` 和 `restored=A applied=1`。第二条依次显示 `window=2`、`window=1` 和 `restored=1 applied=2`。Windows 下第二条会创建隐藏的自有编辑框，按 16∶9 样例画面适配内容。关闭管道后核对原位置、大小、可见标志、两份草稿、选区和键盘布局，再销毁样例。其他平台只测管道、选择顺序和几何。

要试不同的画面比例，在第二条命令末尾加一个空格和宽高，例如 `2560x1600`。两个样例编辑框会在 960 × 640 的区域内等比居中。第一行应为 `area=960x600+0+20`，表示内容宽 960、高 600，距左边 0、距上边 20。改用竖屏 `1600x2560` 时应为 `area=400x640+280+0`。两次都应回到窗口 1。只调整样例内容，不更改系统分辨率。

残帧、重复帧和错序帧不会执行。第 4 个有效动作完成后立即恢复退出。此前写端悬挂时，接收进程从开始读管道起等待最多 1.5 秒，归还样例并退出。无需卸载。临时 Python 虚拟环境中的 `scripts/controller/host.py` 还会验证停在第二窗时断管、损坏输入和超时的恢复。

Legion 与 CUHK Workstation 均需分别确认真实入站会话和独占操控权，才可接入真实显示、工作区与输入源。配对顺序只校验轮次。普通窗口标题和注入标志都不能证明是谁在控制。Legion 控制 Mac 时原来的旁路规则保持不变。
