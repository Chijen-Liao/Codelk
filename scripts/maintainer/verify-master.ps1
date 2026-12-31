#Requires -Version 5.1
<#
.SYNOPSIS
  Codelk 母版驗證器（template-only）：一次跑完「派生 → 播種 → 渲染 → 同步」自我驗證序列。
.DESCRIPTION
  把 docs/MAINTAINING.md「步驟 4：靜態檢查」與「步驟 5：自我驗證」的手動序列自動化：
    0. 母版防護：根目錄 role.json 的 role 必須為 template
    1. 靜態檢查：以目前 PowerShell 執行 .codelk/scripts/lint-ps.ps1（退出碼 0）
    2. 派生三個 profile（framework／shared／project）至工作目錄，皆須 Audit : PASS
    3. 由 framework 播種暫存專案（-SharedDir 接上 shared），須 Render : OK、Shared : synced
    4. 再跑一次 apply-settings.ps1，所有狀態行須為 UNCHANGED、Mode : full
    5. 跑 sync-framework.ps1 與 sync-shared.ps1，皆須退出碼 0（UP-TO-DATE 或 SYNCED）
    6. 清理工作目錄（-Keep 可保留供檢查）
  本腳本僅供母版維護使用；scripts/maintainer/** 不屬任何 profile 的 owns，派生時不會被帶走。
.PARAMETER Root
  母版根目錄；預設為本腳本往上兩層（scripts/maintainer/ → 倉庫根）。
.PARAMETER WorkDir
  暫存工作目錄；預設為 <Root>/dist/_verify（dist/ 已被 .gitignore 忽略）。
.PARAMETER Keep
  保留工作目錄（不清理），供失敗後檢查。
.PARAMETER SkipLint
  略過靜態檢查（只驗派生／播種／渲染／同步）。
.PARAMETER SkipSync
  略過同步器驗證（步驟 5）。
#>
[CmdletBinding()]
param(
    [string]$Root = '',

    [string]$WorkDir = '',

    [switch]$Keep,

    [switch]$SkipLint,

    [switch]$SkipSync
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$script:Utf8NoBom = [System.Text.UTF8Encoding]::new($false)
$script:ExitCode = 0
$script:Failures = New-Object System.Collections.ArrayList

function Write-Step {
    param([string]$Message)
    Write-Output ('== ' + $Message)
}

function Add-Failure {
    param([string]$Message)
    [void]$script:Failures.Add($Message)
    Write-Output ('FAIL: ' + $Message)
}

function Remove-DirectoryTree {
    param([string]$Path)
    if (-not [System.IO.Directory]::Exists($Path)) { return }
    foreach ($f in [System.IO.Directory]::GetFiles($Path, '*', [System.IO.SearchOption]::AllDirectories)) {
        try {
            $attr = [System.IO.File]::GetAttributes($f)
            if (($attr -band [System.IO.FileAttributes]::ReadOnly) -ne 0) {
                [System.IO.File]::SetAttributes($f, ($attr -band (-bnot [System.IO.FileAttributes]::ReadOnly)))
            }
        } catch { }
    }
    [System.IO.Directory]::Delete($Path, $true)
}

function Get-CurrentPowerShellExe {
    $psExe = ''
    try { $psExe = (Get-Process -Id $PID).Path } catch { $psExe = '' }
    if ([string]::IsNullOrEmpty($psExe) -or -not [System.IO.File]::Exists($psExe)) {
        $pwshCmd = @(Get-Command -Name 'pwsh.exe' -CommandType Application -ErrorAction SilentlyContinue) | Select-Object -First 1
        if ($null -ne $pwshCmd) { $psExe = [string]$pwshCmd.Source } else { $psExe = 'powershell.exe' }
    }
    return $psExe
}

function Invoke-Child {
    param(
        [string]$PsExe,
        [string]$ScriptPath,
        [string[]]$Arguments
    )
    $allArgs = @('-NoProfile', '-File', $ScriptPath) + @($Arguments)
    $out = & $PsExe @allArgs 2>&1
    $exitCode = $LASTEXITCODE
    $lines = New-Object System.Collections.ArrayList
    foreach ($o in @($out)) {
        if ($null -ne $o) { [void]$lines.Add([string]$o) }
    }
    return [pscustomobject]@{
        ExitCode = $exitCode
        Lines    = @($lines.ToArray())
        Text     = (@($lines.ToArray()) -join "`n")
    }
}

function Test-ContainsLine {
    param([string]$Text, [string]$Needle)
    return ($Text.IndexOf($Needle, [System.StringComparison]::Ordinal) -ge 0)
}

try {
    if ([string]::IsNullOrWhiteSpace($Root)) {
        $Root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
    }
    $Root = [System.IO.Path]::GetFullPath($Root)
    if ([string]::IsNullOrWhiteSpace($WorkDir)) {
        $WorkDir = [System.IO.Path]::Combine([System.IO.Path]::Combine($Root, 'dist'), '_verify')
    }
    $WorkDir = [System.IO.Path]::GetFullPath($WorkDir)

    # ---------------- 0. 母版防護 ----------------
    $rolePath = [System.IO.Path]::Combine($Root, 'role.json')
    if (-not [System.IO.File]::Exists($rolePath)) {
        throw ('找不到 role.json：{0}' -f $rolePath)
    }
    $roleDoc = [System.IO.File]::ReadAllText($rolePath, $script:Utf8NoBom) | ConvertFrom-Json
    $roleName = [string]$roleDoc.role
    if ($roleName -ne 'template') {
        throw ('母版驗證器僅能在母版根目錄執行（role = template）；目前 role = {0}' -f $roleName)
    }
    $exportScript = [System.IO.Path]::Combine([System.IO.Path]::Combine($Root, 'scripts'), 'export-role.ps1')
    if (-not [System.IO.File]::Exists($exportScript)) {
        throw ('找不到 scripts/export-role.ps1：{0}' -f $exportScript)
    }
    $psExe = Get-CurrentPowerShellExe
    Write-Output ('Root      : {0}' -f $Root)
    Write-Output ('WorkDir   : {0}' -f $WorkDir)
    Write-Output ('PowerShell: {0}' -f $psExe)

    # 先把工作目錄清乾淨
    if ([System.IO.Directory]::Exists($WorkDir)) {
        Remove-DirectoryTree -Path $WorkDir
    }
    [void][System.IO.Directory]::CreateDirectory($WorkDir)

    # ---------------- 1. 靜態檢查 ----------------
    if (-not $SkipLint) {
        Write-Step 'Lint'
        $lintScript = [System.IO.Path]::Combine([System.IO.Path]::Combine([System.IO.Path]::Combine($Root, '.codelk'), 'scripts'), 'lint-ps.ps1')
        if (-not [System.IO.File]::Exists($lintScript)) {
            Add-Failure ('找不到 .codelk/scripts/lint-ps.ps1：{0}' -f $lintScript)
        } else {
            $r = Invoke-Child -PsExe $psExe -ScriptPath $lintScript -Arguments @('-Root', $Root)
            Write-Output ($r.Text)
            if ($r.ExitCode -ne 0) {
                Add-Failure ('lint-ps.ps1 退出碼 {0}（應為 0）' -f $r.ExitCode)
            } elseif (-not (Test-ContainsLine -Text $r.Text -Needle '0 issue(s)')) {
                Add-Failure 'lint-ps.ps1 輸出未包含「0 issue(s)」'
            }
        }
    }

    # ---------------- 2. 派生三個 profile ----------------
    $fwDir = [System.IO.Path]::Combine($WorkDir, 'framework')
    $shDir = [System.IO.Path]::Combine($WorkDir, 'shared')
    $prDir = [System.IO.Path]::Combine($WorkDir, 'project')
    Write-Step 'Export framework / shared / project'
    foreach ($pair in @(@('framework', $fwDir), @('shared', $shDir), @('project', $prDir))) {
        $role = [string]$pair[0]
        $outDir = [string]$pair[1]
        $r = Invoke-Child -PsExe $psExe -ScriptPath $exportScript -Arguments @('-Role', $role, '-OutDir', $outDir, '-Force')
        Write-Output ('--- export {0} (exit {1}) ---' -f $role, $r.ExitCode)
        Write-Output ($r.Text)
        if ($r.ExitCode -ne 0) {
            Add-Failure ('export-role -Role {0} 退出碼 {1}' -f $role, $r.ExitCode)
        } elseif (-not (Test-ContainsLine -Text $r.Text -Needle 'Audit     : PASS')) {
            Add-Failure ('export-role -Role {0} 輸出未包含 Audit : PASS' -f $role)
        }
    }

    # ---------------- 3. 播種暫存專案（接上 shared） ----------------
    $seedScript = [System.IO.Path]::Combine([System.IO.Path]::Combine($fwDir, 'scripts'), 'seed-project.ps1')
    $seedDir = [System.IO.Path]::Combine($WorkDir, 'seeded')
    $seedOk = $true
    if (-not [System.IO.File]::Exists($seedScript)) {
        Add-Failure ('找不到派生 framework 的 seed-project.ps1：{0}' -f $seedScript)
        $seedOk = $false
    } else {
        Write-Step 'Seed project (with shared)'
        $r = Invoke-Child -PsExe $psExe -ScriptPath $seedScript -Arguments @('-TargetDir', $seedDir, '-FrameworkDir', $fwDir, '-SharedDir', $shDir, '-Force')
        Write-Output ('--- seed-project (exit {0}) ---' -f $r.ExitCode)
        Write-Output ($r.Text)
        if ($r.ExitCode -ne 0) {
            Add-Failure ('seed-project 退出碼 {0}' -f $r.ExitCode)
            $seedOk = $false
        } else {
            if (-not (Test-ContainsLine -Text $r.Text -Needle 'Render     : OK')) { Add-Failure 'seed-project 輸出未包含 Render : OK' }
            if (-not (Test-ContainsLine -Text $r.Text -Needle 'Shared     : synced')) { Add-Failure 'seed-project 輸出未包含 Shared : synced' }
            if (-not (Test-ContainsLine -Text $r.Text -Needle 'Shortcuts  : 5 file(s)')) { Add-Failure 'seed-project 輸出未包含 Shortcuts : 5 file(s)' }
            foreach ($lnk in @('start-claude.lnk', 'start-codex.lnk', 'start-gemini.lnk', 'start-vs-code.lnk', 'start-vs-code-isolated.lnk')) {
                if (-not [System.IO.File]::Exists([System.IO.Path]::Combine($seedDir, $lnk))) {
                    Add-Failure ('播種後缺少捷徑：{0}' -f $lnk)
                }
            }
        }
    }

    # ---------------- 4. 渲染可重跑且無變更 ----------------
    if ($seedOk) {
        $applyScript = [System.IO.Path]::Combine([System.IO.Path]::Combine([System.IO.Path]::Combine($seedDir, '.codelk'), 'bin'), 'apply-settings.ps1')
        if (-not [System.IO.File]::Exists($applyScript)) {
            Add-Failure ('找不到 .codelk/bin/apply-settings.ps1：{0}' -f $applyScript)
        } else {
            Write-Step 'apply-settings (idempotent re-run)'
            $r = Invoke-Child -PsExe $psExe -ScriptPath $applyScript -Arguments @()
            Write-Output ('--- apply-settings (exit {0}) ---' -f $r.ExitCode)
            Write-Output ($r.Text)
            if ($r.ExitCode -ne 0) {
                Add-Failure ('apply-settings 退出碼 {0}' -f $r.ExitCode)
            } else {
                foreach ($line in $r.Lines) {
                    if ($line -match '^(AGENTS\.md|MCP |SKILL stubs|MODELS |rulesIndex|render )') {
                        if ($line -notmatch 'UNCHANGED') {
                            Add-Failure ('apply-settings 重跑應為 UNCHANGED：{0}' -f $line)
                        }
                    }
                }
                if (-not (Test-ContainsLine -Text $r.Text -Needle 'Mode        : full')) {
                    Add-Failure 'apply-settings 輸出未包含 Mode : full'
                }
            }
        }

        # ---------------- 5. 同步器 ----------------
        if (-not $SkipSync) {
            $syncFw = [System.IO.Path]::Combine([System.IO.Path]::Combine($fwDir, 'scripts'), 'sync-framework.ps1')
            $syncSh = [System.IO.Path]::Combine([System.IO.Path]::Combine($fwDir, 'scripts'), 'sync-shared.ps1')
            Write-Step 'sync-framework / sync-shared'
            foreach ($item in @(@('sync-framework', $syncFw, @('-ProjectDir', $seedDir, '-FrameworkDir', $fwDir)), @('sync-shared', $syncSh, @('-ProjectDir', $seedDir, '-SharedDir', $shDir)))) {
                $name = [string]$item[0]
                $path = [string]$item[1]
                $argsList = [string[]]$item[2]
                if (-not [System.IO.File]::Exists($path)) {
                    Add-Failure ('找不到 {0}：{1}' -f $name, $path)
                    continue
                }
                $r = Invoke-Child -PsExe $psExe -ScriptPath $path -Arguments $argsList
                Write-Output ('--- {0} (exit {1}) ---' -f $name, $r.ExitCode)
                Write-Output ($r.Text)
                if ($r.ExitCode -ne 0) {
                    Add-Failure ('{0} 退出碼 {1}' -f $name, $r.ExitCode)
                } elseif (-not ((Test-ContainsLine -Text $r.Text -Needle 'Mode      : UP-TO-DATE') -or (Test-ContainsLine -Text $r.Text -Needle 'Mode      : SYNCED'))) {
                    Add-Failure ('{0} 輸出未包含 Mode : UP-TO-DATE 或 SYNCED' -f $name)
                }
            }
        }
    }

    # ---------------- 6. 清理 ----------------
    if (-not $Keep) {
        try {
            Remove-DirectoryTree -Path $WorkDir
        } catch {
            Write-Output ('WARNING: 無法清理工作目錄（{0}）：{1}' -f $WorkDir, $_.Exception.Message)
        }
    } else {
        Write-Output ('Kept      : {0}' -f $WorkDir)
    }

    if ($script:Failures.Count -gt 0) {
        Write-Output ('RESULT    : FAIL ({0} issue(s))' -f $script:Failures.Count)
        foreach ($f in $script:Failures) { Write-Output ('  - ' + $f) }
        $script:ExitCode = 1
    } else {
        Write-Output 'RESULT    : PASS'
        $script:ExitCode = 0
    }
} catch {
    $script:ExitCode = 1
    [Console]::Error.WriteLine('ERROR: ' + $_.Exception.Message)
}

exit $script:ExitCode
