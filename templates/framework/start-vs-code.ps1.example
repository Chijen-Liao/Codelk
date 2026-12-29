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
    3. 既有進程檢查：預設模式偵測既存 Code 進程時，互動式環境會詢問是否改用隔離實例
       （-IsolatedProfile）；非互動環境（或 -NoPrompt）直接拒絕。本專案已有活躍 vs-code 會話時不詢問、直接拒絕。
       -IsolatedProfile／-UserDataDir 模式只擋「本專案已有活躍 vs-code 會話」與
       「同一個 user-data-dir 已被使用」，並以 --user-data-dir 啟動獨立實例，可與其他 VS Code 同時開
    4. 以 CreateProcessW + DETACHED_PROCESS 啟動 Code.exe（環境變數繼承自本腳本）
    5. 將 Code.exe PID 登錄 activeSessions 後釋放鎖；本腳本結束即離開終端
    6. 偵測到 Code 進程結束後，於背景清理自己的 activeSessions 記錄
  嚴禁在此檔案寫入任何金鑰或本機絕對路徑。
.PARAMETER CleanupPid
  （背景清理模式）要清理的 activeSessions 記錄 PID。
.PARAMETER CleanupStart
  （背景清理模式）要清理的 activeSessions 記錄 processStartTime。
.PARAMETER IsolatedProfile
  使用專案內的 <專案根>/.codelk/local/vscode-user-data 作為 --user-data-dir，啟動獨立 VS Code 實例。
.PARAMETER UserDataDir
  指定 --user-data-dir（相對路徑以專案根為基準）；與 -IsolatedProfile 不可同時指定。
.PARAMETER NoPrompt
  偵測到既存 VS Code 進程時不詢問、直接拒絕（供非互動流程明確略過提示）。
#>
param(
    [int]$CleanupPid = 0,
    [string]$CleanupStart = '',
    [switch]$IsolatedProfile,
    [string]$UserDataDir = '',
    [switch]$NoPrompt
)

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
$script:ToolName = 'vs-code'

. ([System.IO.Path]::Combine([System.IO.Path]::Combine([System.IO.Path]::Combine($script:Root, '.codelk'), 'bin'), 'codelk-common.ps1'))

function Stop-Launch {
    param([string]$Message)
    throw $Message
}
























