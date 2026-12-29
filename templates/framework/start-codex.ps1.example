#Requires -Version 5.1
<#
.SYNOPSIS
  Codelk 專案隔離啟動器：Codex CLI。
.DESCRIPTION
  流程：
    1. 取得 .codelk/local/.sync.lock（陳舊鎖回收、200ms×2s 輪詢）
    2. 清理陳舊 activeSessions；驗校渲染產物（AGENTS.md 受控區塊、三份 MCP 設定、render-state.json）
       - 不符且無活躍會話：以 -LockHeld 呼叫 .codelk/bin/apply-settings.ps1 重建
       - 不符且有活躍會話：中止並提示先結束既有會話
    3. 載入 .codelk/local/secrets.env（secrets 覆蓋 process env，未定義者繼承）
    4. 設定隔離環境變數，透過 Start-Process -PassThru 啟動 CLI
       （專案不在 Git 倉庫內時，exec／e 子命令自動補上 --skip-git-repo-check）
    5. 將實際主進程 PID 與 StartTime 登錄 activeSessions 後釋放鎖，等待結束
    6. 結束後清理自己的 activeSessions 記錄
  嚴禁在此檔案寫入任何金鑰或本機絕對路徑。
#>
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$script:Utf8NoBom = [System.Text.UTF8Encoding]::new($false)
$script:Root = $PSScriptRoot
$script:LockPath = ''
$script:AcquiredLock = $false
$script:ExitCode = 0
$script:RendererVersion = '1.1.5'
$script:ManagedStart = '<!-- CODELK:MANAGED:START -->'
$script:ManagedEnd = '<!-- CODELK:MANAGED:END -->'

# ===== TOOL-SPECIFIC BEGIN =====
$script:ToolName = 'codex'
$script:CliCommandName = 'codex'
$script:IsolationVars = @(
    @{ Name = 'CODEX_HOME'; Value = [System.IO.Path]::Combine($script:Root, '.codex') }
)
$script:PollForChildProcess = $false
$script:ExtraArgs = @('--no-daemon')
# ===== TOOL-SPECIFIC END =====

. ([System.IO.Path]::Combine([System.IO.Path]::Combine([System.IO.Path]::Combine($script:Root, '.codelk'), 'bin'), 'codelk-common.ps1'))

function Stop-Launch {
    param([string]$Message)
    throw $Message
}
























function ConvertTo-QuotedArgument {
    param([string]$Value)
    if ($null -eq $Value) { return '""' }
    if ($Value.Length -gt 0 -and $Value -notmatch '[\s"]') { return $Value }
    $s = $Value
    $s = [regex]::Replace($s, '(\\*)"', '$1$1\"')
    $s = [regex]::Replace($s, '(\\+)$', '$1$1')
    return ('"' + $s + '"')
}

function Resolve-CliCommand {
    param([string]$Name)
    # 實體執行檔與批次檔優先（.exe → .cmd）：不可直接以裸名稱查詢，否則 Windows 會優先回傳 npm 的 .ps1 墊片，
    # 直接把 .ps1 交給 Start-Process 會觸發 Win32 錯誤 193。
    $app = @(Get-Command -Name @(($Name + '.exe'), ($Name + '.cmd')) -CommandType Application -ErrorAction SilentlyContinue) | Select-Object -First 1
    if ($null -ne $app) {
        return [pscustomobject]@{ FilePath = [string]$app.Source; PrefixArgs = [string[]]@() }
    }
    # 僅有 .ps1 墊片（ExternalScript）時：改以目前 PowerShell 執行檔 -NoProfile -File <shim> 啟動，嚴禁當成 Win32 執行檔。
    $shim = Get-Command -Name ($Name + '.ps1') -ErrorAction SilentlyContinue | Where-Object { $_.CommandType -eq 'ExternalScript' } | Select-Object -First 1
    if ($null -ne $shim) {
        $psExe = ''
        try { $psExe = (Get-Process -Id $PID).Path } catch { $psExe = '' }
        if ([string]::IsNullOrEmpty($psExe) -or -not [System.IO.File]::Exists($psExe)) {
            $psCmd = @(Get-Command -Name @('pwsh.exe', 'powershell.exe') -CommandType Application -ErrorAction SilentlyContinue) | Select-Object -First 1
            if ($null -ne $psCmd) { $psExe = [string]$psCmd.Source }
        }
        if (-not [string]::IsNullOrEmpty($psExe)) {
            return [pscustomobject]@{ FilePath = $psExe; PrefixArgs = [string[]]@('-NoProfile', '-File', [string]$shim.Source) }
        }
    }
    return $null
}

