#Requires -Version 5.1
<#
.SYNOPSIS
  Codelk 啟動器捷徑生成器：在專案根目錄建立五支 Windows 捷徑（.lnk）。
.DESCRIPTION
  建立以下捷徑（雙擊即可啟動，不需要手動開 PowerShell 執行 .ps1）：
    start-claude.lnk           -> start-claude.ps1
    start-codex.lnk            -> start-codex.ps1
    start-gemini.lnk           -> start-gemini.ps1
    start-vs-code.lnk          -> start-vs-code.ps1
    start-vs-code-isolated.lnk -> start-vs-code.ps1 -IsolatedProfile
  優先以 Windows Terminal（wt.exe）開啟新分頁；找不到 wt.exe 時退回 PowerShell 主控台視窗。
  .lnk 內含本機絕對路徑，不進版控（.gitignore 已忽略 *.lnk）；搬移專案目錄或更換機器後重跑本腳本即可。
  冪等：既有捷徑會安全覆寫（未帶 -Force 時會先提示）；-Force 安靜覆寫；-Quiet 不輸出任何內容。
.PARAMETER Force
  安靜覆寫既有捷徑（不印覆寫提示）。
.PARAMETER Quiet
  成功時不輸出任何內容（供 seed-project.ps1 呼叫使用）。
