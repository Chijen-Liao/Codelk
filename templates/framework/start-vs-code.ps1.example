#Requires -Version 5.1
<#
.SYNOPSIS
  Codelk 專案隔離啟動器：使用 VS Code 開啟專案根目錄。
.DESCRIPTION
  （內部）背景清理模式：-CleanupPid 與 -CleanupStart 由本腳本啟動的背景程序使用，偵測
  Code.exe 結束後清理對應的 activeSessions 記錄。
  流程：
    1. 取得 .codelk/local/.sync.lock；清理陳舊 activeSessions；驗校渲染產物
       （不符且無活躍會話 → 以 -LockHeld 呼叫 apply-settings.ps1 重建；有活躍會話 → 中止）
    2. 載入 .codelk/local/secrets.env（secrets 覆蓋 process env）並設定隔離變數
    3. 單一主進程限制：偵測既存 Code 進程即拒絕（後續視窗會繼承第一個主進程的環境）
    4. 以 CreateProcessW + DETACHED_PROCESS 啟動 Code.exe（環境變數繼承自本腳本）
    5. 將 Code.exe PID 登錄 activeSessions 後釋放鎖；本腳本結束即離開終端
    6. 偵測到 Code 進程結束後，於背景清理自己的 activeSessions 記錄
  嚴禁在此檔案寫入任何金鑰或本機絕對路徑。
.PARAMETER CleanupPid
  （背景清理模式）要清理的 activeSessions 記錄 PID。
.PARAMETER CleanupStart
  （背景清理模式）要清理的 activeSessions 記錄 processStartTime。
