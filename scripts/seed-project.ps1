#Requires -Version 5.1
<#
.SYNOPSIS
  Codelk 專案初始化器：從 framework 倉庫播種出全新的隔離業務專案骨架。
.DESCRIPTION
  流程：
    1. 驗證 $FrameworkDir\role.json 的 role 必須為 framework；讀取 VERSION 作為基準版本
    2. 目標目錄檢查與覆蓋保護（已存在且非空時需 -Force）
    3. 建立標準業務專案目錄結構與 .gitkeep
    4. 鏡像 framework templates/ 的骨架範本（剝除 .example；排除 framework/shared 專屬檔）
    5. 複製實體機制檔：start-*.ps1 與 .codelk/bin/*.ps1
    6. 生成專案的 role.json（單一角色 project）
    7. 生成 .codelk/manifest.json（framework 受管檔；shared 區塊記錄由模板建立的共享檔如 mcp.json、共用規則，避免首次 sync-shared 誤報 Untracked Collision）
    8. 在目標專案取鎖並呼叫 .codelk/bin/apply-settings.ps1 -LockHeld 完成首次渲染
    8b. 若有指定 -SharedDir：以同一份 framework 的 scripts/sync-shared.ps1 同步共用資產
        （寫入 manifest.shared、備份、重新渲染；等同播種後立即接上 shared）
    9. 呼叫 .codelk/bin/new-launcher-shortcuts.ps1 生成五支 Windows 捷徑（start-*.lnk；-NoShortcuts 可略過）
.PARAMETER TargetDir
  目標專案目錄（必填）。
.PARAMETER FrameworkDir
  framework 倉庫根目錄；預設為本腳本所在目錄（scripts/）的上一層。
.PARAMETER SharedDir
  （可選）shared 目錄；播種後立即以 sync-shared.ps1 同步共用資產並記入 manifest.shared。
.PARAMETER Force
  目標目錄已存在且非空時清空重建。
.PARAMETER NoShortcuts
  略過啟動器捷徑（.lnk）生成。
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string]$TargetDir,

    [string]$FrameworkDir = '',

    [string]$SharedDir = '',

    [switch]$Force,

    [switch]$NoShortcuts
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$script:Utf8NoBom = [System.Text.UTF8Encoding]::new($false)
$script:ExitCode = 0

function Stop-Seed {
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

function Read-Text {
    param([string]$Path)
    return [System.IO.File]::ReadAllText($Path, $script:Utf8NoBom)
}

function Write-Text {
    param([string]$Path, [string]$Content, [System.Text.Encoding]$Encoding = $script:Utf8NoBom)
    $dir = [System.IO.Path]::GetDirectoryName($Path)
    if (-not [string]::IsNullOrEmpty($dir) -and -not [System.IO.Directory]::Exists($dir)) {
        [void][System.IO.Directory]::CreateDirectory($dir)
    }
    [System.IO.File]::WriteAllText($Path, $Content, $Encoding)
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

function ConvertTo-NormPath {
    param([string]$Path)
    $p = $Path -replace '\\', '/'
    while ($p.StartsWith('./')) { $p = $p.Substring(2) }
    return $p
}

function Join-RelPath {
    param([string]$Base, [string]$Rel)
    $cur = $Base
    foreach ($part in ($Rel -split '/')) {
        if ($part.Length -gt 0) { $cur = [System.IO.Path]::Combine($cur, $part) }
    }
    return $cur
}

function Get-AllFilesRelative {
    param([string]$RootPath)
    $result = New-Object System.Collections.ArrayList
    $stack = New-Object System.Collections.Stack
    $stack.Push($RootPath)
    while ($stack.Count -gt 0) {
        $cur = [string]$stack.Pop()
        foreach ($f in [System.IO.Directory]::GetFiles($cur)) {
            $rel = $f.Substring($RootPath.Length).TrimStart([char[]]@('\', '/')) -replace '\\', '/'
            [void]$result.Add($rel)
        }
        foreach ($d in [System.IO.Directory]::GetDirectories($cur)) {
            $stack.Push($d)
        }
    }
    return @($result.ToArray() | Sort-Object)
}

function New-TxId {
    $rand = [System.Security.Cryptography.RandomNumberGenerator]::Create()
    try {
        $bytes = New-Object byte[] 2
        $rand.GetBytes($bytes)
        $hex = ([System.BitConverter]::ToString($bytes) -replace '-', '').ToLowerInvariant()
    } finally {
        $rand.Dispose()
    }
    return ('tx-' + (Get-Date).ToString('yyyyMMdd') + '-' + $hex)
}

function Ensure-Dir {
    param([string]$ComposedPath)
    if (-not [System.IO.Directory]::Exists($ComposedPath)) {
        [void][System.IO.Directory]::CreateDirectory($ComposedPath)
    }
    $keep = [System.IO.Path]::Combine($ComposedPath, '.gitkeep')
    if (-not [System.IO.File]::Exists($keep)) {
        [System.IO.File]::WriteAllText($keep, '', $script:Utf8NoBom)
    }
}

function Remove-DirectoryTree {
    # 遞迴刪除目錄；先清除 ReadOnly 屬性（Codex CLI 的 plugin git clone 會留下唯讀的 pack 檔，
    # .NET 的 Directory.Delete($path, $true) 遇到唯讀檔會直接拋 UnauthorizedAccessException）。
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

try {
    # ---------------- 1. 上游 framework 驗證 ----------------
    if ([string]::IsNullOrWhiteSpace($FrameworkDir)) {
        $FrameworkDir = Split-Path -Parent $PSScriptRoot
    }
    $FrameworkDir = [System.IO.Path]::GetFullPath($FrameworkDir)
    $fwRolePath = [System.IO.Path]::Combine($FrameworkDir, 'role.json')
    if (-not [System.IO.File]::Exists($fwRolePath)) {
        Stop-Seed ("找不到 framework 的 role.json：{0}" -f $fwRolePath)
    }
    $fwRoleDoc = $null
    try { $fwRoleDoc = (Read-Text -Path $fwRolePath) | ConvertFrom-Json } catch { Stop-Seed 'framework 的 role.json 無法解析。' }
    $fwRole = [string](Get-Prop -Object $fwRoleDoc -Name 'role')
    if ($fwRole -ne 'framework') {
        Stop-Seed ("上游必須是 framework 倉庫（role = framework）；目前為 '{0}'。" -f $fwRole)
    }

    $fwVersion = ''
    $fwVersionPath = [System.IO.Path]::Combine($FrameworkDir, 'VERSION')
    if ([System.IO.File]::Exists($fwVersionPath)) {
        $fwVersion = (Read-Text -Path $fwVersionPath).Trim()
    }
    if ([string]::IsNullOrWhiteSpace($fwVersion)) { $fwVersion = '0.0.0' }

    # ---------------- 1b. 可選 shared 上游驗證（先驗再清目標，避免白清） ----------------
    $sharedFull = ''
    if (-not [string]::IsNullOrWhiteSpace($SharedDir)) {
        $sharedFull = [System.IO.Path]::GetFullPath($SharedDir)
        $shRolePath = [System.IO.Path]::Combine($sharedFull, 'role.json')
        if (-not [System.IO.File]::Exists($shRolePath)) {
            Stop-Seed ("找不到 shared 的 role.json：{0}" -f $shRolePath)
        }
        $shRoleDoc = $null
        try { $shRoleDoc = (Read-Text -Path $shRolePath) | ConvertFrom-Json } catch { Stop-Seed 'shared 的 role.json 無法解析。' }
        $shRole = [string](Get-Prop -Object $shRoleDoc -Name 'role')
        if ($shRole -ne 'shared') {
            Stop-Seed ("-SharedDir 上游必須是 shared 倉庫（role = shared）；目前為 '{0}'。" -f $shRole)
        }
    }

    # ---------------- 2. 目標目錄檢查 ----------------
    if ([string]::IsNullOrWhiteSpace($TargetDir)) { Stop-Seed '必須指定 -TargetDir。' }
    $target = [System.IO.Path]::GetFullPath($TargetDir)
    $fwWithSep = $FrameworkDir.TrimEnd('\', '/') + [System.IO.Path]::DirectorySeparatorChar
    $targetWithSep = $target.TrimEnd('\', '/') + [System.IO.Path]::DirectorySeparatorChar
    if ($fwWithSep.StartsWith($targetWithSep, [System.StringComparison]::OrdinalIgnoreCase)) {
        Stop-Seed '目標目錄不可為 framework 倉庫本身或其上層。'
    }
    if ([System.IO.Directory]::Exists($target)) {
        $entries = [System.IO.Directory]::GetFileSystemEntries($target)
        if ($entries.Length -gt 0) {
            if (-not $Force) {
                Stop-Seed ("目標目錄已存在且非空：{0}（如確定清空重建請加 -Force）" -f $target)
            }
            try {
                Remove-DirectoryTree -Path $target
            } catch {
                Stop-Seed ("無法清空目標目錄：{0}（{1}）；請先關閉佔用該目錄的程式（例如 VS Code／Codex／終端機）後再試。" -f $target, $_.Exception.Message)
            }
        } else {
            [System.IO.Directory]::Delete($target, $false)
        }
    }
    [void][System.IO.Directory]::CreateDirectory($target)

    # ---------------- 3. 目錄骨架 ----------------
    $skeletonDirs = @('src', 'tests', 'scripts', 'config', 'assets', 'docs', 'plans', 'data/raw', 'data/processed', 'output', 'reports', 'templates')
    foreach ($d in $skeletonDirs) {
        Ensure-Dir -ComposedPath (Join-RelPath -Base $target -Rel $d)
    }
    $codelkDirs = @('.codelk/agents', '.codelk/commands', '.codelk/docs', '.codelk/rules', '.codelk/roles', '.codelk/scripts', '.codelk/settings', '.codelk/skills', '.codelk/local')
    foreach ($d in $codelkDirs) {
        $abs = Join-RelPath -Base $target -Rel $d
        if (-not [System.IO.Directory]::Exists($abs)) { [void][System.IO.Directory]::CreateDirectory($abs) }
    }

    # ---------------- 4. 鏡像 framework templates/ ----------------
    $fwTemplates = [System.IO.Path]::Combine($FrameworkDir, 'templates')
    if (-not [System.IO.Directory]::Exists($fwTemplates)) {
        Stop-Seed ("找不到 framework 的 templates/：{0}" -f $fwTemplates)
    }
    $excludeTop = @('README.md.example', 'README-shared.md.example', 'AGENTS-shared.md.example', '.gitignore', 'gitignore.project.example')
    $sharedSeedCandidates = @('.codelk/rules/file-naming.md', '.codelk/rules/git-tag-policy.md', '.codelk/rules/powershell-standards.md', '.codelk/settings/mcp.json')
    $sharedSeedFiles = New-Object System.Collections.ArrayList
    $templateFiles = @(Get-AllFilesRelative -RootPath $fwTemplates)
    $copiedTemplates = 0
    foreach ($rel in $templateFiles) {
        if ($excludeTop -contains $rel) { continue }
        $srcAbs = [System.IO.Path]::Combine($fwTemplates, ($rel -replace '/', [System.IO.Path]::DirectorySeparatorChar))
        $destRel = ''
        if ($rel -like '*.example') {
            $destRel = $rel.Substring(0, $rel.Length - 8)
        } else {
            $destRel = $rel
        }
        $dstAbs = Join-RelPath -Base $target -Rel $destRel
        $parent = [System.IO.Path]::GetDirectoryName($dstAbs)
        if (-not [System.IO.Directory]::Exists($parent)) { [void][System.IO.Directory]::CreateDirectory($parent) }
        [System.IO.File]::Copy($srcAbs, $dstAbs, $true)
        $copiedTemplates++
        if ($sharedSeedCandidates -contains $destRel) { [void]$sharedSeedFiles.Add($destRel) }
    }

    # 專案根 .gitignore（來自 gitignore.project.example）
    $projectGitignore = [System.IO.Path]::Combine($fwTemplates, 'gitignore.project.example')
    if (-not [System.IO.File]::Exists($projectGitignore)) {
        Stop-Seed 'framework templates/ 缺少 gitignore.project.example。'
    }
    [System.IO.File]::Copy($projectGitignore, [System.IO.Path]::Combine($target, '.gitignore'), $true)

    # 專案 .gitattributes（來自 framework 根的同名實體檔，若存在）
    $fwGitattr = [System.IO.Path]::Combine($FrameworkDir, '.gitattributes')
    if ([System.IO.File]::Exists($fwGitattr)) {
        [System.IO.File]::Copy($fwGitattr, [System.IO.Path]::Combine($target, '.gitattributes'), $true)
    }

    # ---------------- 5. 實體機制檔：start-*.ps1 與 .codelk/bin/*.ps1 ----------------
    $managedFiles = New-Object System.Collections.ArrayList
    foreach ($f in [System.IO.Directory]::GetFiles($fwTemplates)) {
        $name = [System.IO.Path]::GetFileName($f)
        if ($name -like 'start-*.ps1.example') {
            $destName = $name.Substring(0, $name.Length - 8)
            [System.IO.File]::Copy($f, [System.IO.Path]::Combine($target, $destName), $true)
            [void]$managedFiles.Add($destName)
        }
    }
    $fwBin = [System.IO.Path]::Combine([System.IO.Path]::Combine($FrameworkDir, '.codelk'), 'bin')
    if (-not [System.IO.Directory]::Exists($fwBin)) {
        Stop-Seed ("找不到 framework 的 .codelk/bin/：{0}" -f $fwBin)
    }
    $binDir = [System.IO.Path]::Combine([System.IO.Path]::Combine($target, '.codelk'), 'bin')
    if (-not [System.IO.Directory]::Exists($binDir)) { [void][System.IO.Directory]::CreateDirectory($binDir) }
    foreach ($f in [System.IO.Directory]::GetFiles($fwBin)) {
        $name = [System.IO.Path]::GetFileName($f)
        if ($name.EndsWith('.ps1', [System.StringComparison]::OrdinalIgnoreCase)) {
            [System.IO.File]::Copy($f, [System.IO.Path]::Combine($binDir, $name), $true)
            [void]$managedFiles.Add(('.codelk/bin/' + $name))
        }
    }

    # ---------------- 6. 專案 role.json ----------------
    $projectRole = [pscustomobject][ordered]@{
        schema   = 'codelk-role.v1'
        role     = 'project'
        name     = 'Codelk-Project'
        owns     = @(
            'role.json', 'LICENSE', 'CHANGELOG.md', 'README.md', 'AGENTS.md', 'CLAUDE.md', 'GEMINI.md',
            'start-*.ps1', '.gitignore', '.gitattributes',
            'src/**', 'tests/**', 'scripts/**', 'config/**', 'assets/**', 'docs/**', 'plans/**',
            'data/**', 'output/**', 'reports/**', 'templates/**',
            '.codelk/**', '.claude/**', '.codex/**', '.gemini/**'
        )
        excludes = @(
            'scripts/export-role.ps1', 'VERSION', 'framework.json',
            'scripts/seed-project.ps1', 'scripts/sync-framework.ps1', 'scripts/sync-shared.ps1', 'scripts/migrate-v02.ps1',
            'scripts/optional/**', 'docs/framework/**', 'templates/framework/**'
        )
    }
    $roleJson = ($projectRole | ConvertTo-Json -Depth 6) -replace "`r`n", "`n"
    if (-not $roleJson.EndsWith("`n")) { $roleJson = $roleJson + "`n" }
    Write-Text -Path (Join-RelPath -Base $target -Rel 'role.json') -Content $roleJson

    # ---------------- 7. manifest.json ----------------
    $hashMap = [ordered]@{}
    foreach ($rel in @($managedFiles.ToArray() | Sort-Object)) {
        $abs = Join-RelPath -Base $target -Rel $rel
        $hashMap[$rel] = 'sha256:' + (Get-FileSha256 -Path $abs)
    }
    $sharedHashMap = [ordered]@{}
    foreach ($rel in @($sharedSeedFiles.ToArray() | Sort-Object)) {
        $abs = Join-RelPath -Base $target -Rel $rel
        $sharedHashMap[$rel] = 'sha256:' + (Get-FileSha256 -Path $abs)
    }
    $txId = New-TxId
    $manifest = [pscustomobject][ordered]@{
        schema    = 'codelk-manifest.v1'
        framework = [pscustomobject][ordered]@{
            source   = 'Codelk-VS'
            version  = $fwVersion
            lastTxId = $txId
            hashes   = [pscustomobject]$hashMap
        }
        shared    = [pscustomobject][ordered]@{
            name     = ''
            source   = ''
            version  = ''
            lastTxId = $txId
            hashes   = [pscustomobject]$sharedHashMap
        }
    }
    $manifestJson = ($manifest | ConvertTo-Json -Depth 8) -replace "`r`n", "`n"
    if (-not $manifestJson.EndsWith("`n")) { $manifestJson = $manifestJson + "`n" }
    Write-Text -Path (Join-RelPath -Base $target -Rel '.codelk/manifest.json') -Content $manifestJson

    # ---------------- 8. 首次渲染（取鎖 → apply-settings -LockHeld） ----------------
    $localDir = Join-RelPath -Base $target -Rel '.codelk/local'
    $lockPath = [System.IO.Path]::Combine($localDir, '.sync.lock')
    $lockPayload = [ordered]@{
        pid              = $PID
        processStartTime = (Get-Process -Id $PID).StartTime.ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ss.fffZ')
        operation        = 'seed-project'
        acquiredAt       = (Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ss.fffZ')
    } | ConvertTo-Json -Depth 4
    [System.IO.File]::WriteAllText($lockPath, ($lockPayload -replace "`r`n", "`n"), $script:Utf8NoBom)

    try {
        $applyPath = Join-RelPath -Base $target -Rel '.codelk/bin/apply-settings.ps1'
        $psExe = ''
        try { $psExe = (Get-Process -Id $PID).Path } catch { $psExe = '' }
        if ([string]::IsNullOrEmpty($psExe) -or -not [System.IO.File]::Exists($psExe)) {
            $pwshCmd = Get-Command -Name 'pwsh.exe' -CommandType Application -ErrorAction SilentlyContinue
            if ($null -ne $pwshCmd) { $psExe = $pwshCmd.Source } else { $psExe = 'powershell.exe' }
        }
        & $psExe -NoProfile -File $applyPath -LockHeld
        if ($LASTEXITCODE -ne 0) {
            Stop-Seed ('apply-settings.ps1 首次渲染失敗（exit {0}）。' -f $LASTEXITCODE)
        }
    } finally {
        if ([System.IO.File]::Exists($lockPath)) {
            try { [System.IO.File]::Delete($lockPath) } catch { }
        }
    }

    # ---------------- 8b. 可選：同步 shared ----------------
    $sharedSynced = $false
    if (-not [string]::IsNullOrWhiteSpace($sharedFull)) {
        $syncSharedPath = [System.IO.Path]::Combine($PSScriptRoot, 'sync-shared.ps1')
        if (-not [System.IO.File]::Exists($syncSharedPath)) {
            Stop-Seed ("找不到 sync-shared.ps1：{0}" -f $syncSharedPath)
        }
        & $psExe -NoProfile -File $syncSharedPath -ProjectDir $target -SharedDir $sharedFull
        if ($LASTEXITCODE -ne 0) {
            Stop-Seed ('sync-shared.ps1 同步 shared 失敗（exit {0}）。' -f $LASTEXITCODE)
        }
        $sharedSynced = $true
    }

    # ---------------- 9. 啟動器捷徑（start-*.lnk） ----------------
    $shortcutCount = 0
    if (-not $NoShortcuts) {
        $shortcutScript = Join-RelPath -Base $target -Rel '.codelk/bin/new-launcher-shortcuts.ps1'
        if (-not [System.IO.File]::Exists($shortcutScript)) {
            Write-Host 'WARNING: 找不到 .codelk/bin/new-launcher-shortcuts.ps1，略過捷徑生成。' -ForegroundColor Yellow
        } else {
            & $psExe -NoProfile -File $shortcutScript -Quiet
            if ($LASTEXITCODE -ne 0) {
                Write-Host ('WARNING: 捷徑生成失敗（exit {0}）；可稍後手動執行 .codelk/bin/new-launcher-shortcuts.ps1。' -f $LASTEXITCODE) -ForegroundColor Yellow
            } else {
                $shortcutCount = 5
            }
        }
    }

    Write-Output ('Target     : {0}' -f $target)
    Write-Output ('Framework  : {0} (v{1})' -f $FrameworkDir, $fwVersion)
    Write-Output ('Templates  : {0}' -f $copiedTemplates)
    Write-Output ('Managed    : {0} file(s)' -f $managedFiles.Count)
    Write-Output ('Manifest   : .codelk/manifest.json ({0})' -f $txId)
    Write-Output 'Render     : OK'
    if ($sharedSynced) {
        Write-Output ('Shared     : synced ({0})' -f $sharedFull)
    }
    if ($NoShortcuts) {
        Write-Output 'Shortcuts  : skipped'
    } else {
        Write-Output ('Shortcuts  : {0} file(s)' -f $shortcutCount)
    }
} catch {
    $script:ExitCode = 1
    [Console]::Error.WriteLine('ERROR: ' + $_.Exception.Message)
}

exit $script:ExitCode
