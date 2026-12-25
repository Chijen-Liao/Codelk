#Requires -Version 5.1
<#
.SYNOPSIS
  Codelk 通道 1：基礎設施同步器（framework → project）。
.DESCRIPTION
  從 framework 倉庫同步受管機制檔（start-*.ps1 與 .codelk/bin/*.ps1）至目標專案：
    1. 驗證上游 role = framework、目標 role = project（或 shared），讀取目標 manifest.json
    2. 取目標 .codelk/local/.sync.lock；有存活 activeSessions 即拒絕
    3. 無變更短路：版本與全部受管檔 Hash（磁碟 == manifest == 上游）相同 → UP-TO-DATE
    4. 全量衝突預檢（本地修改／未追蹤同名／本地刪除／上游刪除且本地修改）；
       有衝突且未以 -Force／-ForceAll 指定覆寫 → 列出全部衝突並中止，磁碟不動
    5. 備份至 .codelk/local/backup/<txId>/（保留最近 5 次）、逐檔 .codelk.tmp 原子替換、
       原子更新 manifest.json 的 framework 區塊
.PARAMETER ProjectDir
  目標專案目錄（必填）。
.PARAMETER FrameworkDir
  上游 framework 倉庫根目錄；預設為本腳本所在目錄往上兩層（scripts/ 的父目錄）。
.PARAMETER Force
  精準覆寫指定相對路徑的衝突（可多個，如 -Force start-codex.ps1,.codelk/bin/apply-settings.ps1）。
.PARAMETER ForceAll
  覆寫全部衝突。
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string]$ProjectDir,

    [string]$FrameworkDir = '',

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

function Get-UpstreamManagedFiles {
    param([string]$FwDir)
    $map = New-Object 'System.Collections.Generic.Dictionary[string,string]' ([System.StringComparer]::OrdinalIgnoreCase)
    $tplDir = [System.IO.Path]::Combine($FwDir, 'templates')
    if ([System.IO.Directory]::Exists($tplDir)) {
        foreach ($f in [System.IO.Directory]::GetFiles($tplDir)) {
            $name = [System.IO.Path]::GetFileName($f)
            if ($name -like 'start-*.ps1.example') {
                $dest = $name.Substring(0, $name.Length - 8)
                $map[$dest] = $f
            }
        }
    }
    $binDir = [System.IO.Path]::Combine([System.IO.Path]::Combine($FwDir, '.codelk'), 'bin')
    if ([System.IO.Directory]::Exists($binDir)) {
        foreach ($f in [System.IO.Directory]::GetFiles($binDir)) {
            $name = [System.IO.Path]::GetFileName($f)
            if ($name.EndsWith('.ps1', [System.StringComparison]::OrdinalIgnoreCase)) {
                $map['.codelk/bin/' + $name] = $f
            }
        }
    }
    return $map
}

try {
    # ---------------- 1. 上游與目標驗證 ----------------
    if ([string]::IsNullOrWhiteSpace($FrameworkDir)) {
        $FrameworkDir = Split-Path -Parent $PSScriptRoot
    }
    $FrameworkDir = [System.IO.Path]::GetFullPath($FrameworkDir)
    $fwRolePath = [System.IO.Path]::Combine($FrameworkDir, 'role.json')
    if (-not [System.IO.File]::Exists($fwRolePath)) { Stop-Sync ("找不到上游 role.json：{0}" -f $fwRolePath) }
    $fwRoleDoc = $null
    try { $fwRoleDoc = (Read-Text -Path $fwRolePath) | ConvertFrom-Json } catch { Stop-Sync '上游 role.json 無法解析。' }
    if ([string](Get-Prop -Object $fwRoleDoc -Name 'role') -ne 'framework') {
        Stop-Sync ("上游必須是 framework 倉庫（role = framework）；目前為 '{0}'。" -f [string](Get-Prop -Object $fwRoleDoc -Name 'role'))
    }
    $fwVersion = ''
    $fwVersionPath = [System.IO.Path]::Combine($FrameworkDir, 'VERSION')
    if ([System.IO.File]::Exists($fwVersionPath)) { $fwVersion = (Read-Text -Path $fwVersionPath).Trim() }
    if ([string]::IsNullOrWhiteSpace($fwVersion)) { Stop-Sync '上游缺少 VERSION。' }

    $ProjectDir = [System.IO.Path]::GetFullPath($ProjectDir)
    $projRolePath = [System.IO.Path]::Combine($ProjectDir, 'role.json')
    if (-not [System.IO.File]::Exists($projRolePath)) { Stop-Sync ("找不到目標 role.json：{0}" -f $projRolePath) }
    $projRoleDoc = $null
    try { $projRoleDoc = (Read-Text -Path $projRolePath) | ConvertFrom-Json } catch { Stop-Sync '目標 role.json 無法解析。' }
    $projRole = [string](Get-Prop -Object $projRoleDoc -Name 'role')
    if ($projRole -eq 'template') { Stop-Sync '目標為母版（role = template），拒絕同步。' }
    if ($projRole -ne 'project' -and $projRole -ne 'shared') {
        Stop-Sync ("目標必須是 project（或 shared）倉庫；目前為 '{0}'。" -f $projRole)
    }
    if ($ProjectDir.TrimEnd('\', '/') -ieq $FrameworkDir.TrimEnd('\', '/')) {
        Stop-Sync '目標目錄不可與上游 framework 倉庫相同。'
    }

    $manifestPath = Join-RelPath -Base $ProjectDir -Rel '.codelk/manifest.json'
    if (-not [System.IO.File]::Exists($manifestPath)) {
        Stop-Sync '找不到目標 .codelk/manifest.json；請先執行 seed-project.ps1 初始化專案。'
    }
    $manifest = $null
    try { $manifest = (Read-Text -Path $manifestPath) | ConvertFrom-Json } catch { Stop-Sync '目標 manifest.json 無法解析。' }
    $fwBlock = Get-Prop -Object $manifest -Name 'framework'
    if ($null -eq $fwBlock) { Stop-Sync '目標 manifest.json 缺少 framework 區塊。' }
    $oldVersion = [string](Get-Prop -Object $fwBlock -Name 'version')
    $manifestHashes = [ordered]@{}
    $oldHashesProp = Get-Prop -Object $fwBlock -Name 'hashes'
    if ($null -ne $oldHashesProp) {
        foreach ($p in $oldHashesProp.PSObject.Properties) {
            $manifestHashes[(ConvertTo-NormPath $p.Name)] = [string]$p.Value
        }
    }

    # ---------------- 2. 取鎖與會話檢查 ----------------
    $script:Root = $ProjectDir
    $localDir = Join-RelPath -Base $ProjectDir -Rel '.codelk/local'
    $script:LockPath = [System.IO.Path]::Combine($localDir, '.sync.lock')
    Enter-CodelkLock -Path $script:LockPath -Operation 'sync-framework'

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
    $upstreamFiles = Get-UpstreamManagedFiles -FwDir $FrameworkDir
    $upstream = [ordered]@{}
    foreach ($rel in @($upstreamFiles.Keys | Sort-Object)) {
        $abs = $upstreamFiles[$rel]
        $upstream[$rel] = 'sha256:' + (Get-FileSha256 -Path $abs)
    }
    if ($upstream.Count -eq 0) { Stop-Sync '上游找不到任何受管檔案（start-*.ps1 或 .codelk/bin/*.ps1）。' }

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

    $isUpToDate = ($oldVersion -eq $fwVersion)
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
        Write-Output ('Framework : {0} (v{1})' -f $FrameworkDir, $fwVersion)
        Write-Output ('Project   : {0}' -f $ProjectDir)
        Write-Output ('Managed   : {0} file(s), no changes' -f $upstream.Count)
        exit 0
    }

    # ---------------- 4. 全量衝突預檢 ----------------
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
        $overridden = ($ForceAll -or $forceSet.Contains($c.Path))
        return (-not $overridden)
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
    $manifestChanged = ($oldVersion -ne $fwVersion) -or ($diskActions.Count -gt 0)
    if (-not $manifestChanged) {
        # 版本與 Hash 都一致但舊版流程走到此處：視為無變更
        Write-Output 'Mode      : UP-TO-DATE'
        Write-Output ('Framework : {0} (v{1})' -f $FrameworkDir, $fwVersion)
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

    # manifest 更新（保留 shared 與其他欄位）
    $newHashes = [ordered]@{}
    foreach ($rel in @($upstream.Keys | Sort-Object)) { $newHashes[$rel] = [string]$upstream[$rel] }
    $newFw = [pscustomobject][ordered]@{
        source   = 'Codelk-VS'
        version  = $fwVersion
        lastTxId = $txId
        hashes   = [pscustomobject]$newHashes
    }
    Set-Prop -Object $manifest -Name 'framework' -Value $newFw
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

    Write-Output 'Mode      : SYNCED'
    Write-Output ('Framework : {0} (v{1})' -f $FrameworkDir, $fwVersion)
    Write-Output ('Project   : {0}' -f $ProjectDir)
    Write-Output ('TxId      : {0}' -f $txId)
    Write-Output ('Written   : {0}, Deleted : {1}, BackedUp : {2}' -f $written, $deleted, $backedUp)
    Write-Output ('Managed   : {0} file(s)' -f $upstream.Count)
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
