#Requires -Version 5.1
<#
.SYNOPSIS
  Codelk 母版派生引擎（template-only）。
.DESCRIPTION
  依 role.json 的 profile 派生 framework / shared / project 三個獨立倉庫骨架：
    - 母版防護：來源 role.json 的 role 必須為 template
    - 篩選：excludes 優先於 owns；目錄級規則包含底下所有檔案（含 .gitkeep）
    - Hoist：templates/<role>/ 與 docs/<role>/ 剝離為 templates/ 與 docs/
    - rootMaps：指定來源檔 direct-copy 至目標根，並將目標路徑併入派生 owns
    - 身份坍縮：role 改寫為目標角色，移除 profiles 與 rootMaps
    - 覆蓋保護：預設輸出 dist/<role>（可用 -OutDir），非空目標需 -Force 才清空重建
    - 派生後驗證：無 export-role.ps1、role.json 無 profiles/rootMaps、無檔案命中 excludes
  本腳本不執行 git init，不介入版本控制。
.PARAMETER Role
  目標 profile：framework、shared 或 project。
.PARAMETER OutDir
  輸出目錄；預設為母版根目錄下的 dist/<role>。相對路徑以母版根為基準。
.PARAMETER Force
  目標目錄已存在且非空時，清空後重建。
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string]$Role,

    [string]$OutDir = '',

    [switch]$Force
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$script:Utf8NoBom = [System.Text.UTF8Encoding]::new($false)

function Stop-Export {
    param([string]$Message)
    [Console]::Error.WriteLine('ERROR: ' + $Message)
    exit 1
}

function Read-TextFile {
    param([string]$Path)
    return [System.IO.File]::ReadAllText($Path, $script:Utf8NoBom)
}

function Write-TextFile {
    param(
        [string]$Path,
        [string]$Content
    )
    $parent = [System.IO.Path]::GetDirectoryName($Path)
    if (-not [string]::IsNullOrEmpty($parent) -and -not [System.IO.Directory]::Exists($parent)) {
        [void][System.IO.Directory]::CreateDirectory($parent)
    }
    [System.IO.File]::WriteAllText($Path, $Content, $script:Utf8NoBom)
}