#>
[CmdletBinding()]
param(
    [switch]$Force,
    [switch]$Quiet
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$script:ExitCode = 0

function Stop-Shortcut {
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

try {
    $root = [System.IO.Path]::GetFullPath((Split-Path -Parent (Split-Path -Parent $PSScriptRoot)))

    $rolePath = [System.IO.Path]::Combine($root, 'role.json')
    if (-not [System.IO.File]::Exists($rolePath)) {
        Stop-Shortcut ('找不到 role.json（{0}）；請在 project 專案根目錄執行。' -f $rolePath)
    }
    $roleDoc = $null
    try {
        $roleDoc = ([System.IO.File]::ReadAllText($rolePath, [System.Text.UTF8Encoding]::new($false))) | ConvertFrom-Json
    } catch {
        Stop-Shortcut 'role.json 無法解析，拒絕生成捷徑。'
    }
    $roleName = [string](Get-Prop -Object $roleDoc -Name 'role')
    if ($roleName -eq 'template') {
        Stop-Shortcut '母版倉庫（role = template）不執行捷徑生成器。'
    }
    if ($roleName -ne 'project') {
        Stop-Shortcut ('捷徑生成器僅能在 project 專案根目錄執行（目前 role = {0}）。' -f $roleName)
    }

    $targets = @(
        @{ Lnk = 'start-claude.lnk';           Script = 'start-claude.ps1';  ExtraArguments = '' },
        @{ Lnk = 'start-codex.lnk';            Script = 'start-codex.ps1';   ExtraArguments = '' },
        @{ Lnk = 'start-gemini.lnk';           Script = 'start-gemini.ps1';  ExtraArguments = '' },
        @{ Lnk = 'start-vs-code.lnk';          Script = 'start-vs-code.ps1'; ExtraArguments = '' },
        @{ Lnk = 'start-vs-code-isolated.lnk'; Script = 'start-vs-code.ps1'; ExtraArguments = '-IsolatedProfile' }
    )

    # 可用的 PowerShell：wt 的 cmd 命令列內用裸名稱（避免空白路徑引號問題）；找不到 pwsh 才退回 powershell.exe
    $psName = ''
    $psFullPath = ''
    $pwshCmd = @(Get-Command -Name 'pwsh.exe' -CommandType Application -ErrorAction SilentlyContinue) | Select-Object -First 1
    if ($null -ne $pwshCmd) {
        $psName = 'pwsh'
        $psFullPath = [string]$pwshCmd.Source
    } else {
        $ps5Cmd = @(Get-Command -Name 'powershell.exe' -CommandType Application -ErrorAction SilentlyContinue) | Select-Object -First 1
        $psName = 'powershell.exe'
        if ($null -ne $ps5Cmd) { $psFullPath = [string]$ps5Cmd.Source }
    }
    if ([string]::IsNullOrEmpty($psFullPath)) {
        $psFullPath = [System.IO.Path]::Combine([System.IO.Path]::Combine([System.IO.Path]::Combine($env:SystemRoot, 'System32'), 'WindowsPowerShell'), 'v1.0\powershell.exe')
    }

    # Windows Terminal（優先）或退回 PowerShell 主控台視窗
    $wtExe = ''
    $wtCmd = @(Get-Command -Name 'wt.exe' -CommandType Application -ErrorAction SilentlyContinue) | Select-Object -First 1
    if ($null -ne $wtCmd) {
        $wtExe = [string]$wtCmd.Source
    } elseif (-not [string]::IsNullOrEmpty($env:LOCALAPPDATA)) {
        $wtDefault = [System.IO.Path]::Combine([System.IO.Path]::Combine($env:LOCALAPPDATA, 'Microsoft'), 'WindowsApps')
        $wtDefault = [System.IO.Path]::Combine($wtDefault, 'wt.exe')
        if ([System.IO.File]::Exists($wtDefault)) { $wtExe = $wtDefault }
    }

    $ws = New-Object -ComObject WScript.Shell
    $created = 0
    $missing = New-Object System.Collections.ArrayList
    foreach ($target in $targets) {
        $scriptPath = [System.IO.Path]::Combine($root, [string]$target.Script)
        if (-not [System.IO.File]::Exists($scriptPath)) {
            [void]$missing.Add([string]$target.Script)
            continue
        }
        $lnkPath = [System.IO.Path]::Combine($root, [string]$target.Lnk)
        $extra = ''
        if (-not [string]::IsNullOrEmpty([string]$target.ExtraArguments)) {
            $extra = ' ' + [string]$target.ExtraArguments
        }
        if (-not $Force -and [System.IO.File]::Exists($lnkPath) -and -not $Quiet) {
            Write-Output ('Existing shortcut found and will be safely overwritten: {0}' -f $lnkPath)
        }
        $lnk = $ws.CreateShortcut($lnkPath)
        if (-not [string]::IsNullOrEmpty($wtExe)) {
            $lnk.TargetPath = $wtExe
            # \" 轉義：讓含空白的專案根在 WT 的 argv 解析中仍保持單一參數；|| pause 讓失敗訊息留在分頁上
            $lnk.Arguments = ('-w 0 new-tab -d "{0}" cmd /c "set POWERSHELL_UPDATECHECK=Off&& {1} -NoProfile -File \"{2}\"{3} || pause"' -f $root, $psName, $scriptPath, $extra)
        } else {
            $lnk.TargetPath = $psFullPath
            $lnk.Arguments = ('-NoProfile -File "{0}"{1}' -f $scriptPath, $extra)
        }
        $lnk.WorkingDirectory = $root
        $lnk.WindowStyle = 1
        $lnk.Description = ('Codelk launcher: {0}{1}' -f [string]$target.Script, $extra)
        $lnk.Save()
        $created++
        if (-not $Quiet) {
            Write-Output ('Shortcut   : {0} -> {1}{2}' -f [string]$target.Lnk, [string]$target.Script, $extra)
        }
    }

    if ($created -eq 0) {
        Stop-Shortcut '找不到任何 start-*.ps1 啟動器，無法生成捷徑。'
    }
    if (-not $Quiet) {
        foreach ($m in $missing) {
            Write-Host ('WARNING: 找不到 {0}，已略過對應捷徑。' -f $m) -ForegroundColor Yellow
        }
        Write-Output ('Shortcuts  : {0} file(s)' -f $created)
    }
} catch {
    $script:ExitCode = 1
    [Console]::Error.WriteLine('ERROR: ' + $_.Exception.Message)
}

exit $script:ExitCode
