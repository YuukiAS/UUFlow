# ThinkPad 上的 UUFlow 验证

先同步任务分支。保留原目录和本机改动，每轮用单独的干净目录。首轮基线为 5421c0bb0e92ef57f6720a1fa7d901df14ae7346。下列命令使用 GitHub 上的任务分支，即使本机曾经从离线包克隆，也不会再从旧包读取。

## 取得候选

在 x64 开发者 PowerShell 中执行。先设置以下变量。已有仓库时把最后一行换成仓库绝对路径。收到更新的最低提交号时，把 $baseline 换成该完整提交号。

~~~powershell
$ErrorActionPreference = 'Stop'
$url = 'https://github.com/YuukiAS/UUFlow.git'
$branch = 'codex/uuflow-g1-g5-20261220'
$baseline = '5421c0bb0e92ef57f6720a1fa7d901df14ae7346'
$repo = Join-Path $PWD ('UUFlow-source-' + [guid]::NewGuid().ToString('N'))
~~~

首次使用才需要克隆。

~~~powershell
git clone --single-branch --branch $branch --no-checkout $url $repo
if ($LASTEXITCODE -ne 0) { throw 'clone failed' }
~~~

每次收到新提交都在同一开发者环境的初始目录执行下段。相同提交可沿用结果。下段会拒绝早于指定版本的提交。

~~~powershell
git -C $repo fetch --no-tags $url "refs/heads/$branch"
if ($LASTEXITCODE -ne 0) { throw 'fetch failed' }
$expected = git -C $repo rev-parse --verify 'FETCH_HEAD^{commit}'
if ($LASTEXITCODE -ne 0) { throw 'missing candidate' }
git -C $repo merge-base --is-ancestor $baseline $expected
if ($LASTEXITCODE -ne 0) { throw 'wrong branch' }
$dest = Join-Path (Split-Path -Parent $repo) ('UUFlow-test-' + [guid]::NewGuid().ToString('N'))
git -C $repo worktree add --detach $dest $expected
if ($LASTEXITCODE -ne 0) { throw 'worktree failed' }
$expected
~~~

## 构建和隔离试用

阅读本次提交的 AGENTS.md、GOALS.md、ROADMAP.md、docs/development.md 和 docs/controller.md。按仓库要求登记本次运行并预检。记录已有的 Windows、Swift 6、Visual Studio C++、SDK、Git 和 Python 3 版本。工具不足时先完成其余检查，保留第一条错误。不要更改系统执行策略。

~~~powershell
Push-Location -LiteralPath $dest
$previous = @($env:TEMP, $env:TMP, $env:TMPDIR)
try {
    $tmp = New-Item -ItemType Directory -Path 'build\tmp' -Force
    $env:TEMP = $env:TMP = $env:TMPDIR = $tmp.FullName
    ./scripts/controller/windows.ps1 -ExpectedCommit $expected
} finally {
    $env:TEMP, $env:TMP, $env:TMPDIR = $previous
    Pop-Location
}
~~~

脚本核对当前提交，运行共享测试及双进程回归，打包发布版本，再从解包目录做隐藏窗口自测。首轮基线有 35 项共享测试、12 个配对场景、6 个模拟效果、4 个错误对照和 2 个过期反例。检查断管、错编号、错值、超时及恢复。后续版本按该提交的用例计数，不能以零项或部分通过代替全套结果。

另从新解包目录正常打开程序，点托盘图标，开始隔离试用、切到远端、回到本机、结束并退出。只验证隔离入口。不要启用转发、挂钩、连接真实会话、安装服务或修改系统设置。真实按键另行确认。

## 交回结果

首个失败先反馈完整提交号、命令、退出码和脱敏错误。通过后报告用例数、解包自测、托盘实测、ZIP 路径与 SHA-256、诊断文件位置和未验项。诊断原文留在本机。不要提交设备标识、窗口标题、输入、账号或本地日志。

Windows 端负责原生验证和问题定位，主作者统一修改源码及文案。待修复推送后只同步有变化的版本，复验原失败项和受影响的入口。保留每轮证据，勿合并或推送。
