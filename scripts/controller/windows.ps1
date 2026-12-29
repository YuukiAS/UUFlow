[CmdletBinding()]
param([Parameter(Mandatory=$true)][ValidatePattern('^[a-fA-F0-9]{40}$')][string]$ExpectedCommit)
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
if ($env:OS -ne 'Windows_NT' -or ![Environment]::Is64BitProcess) { throw 'Windows x64 required' }
Set-Location (Resolve-Path (Join-Path $PSScriptRoot '..\..'))
function Invoke-Checked([string]$Tool, [string[]]$Arguments) {
    & $Tool @Arguments
    if ($LASTEXITCODE -ne 0) { throw "$Tool exit $LASTEXITCODE" }
}
$commit = (Invoke-Checked 'git' @('rev-parse','HEAD')).Trim()
if ($commit -ne $ExpectedCommit) { throw 'Different candidate' }
if (Invoke-Checked 'git' @('status','--porcelain','--untracked-files=normal')) { throw 'Use a clean isolated checkout' }
$root = Join-Path $PWD ('build\win-' + [guid]::NewGuid().ToString('N'))
$tree = Join-Path $root 'obj'
$app = Join-Path $root 'UUFlow'
$null = New-Item -ItemType Directory -Path $app -Force
$log = Join-Path $root 'diagnostics.txt'
if ($env:GITHUB_ACTIONS -eq 'true') {
    "folder=$root" | Out-File -FilePath $env:GITHUB_OUTPUT -Encoding utf8 -Append
}
function Write-Result([string]$Line) {
    [System.IO.File]::AppendAllText($log, $Line + [Environment]::NewLine, [System.Text.UTF8Encoding]::new($false))
}
Write-Result "candidate=$commit"
Write-Output $log
$stage = 'configure'
try {
    Invoke-Checked 'cmake' @('-S','Windows','-B',$tree,'-G','Visual Studio 17 2022','-A','x64')
    $stage = 'build'
    Invoke-Checked 'cmake' @('--build',$tree,'--config','Release','--parallel','2')
    $stage = 'test'
    Invoke-Checked 'ctest' @('--test-dir',$tree,'-C','Release','--no-tests=error','--output-on-failure','-V') |
        Tee-Object -Variable transcript
    $summary = $transcript -join [Environment]::NewLine
    foreach ($test in @('contract','callbacks','identity','panel','trial_panel','pointer_state','touchpad_state','inbound','host_pipe','workspace_pipe')) {
        if ($summary -notmatch ("Test\s+#\s*\d+:\s+" + $test + "\s+\.+\s+Passed")) { throw "Missing test $test" }
        Write-Result "$test=PASS"
    }
    foreach ($line in $transcript) {
        if ($line -match '^\d+: (\d+ (routes|frames|pointer checks|touchpad checks|host checks) passed)$') { Write-Result $Matches[1] }
    }
    $stage = 'imports'
    $vswhere = Join-Path ([Environment]::GetFolderPath('ProgramFilesX86')) 'Microsoft Visual Studio\Installer\vswhere.exe'
    $vs = Invoke-Checked $vswhere @('-latest','-version','[17.0,18.0)','-products','*','-requires','Microsoft.VisualStudio.Component.VC.Tools.x86.x64','-property','installationPath')
    $dump = Get-ChildItem "$vs\VC\Tools\MSVC\*\bin\Hostx64\x64\dumpbin.exe" |
        Sort-Object FullName -Descending | Select-Object -First 1 -ExpandProperty FullName
    if (!$dump) { throw 'dumpbin unavailable' }
    $bin = Join-Path $tree 'Release'
    Copy-Item -LiteralPath "$bin\UUFlow.exe","$bin\Controller.ico",'LICENSE','Windows/THIRD-PARTY.txt' -Destination $app
    $exe = Join-Path $app 'UUFlow.exe'
    function Test-Binary([string]$exe, [string]$prefix) {
        $headers = Invoke-Checked $dump @('/nologo','/headers',$exe)
        if (!($headers -match '^\s*8664\s+machine\s+\(x64\)')) { throw 'Wrong architecture' }
        Write-Result ($prefix + "architecture=x64 runtime=MT license=MIT")
        $imports = Invoke-Checked $dump @('/nologo','/imports',$exe)
        $libraries = @($imports | ForEach-Object {
            if ($_ -match '^\s*(\S+\.dll)\s*$') { $Matches[1] }
        } | Sort-Object -Unique)
        $dependents = Invoke-Checked $dump @('/nologo','/dependents',$exe)
        $direct = @($dependents | ForEach-Object {
            if ($_ -match '^\s*(\S+\.dll)\s*$') { $Matches[1] }
        } | Sort-Object -Unique)
        Write-Result ($prefix + "imports=" + ($libraries -join ','))
        Write-Result ($prefix + "dependents=" + ($direct -join ','))
        Write-Output ($prefix + "imports=" + ($libraries -join ','))
        if (!$direct.Count -or !$libraries.Count -or (Compare-Object $direct $libraries)) { throw 'Import lists disagree' }
        if ($libraries -notcontains 'kernel32.dll' -or ($prefix -ne 'sender.' -and $libraries -notcontains 'user32.dll')) { throw 'Incomplete import report' }
        foreach ($dll in $libraries) {
            Write-Result ($prefix + "import=$dll")
            if ($prefix -eq 'touchpad.' -and $dll -eq 'hid.dll') { continue }
            if ($dll -notmatch '^(kernel32|user32|gdi32|shell32|advapi32|dwmapi|comctl32|ole32|oleaut32|combase|rpcrt4|bcrypt|ntdll|shcore|api-ms-win-(core|security|eventing|shcore)-[a-z0-9-]+)\.dll$') {
                throw "Unexpected import $dll"
            }
        }
    }
    Test-Binary $exe ''
    Test-Binary "$bin\UUFlowTrial.exe" 'trial.'
    $stage = 'host'
    $receiver = Join-Path $bin 'UUFlowHost.exe'
    Test-Binary $receiver 'host.'
    $sender = Join-Path $bin 'callbacks.exe'
    Test-Binary $sender 'sender.'
    if ($env:GITHUB_ACTIONS -eq 'true') {
        $environment = Join-Path $root 'test-env'
        Invoke-Checked 'python' @('-m','venv','--without-pip',$environment)
        Invoke-Checked (Join-Path $environment 'Scripts\python.exe') @('-IB','scripts/controller/host.py',$bin)
        Write-Result 'host.extended=PASS'
    }
    $stage = 'pointer'
    $probe = Join-Path $bin 'UUFlowPointer.exe'
    Test-Binary $probe 'pointer.'
    # 非法参数只测装载及拒绝路径，构建机不采样。
    $probeCheck = [System.Diagnostics.Process]::Start($probe, '--invalid')
    try {
        if (!$probeCheck.WaitForExit(5000)) { $probeCheck.Kill(); throw 'Pointer check timeout' }
        if ($probeCheck.ExitCode -ne 2) { throw 'Pointer argument check failed' }
    } finally { $probeCheck.Dispose() }
    $stage = 'touchpad'
    $touchpad = Join-Path $bin 'UUFlowTouchpad.exe'
    Test-Binary $touchpad 'touchpad.'
    $loadCheck = [System.Diagnostics.Process]::Start($touchpad, '--invalid')
    try {
        if (!$loadCheck.WaitForExit(5000)) { $loadCheck.Kill(); throw 'Touchpad check timeout' }
        if ($loadCheck.ExitCode -ne 2) { throw 'Touchpad argument check failed' }
    } finally { $loadCheck.Dispose() }
    $stage = 'hostLab'
    $lab = Join-Path $root 'UUFlowHostLab'
    $null = New-Item -ItemType Directory -Path $lab
    Copy-Item -LiteralPath $sender,$receiver,'LICENSE','Windows/THIRD-PARTY.txt' -Destination $lab
    Copy-Item -LiteralPath 'Windows/HostLab.md' -Destination (Join-Path $lab 'README.md')
    $labZip = Join-Path $root 'UUFlowHostLab-win-x64.zip'
    Compress-Archive -LiteralPath $lab -DestinationPath $labZip
    $labTest = Join-Path $root 'lab-unpacked'
    Expand-Archive -LiteralPath $labZip -DestinationPath $labTest
    $unpackedLab = Join-Path $labTest 'UUFlowHostLab'
    $labFiles = @('callbacks.exe','UUFlowHost.exe','LICENSE','THIRD-PARTY.txt','README.md')
    if (@(Get-ChildItem $labTest -Recurse -File -Force).Count -ne $labFiles.Count) { throw 'Unexpected lab files' }
    foreach ($name in $labFiles) {
        $file = Join-Path $unpackedLab $name
        if (!(Test-Path -LiteralPath $file -PathType Leaf) -or
            (Get-FileHash -LiteralPath $file).Hash -ne (Get-FileHash -LiteralPath (Join-Path $lab $name)).Hash) {
            throw "Lab archive mismatch for $name"
        }
    }
    foreach ($test in @('pipe.cmake','workspace.cmake')) {
        Invoke-Checked 'cmake' @("-DSENDER=$unpackedLab\callbacks.exe","-DHOST=$unpackedLab\UUFlowHost.exe",'-P',"Windows/tests/$test")
        Write-Result "hostLab.$test=PASS"
    }
    $labHash = (Get-FileHash -Algorithm SHA256 -LiteralPath $labZip).Hash.ToLowerInvariant()
    [System.IO.File]::WriteAllText("$labZip.sha256", "$labHash  UUFlowHostLab-win-x64.zip" + [Environment]::NewLine, [System.Text.Encoding]::ASCII)
    Write-Result "hostLab.sha256=$labHash"
    $stage = 'package'
    $demo = Join-Path $root 'UUFlowTrial'
    $null = New-Item -ItemType Directory -Path $demo
    Copy-Item -LiteralPath "$bin\UUFlowTrial.exe","$bin\Controller.ico",'LICENSE','Windows/THIRD-PARTY.txt' -Destination $demo
    $demoZip = Join-Path $root 'UUFlowTrial-win-x64.zip'
    Compress-Archive -LiteralPath $demo -DestinationPath $demoZip
    $demoTest = Join-Path $root 'trial-unpacked'
    Expand-Archive -LiteralPath $demoZip -DestinationPath $demoTest
    $demoExe = Join-Path $demoTest 'UUFlowTrial\UUFlowTrial.exe'
    if (@(Get-ChildItem $demoTest -Recurse -File -Force).Count -ne 4 -or
        (Get-FileHash -LiteralPath $demoExe).Hash -ne (Get-FileHash -LiteralPath "$bin\UUFlowTrial.exe").Hash) {
        throw 'Trial archive mismatch'
    }
    $zip = Join-Path $root 'UUFlow-win-x64.zip'
    Compress-Archive -LiteralPath $app -DestinationPath $zip
    $trial = Join-Path $root 'unpacked'
    Expand-Archive -LiteralPath $zip -DestinationPath $trial
    $app = Join-Path $trial 'UUFlow'
    $files = Get-ChildItem $trial -Recurse -File -Force
    if ($files.Count -ne 4) { throw 'Unexpected archive contents' }
    foreach ($name in @('UUFlow.exe','Controller.ico','LICENSE','THIRD-PARTY.txt')) {
        if (!(Test-Path -LiteralPath (Join-Path $app $name) -PathType Leaf)) { throw "Missing $name" }
    }
    $stage = 'unpacked'
    $saved = $env:Path
    Push-Location $app
    try {
        $env:Path = "$env:SystemRoot\System32;$env:SystemRoot"
        $exe = Join-Path $app 'UUFlow.exe'
        function Test-Entry([string]$Flags, [int]$Expected) {
            $info = [System.Diagnostics.ProcessStartInfo]::new($exe, $Flags)
            $info.UseShellExecute = $false
            $info.WorkingDirectory = Split-Path -Parent $exe
            $info.EnvironmentVariables.Remove('UUFLOW_CONTROLLER_PROFILE')
            $info.EnvironmentVariables.Remove('UUFLOW_PILOT')
            $proc = [System.Diagnostics.Process]::Start($info)
            try {
                if (!$proc.WaitForExit(20000)) { $proc.Kill(); throw 'Entry timeout' }
                if ($proc.ExitCode -ne $Expected) { throw "Entry exit $($proc.ExitCode)" }
                Write-Result "$([IO.Path]::GetFileName($exe)) $Flags exit=$Expected"
            } finally { $proc.Dispose() }
        }
        Test-Entry '--self-test' 0
        Test-Entry '--unknown' 2
        Test-Entry '--pilot' 11
        $exe = $demoExe
        Test-Entry '--self-test' 0
        Test-Entry '--pilot' 11
    } finally {
        $env:Path = $saved
        Pop-Location
    }
    $digest = (Get-FileHash -Algorithm SHA256 -LiteralPath $zip).Hash.ToLowerInvariant()
    [System.IO.File]::WriteAllText("$zip.sha256", "$digest  UUFlow-win-x64.zip" + [Environment]::NewLine, [System.Text.Encoding]::ASCII)
    Write-Result "sha256=$digest"
    $demoHash = (Get-FileHash -Algorithm SHA256 -LiteralPath $demoZip).Hash.ToLowerInvariant()
    [System.IO.File]::WriteAllText("$demoZip.sha256", "$demoHash  UUFlowTrial-win-x64.zip" + [Environment]::NewLine, [System.Text.Encoding]::ASCII)
    Write-Result "trial.sha256=$demoHash"
    Write-Result 'unpacked=PASS hooks=off live=untested'
    $probeHash = (Get-FileHash -Algorithm SHA256 -LiteralPath $probe).Hash.ToLowerInvariant()
    Copy-Item -LiteralPath $probe -Destination $root
    [System.IO.File]::WriteAllText((Join-Path $root 'UUFlowPointer.exe.sha256'), "$probeHash  UUFlowPointer.exe" + [Environment]::NewLine, [System.Text.Encoding]::ASCII)
    Write-Result "pointer.sha256=$probeHash"
    $padHash = (Get-FileHash -Algorithm SHA256 -LiteralPath $touchpad).Hash.ToLowerInvariant()
    Copy-Item -LiteralPath $touchpad -Destination $root
    [System.IO.File]::WriteAllText((Join-Path $root 'UUFlowTouchpad.exe.sha256'), "$padHash  UUFlowTouchpad.exe" + [Environment]::NewLine, [System.Text.Encoding]::ASCII)
    Write-Result "touchpad.sha256=$padHash"
    $receiverHash = (Get-FileHash -Algorithm SHA256 -LiteralPath $receiver).Hash.ToLowerInvariant()
    Copy-Item -LiteralPath $receiver -Destination $root
    [System.IO.File]::WriteAllText((Join-Path $root 'UUFlowHost.exe.sha256'), "$receiverHash  UUFlowHost.exe" + [Environment]::NewLine, [System.Text.Encoding]::ASCII)
    Write-Result "host.sha256=$receiverHash"
    Write-Output $zip
} catch {
    Write-Result "failed=$stage"
    throw
}