function Test-InsideGitRepository {
    param([string]$Path)
    # Codex CLI（0.178+）只有在 Git 倉庫內才視為「受信任目錄」；專案尚未 git init 時 exec 會拒絕。
    $cur = [System.IO.Path]::GetFullPath($Path)
    while (-not [string]::IsNullOrWhiteSpace($cur)) {
        if ([System.IO.Directory]::Exists([System.IO.Path]::Combine($cur, '.git')) -or
            [System.IO.File]::Exists([System.IO.Path]::Combine($cur, '.git'))) {
            return $true
        }
        $parent = [System.IO.Path]::GetDirectoryName($cur.TrimEnd([char[]]@('\', '/')))
        if ([string]::IsNullOrEmpty($parent) -or $parent -eq $cur) { break }
        $cur = $parent
    }
    return $false
}

function Resolve-ActualProcessId {
    param([System.Diagnostics.Process]$Process)
    $wrapperPid = $Process.Id
    if ($script:PollForChildProcess) {
        for ($i = 0; $i -lt 5; $i++) {
            Start-Sleep -Milliseconds 100
            $children = @()
            try {
                $children = @(Get-CimInstance -ClassName Win32_Process -Filter ("ParentProcessId = {0}" -f $wrapperPid) -ErrorAction Stop)
            } catch {
                $children = @()
            }
            foreach ($c in $children) {
                if (([string]$c.Name).ToLowerInvariant() -eq 'node.exe') {
                    return [int]$c.ProcessId
                }
            }
            if ($Process.HasExited) { break }
        }
    }
    return $wrapperPid
}

try {
    if ([string]::IsNullOrWhiteSpace($script:Root)) { Stop-Launch '無法判定專案根目錄。' }
    $script:Root = [System.IO.Path]::GetFullPath($script:Root)

    # 母版防護
    $rolePath = [System.IO.Path]::Combine($script:Root, 'role.json')
    if ([System.IO.File]::Exists($rolePath)) {
        $roleDoc = $null
        try { $roleDoc = (Read-Text -Path $rolePath) | ConvertFrom-Json } catch { Stop-Launch 'role.json 無法解析，拒絕啟動。' }
        if ([string](Get-Prop -Object $roleDoc -Name 'role') -eq 'template') {
            Stop-Launch '母版倉庫（role = template）不執行啟動器；請在派生倉庫或 dist/project 中執行。'
        }
    }

    $cli = Resolve-CliCommand -Name $script:CliCommandName
    if ($null -eq $cli) {
        Stop-Launch ('找不到 CLI 指令：{0}（請確認已安裝並在 PATH 中）。' -f $script:ToolName)
    }

    $localDir = [System.IO.Path]::Combine([System.IO.Path]::Combine($script:Root, '.codelk'), 'local')
    $script:LockPath = [System.IO.Path]::Combine($localDir, '.sync.lock')
    Enter-CodelkLock -Path $script:LockPath -Operation ('start-' + $script:ToolName)

    $state = Read-RenderState
    $liveSessions = @(Get-LiveActiveSessions -State $state)
    $state = Read-RenderState
    $fresh = Test-RenderFresh
    if (-not $fresh.Fresh) {
        if ($liveSessions.Count -gt 0) {
            $desc = @($liveSessions | ForEach-Object {
                $t = [string](Get-Prop -Object $_ -Name 'tool')
                $p = Get-Prop -Object $_ -Name 'pid'
                ('{0} (pid {1})' -f $t, $p)
            }) -join ', '
            Stop-Launch ('渲染產物已變更（{0}），但尚有活躍會話：{1}；請先結束既有會話後再啟動。' -f ($fresh.Reasons -join '; '), $desc)
        }
        Write-Host ('渲染產物需重建（{0}），執行 apply-settings.ps1 ...' -f ($fresh.Reasons -join '; ')) -ForegroundColor Cyan
        Invoke-ApplySettings
        $fresh = Test-RenderFresh
        if (-not $fresh.Fresh) {
            Stop-Launch ('渲染重建後驗校仍失敗：{0}' -f ($fresh.Reasons -join '; '))
        }
    }
    $state = Read-RenderState

    # 環境變數：secrets.env 優先覆蓋 process env；隔離變數強制指向專案內
    $secrets = Read-SecretsEnv
    foreach ($k in $secrets.Keys) {
        [System.Environment]::SetEnvironmentVariable([string]$k, [string]$secrets[$k])
    }
    foreach ($iv in $script:IsolationVars) {
        [System.Environment]::SetEnvironmentVariable([string]$iv.Name, [string]$iv.Value)
    }

    $cliArgs = @()
    foreach ($a in $cli.PrefixArgs) { $cliArgs += [string]$a }
    foreach ($a in $script:ExtraArgs) { $cliArgs += [string]$a }
    $bootstrapArgs = @(Get-CodexBootstrapArgs -Secrets $secrets)
    foreach ($a in $bootstrapArgs) { $cliArgs += [string]$a }
    $forwarded = @()
    foreach ($a in $args) { $forwarded += [string]$a }
    # 專案不在任何 Git 倉庫內（seed 出來的目錄預設沒有 .git）時，Codex CLI 的 exec 子命令
    # 會拒絕啟動（Not inside a trusted directory and --skip-git-repo-check was not specified.）；
    # 在 exec／e 之後自動補上 --skip-git-repo-check。使用者已自帶或專案已在 Git 倉庫內則不處理。
    if (-not (Test-InsideGitRepository -Path $script:Root)) {
        $already = $false
        foreach ($fa in $forwarded) { if ($fa -eq '--skip-git-repo-check') { $already = $true } }
        if (-not $already) {
            for ($i = 0; $i -lt $forwarded.Count; $i++) {
                if ($forwarded[$i] -eq 'exec' -or $forwarded[$i] -eq 'e') {
                    $reordered = New-Object System.Collections.ArrayList
                    for ($j = 0; $j -le $i; $j++) { [void]$reordered.Add($forwarded[$j]) }
                    [void]$reordered.Add('--skip-git-repo-check')
                    for ($j = $i + 1; $j -lt $forwarded.Count; $j++) { [void]$reordered.Add($forwarded[$j]) }
                    $forwarded = @($reordered.ToArray())
                    break
                }
            }
        }
    }
    foreach ($a in $forwarded) { $cliArgs += [string]$a }
    $quoted = New-Object System.Collections.ArrayList
    foreach ($a in $cliArgs) { [void]$quoted.Add((ConvertTo-QuotedArgument -Value $a)) }
    $argLine = ($quoted.ToArray() -join ' ')

    $spArgs = @{
        FilePath         = $cli.FilePath
        WorkingDirectory = $script:Root
        PassThru         = $true
        NoNewWindow      = $true
    }
    if ($argLine.Length -gt 0) { $spArgs['ArgumentList'] = $argLine }
    $proc = Start-Process @spArgs
    try { [void]$proc.Handle } catch { }
    $wrapperStart = Get-ProcessStartIso -ProcessId $proc.Id

    $actualPid = Resolve-ActualProcessId -Process $proc
    $actualStart = Get-ProcessStartIso -ProcessId $actualPid
    if ([string]::IsNullOrEmpty($actualStart)) { $actualStart = $wrapperStart }
    if ([string]::IsNullOrEmpty($actualStart)) { $actualStart = ConvertTo-IsoUtc -Time (Get-Date) }

    Add-ActiveSession -Tool $script:ToolName -ProcessId $actualPid -StartIso $actualStart
    Exit-CodelkLock

    try { $proc.WaitForExit() } catch { }
    if ($null -ne $proc) {
        try { $script:ExitCode = $proc.ExitCode } catch { $script:ExitCode = 0 }
    }

    Remove-ActiveSession -Tool $script:ToolName -ProcessId $actualPid -StartIso $actualStart
} catch {
    $script:ExitCode = 1
    [Console]::Error.WriteLine('ERROR: ' + $_.Exception.Message)
} finally {
    Exit-CodelkLock
}

exit $script:ExitCode