function Find-CodeExe {
    # 顯式查詢 .cmd／.exe 墊片（裸名稱在 Windows 可能回傳 .ps1 ExternalScript）
    $codeCmd = @(Get-Command -Name @('code.cmd', 'code.exe') -CommandType Application -ErrorAction SilentlyContinue) | Select-Object -First 1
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

function Resolve-ProfileDir {
    param(
        [string]$Root,
        [switch]$UseIsolatedProfile,
        [string]$CustomDir
    )
    if ($UseIsolatedProfile -and -not [string]::IsNullOrWhiteSpace($CustomDir)) {
        Stop-Launch '不可同時指定 -IsolatedProfile 與 -UserDataDir。'
    }
    $dir = ''
    if ($UseIsolatedProfile) {
        $dir = [System.IO.Path]::Combine([System.IO.Path]::Combine([System.IO.Path]::Combine($Root, '.codelk'), 'local'), 'vscode-user-data')
    } elseif (-not [string]::IsNullOrWhiteSpace($CustomDir)) {
        if ([System.IO.Path]::IsPathRooted($CustomDir)) {
            $dir = $CustomDir
        } else {
            $dir = [System.IO.Path]::Combine($Root, $CustomDir)
        }
    } else {
        return ''
    }
    $dir = [System.IO.Path]::GetFullPath($dir)
    $dir = $dir.TrimEnd([char[]]@('\', '/'))
    return $dir
}

function Get-CodeMainCommandLines {
    # 回傳主進程（不是 --type= helper）的 CommandLine 與 PID；查詢失敗回傳 $null
    $items = New-Object System.Collections.ArrayList
    try {
        $procs = @(Get-CimInstance -ClassName Win32_Process -ErrorAction Stop | Where-Object { $_.Name -ieq 'Code.exe' })
        foreach ($p in $procs) {
            $cmd = [string]$p.CommandLine
            if ([string]::IsNullOrWhiteSpace($cmd)) { continue }
            if ($cmd -match '--type=') { continue }
            [void]$items.Add([pscustomobject]@{ ProcessId = [int]$p.ProcessId; CommandLine = $cmd })
        }
        return @($items.ToArray())
    } catch {
        return $null
    }
}

function Test-UserDataDirInUse {
    # 是否有任何 Code 主進程已使用同一個 --user-data-dir；查詢失敗回傳 $true（保守拒絕）
    param([string]$ProfileDir)
    $procs = Get-CodeMainCommandLines
    if ($null -eq $procs) { return $true }
    $target = $ProfileDir.TrimEnd([char[]]@('\', '/'))
    foreach ($p in $procs) {
        $cmd = [string]$p.CommandLine
        $m = [regex]::Match($cmd, '--user-data-dir(?:=|\s+)(?:"([^"]+)"|(\S+))')
        if (-not $m.Success) { continue }
        $val = $m.Groups[1].Value
        if ([string]::IsNullOrEmpty($val)) { $val = $m.Groups[2].Value }
        if ([string]::IsNullOrEmpty($val)) { continue }
        try {
            $v = [System.IO.Path]::GetFullPath($val)
        } catch {
            continue
        }
        $v = $v.TrimEnd([char[]]@('\', '/'))
        if ($v -ieq $target) { return $true }
    }
    return $false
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
    public static int StartDetached(string exe, string args, string cwd, out int err) {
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

    # 既有進程檢查
    # - 預設模式：任何既存 Code 進程都會拒絕（後續視窗會繼承第一個主進程的環境，隔離失效）；
    #   互動式環境詢問是否改用隔離實例（Y 即切換）；非互動環境或 -NoPrompt 直接拒絕
    # - 隔離實例模式：只擋本專案既有會話與同一個 user-data-dir 的被佔用，可與其他 VS Code 同時開
    $profileDir = Resolve-ProfileDir -Root $script:Root -UseIsolatedProfile:$IsolatedProfile -CustomDir $UserDataDir
    $isolated = (-not [string]::IsNullOrEmpty($profileDir))
    $ownSessions = @($liveSessions | Where-Object { [string](Get-Prop -Object $_ -Name 'tool') -eq $script:ToolName })
    if (-not $isolated) {
        $running = @(Get-Process -Name 'Code' -ErrorAction SilentlyContinue)
        if ($running.Count -gt 0) {
            if ($ownSessions.Count -gt 0) {
                $ids = @($ownSessions | ForEach-Object { Get-Prop -Object $_ -Name 'pid' }) -join ', '
                Exit-CodelkLock
                Stop-Launch ('本專案已有活躍 VS Code 會話（PIDs: {0}）；請先關閉該視窗再執行本腳本。' -f $ids)
            }
            $processIds = ($running.Id | Sort-Object) -join ', '
            $useIsolated = $false
            if (-not $NoPrompt -and -not [Console]::IsInputRedirected) {
                Write-Host ('偵測到既有 VS Code 進程（PIDs: {0}）。' -f $processIds) -ForegroundColor Yellow
                $answer = Read-Host '要改用隔離實例（-IsolatedProfile）開啟嗎？[Y/n]'
                if ([string]::IsNullOrWhiteSpace($answer)) {
                    $useIsolated = $true
                } elseif ($answer.Trim() -match '^(y|yes)$') {
                    $useIsolated = $true
                }
            }
            if ($useIsolated) {
                $profileDir = Resolve-ProfileDir -Root $script:Root -UseIsolatedProfile:$true -CustomDir ''
                $isolated = $true
            } else {
                Exit-CodelkLock
                Stop-Launch ('偵測到既存 VS Code 進程（PIDs: {0}）；請先完全結束 VS Code 再執行本腳本（或改用 -IsolatedProfile／-UserDataDir 開啟獨立實例）。' -f $processIds)
            }
        }
    }
    if ($isolated) {
        if ($ownSessions.Count -gt 0) {
            $ids = @($ownSessions | ForEach-Object { Get-Prop -Object $_ -Name 'pid' }) -join ', '
            Exit-CodelkLock
            Stop-Launch ('本專案已有活躍 VS Code 會話（PIDs: {0}）；請先關閉該視窗再執行本腳本。' -f $ids)
        }
        if (Test-UserDataDirInUse -ProfileDir $profileDir) {
            Exit-CodelkLock
            Stop-Launch ('指定的 user-data-dir 已被其他 VS Code 實例使用（{0}）；請先關閉該實例或改用不同的目錄。' -f $profileDir)
        }
    }

    $secrets = Read-SecretsEnv
    foreach ($k in $secrets.Keys) {
        [System.Environment]::SetEnvironmentVariable([string]$k, [string]$secrets[$k])
    }
    [System.Environment]::SetEnvironmentVariable('CLAUDE_CONFIG_DIR', [System.IO.Path]::Combine($script:Root, '.claude'))
    [System.Environment]::SetEnvironmentVariable('CODEX_HOME', [System.IO.Path]::Combine($script:Root, '.codex'))
    [System.Environment]::SetEnvironmentVariable('GEMINI_CLI_HOME', $script:Root)
    [System.Environment]::SetEnvironmentVariable('GEMINI_CLI_TRUST_WORKSPACE', 'true')
    if (-not [string]::IsNullOrWhiteSpace((Get-CodelkValue -Secrets $secrets -Name 'GEMINI_API_KEY'))) {
        [System.Environment]::SetEnvironmentVariable('GEMINI_CLI_AUTH_OVERRIDE', 'gemini-api-key')
    }
    # Electron 主行程預設會 AttachConsole(-1) 附著到啟動者主控台，把主行程 log 印進使用者終端；
    # 設此變數讓隔離啟動的 Code.exe 不附著主控台（僅影響主行程 console 附著，不影響 GUI／整合終端）。
    [System.Environment]::SetEnvironmentVariable('ELECTRON_NO_ATTACH_CONSOLE', '1')

    if ($isolated) {
        if (-not [System.IO.Directory]::Exists($profileDir)) { [void][System.IO.Directory]::CreateDirectory($profileDir) }
        $argLine = ('--user-data-dir "' + $profileDir + '" "' + $script:Root + '"')
    } else {
        $argLine = ('"' + $script:Root + '"')
    }
    $newPid = Start-DetachedProcess -ExePath $codeExe -ArgumentLine $argLine -WorkingDirectory $script:Root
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
