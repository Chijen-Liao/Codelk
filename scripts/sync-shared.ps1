#Requires -Version 5.1
<#
.SYNOPSIS
  Codelk 通道 2：共用資產同步器（shared → project）。
.DESCRIPTION
  從 shared 倉庫同步共用治理資產至目標專案：
    - 受管範圍（檔案級白名單）：.codelk/rules/**、.codelk/roles/**、.codelk/skills/**、.codelk/agents/**、.codelk/commands/**、.codelk/settings/mcp.json
      （自動排除 .gitkeep；不觸碰 shared 自身的 CLAUDE.md、VERSION、role.json、LICENSE、CHANGELOG.md、.gitattributes）
    - 不干擾專案自有資產：僅比對「上游清單 ∪ manifest.shared.hashes」，不掃描名單外的檔案
    - 與通道 1 相同：取鎖、活躍會話檢查、無變更短路、全量衝突預檢、備份滾動（保留 5 次）、原子替換
    - 更新 manifest.json 的 shared 區塊（保留 framework 與其他欄位）
    - SYNCED 後於釋放鎖前以 -LockHeld 呼叫 .codelk/bin/apply-settings.ps1 刷新 AGENTS.md 索引與三工具設定
.PARAMETER ProjectDir
  目標專案目錄（必填）。
.PARAMETER SharedDir
  上游 shared 倉庫根目錄（必填）。
.PARAMETER SourceName
  寫入 manifest.shared.name 的名稱；未指定時取 role.json 的 name（非通用名稱時），否則取來源資料夾名。
.PARAMETER Force
  精準覆寫指定相對路徑的衝突（可多個）。
.PARAMETER ForceAll
  覆寫全部衝突。
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string]$ProjectDir,

    [Parameter(Mandatory = $true)]
    [string]$SharedDir,

    [string]$SourceName = '',

    [string[]]$Force = @(),

    [switch]$ForceAll
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$script:Utf8NoBom = [System.Text.UTF8Encoding]::new($false)
$script:ExitCode = 0
$script:Root = ''
$script:LockPath = ''
$script:AcquiredLock = $false

. ([System.IO.Path]::Combine([System.IO.Path]::Combine([System.IO.Path]::Combine($PSScriptRoot, '..'), '.codelk'), 'bin', 'codelk-common.ps1'))

function Stop-Sync {
    param([string]$Message)
    throw $Message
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

function Get-AllFilesRelative {
    param([string]$RootPath)
    $result = New-Object System.Collections.ArrayList
    if (-not [System.IO.Directory]::Exists($RootPath)) { return @() }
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

function Get-UpstreamSharedFiles {
    param([string]$SharedRoot)
    $map = New-Object 'System.Collections.Generic.Dictionary[string,string]' ([System.StringComparer]::OrdinalIgnoreCase)
    $subDirs = @('.codelk/rules', '.codelk/roles', '.codelk/skills', '.codelk/agents', '.codelk/commands')
    foreach ($sd in $subDirs) {
        $absDir = Join-RelPath -Base $SharedRoot -Rel $sd
        if (-not [System.IO.Directory]::Exists($absDir)) { continue }
        foreach ($rel in @(Get-AllFilesRelative -RootPath $absDir)) {
            $name = [System.IO.Path]::GetFileName($rel)
            if ($name -ieq '.gitkeep') { continue }
            $fullRel = $sd + '/' + $rel
            $map[$fullRel] = Join-RelPath -Base $absDir -Rel $rel
        }
    }
    $mcpAbs = Join-RelPath -Base $SharedRoot -Rel '.codelk/settings/mcp.json'
    if ([System.IO.File]::Exists($mcpAbs)) {
        $map['.codelk/settings/mcp.json'] = $mcpAbs
    }
    return $map
}

try {
    # ---------------- 1. 上游與目標驗證 ----------------
    $SharedDir = [System.IO.Path]::GetFullPath($SharedDir)
    $shRolePath = [System.IO.Path]::Combine($SharedDir, 'role.json')
    if (-not [System.IO.File]::Exists($shRolePath)) { Stop-Sync ("找不到上游 role.json：{0}" -f $shRolePath) }
    $shRoleDoc = $null
    try { $shRoleDoc = (Read-Text -Path $shRolePath) | ConvertFrom-Json } catch { Stop-Sync '上游 role.json 無法解析。' }
    $shRole = [string](Get-Prop -Object $shRoleDoc -Name 'role')
    if ($shRole -ne 'shared') {
        Stop-Sync ("上游必須是 shared 倉庫（role = shared）；目前為 '{0}'。" -f $shRole)
    }
    $shVersion = ''
    $shVersionPath = [System.IO.Path]::Combine($SharedDir, 'VERSION')
    if ([System.IO.File]::Exists($shVersionPath)) { $shVersion = (Read-Text -Path $shVersionPath).Trim() }
    if ([string]::IsNullOrWhiteSpace($shVersion)) { Stop-Sync '上游缺少 VERSION。' }

    $shName = ''
    if (-not [string]::IsNullOrWhiteSpace($SourceName)) {
        $shName = $SourceName.Trim()
    } else {
        $roleName = [string](Get-Prop -Object $shRoleDoc -Name 'name')
        if (-not [string]::IsNullOrWhiteSpace($roleName) -and $roleName -ne 'Codelk') {
            $shName = $roleName
        } else {
            $shName = [System.IO.Path]::GetFileName($SharedDir.TrimEnd('\', '/'))
        }
    }

    $ProjectDir = [System.IO.Path]::GetFullPath($ProjectDir)
    $projRolePath = [System.IO.Path]::Combine($ProjectDir, 'role.json')
    if (-not [System.IO.File]::Exists($projRolePath)) { Stop-Sync ("找不到目標 role.json：{0}" -f $projRolePath) }
    $projRoleDoc = $null
    try { $projRoleDoc = (Read-Text -Path $projRolePath) | ConvertFrom-Json } catch { Stop-Sync '目標 role.json 無法解析。' }
    $projRole = [string](Get-Prop -Object $projRoleDoc -Name 'role')
    if ($projRole -eq 'template') { Stop-Sync '目標為母版（role = template），拒絕同步。' }
    if ($projRole -ne 'project') {
        Stop-Sync ("目標必須是 project 倉庫；目前為 '{0}'。" -f $projRole)
    }
    if ($ProjectDir.TrimEnd('\', '/') -ieq $SharedDir.TrimEnd('\', '/')) {
        Stop-Sync '目標目錄不可與上游 shared 倉庫相同。'
    }

    $manifestPath = Join-RelPath -Base $ProjectDir -Rel '.codelk/manifest.json'
    if (-not [System.IO.File]::Exists($manifestPath)) {
        Stop-Sync '找不到目標 .codelk/manifest.json；請先執行 seed-project.ps1 初始化專案。'
    }
    $manifest = $null
    try { $manifest = (Read-Text -Path $manifestPath) | ConvertFrom-Json } catch { Stop-Sync '目標 manifest.json 無法解析。' }
    $sharedBlock = Get-Prop -Object $manifest -Name 'shared'
    if ($null -eq $sharedBlock) { $sharedBlock = [pscustomobject]@{} }
    $oldVersion = [string](Get-Prop -Object $sharedBlock -Name 'version')
    $oldName = [string](Get-Prop -Object $sharedBlock -Name 'name')
    $manifestHashes = [ordered]@{}
    $oldHashesProp = Get-Prop -Object $sharedBlock -Name 'hashes'
    if ($null -ne $oldHashesProp) {
        foreach ($p in $oldHashesProp.PSObject.Properties) {
            $manifestHashes[(ConvertTo-NormPath $p.Name)] = [string]$p.Value
        }
    }

    # ---------------- 2. 取鎖與會話檢查 ----------------
    $script:Root = $ProjectDir
    $localDir = Join-RelPath -Base $ProjectDir -Rel '.codelk/local'
    $script:LockPath = [System.IO.Path]::Combine($localDir, '.sync.lock')
    Enter-CodelkLock -Path $script:LockPath -Operation 'sync-shared'

    $statePath = Join-RelPath -Base $ProjectDir -Rel '.codelk/local/render-state.json'
    if ([System.IO.File]::Exists($statePath)) {
        $state = $null
        try { $state = (Read-Text -Path $statePath) | ConvertFrom-Json } catch { $state = $null }
        $sessions = Get-Prop -Object $state -Name 'activeSessions'
        if ($null -ne $sessions) {
            $live = @()
            foreach ($s in @($sessions)) {
                $spid = Get-Prop -Object $s -Name 'pid'
                $sstart = Get-IsoString -Value (Get-Prop -Object $s -Name 'processStartTime')
                if (Test-ProcessAlive -ProcessId $spid -StartIso $sstart) {
                    $live += ('{0} (pid {1})' -f [string](Get-Prop -Object $s -Name 'tool'), $spid)
                }
            }
            if ($live.Count -gt 0) {
                Stop-Sync ('專案仍有活躍會話：{0}；請先結束後再執行。' -f ($live -join ', '))
            }
        }
    }

    # ---------------- 3. 上游受管清單與無變更短路 ----------------
    $upstreamFiles = Get-UpstreamSharedFiles -SharedRoot $SharedDir
    $upstream = [ordered]@{}
    foreach ($rel in @($upstreamFiles.Keys | Sort-Object)) {
        $upstream[$rel] = 'sha256:' + (Get-FileSha256 -Path $upstreamFiles[$rel])
    }

    $allKeys = New-Object System.Collections.ArrayList
    foreach ($k in @($upstream.Keys) + @($manifestHashes.Keys)) {
        if (-not $allKeys.Contains($k)) { [void]$allKeys.Add($k) }
    }
    $allKeys = @($allKeys.ToArray() | Sort-Object)

    $disk = [ordered]@{}
    foreach ($rel in $allKeys) {
        $abs = Join-RelPath -Base $ProjectDir -Rel $rel
        if ([System.IO.File]::Exists($abs)) { $disk[$rel] = 'sha256:' + (Get-FileSha256 -Path $abs) }
    }

    $isUpToDate = ($oldVersion -eq $shVersion) -and ($oldName -eq $shName)
    if ($isUpToDate) {
        foreach ($rel in $allKeys) {
            $up = ''
            if ($upstream.Contains($rel)) { $up = [string]$upstream[$rel] }
            $man = ''
            if ($manifestHashes.Contains($rel)) { $man = [string]$manifestHashes[$rel] }
            $dk = ''
            if ($disk.Contains($rel)) { $dk = [string]$disk[$rel] }
            if ($up -eq '' -or $man -eq '' -or $dk -eq '' -or $up -ne $man -or $dk -ne $man) {
                $isUpToDate = $false
                break
            }
        }
    }
    if ($isUpToDate) {
        Write-Output 'Mode      : UP-TO-DATE'
        Write-Output ('Shared    : {0} (v{1})' -f $SharedDir, $shVersion)
        Write-Output ('Project   : {0}' -f $ProjectDir)
        Write-Output ('Managed   : {0} file(s), no changes' -f $upstream.Count)
        exit 0
    }

    # ---------------- 4. 全量衝突預檢（僅比對上游 ∪ manifest，不掃專案自有檔） ----------------
    $forceSet = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($f in $Force) {
        $n = ConvertTo-NormPath $f
        if ($n -eq '*' -or $n -ieq 'all') { $ForceAll = $true }
        [void]$forceSet.Add($n)
    }

    $conflicts = New-Object System.Collections.ArrayList
    $actions = New-Object System.Collections.ArrayList
    foreach ($rel in $allKeys) {
        $hasUp = $upstream.Contains($rel)
        $hasMan = $manifestHashes.Contains($rel)
        $hasDisk = $disk.Contains($rel)
        $up = ''; $man = ''; $dk = ''
        if ($hasUp) { $up = [string]$upstream[$rel] }
        if ($hasMan) { $man = [string]$manifestHashes[$rel] }
        if ($hasDisk) { $dk = [string]$disk[$rel] }

        if ($hasUp -and $hasMan) {
            if (-not $hasDisk) {
                [void]$conflicts.Add([pscustomobject]@{ Path = $rel; Kind = 'Local Deleted'; Detail = '受管檔在本地已被刪除，但上游仍有此檔' })
                [void]$actions.Add([pscustomobject]@{ Path = $rel; Action = 'write' })
                continue
            }
            if ($dk -ne $man) {
                [void]$conflicts.Add([pscustomobject]@{ Path = $rel; Kind = 'Local Modified'; Detail = '磁碟現況 Hash 與 manifest 紀錄不符' })
                if ($up -ne $dk) { [void]$actions.Add([pscustomobject]@{ Path = $rel; Action = 'write' }) }
                continue
            }
            if ($up -ne $man) {
                [void]$actions.Add([pscustomobject]@{ Path = $rel; Action = 'write' })
            }
        } elseif ($hasUp -and -not $hasMan) {
            if ($hasDisk -and $dk -ne $up) {
                [void]$conflicts.Add([pscustomobject]@{ Path = $rel; Kind = 'Untracked Collision'; Detail = '上游新增檔案，但本地已存在未被 manifest 追蹤且內容不同的同名檔' })
            }
            [void]$actions.Add([pscustomobject]@{ Path = $rel; Action = 'write' })
        } elseif (-not $hasUp -and $hasMan) {
            if ($hasDisk) {
                if ($dk -ne $man) {
                    [void]$conflicts.Add([pscustomobject]@{ Path = $rel; Kind = 'Upstream Removed + Local Modified'; Detail = '上游已移除，但本地檔案曾被修改' })
                }
                [void]$actions.Add([pscustomobject]@{ Path = $rel; Action = 'delete' })
            }
        }
    }

    $blocking = @($conflicts | Where-Object {
        $c = $_
        return (-not ($ForceAll -or $forceSet.Contains($c.Path)))
    })

    if ($blocking.Count -gt 0) {
        foreach ($c in $conflicts) {
            $tag = 'CONFLICT'
            if ($ForceAll -or $forceSet.Contains($c.Path)) { $tag = 'OVERRIDE' }
            Write-Output ('{0,-9} {1} [{2}] {3}' -f $tag, $c.Path, $c.Kind, $c.Detail)
        }
        Stop-Sync ('同步中止：{0} 項衝突未覆寫（可用 -Force <relPath> 或 -ForceAll）。磁碟未變更。' -f $blocking.Count)
    }

    $diskActions = @($actions | Where-Object { $_.Action -eq 'write' -or $_.Action -eq 'delete' })
    $manifestChanged = ($oldVersion -ne $shVersion) -or ($oldName -ne $shName) -or ($diskActions.Count -gt 0)
    if (-not $manifestChanged) {
        Write-Output 'Mode      : UP-TO-DATE'
        Write-Output ('Shared    : {0} (v{1})' -f $SharedDir, $shVersion)
        Write-Output ('Project   : {0}' -f $ProjectDir)
        Write-Output ('Managed   : {0} file(s), no changes' -f $upstream.Count)
        exit 0
    }

    # ---------------- 5. 備份、原子替換、提交 manifest ----------------
    $txId = New-TxId
    $backupRoot = Join-RelPath -Base $ProjectDir -Rel '.codelk/local/backup'
    $backupDir = [System.IO.Path]::Combine($backupRoot, $txId)
    $backedUp = 0
    if ($diskActions.Count -gt 0) {
        if (-not [System.IO.Directory]::Exists($backupDir)) { [void][System.IO.Directory]::CreateDirectory($backupDir) }
        foreach ($a in $diskActions) {
            $abs = Join-RelPath -Base $ProjectDir -Rel $a.Path
            if ([System.IO.File]::Exists($abs)) {
                $dst = Join-RelPath -Base $backupDir -Rel $a.Path
                $dstParent = [System.IO.Path]::GetDirectoryName($dst)
                if (-not [System.IO.Directory]::Exists($dstParent)) { [void][System.IO.Directory]::CreateDirectory($dstParent) }
                [System.IO.File]::Copy($abs, $dst, $true)
                $backedUp++
            }
        }
    }

    $written = 0
    $deleted = 0
    foreach ($a in $diskActions) {
        $abs = Join-RelPath -Base $ProjectDir -Rel $a.Path
        if ($a.Action -eq 'write') {
            $srcAbs = $upstreamFiles[$a.Path]
            $bytes = [System.IO.File]::ReadAllBytes($srcAbs)
            $tmp = $abs + '.codelk.tmp'
            $tmpParent = [System.IO.Path]::GetDirectoryName($tmp)
            if (-not [System.IO.Directory]::Exists($tmpParent)) { [void][System.IO.Directory]::CreateDirectory($tmpParent) }
            [System.IO.File]::WriteAllBytes($tmp, $bytes)
            $tmpHash = 'sha256:' + (Get-FileSha256 -Path $tmp)
            if ($tmpHash -ne [string]$upstream[$a.Path]) {
                [System.IO.File]::Delete($tmp)
                Stop-Sync ('暫存檔雜湊驗證失敗：{0}' -f $a.Path)
            }
            if ([System.IO.File]::Exists($abs)) {
                $bak = $abs + '.replace'
                [System.IO.File]::Replace($tmp, $abs, $bak)
                if ([System.IO.File]::Exists($bak)) { [System.IO.File]::Delete($bak) }
            } else {
                [System.IO.File]::Move($tmp, $abs)
            }
            $written++
        } else {
            if ([System.IO.File]::Exists($abs)) {
                [System.IO.File]::Delete($abs)
                $deleted++
            }
        }
    }

    $newHashes = [ordered]@{}
    foreach ($rel in @($upstream.Keys | Sort-Object)) { $newHashes[$rel] = [string]$upstream[$rel] }
    $newShared = [pscustomobject][ordered]@{
        name     = $shName
        source   = ($SharedDir -replace '\\', '/')
        version  = $shVersion
        lastTxId = $txId
        hashes   = [pscustomobject]$newHashes
    }
    Set-Prop -Object $manifest -Name 'shared' -Value $newShared
    if ($null -eq (Get-Prop -Object $manifest -Name 'schema')) {
        Set-Prop -Object $manifest -Name 'schema' -Value 'codelk-manifest.v1'
    }
    $manifestJson = ($manifest | ConvertTo-Json -Depth 8) -replace "`r`n", "`n"
    if (-not $manifestJson.EndsWith("`n")) { $manifestJson = $manifestJson + "`n" }
    Write-TextAtomic -Path $manifestPath -Content $manifestJson

    # 備份滾動清理：保留最近 5 次交易目錄
    if ([System.IO.Directory]::Exists($backupRoot)) {
        $dirs = @([System.IO.Directory]::GetDirectories($backupRoot))
        $sorted = @($dirs | Sort-Object -Property { (Get-Item -LiteralPath $_).LastWriteTimeUtc } -Descending)
        for ($i = 5; $i -lt $sorted.Count; $i++) {
            try { [System.IO.Directory]::Delete($sorted[$i], $true) } catch { }
        }
    }

    # ---------------- 6. 聯動渲染（持鎖呼叫 apply-settings -LockHeld） ----------------
    $renderStatus = 'OK'
    $applyPath = Join-RelPath -Base $ProjectDir -Rel '.codelk/bin/apply-settings.ps1'
    if ([System.IO.File]::Exists($applyPath)) {
        $psExe = ''
        try { $psExe = (Get-Process -Id $PID).Path } catch { $psExe = '' }
        if ([string]::IsNullOrEmpty($psExe) -or -not [System.IO.File]::Exists($psExe)) {
            $pwshCmd = Get-Command -Name 'pwsh.exe' -CommandType Application -ErrorAction SilentlyContinue
            if ($null -ne $pwshCmd) { $psExe = $pwshCmd.Source } else { $psExe = 'powershell.exe' }
        }
        & $psExe -NoProfile -File $applyPath -LockHeld
        if ($LASTEXITCODE -ne 0) {
            $renderStatus = ('FAILED (exit {0})' -f $LASTEXITCODE)
            [Console]::Error.WriteLine('WARNING: 資產與 manifest 已提交，但 apply-settings.ps1 渲染失敗；可稍後手動重跑 apply-settings.ps1 補齊。')
            $script:ExitCode = 1
        }
    } else {
        $renderStatus = 'SKIPPED (apply-settings.ps1 not found)'
    }

    Write-Output 'Mode      : SYNCED'
    Write-Output ('Shared    : {0} (v{1}, name={2})' -f $SharedDir, $shVersion, $shName)
    Write-Output ('Project   : {0}' -f $ProjectDir)
    Write-Output ('TxId      : {0}' -f $txId)
    Write-Output ('Written   : {0}, Deleted : {1}, BackedUp : {2}' -f $written, $deleted, $backedUp)
    Write-Output ('Managed   : {0} file(s)' -f $upstream.Count)
    Write-Output ('Render    : {0}' -f $renderStatus)
    if ($conflicts.Count -gt 0) {
        Write-Output ('Overridden: {0} conflict(s)' -f $conflicts.Count)
    }
} catch {
    $script:ExitCode = 1
    [Console]::Error.WriteLine('ERROR: ' + $_.Exception.Message)
} finally {
    Exit-CodelkLock
}

exit $script:ExitCode
