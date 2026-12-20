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
$swift = (Get-Command swift.exe -CommandType Application).Source
$dump = (Get-Command dumpbin.exe -CommandType Application).Source
$root = Join-Path $PWD ('build\thinkpad-' + [guid]::NewGuid().ToString('N'))
$app = Join-Path $root 'UUFlowController'
$null = New-Item -ItemType Directory -Path $app -Force
$log = Join-Path $root 'diagnostics.txt'
"candidate=$commit" | Set-Content $log
try {
    Invoke-Checked $swift @('--version') | Tee-Object -FilePath $log -Append
    Invoke-Checked $swift @('test','--filter','ControllerCoreTests') | Tee-Object -FilePath $log -Append
    $venv = Join-Path $root 'venv'
    if (Get-Command py.exe -ErrorAction SilentlyContinue) {
        Invoke-Checked 'py.exe' @('-3','-m','venv','--without-pip',$venv)
    } else {
        Invoke-Checked 'python.exe' @('-m','venv','--without-pip',$venv)
    }
    Invoke-Checked "$venv\Scripts\python.exe" @('-IB','scripts/controller/check.py') | Tee-Object -FilePath $log -Append
    Invoke-Checked $swift @('build','-c','release','--product','UUFlowTray') | Tee-Object -FilePath $log -Append
    $bin = (Invoke-Checked $swift @('build','-c','release','--show-bin-path') | Select-Object -Last 1).Trim()
    $exe = Join-Path $app 'UUFlowTray.exe'
    Copy-Item -LiteralPath (Join-Path $bin 'UUFlowTray.exe') -Destination $exe
    Copy-Item -LiteralPath 'Assets\AppIcon\Controller.ico' -Destination $app
    $roots = @($bin, (Split-Path $swift)) + @($env:Path -split ';' | Where-Object { $_ -and $_ -match '\\Swift\\' })
    $queue = [System.Collections.Generic.Queue[string]]::new()
    $queue.Enqueue($exe)
    while ($queue.Count -gt 0) {
        $image = $queue.Dequeue()
        $deps = Invoke-Checked $dump @('/nologo','/dependents',$image)
        foreach ($line in $deps) {
            if ($line -notmatch '^\s*([A-Za-z0-9._+-]+\.dll)\s*$') { continue }
            $dll = $Matches[1]
            if ($dll -match '^(api-ms-|ext-ms-)' -or (Test-Path -LiteralPath (Join-Path $app $dll))) { continue }
            if (Test-Path -LiteralPath "$env:SystemRoot\System32\$dll") { continue }
            $found = $roots | ForEach-Object { Join-Path $_ $dll } |
                Where-Object { Test-Path -LiteralPath $_ -PathType Leaf } | Select-Object -First 1
            if (!$found) { throw "Missing runtime: $dll" }
            Copy-Item -LiteralPath $found -Destination $app
            $queue.Enqueue((Join-Path $app $dll))
        }
    }
    $zip = Join-Path $root 'UUFlowController-win-x64.zip'
    Compress-Archive -LiteralPath $app -DestinationPath $zip
    $trial = Join-Path $root 'unpacked'
    Expand-Archive -LiteralPath $zip -DestinationPath $trial
    $app = Join-Path $trial 'UUFlowController'
    $exe = Join-Path $app 'UUFlowTray.exe'
    # Run only the isolated Win32 control test with toolchain DLL paths removed.
    $saved = $env:Path
    Push-Location $app
    try {
        $env:Path = "$env:SystemRoot\System32;$env:SystemRoot"
        $info = [System.Diagnostics.ProcessStartInfo]::new($exe, '--self-test')
        $info.UseShellExecute = $false
        $info.WorkingDirectory = $app
        $p = [System.Diagnostics.Process]::Start($info)
        if (!$p.WaitForExit(20000)) { $p.Kill(); throw 'Trial self-test timeout' }
        if ($p.ExitCode -ne 0) { throw "Tray test exit $($p.ExitCode)" }
    } finally {
        $env:Path = $saved
        Pop-Location
    }
    "self-test=PASS" | Add-Content $log
    (Get-FileHash -Algorithm SHA256 $zip).Hash | Add-Content $log
    Write-Output $zip
    Write-Output $log
} catch {
    "build=FAIL" | Add-Content $log
    throw
}