function ConvertTo-NormPath {
    param([string]$Path)
    $p = $Path -replace '\\', '/'
    while ($p.StartsWith('./')) {
        $p = $p.Substring(2)
    }
    return $p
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

function Join-RelPath {
    param(
        [string]$Base,
        [string]$Rel
    )
    $cur = $Base
    foreach ($part in ($Rel -split '/')) {
        if ($part.Length -gt 0) {
            $cur = [System.IO.Path]::Combine($cur, $part)
        }
    }
    return $cur
}

function Test-PathRule {
    param(
        [string]$Path,
        [string]$Pattern
    )
    $p = ConvertTo-NormPath $Pattern
    if ($p.EndsWith('/**')) {
        $prefix = $p.Substring(0, $p.Length - 2)
        return $Path.StartsWith($prefix, [System.StringComparison]::OrdinalIgnoreCase)
    }
    if ($p.EndsWith('/')) {
        return $Path.StartsWith($p, [System.StringComparison]::OrdinalIgnoreCase)
    }
    if ($p.IndexOfAny([char[]]@('*', '?')) -ge 0) {
        return ($Path -like $p)
    }
    return ($Path -ieq $p)
}

function Test-AnyRule {
    param(
        [string]$Path,
        [string[]]$Rules
    )
    foreach ($r in $Rules) {
        if (Test-PathRule -Path $Path -Pattern $r) {
            return $true
        }
    }
    return $false
}

function Get-RewrittenPattern {
    param(
        [string]$Pattern,
        [string]$RoleName
    )
    $p = ConvertTo-NormPath $Pattern
    $t = 'templates/' + $RoleName + '/'
    $d = 'docs/' + $RoleName + '/'
    if ($p.StartsWith($t, [System.StringComparison]::OrdinalIgnoreCase)) {
        return 'templates/' + $p.Substring($t.Length)
    }
    if ($p.StartsWith($d, [System.StringComparison]::OrdinalIgnoreCase)) {
        return 'docs/' + $p.Substring($d.Length)
    }
    return $p
}

function Get-HoistedPath {
    param(
        [string]$RelPath,
        [string]$RoleName
    )
    $t = 'templates/' + $RoleName + '/'
    $d = 'docs/' + $RoleName + '/'
    if ($RelPath.StartsWith($t, [System.StringComparison]::OrdinalIgnoreCase)) {
        return 'templates/' + $RelPath.Substring($t.Length)
    }
    if ($RelPath.StartsWith($d, [System.StringComparison]::OrdinalIgnoreCase)) {
        return 'docs/' + $RelPath.Substring($d.Length)
    }
    return $RelPath
}

function Get-SourceFiles {
    param([string]$RootPath)
    $gitCmd = Get-Command -Name 'git.exe' -CommandType Application -ErrorAction SilentlyContinue
    if ($null -ne $gitCmd) {
        $gitOut = & git -C $RootPath -c core.quotepath=false ls-files --cached --others --exclude-standard 2>$null
        if ($LASTEXITCODE -eq 0) {
            $list = New-Object System.Collections.ArrayList
            foreach ($line in @($gitOut)) {
                if (-not [string]::IsNullOrWhiteSpace($line)) {
                    $relNorm = ConvertTo-NormPath $line
                    $absCheck = [System.IO.Path]::Combine($RootPath, ($relNorm -replace '/', [System.IO.Path]::DirectorySeparatorChar))
                    # --cached 會列出「已追蹤但工作樹已刪除（未 staged）」的檔案；只取磁碟實際存在者
                    if ([System.IO.File]::Exists($absCheck)) {
                        [void]$list.Add($relNorm)
                    }
                }
            }
            return @($list | Sort-Object)
        }
    }

    # 後備：非 Git 工作樹時以檔案系統掃描（略過執行期與忽略路徑）
    $skipDirs = @('.git', 'dist', '.claude', '.codex', '.gemini', 'node_modules', '.venv', 'venv', '__pycache__', '.idea', '.vscode')
    $result = New-Object System.Collections.ArrayList
    $stack = New-Object System.Collections.Stack
    $stack.Push($RootPath)
    while ($stack.Count -gt 0) {
        $cur = [string]$stack.Pop()
        foreach ($f in [System.IO.Directory]::GetFiles($cur)) {
            $rel = $f.Substring($RootPath.Length).TrimStart([char[]]@('\', '/')) -replace '\\', '/'
            if ($rel -match '^\.codelk/local/') { continue }
            if ($rel -match '^secrets/') { continue }
            if ($rel -match '^(data/raw|data/processed|output)/' -and -not $rel.EndsWith('.gitkeep')) { continue }
            if ($rel -match '(^|/)\.env($|\.)') { continue }
            if ($rel -match '\.local\.') { continue }
            if ($rel -match '\.(bak|tmp|swp)$') { continue }
            [void]$result.Add($rel)
        }
        foreach ($d in [System.IO.Directory]::GetDirectories($cur)) {
            $dn = [System.IO.Path]::GetFileName($d)
            if ($skipDirs -notcontains $dn) {
                $stack.Push($d)
            }
        }
    }
    return @($result | Sort-Object)
}

function Get-AllFilesRelative {
    param(
        [string]$BasePath,
        [string]$RootPath
    )
    $result = New-Object System.Collections.ArrayList
    $stack = New-Object System.Collections.Stack
    $stack.Push($BasePath)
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
    return @($result | Sort-Object)
}

# ---------------------------------------------------------------------------
# 1. 讀取 role.json 並套用母版防護
# ---------------------------------------------------------------------------
$root = Split-Path -Parent $PSScriptRoot
$rootFull = [System.IO.Path]::GetFullPath($root)
$roleJsonPath = [System.IO.Path]::Combine($rootFull, 'role.json')
if (-not [System.IO.File]::Exists($roleJsonPath)) {
    Stop-Export ("找不到 role.json：{0}" -f $roleJsonPath)
}

$doc = (Read-TextFile -Path $roleJsonPath) | ConvertFrom-Json
$srcRole = [string]$doc.role
if ($srcRole -ne 'template') {
    Stop-Export ("母版防護：role.json 的 role 必須為 template（目前為 '{0}'），拒絕派生。" -f $srcRole)
}

$profileProp = $doc.profiles.PSObject.Properties[$Role]
if ($null -eq $profileProp) {
    $available = @($doc.profiles.PSObject.Properties | ForEach-Object { $_.Name }) -join ', '
    Stop-Export ("role.json 中找不到 profile '{0}'（可用：{1}）" -f $Role, $available)
}
$profile = $profileProp.Value

# ---------------------------------------------------------------------------
# 2. 解析輸出目錄與覆蓋保護
# ---------------------------------------------------------------------------
if ([string]::IsNullOrWhiteSpace($OutDir)) {
    $outPath = [System.IO.Path]::Combine([System.IO.Path]::Combine($rootFull, 'dist'), $Role)
} elseif ([System.IO.Path]::IsPathRooted($OutDir)) {
    $outPath = $OutDir
} else {
    $outPath = [System.IO.Path]::Combine($rootFull, $OutDir)
}
$outPath = [System.IO.Path]::GetFullPath($outPath)

$outWithSep = $outPath.TrimEnd('\', '/') + [System.IO.Path]::DirectorySeparatorChar
$rootWithSep = $rootFull.TrimEnd('\', '/') + [System.IO.Path]::DirectorySeparatorChar
if ($rootWithSep.StartsWith($outWithSep, [System.StringComparison]::OrdinalIgnoreCase)) {
    Stop-Export ("輸出目錄不可為母版根目錄或其上層：{0}" -f $outPath)
}

if ([System.IO.Directory]::Exists($outPath)) {
    $entries = [System.IO.Directory]::GetFileSystemEntries($outPath)
    if ($entries.Length -gt 0) {
        if (-not $Force) {
            Stop-Export ("目標目錄已存在且非空：{0}（如確定清空重建請加 -Force）" -f $outPath)
        }
        try {
            Remove-DirectoryTree -Path $outPath
        } catch {
            Stop-Export ("無法清空輸出目錄：{0}（{1}）；請先關閉佔用該目錄的程式後再試。" -f $outPath, $_.Exception.Message)
        }
    } else {
        [System.IO.Directory]::Delete($outPath, $false)
    }
}
[void][System.IO.Directory]::CreateDirectory($outPath)

# ---------------------------------------------------------------------------
# 3. 收集規則與 rootMaps
# ---------------------------------------------------------------------------
$owns = @($profile.owns | ForEach-Object { [string]$_ })
$excludes = @($profile.excludes | ForEach-Object { [string]$_ })

$allRootMapSources = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
foreach ($prof in $doc.profiles.PSObject.Properties) {
    $rmProp = $prof.Value.PSObject.Properties['rootMaps']
    if ($null -ne $rmProp -and $null -ne $rmProp.Value) {
        foreach ($kv in $rmProp.Value.PSObject.Properties) {
            [void]$allRootMapSources.Add((ConvertTo-NormPath $kv.Name))
        }
    }
}

$currentRootMaps = New-Object 'System.Collections.Specialized.OrderedDictionary' ([System.StringComparer]::OrdinalIgnoreCase)
$myRmProp = $profile.PSObject.Properties['rootMaps']
if ($null -ne $myRmProp -and $null -ne $myRmProp.Value) {
    foreach ($kv in $myRmProp.Value.PSObject.Properties) {
        $currentRootMaps[(ConvertTo-NormPath $kv.Name)] = ConvertTo-NormPath ([string]$kv.Value)
    }
}

# 自描述改寫：hoist 前綴剝離 + rootMaps 目標併入 owns
$newOwns = New-Object System.Collections.ArrayList
foreach ($p in $owns) {
    $rw = Get-RewrittenPattern -Pattern $p -RoleName $Role
    if ($newOwns -notcontains $rw) {
        [void]$newOwns.Add($rw)
    }
}
foreach ($dst in $currentRootMaps.Values) {
    if ($newOwns -notcontains $dst) {
        [void]$newOwns.Add($dst)
    }
}
$newExcludes = New-Object System.Collections.ArrayList
foreach ($p in $excludes) {
    $rw = Get-RewrittenPattern -Pattern $p -RoleName $Role
    if ($newExcludes -notcontains $rw) {
        [void]$newExcludes.Add($rw)
    }
}
# 自描述一致性：rootMaps 落根的目標路徑已併入 owns，須自 excludes 移除（excludes 優先鐵律）
foreach ($dst in $currentRootMaps.Values) {
    $keep = New-Object System.Collections.ArrayList
    foreach ($ex in $newExcludes) {
        if (Test-PathRule -Path $dst -Pattern $ex) { continue }
        if ($ex -ieq $dst) { continue }
        [void]$keep.Add($ex)
    }
    $newExcludes = $keep
}

# ---------------------------------------------------------------------------
# 4. 篩選與映射（excludes 優先 → owns → hoist）
# ---------------------------------------------------------------------------
$sourceFiles = @(Get-SourceFiles -RootPath $rootFull)
$destMap = New-Object 'System.Collections.Generic.Dictionary[string,string]' ([System.StringComparer]::OrdinalIgnoreCase)
$skippedCount = 0

foreach ($rel in $sourceFiles) {
    $norm = ConvertTo-NormPath $rel
    if ($norm -ieq 'role.json') { continue }
    if ($allRootMapSources.Contains($norm)) { continue }

    if (Test-AnyRule -Path $norm -Rules $excludes) {
        $skippedCount++
        continue
    }
    if (-not (Test-AnyRule -Path $norm -Rules $owns)) {
        $skippedCount++
        continue
    }

    $dest = Get-HoistedPath -RelPath $norm -RoleName $Role
    if ($destMap.ContainsKey($dest)) {
        Stop-Export ("目的路徑衝突：{0}（來源 {1} 與 {2}）" -f $dest, $destMap[$dest], $norm)
    }
    $destMap[$dest] = $norm
}

# rootMaps：不受 owns/excludes 限制，direct-copy 至目標根
foreach ($kv in $currentRootMaps.GetEnumerator()) {
    $srcAbs = Join-RelPath -Base $rootFull -Rel $kv.Key
    if (-not [System.IO.File]::Exists($srcAbs)) {
        Stop-Export ("rootMaps 來源檔不存在：{0}" -f $kv.Key)
    }
    $dstRel = $kv.Value
    if ($destMap.ContainsKey($dstRel)) {
        Stop-Export ("rootMaps 目的路徑衝突：{0}（來源 {1} 與 {2}）" -f $dstRel, $destMap[$dstRel], $kv.Key)
    }
    $destMap[$dstRel] = $kv.Key
}

# ---------------------------------------------------------------------------
# 5. 複製檔案
# ---------------------------------------------------------------------------
$copied = New-Object System.Collections.ArrayList
foreach ($dest in @($destMap.Keys | Sort-Object)) {
    if ($dest -match '(^|/)\.\.(/|$)') {
        Stop-Export ("目的路徑不得含 '..'：{0}" -f $dest)
    }
    $srcAbs = Join-RelPath -Base $rootFull -Rel $destMap[$dest]
    if (-not [System.IO.File]::Exists($srcAbs)) {
        Stop-Export ("來源檔不存在：{0}" -f $destMap[$dest])
    }
    $dstAbs = Join-RelPath -Base $outPath -Rel $dest
    $parent = [System.IO.Path]::GetDirectoryName($dstAbs)
    if (-not [System.IO.Directory]::Exists($parent)) {
        [void][System.IO.Directory]::CreateDirectory($parent)
    }
    [System.IO.File]::Copy($srcAbs, $dstAbs, $true)
    [void]$copied.Add($dest)
}

# ---------------------------------------------------------------------------
# 6. 身份坍縮：寫出派生 role.json
# ---------------------------------------------------------------------------
$derivedRole = [pscustomobject][ordered]@{
    schema   = [string]$doc.schema
    role     = $Role
    name     = [string]$doc.name
    owns     = @($newOwns)
    excludes = @($newExcludes)
}
$derivedJson = $derivedRole | ConvertTo-Json -Depth 6
$derivedJson = $derivedJson -replace "`r`n", "`n"
if (-not $derivedJson.EndsWith("`n")) {
    $derivedJson = $derivedJson + "`n"
}
Write-TextFile -Path (Join-RelPath -Base $outPath -Rel 'role.json') -Content $derivedJson

# ---------------------------------------------------------------------------
# 7. 派生後邊界驗證（Self-Audit）
# ---------------------------------------------------------------------------
$auditErrors = New-Object System.Collections.ArrayList

$exportRel = 'scripts/export-role.ps1'
if ([System.IO.File]::Exists((Join-RelPath -Base $outPath -Rel $exportRel))) {
    [void]$auditErrors.Add("派生庫不可包含 $exportRel")
}

$outRolePath = Join-RelPath -Base $outPath -Rel 'role.json'
$outDoc = (Read-TextFile -Path $outRolePath) | ConvertFrom-Json
if ([string]$outDoc.role -ne $Role) {
    [void]$auditErrors.Add("派生 role.json 的 role 應為 $Role（目前為 '$($outDoc.role)'）")
}
if ($null -ne $outDoc.PSObject.Properties['profiles']) {
    [void]$auditErrors.Add('派生 role.json 不得包含 profiles 鍵')
}
if ($null -ne $outDoc.PSObject.Properties['rootMaps']) {
    [void]$auditErrors.Add('派生 role.json 不得包含 rootMaps 鍵')
}

$excludeArray = [string[]]@($newExcludes)
$rootMapTargets = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
foreach ($dst in $currentRootMaps.Values) {
    [void]$rootMapTargets.Add($dst)
}
foreach ($rel in @(Get-AllFilesRelative -BasePath $outPath -RootPath $outPath)) {
    if ($rootMapTargets.Contains($rel)) { continue }
    if (Test-AnyRule -Path $rel -Rules $excludeArray) {
        [void]$auditErrors.Add("派生檔案命中 excludes：$rel")
    }
}

if ($auditErrors.Count -gt 0) {
    foreach ($e in $auditErrors) {
        [Console]::Error.WriteLine('AUDIT: ' + $e)
    }
    Stop-Export ("派生後驗證失敗（{0} 項），輸出目錄保留供檢查：{1}" -f $auditErrors.Count, $outPath)
}

Write-Output ("Role      : {0}" -f $Role)
Write-Output ("Output    : {0}" -f $outPath)
Write-Output ("Copied    : {0} file(s) (+ role.json)" -f $copied.Count)
Write-Output ("Skipped   : {0} source file(s)" -f $skippedCount)
Write-Output ("RootMaps  : {0} file(s)" -f $currentRootMaps.Count)
Write-Output 'Audit     : PASS'
exit 0