#>
param(
    [int]$CleanupPid = 0,
    [string]$CleanupStart = ''
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$script:Utf8NoBom = [System.Text.UTF8Encoding]::new($false)
$script:Root = $PSScriptRoot
$script:LockPath = ''
$script:AcquiredLock = $false
$script:ExitCode = 0
$script:RendererVersion = '1.0.0'
$script:ManagedStart = '<!-- CODELK:MANAGED:START -->'
$script:ManagedEnd = '<!-- CODELK:MANAGED:END -->'
$script:ToolName = 'vs-code'

function Stop-Launch {
    param([string]$Message)
    throw $Message
}

function Get-Prop {
    param([object]$Object, [string]$Name)
    if ($null -eq $Object) { return $null }
    $p = $Object.PSObject.Properties[$Name]
    if ($null -eq $p) { return $null }
    return $p.Value
}

function Set-Prop {
    param([object]$Object, [string]$Name, [object]$Value)
    [void]$Object.PSObject.Properties.Remove($Name)
    $Object | Add-Member -MemberType NoteProperty -Name $Name -Value $Value -Force
}

function Read-Text {
    param([string]$Path)
    return [System.IO.File]::ReadAllText($Path, $script:Utf8NoBom)
}

function Write-TextAtomic {
    param([string]$Path, [string]$Content)
    $dir = [System.IO.Path]::GetDirectoryName($Path)
    if (-not [string]::IsNullOrEmpty($dir) -and -not [System.IO.Directory]::Exists($dir)) {
        [void][System.IO.Directory]::CreateDirectory($dir)
    }
    $tmp = [System.IO.Path]::Combine($dir, ('.' + [System.IO.Path]::GetFileName($Path) + '.tmp.' + $PID))
    [System.IO.File]::WriteAllText($tmp, $Content, $script:Utf8NoBom)
    try {
        if ([System.IO.File]::Exists($Path)) {
            $bak = [System.IO.Path]::Combine($dir, ('.' + [System.IO.Path]::GetFileName($Path) + '.replace.' + $PID))
            [System.IO.File]::Replace($tmp, $Path, $bak)
            if ([System.IO.File]::Exists($bak)) { [System.IO.File]::Delete($bak) }
        } else {
            [System.IO.File]::Move($tmp, $Path)
        }
    } catch {
        if ([System.IO.File]::Exists($tmp)) { [System.IO.File]::Delete($tmp) }
        throw
    }
}

function Get-Sha256Hex {
    param([string]$Text)
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try {
        $bytes = $script:Utf8NoBom.GetBytes($Text)
        return ([System.BitConverter]::ToString($sha.ComputeHash($bytes)) -replace '-', '').ToLowerInvariant()
    } finally {
        $sha.Dispose()
    }
}

function Get-FileSha256 {
    param([string]$Path)
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try {
        $bytes = [System.IO.File]::ReadAllBytes($Path)
        return ([System.BitConverter]::ToString($sha.ComputeHash($bytes)) -replace '-', '').ToLowerInvariant()
    } finally {
        $sha.Dispose()
    }
}

function ConvertTo-IsoUtc {
    param([datetime]$Time)
    return $Time.ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ss.fffZ')
}

function Get-IsoString {
    param([object]$Value)
    if ($null -eq $Value) { return '' }
    if ($Value -is [datetime]) { return (ConvertTo-IsoUtc -Time ([datetime]$Value)) }
    if ($Value -is [datetimeoffset]) { return ([datetimeoffset]$Value).UtcDateTime.ToString('yyyy-MM-ddTHH:mm:ss.fffZ') }
    return [string]$Value
}

function Get-ProcessStartIso {
    param([int]$ProcessId)
    $proc = $null
    try { $proc = Get-Process -Id $ProcessId -ErrorAction SilentlyContinue } catch { return $null }
    if ($null -eq $proc) { return $null }
    try { return (ConvertTo-IsoUtc -Time $proc.StartTime) } catch { return $null }
}

function Test-ProcessAlive {
    param([object]$ProcessId, [string]$StartIso)
    if ($null -eq $ProcessId) { return $false }
    $idNum = 0
    if (-not [int]::TryParse([string]$ProcessId, [ref]$idNum)) { return $false }
    $actual = Get-ProcessStartIso -ProcessId $idNum
    if ($null -eq $actual) { return $false }
    if ([string]::IsNullOrWhiteSpace($StartIso)) { return $true }
    return ($actual -eq $StartIso)
}

function Enter-CodelkLock {
    param([string]$Path, [string]$Operation)
    $dir = [System.IO.Path]::GetDirectoryName($Path)
    if (-not [System.IO.Directory]::Exists($dir)) { [void][System.IO.Directory]::CreateDirectory($dir) }
    $deadline = (Get-Date).AddSeconds(2)
    while ($true) {
        if ([System.IO.File]::Exists($Path)) {
            $holderPid = $null
            $holderStart = ''
            $holderOp = '?'
            $parsed = $false
            try {
                $doc = (Read-Text -Path $Path) | ConvertFrom-Json
                $holderPid = Get-Prop -Object $doc -Name 'pid'
                $holderStart = Get-IsoString -Value (Get-Prop -Object $doc -Name 'processStartTime')
                $holderOp = [string](Get-Prop -Object $doc -Name 'operation')
                $parsed = $true
            } catch { $parsed = $false }
            if ($parsed -and (Test-ProcessAlive -ProcessId $holderPid -StartIso $holderStart)) {
                if ((Get-Date) -ge $deadline) {
                    Stop-Launch ("取得鎖逾時：目前由 {0}（pid {1}）持有，請稍後再試。" -f $holderOp, $holderPid)
                }
                Start-Sleep -Milliseconds 200
                continue
            }
            try { [System.IO.File]::Delete($Path) } catch { }
            continue
        }
        $payload = [ordered]@{
            pid              = $PID
            processStartTime = (Get-ProcessStartIso -ProcessId $PID)
            operation        = $Operation
            acquiredAt       = (ConvertTo-IsoUtc -Time (Get-Date))
        } | ConvertTo-Json -Depth 4
        $tmp = [System.IO.Path]::Combine($dir, ('.sync.lock.tmp.' + $PID))
        [System.IO.File]::WriteAllText($tmp, ($payload -replace "`r`n", "`n"), $script:Utf8NoBom)
        try {
            [System.IO.File]::Move($tmp, $Path)
            $script:AcquiredLock = $true
            return
        } catch {
            if ([System.IO.File]::Exists($tmp)) { [System.IO.File]::Delete($tmp) }
            Start-Sleep -Milliseconds 50
        }
    }
}

function Exit-CodelkLock {
    if ($script:AcquiredLock -and [System.IO.File]::Exists($script:LockPath)) {
        try { [System.IO.File]::Delete($script:LockPath) } catch { }
    }
    $script:AcquiredLock = $false
}

function Get-StatePath {
    return [System.IO.Path]::Combine([System.IO.Path]::Combine([System.IO.Path]::Combine($script:Root, '.codelk'), 'local'), 'render-state.json')
}

function Read-RenderState {
    $path = Get-StatePath
    if (-not [System.IO.File]::Exists($path)) { return [pscustomobject]@{} }
    $text = Read-Text -Path $path
    if ([string]::IsNullOrWhiteSpace($text)) { return [pscustomobject]@{} }
    $doc = $text | ConvertFrom-Json
    if ($null -eq $doc) { return [pscustomobject]@{} }
    $sessions = Get-Prop -Object $doc -Name 'activeSessions'
    if ($null -ne $sessions) {
        foreach ($s in @($sessions)) {
            $raw = Get-Prop -Object $s -Name 'processStartTime'
            if ($null -ne $raw -and -not ($raw -is [string])) {
                Set-Prop -Object $s -Name 'processStartTime' -Value (Get-IsoString -Value $raw)
            }
        }
    }
    return $doc
}

function Write-RenderState {
    param([object]$State)
    $json = $State | ConvertTo-Json -Depth 12
    $json = $json -replace "`r`n", "`n"
    if (-not $json.EndsWith("`n")) { $json = $json + "`n" }
    Write-TextAtomic -Path (Get-StatePath) -Content $json
}

function Get-LiveActiveSessions {
    param([object]$State)
    $sessions = Get-Prop -Object $State -Name 'activeSessions'
    if ($null -eq $sessions) { return @() }
    $live = New-Object System.Collections.ArrayList
    $kept = New-Object System.Collections.ArrayList
    $removed = 0
    foreach ($s in @($sessions)) {
        $spid = Get-Prop -Object $s -Name 'pid'
        $sstart = Get-IsoString -Value (Get-Prop -Object $s -Name 'processStartTime')
        if (Test-ProcessAlive -ProcessId $spid -StartIso $sstart) {
            [void]$live.Add($s)
            [void]$kept.Add($s)
        } else {
            $removed++
        }
    }
    if ($removed -gt 0) {
        Set-Prop -Object $State -Name 'activeSessions' -Value ([object[]]$kept.ToArray())
        Write-RenderState -State $State
    }
    return @($live.ToArray())
}

function Get-RuleFiles {
    $rulesDir = [System.IO.Path]::Combine([System.IO.Path]::Combine($script:Root, '.codelk'), 'rules')
    if (-not [System.IO.Directory]::Exists($rulesDir)) { return @() }
    $rel = New-Object System.Collections.ArrayList
    foreach ($f in [System.IO.Directory]::GetFiles($rulesDir)) {
        $name = [System.IO.Path]::GetFileName($f)
        if ($name.EndsWith('.md', [System.StringComparison]::OrdinalIgnoreCase)) {
            [void]$rel.Add(('.codelk/rules/' + $name))
        }
    }
    return @($rel.ToArray() | Sort-Object)
}

function Get-RulesFingerprint {
    param([string[]]$RuleFiles)
    $entries = New-Object System.Collections.ArrayList
    foreach ($rf in $RuleFiles) {
        $abs = [System.IO.Path]::Combine($script:Root, ($rf -replace '/', [System.IO.Path]::DirectorySeparatorChar))
        $hash = ''
        if ([System.IO.File]::Exists($abs)) { $hash = Get-FileSha256 -Path $abs }
        [void]$entries.Add(($rf + ':' + $hash))
    }
    $fingerprintText = ($entries.ToArray() -join "`n")
    return ('sha256:' + (Get-Sha256Hex -Text $fingerprintText))
}

function Test-RenderFresh {
    $reasons = New-Object System.Collections.ArrayList
    $state = Read-RenderState

    $ruleFiles = @(Get-RuleFiles)
    $expectedFp = Get-RulesFingerprint -RuleFiles $ruleFiles
    $rulesIndex = Get-Prop -Object $state -Name 'rulesIndex'
    if ($null -eq $rulesIndex) {
        [void]$reasons.Add('rulesIndex missing')
    } else {
        if ([string](Get-Prop -Object $rulesIndex -Name 'fingerprint') -ne $expectedFp) {
            [void]$reasons.Add('rules fingerprint changed')
        }
        $agentsPath = [System.IO.Path]::Combine($script:Root, 'AGENTS.md')
        if (-not [System.IO.File]::Exists($agentsPath)) {
            [void]$reasons.Add('AGENTS.md missing')
        } else {
            $agentsText = Read-Text -Path $agentsPath
            $sIdx = $agentsText.IndexOf($script:ManagedStart, [System.StringComparison]::Ordinal)
            $eIdx = -1
            if ($sIdx -ge 0) { $eIdx = $agentsText.IndexOf($script:ManagedEnd, $sIdx, [System.StringComparison]::Ordinal) }
            if ($sIdx -lt 0 -or $eIdx -lt 0) {
                [void]$reasons.Add('AGENTS.md managed block missing')
            } else {
                $block = $agentsText.Substring($sIdx, $eIdx - $sIdx + $script:ManagedEnd.Length)
                $blockHash = 'sha256:' + (Get-Sha256Hex -Text ($block -replace "`r`n", "`n"))
                if ($blockHash -ne [string](Get-Prop -Object $rulesIndex -Name 'blockHash')) {
                    [void]$reasons.Add('AGENTS.md managed block hash mismatch')
                }
            }
        }
    }

    $render = Get-Prop -Object $state -Name 'render'
    if ($null -eq $render) {
        [void]$reasons.Add('render missing')
    } else {
        if ([string](Get-Prop -Object $render -Name 'rendererVersion') -ne $script:RendererVersion) {
            [void]$reasons.Add('rendererVersion changed')
        }
        $normRoot = ($script:Root -replace '\\', '/')
        if ([string](Get-Prop -Object $render -Name 'root') -ne $normRoot) {
            [void]$reasons.Add('project root changed')
        }
        $mcpPath = [System.IO.Path]::Combine([System.IO.Path]::Combine([System.IO.Path]::Combine($script:Root, '.codelk'), 'settings'), 'mcp.json')
        $expectedInput = 'sha256:' + (Get-Sha256Hex -Text ('absent'))
        if ([System.IO.File]::Exists($mcpPath)) {
            $expectedInput = 'sha256:' + (Get-Sha256Hex -Text (Read-Text -Path $mcpPath))
        }
        if ([string](Get-Prop -Object $render -Name 'inputHash') -ne $expectedInput) {
            [void]$reasons.Add('mcp.json changed')
        }
        $outputs = Get-Prop -Object $render -Name 'outputs'
        if ($null -eq $outputs) {
            [void]$reasons.Add('render outputs missing')
        } else {
            foreach ($rel in @('.claude/.claude.json', '.gemini/settings.json', '.codex/config.toml')) {
                $expectedHash = [string](Get-Prop -Object $outputs -Name $rel)
                $abs = [System.IO.Path]::Combine($script:Root, ($rel -replace '/', [System.IO.Path]::DirectorySeparatorChar))
                if ($expectedHash.Length -eq 0 -or -not [System.IO.File]::Exists($abs)) {
                    [void]$reasons.Add(('output missing: ' + $rel))
                } else {
                    $actual = 'sha256:' + (Get-FileSha256 -Path $abs)
                    if ($actual -ne $expectedHash) {
                        [void]$reasons.Add(('output mismatch: ' + $rel))
                    }
                }
            }
        }
    }

    return [pscustomobject]@{ Fresh = ($reasons.Count -eq 0); Reasons = [string[]]$reasons.ToArray() }
}

function Invoke-ApplySettings {
    $applyPath = [System.IO.Path]::Combine([System.IO.Path]::Combine([System.IO.Path]::Combine($script:Root, '.codelk'), 'bin'), 'apply-settings.ps1')
    if (-not [System.IO.File]::Exists($applyPath)) {
        Stop-Launch '找不到 .codelk/bin/apply-settings.ps1。'
    }
    $psExe = ''
    try { $psExe = (Get-Process -Id $PID).Path } catch { $psExe = '' }
    if ([string]::IsNullOrEmpty($psExe) -or -not [System.IO.File]::Exists($psExe)) {
        $pwshCmd = Get-Command -Name 'pwsh' -ErrorAction SilentlyContinue
        if ($null -ne $pwshCmd) { $psExe = $pwshCmd.Source } else { $psExe = 'powershell.exe' }
    }
    & $psExe -NoProfile -File $applyPath -LockHeld
    if ($LASTEXITCODE -ne 0) {
        Stop-Launch ('apply-settings.ps1 重建失敗（exit {0}）。' -f $LASTEXITCODE)
    }
}

function Read-SecretsEnv {
    $dict = New-Object System.Collections.Specialized.OrderedDictionary ([System.StringComparer]::Ordinal)
    $path = [System.IO.Path]::Combine([System.IO.Path]::Combine([System.IO.Path]::Combine($script:Root, '.codelk'), 'local'), 'secrets.env')
    if (-not [System.IO.File]::Exists($path)) {
        Write-Host 'WARNING: 找不到 .codelk/local/secrets.env，將只使用行程環境變數。' -ForegroundColor Yellow
        return $dict
    }
    foreach ($raw in [System.IO.File]::ReadAllLines($path, $script:Utf8NoBom)) {
        $line = $raw.Trim()
        if ($line.Length -eq 0) { continue }
        if ($line.StartsWith('#')) { continue }
        $eq = $line.IndexOf('=')
        if ($eq -lt 1) { continue }
        $k = $line.Substring(0, $eq).Trim()
        $v = $line.Substring($eq + 1).Trim()
        if ($v.Length -ge 2) {
            $first = $v.Substring(0, 1)
            $last = $v.Substring($v.Length - 1, 1)
            if (($first -eq '"' -and $last -eq '"') -or ($first -eq "'" -and $last -eq "'")) {
                $v = $v.Substring(1, $v.Length - 2)
            }
        }
        if ($k.Length -gt 0 -and $v.Length -gt 0) { $dict[$k] = $v }
    }
    return $dict
}

function Add-ActiveSession {
    param([string]$Tool, [int]$ProcessId, [string]$StartIso)
    $state = Read-RenderState
    $list = New-Object System.Collections.ArrayList
    $existing = Get-Prop -Object $state -Name 'activeSessions'
    if ($null -ne $existing) { foreach ($s in @($existing)) { [void]$list.Add($s) } }
    [void]$list.Add([pscustomobject][ordered]@{
        tool             = $Tool
        pid              = $ProcessId
        processStartTime = $StartIso
    })
    Set-Prop -Object $state -Name 'activeSessions' -Value ([object[]]$list.ToArray())
    Write-RenderState -State $state
}

function Remove-ActiveSession {
    param([string]$Tool, [int]$ProcessId, [string]$StartIso)
    try {
        Enter-CodelkLock -Path $script:LockPath -Operation 'start-cleanup'
        $state = Read-RenderState
        $existing = Get-Prop -Object $state -Name 'activeSessions'
        if ($null -ne $existing) {
            $kept = New-Object System.Collections.ArrayList
            foreach ($s in @($existing)) {
                $spid = Get-Prop -Object $s -Name 'pid'
                $sstart = Get-IsoString -Value (Get-Prop -Object $s -Name 'processStartTime')
                $stool = [string](Get-Prop -Object $s -Name 'tool')
                $same = ($stool -eq $Tool -and [string]$spid -eq [string]$ProcessId -and $sstart -eq $StartIso)
                if (-not $same) { [void]$kept.Add($s) }
            }
            Set-Prop -Object $state -Name 'activeSessions' -Value ([object[]]$kept.ToArray())
            Write-RenderState -State $state
        }
    } catch {
        Write-Host ('WARNING: 清理 activeSessions 失敗：{0}' -f $_.Exception.Message) -ForegroundColor Yellow
    } finally {
        Exit-CodelkLock
    }
}

function Find-CodeExe {
    $codeCmd = Get-Command -Name 'code' -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($null -eq $codeCmd) { return '' }
    $cmdDir = Split-Path -Parent $codeCmd.Source
    $candidates = @(
        (Join-Path (Split-Path -Parent $cmdDir) 'Code.exe'),
        (Join-Path (Split-Path -Parent (Split-Path -Parent $cmdDir)) 'Code.exe')
    )
    foreach ($c in $candidates) {
        if ([System.IO.File]::Exists($c)) { return $c }
    }
    return ''
}

function Start-DetachedProcess {
    param([string]$ExePath, [string]$ArgumentLine, [string]$WorkingDirectory)
    if (-not ('CodelkDetachLauncher' -as [type])) {
        Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;
public static class CodelkDetachLauncher {
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    public struct STARTUPINFO {
        public int cb;
        public IntPtr lpReserved;
        public IntPtr lpDesktop;
        public IntPtr lpTitle;
        public int dwX, dwY, dwXSize, dwYSize, dwXCountChars, dwYCountChars, dwFillAttribute, dwFlags;
        public short wShowWindow, cbReserved2;
        public IntPtr lpReserved2, hStdInput, hStdOutput, hStdError;
    }
    [StructLayout(LayoutKind.Sequential)]
    public struct PROCESS_INFORMATION {
        public IntPtr hProcess, hThread;
        public int dwProcessId, dwThreadId;
    }
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    static extern bool CreateProcessW(string app, System.Text.StringBuilder cmdLine, IntPtr pa, IntPtr ta, bool inherit, uint flags, IntPtr env, string cwd, ref STARTUPINFO si, out PROCESS_INFORMATION pi);
    [DllImport("kernel32.dll", SetLastError = true)]
    static extern bool FreeConsole();
    public static int StartDetached(string exe, string args, string cwd, out int err) {
        FreeConsole();
        STARTUPINFO si = new STARTUPINFO();
        si.cb = Marshal.SizeOf(typeof(STARTUPINFO));
        PROCESS_INFORMATION pi;
        var cmd = new System.Text.StringBuilder("\"" + exe + "\" " + args);
        uint flags = 0x00000008 | 0x00000200; // DETACHED_PROCESS | CREATE_NEW_PROCESS_GROUP
        bool ok = CreateProcessW(exe, cmd, IntPtr.Zero, IntPtr.Zero, false, flags, IntPtr.Zero, cwd, ref si, out pi);
        if (!ok) { err = Marshal.GetLastWin32Error(); return -1; }
        err = 0;
        return pi.dwProcessId;
    }
}
"@
    }
    $errCode = 0
    return [CodelkDetachLauncher]::StartDetached($ExePath, $ArgumentLine, $WorkingDirectory, [ref]$errCode)
}

try {
    if ([string]::IsNullOrWhiteSpace($script:Root)) { Stop-Launch '無法判定專案根目錄。' }
    $script:Root = [System.IO.Path]::GetFullPath($script:Root)
    $localDir = [System.IO.Path]::Combine([System.IO.Path]::Combine($script:Root, '.codelk'), 'local')
    $script:LockPath = [System.IO.Path]::Combine($localDir, '.sync.lock')

    if ($CleanupPid -gt 0) {
        Remove-ActiveSession -Tool $script:ToolName -ProcessId $CleanupPid -StartIso $CleanupStart
        exit 0
    }

    $rolePath = [System.IO.Path]::Combine($script:Root, 'role.json')
    if ([System.IO.File]::Exists($rolePath)) {
        $roleDoc = $null
        try { $roleDoc = (Read-Text -Path $rolePath) | ConvertFrom-Json } catch { Stop-Launch 'role.json 無法解析，拒絕啟動。' }
        if ([string](Get-Prop -Object $roleDoc -Name 'role') -eq 'template') {
            Stop-Launch '母版倉庫（role = template）不執行啟動器；請在派生倉庫或 dist/project 中執行。'
        }
    }

    $codeExe = Find-CodeExe
    if ([string]::IsNullOrEmpty($codeExe)) {
        Stop-Launch '找不到 VS Code（code 指令或 Code.exe）；請將 VS Code 加入 PATH 後重試。'
    }

    Enter-CodelkLock -Path $script:LockPath -Operation 'start-vs-code'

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

    # 單一主進程限制：既存 Code 進程會讓新視窗繼承第一個主進程的環境，隔離失效
    $running = @(Get-Process -Name 'Code' -ErrorAction SilentlyContinue)
    if ($running.Count -gt 0) {
        $processIds = ($running.Id | Sort-Object) -join ', '
        Exit-CodelkLock
        Stop-Launch ('偵測到既存 VS Code 進程（PIDs: {0}）；請先完全結束 VS Code 再執行本腳本。' -f $processIds)
    }

    $secrets = Read-SecretsEnv
    foreach ($k in $secrets.Keys) {
        [System.Environment]::SetEnvironmentVariable([string]$k, [string]$secrets[$k])
    }
    [System.Environment]::SetEnvironmentVariable('CLAUDE_CONFIG_DIR', [System.IO.Path]::Combine($script:Root, '.claude'))
    [System.Environment]::SetEnvironmentVariable('CODEX_HOME', [System.IO.Path]::Combine($script:Root, '.codex'))
    [System.Environment]::SetEnvironmentVariable('GEMINI_CLI_HOME', $script:Root)

    $newPid = Start-DetachedProcess -ExePath $codeExe -ArgumentLine ('"' + $script:Root + '"') -WorkingDirectory $script:Root
    if ($newPid -lt 0) {
        Exit-CodelkLock
        Stop-Launch '啟動 VS Code 失敗（CreateProcessW 回傳錯誤）。'
    }

    # 輪詢等待 Code.exe 的 StartTime 可讀，再登錄 activeSessions
    $startIso = ''
    for ($i = 0; $i -lt 20; $i++) {
        $startIso = Get-ProcessStartIso -ProcessId $newPid
        if (-not [string]::IsNullOrEmpty($startIso)) { break }
        Start-Sleep -Milliseconds 100
    }
    if ([string]::IsNullOrEmpty($startIso)) {
        $startIso = ConvertTo-IsoUtc -Time (Get-Date)
    }
    Add-ActiveSession -Tool $script:ToolName -ProcessId $newPid -StartIso $startIso

    # 背景守望者：偵測到 Code.exe 結束後清理自己的 activeSessions 記錄
    $scriptPath = [System.IO.Path]::Combine($script:Root, 'start-vs-code.ps1')
    $cleanupCommand = ('Start-Sleep -Milliseconds 500; while (Get-Process -Id {0} -ErrorAction SilentlyContinue) {{ Start-Sleep -Seconds 2 }}; & ''{1}'' -CleanupPid {0} -CleanupStart ''{2}''' -f $newPid, $scriptPath, $startIso)
    $psCleanupExe = 'powershell.exe'
    try {
        $selfExe = (Get-Process -Id $PID).Path
        if (-not [string]::IsNullOrEmpty($selfExe) -and [System.IO.File]::Exists($selfExe)) { $psCleanupExe = $selfExe }
    } catch { }
    Exit-CodelkLock
    try {
        Start-Process -FilePath $psCleanupExe -ArgumentList @('-NoProfile', '-WindowStyle', 'Hidden', '-Command', $cleanupCommand) -WindowStyle Hidden | Out-Null
    } catch {
        Write-Host ('WARNING: 無法啟動背景清理程序：{0}' -f $_.Exception.Message) -ForegroundColor Yellow
    }
    Write-Output ('VS Code 已啟動（isolated, pid {0}）。' -f $newPid)
} catch {
    $script:ExitCode = 1
    [Console]::Error.WriteLine('ERROR: ' + $_.Exception.Message)
} finally {
    Exit-CodelkLock
}

exit $script:ExitCode
