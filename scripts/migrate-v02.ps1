#Requires -Version 5.1
<#
.SYNOPSIS
  Codelk 0.2.0 → 新版架構遷移器（三階段冪等狀態機）。
.DESCRIPTION
  狀態存於 .codelk/local/migration-state.json：backed_up → pending_merge → verified
    狀態一 backed_up：備份舊根目錄框架檔至 .codelk/local/legacy-backup/，暫留 framework.json；
                      從舊設定檔抽離明文金鑰寫入 .codelk/local/secrets.env（UTF-8 無 BOM + LF）；
                      同鍵不同值時寫出 secrets.env.conflict.tmp（值遮蔽）並停在 pending_merge。
    狀態二 pending_merge：確認 conflict.tmp 已移除後記錄 conflictResolved 並續跑狀態三。
    狀態三 verified：安裝新版骨架（start-*.ps1、.codelk/bin/*、role.json、乾淨運行殼設定）、
                      apply-settings.ps1 -LockHeld 首次渲染、全庫明文機密掃描（Git Index／
                      Working Tree／未追蹤檔，排除 .codelk/local/；命中則遮蔽前 4 碼並中止，
                      停在 pending_merge）、原子提交 manifest.json、移除 framework.json、寫入 verified。
  標準輸出與錯誤訊息永不印出完整金鑰值。
.PARAMETER ProjectDir
  要遷移的 0.2.0 專案目錄（必填）。
.PARAMETER FrameworkDir
  上游 framework 倉庫根目錄；預設為本腳本所在目錄的上一層。
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string]$ProjectDir,

    [string]$FrameworkDir = ''
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$script:Utf8NoBom = [System.Text.UTF8Encoding]::new($false)
$script:ExitCode = 0
$script:Root = ''
$script:LockPath = ''
$script:AcquiredLock = $false
$script:SecretKeys = @(
    'ANTHROPIC_BASE_URL', 'ANTHROPIC_AUTH_TOKEN', 'ANTHROPIC_API_KEY', 'ANTHROPIC_MODEL',
    'OPENAI_BASE_URL', 'OPENAI_API_KEY', 'OLLAMA_BASE_URL',
    'CODELK_API_KEY', 'GEMINI_API_KEY', 'GOOGLE_GEMINI_BASE_URL', 'GEMINI_MODEL'
)

. ([System.IO.Path]::Combine([System.IO.Path]::Combine([System.IO.Path]::Combine($PSScriptRoot, '..'), '.codelk'), 'bin', 'codelk-common.ps1'))

function Stop-Migrate {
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

function Mask-Secret {
    param([string]$Value)
    if ([string]::IsNullOrEmpty($Value)) { return '' }
    if ($Value.Length -le 4) { return '****' }
    return ($Value.Substring(0, 4) + '****')
}

function Test-IsPlaceholder {
    param([string]$Value)
    if ([string]::IsNullOrWhiteSpace($Value)) { return $true }
    $v = $Value.Trim()
    if ($v.Length -lt 4) { return $true }
    if ($v -match '^\$\{.*\}$') { return $true }
    if ($v -match '^<.*>$') { return $true }
    if ($v -match '^\*+$') { return $true }
    if ($v -match '\*{4}') { return $true }
    if ($v -match '(?i)xxxx') { return $true }
    # 整值佔位符（不可用子字串比對：URL 主機名可能含 example）
    if ($v -match '(?i)^(example|example[-_].*|changeme|placeholder|your[_-]?.*|your .*|sk-x+)$') { return $true }
    if ($v -match '[^\x00-\x7F]') { return $true }
    return $false
}

# ---------------------------------------------------------------------------
# migration-state.json
# ---------------------------------------------------------------------------
function Get-MigrationStatePath {
    return [System.IO.Path]::Combine([System.IO.Path]::Combine([System.IO.Path]::Combine($script:Root, '.codelk'), 'local'), 'migration-state.json')
}

function Read-MigrationState {
    $path = Get-MigrationStatePath
    if (-not [System.IO.File]::Exists($path)) { return $null }
    try {
        $text = Read-Text -Path $path
        if ([string]::IsNullOrWhiteSpace($text)) { return $null }
        return ($text | ConvertFrom-Json)
    } catch {
        return $null
    }
}

function Write-MigrationState {
    param([object]$State)
    Set-Prop -Object $State -Name 'updatedAt' -Value (ConvertTo-IsoUtc -Time (Get-Date))
    $json = ($State | ConvertTo-Json -Depth 10) -replace "`r`n", "`n"
    if (-not $json.EndsWith("`n")) { $json = $json + "`n" }
    Write-TextAtomic -Path (Get-MigrationStatePath) -Content $json
}

function New-MigrationState {
    return [pscustomobject][ordered]@{
        schema           = 'codelk-migration.v1'
        status           = 'backed_up'
        sourceFramework  = [pscustomobject][ordered]@{ version = ''; source = '' }
        backedUpFiles    = [object[]]@()
        conflictResolved = $false
        blockedByScan    = $false
        historyKeyWarning = $false
        updatedAt        = ''
        completedAt      = ''
    }
}

# ---------------------------------------------------------------------------
# 舊版檔案搬移與金鑰抽離
# ---------------------------------------------------------------------------
function Get-LegacyFrameworkInfo {
    param([string]$ProjDir)
    $info = [pscustomobject]@{ Version = ''; Source = '' }
    $fwJson = [System.IO.Path]::Combine($ProjDir, 'framework.json')
    if ([System.IO.File]::Exists($fwJson)) {
        try {
            $doc = (Read-Text -Path $fwJson) | ConvertFrom-Json
            if ($null -ne $doc) {
                $v = Get-Prop -Object $doc -Name 'version'
                if ($null -ne $v) { $info.Version = [string]$v }
                $s = Get-Prop -Object $doc -Name 'source'
                if ($null -eq $s) { $s = Get-Prop -Object $doc -Name 'name' }
                if ($null -ne $s) { $info.Source = [string]$s }
            }
        } catch { }
    }
    if ([string]::IsNullOrWhiteSpace($info.Version)) {
        $verPath = [System.IO.Path]::Combine($ProjDir, 'VERSION')
        if ([System.IO.File]::Exists($verPath)) {
            $info.Version = (Read-Text -Path $verPath).Trim()
        }
    }
    if ([string]::IsNullOrWhiteSpace($info.Source)) { $info.Source = 'Codelk-VS' }
    return $info
}

function Move-LegacyItem {
    param(
        [string]$ProjDir,
        [string]$BackupRoot,
        [string]$Rel
    )
    $src = Join-RelPath -Base $ProjDir -Rel $Rel
    $dst = Join-RelPath -Base $BackupRoot -Rel $Rel
    if (-not [System.IO.File]::Exists($src) -and -not [System.IO.Directory]::Exists($src)) {
        return $false
    }
    $dstParent = [System.IO.Path]::GetDirectoryName($dst)
    if (-not [System.IO.Directory]::Exists($dstParent)) { [void][System.IO.Directory]::CreateDirectory($dstParent) }
    if ([System.IO.Directory]::Exists($src)) {
        if ([System.IO.Directory]::Exists($dst)) { [System.IO.Directory]::Delete($dst, $true) }
        [System.IO.Directory]::Move($src, $dst)
    } else {
        if ([System.IO.File]::Exists($dst)) { [System.IO.File]::Delete($dst) }
        [System.IO.File]::Move($src, $dst)
    }
    return $true
}

function Get-KeyValuePairsFromText {
    param([string]$Text)
    $map = New-Object System.Collections.Specialized.OrderedDictionary ([System.StringComparer]::Ordinal)
    foreach ($raw in ($Text -split "`n")) {
        $line = $raw.Trim()
        if ($line.Length -eq 0) { continue }
        if ($line.StartsWith('#')) { continue }
        $eq = $line.IndexOf('=')
        if ($eq -lt 1) { continue }
        $k = $line.Substring(0, $eq).Trim()
        $v = $line.Substring($eq + 1).Trim()
        if ($v.Length -ge 2) {
            $first = $v.Substring(0, 1); $last = $v.Substring($v.Length - 1, 1)
            if (($first -eq '"' -and $last -eq '"') -or ($first -eq "'" -and $last -eq "'")) {
                $v = $v.Substring(1, $v.Length - 2)
            }
        }
        if ($k.Length -gt 0 -and $v.Length -gt 0) { $map[$k] = $v }
    }
    return $map
}

function Add-ExtractedSecret {
    param(
        [System.Collections.Specialized.OrderedDictionary]$Result,
        [string]$Key,
        [string]$Value
    )
    if ([string]::IsNullOrWhiteSpace($Key) -or [string]::IsNullOrWhiteSpace($Value)) { return }
    if (Test-IsPlaceholder -Value $Value) { return }
    if (-not $Result.Contains($Key)) { $Result[$Key] = $Value.Trim() }
}

function Get-SecretsFromLegacy {
    param([string]$BackupRoot)
    $result = New-Object System.Collections.Specialized.OrderedDictionary ([System.StringComparer]::Ordinal)
    $known = @($script:SecretKeys)

    # privacy-settings.conf（含 #Codex 區段的 base_url 映射）
    $confPath = [System.IO.Path]::Combine($BackupRoot, 'privacy-settings.conf')
    if ([System.IO.File]::Exists($confPath)) {
        $section = ''
        foreach ($raw in ((Read-Text -Path $confPath) -split "`n")) {
            $line = $raw.Trim()
            if ($line.Length -eq 0) { continue }
            if ($line.StartsWith('#')) {
                $sec = $line.TrimStart('#').Trim().ToLowerInvariant()
                if ($sec -eq 'claude' -or $sec -eq 'codex' -or $sec -eq 'gemini' -or $sec -eq 'models') { $section = $sec }
                continue
            }
            $eq = $line.IndexOf('=')
            if ($eq -lt 1) { continue }
            $k = $line.Substring(0, $eq).Trim()
            $v = $line.Substring($eq + 1).Trim()
            if ($known -contains $k) {
                Add-ExtractedSecret -Result $result -Key $k -Value $v
            } elseif ($section -eq 'codex' -and $k -eq 'base_url') {
                Add-ExtractedSecret -Result $result -Key 'OPENAI_BASE_URL' -Value $v
            }
        }
    }

    # 舊根目錄 .env
    $dotEnv = [System.IO.Path]::Combine($BackupRoot, '.env')
    if ([System.IO.File]::Exists($dotEnv)) {
        $map = Get-KeyValuePairsFromText -Text (Read-Text -Path $dotEnv)
        foreach ($k in $map.Keys) {
            if ($known -contains $k) { Add-ExtractedSecret -Result $result -Key $k -Value ([string]$map[$k]) }
        }
    }

    # 舊 start-*.ps1 的 $env:KEY = "value"
    foreach ($name in @('start-claude.ps1', 'start-codex.ps1', 'start-gemini.ps1', 'start-vs-code.ps1')) {
        $p = [System.IO.Path]::Combine($BackupRoot, $name)
        if (-not [System.IO.File]::Exists($p)) { continue }
        $text = Read-Text -Path $p
        foreach ($m in [regex]::Matches($text, '\$env:([A-Za-z_][A-Za-z0-9_]*)\s*=\s*"([^"]*)"')) {
            $k = $m.Groups[1].Value
            $v = $m.Groups[2].Value
            if (($known -contains $k) -or ($k -match '(?i)(KEY|TOKEN|SECRET)$')) {
                Add-ExtractedSecret -Result $result -Key $k -Value $v
            }
        }
    }

    # 舊運行殼設定檔：.claude/settings.json 的 env 區段
    $shellSettings = [System.IO.Path]::Combine([System.IO.Path]::Combine($BackupRoot, 'runtime-shell'), '.claude/settings.json')
    if (-not [System.IO.File]::Exists($shellSettings)) {
        $shellSettings = [System.IO.Path]::Combine([System.IO.Path]::Combine($BackupRoot, 'runtime-shell'), 'claude-settings.json')
    }
    if ([System.IO.File]::Exists($shellSettings)) {
        try {
            $doc = (Read-Text -Path $shellSettings) | ConvertFrom-Json
            $envObj = Get-Prop -Object $doc -Name 'env'
            if ($null -ne $envObj) {
                foreach ($p in $envObj.PSObject.Properties) {
                    if (($known -contains $p.Name) -or ($p.Name -match '(?i)(KEY|TOKEN|SECRET)$')) {
                        Add-ExtractedSecret -Result $result -Key $p.Name -Value ([string]$p.Value)
                    }
                }
            }
        } catch { }
    }
    return $result
}

function Read-EnvFile {
    param([string]$Path)
    $dict = New-Object System.Collections.Specialized.OrderedDictionary ([System.StringComparer]::Ordinal)
    if (-not [System.IO.File]::Exists($Path)) { return $dict }
    foreach ($raw in ([System.IO.File]::ReadAllLines($Path, $script:Utf8NoBom))) {
        $line = $raw.Trim()
        if ($line.Length -eq 0) { continue }
        if ($line.StartsWith('#')) { continue }
        $eq = $line.IndexOf('=')
        if ($eq -lt 1) { continue }
        $k = $line.Substring(0, $eq).Trim()
        $v = $line.Substring($eq + 1).Trim()
        if ($v.Length -ge 2) {
            $first = $v.Substring(0, 1); $last = $v.Substring($v.Length - 1, 1)
            if (($first -eq '"' -and $last -eq '"') -or ($first -eq "'" -and $last -eq "'")) {
                $v = $v.Substring(1, $v.Length - 2)
            }
        }
        if ($k.Length -gt 0) { $dict[$k] = $v }
    }
    return $dict
}

function Format-SecretsEnv {
    param([System.Collections.Specialized.OrderedDictionary]$Map)
    $lines = New-Object System.Collections.ArrayList
    [void]$lines.Add('# 本機私密設定（由 migrate-v02.ps1 從 0.2.0 舊設定抽離；該檔不入庫）')
    [void]$lines.Add('# 格式：純 KEY=VALUE、UTF-8 無 BOM、值不加引號')
    foreach ($k in $Map.Keys) {
        [void]$lines.Add(('{0}={1}' -f $k, [string]$Map[$k]))
    }
    return (($lines.ToArray() -join "`n") + "`n")
}

# ---------------------------------------------------------------------------
# 骨架安裝
# ---------------------------------------------------------------------------
function Install-MigrationSkeleton {
    param(
        [string]$ProjDir,
        [string]$FwDir
    )
    $fwTemplates = [System.IO.Path]::Combine($FwDir, 'templates')
    if (-not [System.IO.Directory]::Exists($fwTemplates)) {
        Stop-Migrate ("找不到 framework 的 templates/：{0}" -f $fwTemplates)
    }

    # 標準目錄骨架
    $skeletonDirs = @('src', 'tests', 'scripts', 'config', 'assets', 'docs', 'plans', 'data/raw', 'data/processed', 'output', 'reports', 'templates')
    foreach ($d in $skeletonDirs) {
        $abs = Join-RelPath -Base $ProjDir -Rel $d
        if (-not [System.IO.Directory]::Exists($abs)) { [void][System.IO.Directory]::CreateDirectory($abs) }
        $keep = [System.IO.Path]::Combine($abs, '.gitkeep')
        if (-not [System.IO.File]::Exists($keep)) { [System.IO.File]::WriteAllText($keep, '', $script:Utf8NoBom) }
    }
    $codelkDirs = @('.codelk/agents', '.codelk/commands', '.codelk/docs', '.codelk/rules', '.codelk/roles', '.codelk/scripts', '.codelk/settings', '.codelk/skills', '.codelk/local', '.codelk/bin')
    foreach ($d in $codelkDirs) {
        $abs = Join-RelPath -Base $ProjDir -Rel $d
        if (-not [System.IO.Directory]::Exists($abs)) { [void][System.IO.Directory]::CreateDirectory($abs) }
    }

    # 新版 start-*.ps1（來自 templates/start-*.ps1.example，永遠覆寫為新版）
    foreach ($f in [System.IO.Directory]::GetFiles($fwTemplates)) {
        $name = [System.IO.Path]::GetFileName($f)
        if ($name -like 'start-*.ps1.example') {
            $dest = [System.IO.Path]::Combine($ProjDir, $name.Substring(0, $name.Length - 8))
            [System.IO.File]::Copy($f, $dest, $true)
        }
    }
    # 新版 .codelk/bin/*.ps1
    $fwBin = [System.IO.Path]::Combine([System.IO.Path]::Combine($FwDir, '.codelk'), 'bin')
    if (-not [System.IO.Directory]::Exists($fwBin)) {
        Stop-Migrate ("找不到 framework 的 .codelk/bin/：{0}" -f $fwBin)
    }
    $binDest = Join-RelPath -Base $ProjDir -Rel '.codelk/bin'
    foreach ($f in [System.IO.Directory]::GetFiles($fwBin)) {
        $name = [System.IO.Path]::GetFileName($f)
        if ($name.EndsWith('.ps1', [System.StringComparison]::OrdinalIgnoreCase)) {
            [System.IO.File]::Copy($f, [System.IO.Path]::Combine($binDest, $name), $true)
        }
    }

    # 專案根 .gitignore（新版完整模板）與 .gitattributes
    $gitignoreTpl = [System.IO.Path]::Combine($fwTemplates, 'gitignore.project.example')
    if ([System.IO.File]::Exists($gitignoreTpl)) {
        [System.IO.File]::Copy($gitignoreTpl, [System.IO.Path]::Combine($ProjDir, '.gitignore'), $true)
    }
    $fwGitattr = [System.IO.Path]::Combine($FwDir, '.gitattributes')
    if ([System.IO.File]::Exists($fwGitattr)) {
        [System.IO.File]::Copy($fwGitattr, [System.IO.Path]::Combine($ProjDir, '.gitattributes'), $true)
    }

    # 執行殼設定：從全新空白範本重建
    $shellMap = @(
        @{ Src = '.claude/settings.json.example'; Dst = '.claude/settings.json' },
        @{ Src = '.codex/config.toml.example'; Dst = '.codex/config.toml' },
        @{ Src = '.gemini/settings.json.example'; Dst = '.gemini/settings.json' }
    )
    foreach ($sm in $shellMap) {
        $src = Join-RelPath -Base $fwTemplates -Rel $sm.Src
        if ([System.IO.File]::Exists($src)) {
            $dst = Join-RelPath -Base $ProjDir -Rel $sm.Dst
            $parent = [System.IO.Path]::GetDirectoryName($dst)
            if (-not [System.IO.Directory]::Exists($parent)) { [void][System.IO.Directory]::CreateDirectory($parent) }
            [System.IO.File]::Copy($src, $dst, $true)
        }
    }

    # 其餘範本：剝除 .example 後僅在目標不存在時落地（不覆蓋專案自有規則）
    $skipTop = @('README.md.example', 'README-shared.md.example', 'AGENTS-shared.md.example', '.gitignore', 'gitignore.project.example')
    foreach ($rel in @(Get-AllFilesRelative -RootPath $fwTemplates)) {
        if ($skipTop -contains $rel) { continue }
        $name = [System.IO.Path]::GetFileName($rel)
        if ($name -like 'start-*.ps1.example') { continue }
        if ($rel -eq '.claude/settings.json.example' -or $rel -eq '.codex/config.toml.example' -or $rel -eq '.gemini/settings.json.example') { continue }
        if ($rel -like '*.example') {
            $destRel = $rel.Substring(0, $rel.Length - 8)
        } else {
            $destRel = $rel
        }
        $dst = Join-RelPath -Base $ProjDir -Rel $destRel
        if ([System.IO.File]::Exists($dst)) { continue }
        $src = [System.IO.Path]::Combine($fwTemplates, ($rel -replace '/', [System.IO.Path]::DirectorySeparatorChar))
        $parent = [System.IO.Path]::GetDirectoryName($dst)
        if (-not [System.IO.Directory]::Exists($parent)) { [void][System.IO.Directory]::CreateDirectory($parent) }
        [System.IO.File]::Copy($src, $dst, $true)
    }

    # 專案 role.json
    $rolePath = [System.IO.Path]::Combine($ProjDir, 'role.json')
    if (-not [System.IO.File]::Exists($rolePath)) {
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
        Write-TextAtomic -Path $rolePath -Content $roleJson
    }
}

# ---------------------------------------------------------------------------
# 明文機密掃描
# ---------------------------------------------------------------------------
function Get-SecretScanPatterns {
    return @(
        'sk-[A-Za-z0-9_-]{8,}',
        'Bearer\s+[A-Za-z0-9._\-]{8,}',
        '(?:API_KEY|AUTH_TOKEN|ACCESS_TOKEN|SECRET_KEY|PASSWORD|CODELK_API_KEY|ANTHROPIC_AUTH_TOKEN|ANTHROPIC_API_KEY|GEMINI_API_KEY|OPENAI_API_KEY)\s*[=:]\s*["'']?([A-Za-z0-9._\-]{6,})'
    )
}

function Find-SecretHits {
    param(
        [string]$Text,
        [string]$Label
    )
    $hits = New-Object System.Collections.ArrayList
    if ([string]::IsNullOrEmpty($Text)) { return @() }
    $lineNo = 0
    foreach ($line in ($Text -split "`n")) {
        $lineNo++
        if ($line -match '\*{4}') { continue }
        foreach ($pat in @(Get-SecretScanPatterns)) {
            foreach ($m in [regex]::Matches($line, $pat)) {
                $val = $m.Value
                if ($m.Groups.Count -gt 1 -and $m.Groups[1].Success) { $val = $m.Groups[1].Value }
                if (Test-IsPlaceholder -Value $val) { continue }
                if ($val -match '^\$\{') { continue }
                $masked = Mask-Secret -Value $val
                $dup = $false
                foreach ($existing in $hits) {
                    if ($existing.Line -eq $lineNo -and $existing.Masked -eq $masked -and $existing.Label -eq $Label) { $dup = $true; break }
                }
                if ($dup) { continue }
                [void]$hits.Add([pscustomobject]@{ Label = $Label; Line = $lineNo; Masked = $masked })
            }
        }
    }
    return @($hits.ToArray())
}

function Invoke-SecretScan {
    param([string]$ProjDir)
    $violations = New-Object System.Collections.ArrayList
    $gitCmd = Get-Command -Name 'git.exe' -CommandType Application -ErrorAction SilentlyContinue
    $hasGitRepo = ([System.IO.Directory]::Exists([System.IO.Path]::Combine($ProjDir, '.git'))) -and ($null -ne $gitCmd)

    $scanText = {
        param([string]$Abs, [string]$Label)
        try {
            $bytes = [System.IO.File]::ReadAllBytes($Abs)
            if ($bytes.Length -eq 0) { return }
            foreach ($b in $bytes) { if ($b -eq 0) { return } }
            $text = $script:Utf8NoBom.GetString($bytes)
            foreach ($h in @(Find-SecretHits -Text $text -Label $Label)) { [void]$violations.Add($h) }
        } catch { }
    }

    if ($hasGitRepo) {
        $tracked = @(& git -C $ProjDir ls-files 2>$null)
        foreach ($rel in $tracked) {
            if ([string]::IsNullOrWhiteSpace($rel)) { continue }
            $norm = ConvertTo-NormPath $rel
            if ($norm.StartsWith('.codelk/local/')) { continue }
            $abs = Join-RelPath -Base $ProjDir -Rel $norm
            if ([System.IO.File]::Exists($abs)) { & $scanText $abs ($norm + ' (working tree)') }
            $idxText = ''
            try {
                $idxText = (& git -C $ProjDir show (':' + $norm) 2>$null | Out-String)
            } catch { $idxText = '' }
            if (-not [string]::IsNullOrEmpty($idxText)) {
                foreach ($h in @(Find-SecretHits -Text $idxText -Label ($norm + ' (git index)'))) { [void]$violations.Add($h) }
            }
        }
        $untracked = @(& git -C $ProjDir ls-files --others --exclude-standard 2>$null)
        foreach ($rel in $untracked) {
            if ([string]::IsNullOrWhiteSpace($rel)) { continue }
            $norm = ConvertTo-NormPath $rel
            if ($norm.StartsWith('.codelk/local/')) { continue }
            $abs = Join-RelPath -Base $ProjDir -Rel $norm
            if ([System.IO.File]::Exists($abs)) { & $scanText $abs ($norm + ' (untracked)') }
        }
    } else {
        $skipPrefixes = @('.git/', '.codelk/local/', 'node_modules/', 'dist/')
        foreach ($rel in @(Get-AllFilesRelative -RootPath $ProjDir)) {
            $norm = ConvertTo-NormPath $rel
            $skip = $false
            foreach ($sp in $skipPrefixes) { if ($norm.StartsWith($sp)) { $skip = $true; break } }
            if ($skip) { continue }
            $abs = Join-RelPath -Base $ProjDir -Rel $norm
            & $scanText $abs ($norm + ' (working tree)')
        }
    }

    # 歷史掃描（僅警告，不阻斷）
    $historyHits = New-Object System.Collections.ArrayList
    if ($hasGitRepo) {
        try {
            $logText = (& git -C $ProjDir log -p --all 2>$null | Out-String)
            if (-not [string]::IsNullOrEmpty($logText)) {
                foreach ($h in @(Find-SecretHits -Text $logText -Label 'git history')) { [void]$historyHits.Add($h) }
            }
        } catch { }
    }

    return [pscustomobject]@{
        Violations   = @($violations.ToArray())
        HistoryHits  = @($historyHits.ToArray())
    }
}

function Test-ManifestCurrent {
    param(
        [string]$ProjDir,
        [string]$FwVersion
    )
    $manifestPath = Join-RelPath -Base $ProjDir -Rel '.codelk/manifest.json'
    if (-not [System.IO.File]::Exists($manifestPath)) { return $false }
    try {
        $m = (Read-Text -Path $manifestPath) | ConvertFrom-Json
    } catch { return $false }
    $fw = Get-Prop -Object $m -Name 'framework'
    if ($null -eq $fw) { return $false }
    if ([string](Get-Prop -Object $fw -Name 'version') -ne $FwVersion) { return $false }
    $hashes = Get-Prop -Object $fw -Name 'hashes'
    if ($null -eq $hashes) { return $false }
    $props = @($hashes.PSObject.Properties)
    if ($props.Count -eq 0) { return $false }
    foreach ($p in $props) {
        $abs = Join-RelPath -Base $ProjDir -Rel (ConvertTo-NormPath $p.Name)
        if (-not [System.IO.File]::Exists($abs)) { return $false }
        $actual = 'sha256:' + (Get-FileSha256 -Path $abs)
        if ($actual -ne [string]$p.Value) { return $false }
    }
    return $true
}

function Write-NewManifest {
    param(
        [string]$ProjDir,
        [string]$FwDir,
        [string]$FwVersion,
        [string]$FromVersion
    )
    $hashes = [ordered]@{}
    $managed = New-Object System.Collections.ArrayList
    $fwTemplates = [System.IO.Path]::Combine($FwDir, 'templates')
    foreach ($f in [System.IO.Directory]::GetFiles($fwTemplates)) {
        $name = [System.IO.Path]::GetFileName($f)
        if ($name -like 'start-*.ps1.example') { [void]$managed.Add($name.Substring(0, $name.Length - 8)) }
    }
    $binDir = Join-RelPath -Base $ProjDir -Rel '.codelk/bin'
    if ([System.IO.Directory]::Exists($binDir)) {
        foreach ($f in [System.IO.Directory]::GetFiles($binDir)) {
            $name = [System.IO.Path]::GetFileName($f)
            if ($name.EndsWith('.ps1', [System.StringComparison]::OrdinalIgnoreCase)) { [void]$managed.Add('.codelk/bin/' + $name) }
        }
    }
    foreach ($rel in @($managed.ToArray() | Sort-Object -Unique)) {
        $abs = Join-RelPath -Base $ProjDir -Rel $rel
        if ([System.IO.File]::Exists($abs)) { $hashes[$rel] = 'sha256:' + (Get-FileSha256 -Path $abs) }
    }
    $txId = New-TxId
    $manifest = [pscustomobject][ordered]@{
        schema    = 'codelk-manifest.v1'
        framework = [pscustomobject][ordered]@{
            source   = 'Codelk-VS'
            version  = $FwVersion
            lastTxId = $txId
            hashes   = [pscustomobject]$hashes
        }
        shared    = [pscustomobject][ordered]@{
            name     = ''
            source   = ''
            version  = ''
            lastTxId = ''
            hashes   = [pscustomobject]@{}
        }
        migration = [pscustomobject][ordered]@{
            fromVersion = $FromVersion
            migratedAt  = (ConvertTo-IsoUtc -Time (Get-Date))
        }
    }
    $json = ($manifest | ConvertTo-Json -Depth 8) -replace "`r`n", "`n"
    if (-not $json.EndsWith("`n")) { $json = $json + "`n" }
    Write-TextAtomic -Path (Join-RelPath -Base $ProjDir -Rel '.codelk/manifest.json') -Content $json
    return $txId
}

# ---------------------------------------------------------------------------
# 主流程
# ---------------------------------------------------------------------------
try {
    if ([string]::IsNullOrWhiteSpace($FrameworkDir)) {
        $FrameworkDir = Split-Path -Parent $PSScriptRoot
    }
    $FrameworkDir = [System.IO.Path]::GetFullPath($FrameworkDir)
    $fwRolePath = [System.IO.Path]::Combine($FrameworkDir, 'role.json')
    if (-not [System.IO.File]::Exists($fwRolePath)) { Stop-Migrate ("找不到上游 role.json：{0}" -f $fwRolePath) }
    $fwRoleDoc = $null
    try { $fwRoleDoc = (Read-Text -Path $fwRolePath) | ConvertFrom-Json } catch { Stop-Migrate '上游 role.json 無法解析。' }
    if ([string](Get-Prop -Object $fwRoleDoc -Name 'role') -ne 'framework') {
        Stop-Migrate ("上游必須是 framework 倉庫（role = framework）；目前為 '{0}'。" -f [string](Get-Prop -Object $fwRoleDoc -Name 'role'))
    }
    $fwVersion = ''
    $fwVersionPath = [System.IO.Path]::Combine($FrameworkDir, 'VERSION')
    if ([System.IO.File]::Exists($fwVersionPath)) { $fwVersion = (Read-Text -Path $fwVersionPath).Trim() }
    if ([string]::IsNullOrWhiteSpace($fwVersion)) { Stop-Migrate '上游缺少 VERSION。' }

    $ProjectDir = [System.IO.Path]::GetFullPath($ProjectDir)
    if (-not [System.IO.Directory]::Exists($ProjectDir)) { Stop-Migrate ("目標專案目錄不存在：{0}" -f $ProjectDir) }
    if ($ProjectDir.TrimEnd('\', '/') -ieq $FrameworkDir.TrimEnd('\', '/')) {
        Stop-Migrate '目標目錄不可與上游 framework 倉庫相同。'
    }
    $projRolePath = [System.IO.Path]::Combine($ProjectDir, 'role.json')
    if ([System.IO.File]::Exists($projRolePath)) {
        $projRoleDoc = $null
        try { $projRoleDoc = (Read-Text -Path $projRolePath) | ConvertFrom-Json } catch { Stop-Migrate '目標 role.json 無法解析。' }
        $projRole = [string](Get-Prop -Object $projRoleDoc -Name 'role')
        if ($projRole -eq 'template') { Stop-Migrate '目標為母版（role = template），拒絕遷移。' }
        if ($projRole -eq 'framework') { Stop-Migrate '目標為 framework 倉庫，拒絕遷移。' }
    }

    $script:Root = $ProjectDir
    $localDir = Join-RelPath -Base $ProjectDir -Rel '.codelk/local'
    if (-not [System.IO.Directory]::Exists($localDir)) { [void][System.IO.Directory]::CreateDirectory($localDir) }
    $script:LockPath = [System.IO.Path]::Combine($localDir, '.sync.lock')

    # 已完成：直接輸出摘要
    $state = Read-MigrationState
    if ($null -ne $state -and [string](Get-Prop -Object $state -Name 'status') -eq 'verified') {
        Write-Output 'Status     : verified (already migrated)'
        Write-Output ('Project    : {0}' -f $ProjectDir)
        exit 0
    }

    Enter-CodelkLock -Path $script:LockPath -Operation 'migrate-v02'

    # 活躍會話檢查
    $statePath = Join-RelPath -Base $ProjectDir -Rel '.codelk/local/render-state.json'
    if ([System.IO.File]::Exists($statePath)) {
        $rs = $null
        try { $rs = (Read-Text -Path $statePath) | ConvertFrom-Json } catch { $rs = $null }
        $sessions = Get-Prop -Object $rs -Name 'activeSessions'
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
                Stop-Migrate ('專案仍有活躍會話：{0}；請先結束後再執行。' -f ($live -join ', '))
            }
        }
    }

    if ($null -eq $state) { $state = New-MigrationState }
    $status = [string](Get-Prop -Object $state -Name 'status')
    if ([string]::IsNullOrWhiteSpace($status)) { $status = 'backed_up'; Set-Prop -Object $state -Name 'status' -Value 'backed_up' }

    # 中斷收尾分支：manifest 已存在且有效 → 補刪 framework.json 並寫入 verified
    if ($status -ne 'verified' -and (Test-ManifestCurrent -ProjDir $ProjectDir -FwVersion $fwVersion)) {
        $fwJson = [System.IO.Path]::Combine($ProjectDir, 'framework.json')
        if ([System.IO.File]::Exists($fwJson)) {
            try { [System.IO.File]::Delete($fwJson) } catch { }
        }
        Set-Prop -Object $state -Name 'status' -Value 'verified'
        Set-Prop -Object $state -Name 'completedAt' -Value (ConvertTo-IsoUtc -Time (Get-Date))
        Write-MigrationState -State $state
        Write-Output 'Status     : verified (manifest already committed; cleanup completed)'
        Write-Output ('Project    : {0}' -f $ProjectDir)
        exit 0
    }

    $backupRoot = Join-RelPath -Base $ProjectDir -Rel '.codelk/local/legacy-backup'
    $secretsPath = Join-RelPath -Base $ProjectDir -Rel '.codelk/local/secrets.env'
    $conflictTmp = Join-RelPath -Base $ProjectDir -Rel '.codelk/local/secrets.env.conflict.tmp'

    # ---------------- 狀態一：backed_up ----------------
    if ($status -ne 'pending_merge') {
        # 版本與來源暫存
        $srcFw = Get-Prop -Object $state -Name 'sourceFramework'
        if ($null -eq $srcFw) {
            $srcFw = [pscustomobject][ordered]@{ version = ''; source = '' }
            Set-Prop -Object $state -Name 'sourceFramework' -Value $srcFw
        }
        if ([string]::IsNullOrWhiteSpace([string](Get-Prop -Object $srcFw -Name 'version'))) {
            $legacyInfo = Get-LegacyFrameworkInfo -ProjDir $ProjectDir
            Set-Prop -Object $srcFw -Name 'version' -Value $legacyInfo.Version
            Set-Prop -Object $srcFw -Name 'source' -Value $legacyInfo.Source
        }

        if (-not [System.IO.Directory]::Exists($backupRoot)) { [void][System.IO.Directory]::CreateDirectory($backupRoot) }

        # 舊運行殼設定複本（供金鑰抽離與稽核）
        $shellSrc = [System.IO.Path]::Combine([System.IO.Path]::Combine($ProjectDir, '.claude'), 'settings.json')
        if ([System.IO.File]::Exists($shellSrc)) {
            $shellDst = Join-RelPath -Base $backupRoot -Rel 'runtime-shell/.claude/settings.json'
            $shellParent = [System.IO.Path]::GetDirectoryName($shellDst)
            if (-not [System.IO.Directory]::Exists($shellParent)) { [void][System.IO.Directory]::CreateDirectory($shellParent) }
            [System.IO.File]::Copy($shellSrc, $shellDst, $true)
        }
        $oldGitignore = [System.IO.Path]::Combine($ProjectDir, '.gitignore')
        if ([System.IO.File]::Exists($oldGitignore)) {
            [System.IO.File]::Copy($oldGitignore, [System.IO.Path]::Combine($backupRoot, '.gitignore.old'), $true)
        }

        $legacyItems = @(
            'privacy-settings.conf', '.env',
            'start-claude.ps1', 'start-codex.ps1', 'start-gemini.ps1', 'start-vs-code.ps1',
            'apply-settings.ps1', 'sync-models.ps1', 'package-framework.ps1', 'test-framework.ps1', 'install-global.ps1',
            'VERSION', 'templates', 'docs'
        )
        $backedUp = New-Object System.Collections.ArrayList
        $existingList = Get-Prop -Object $state -Name 'backedUpFiles'
        if ($null -ne $existingList) { foreach ($x in @($existingList)) { if ($null -ne $x) { [void]$backedUp.Add([string]$x) } } }
        foreach ($item in $legacyItems) {
            if (Move-LegacyItem -ProjDir $ProjectDir -BackupRoot $backupRoot -Rel $item) {
                if (-not $backedUp.Contains($item)) { [void]$backedUp.Add($item) }
            }
        }
        foreach ($f in [System.IO.Directory]::GetFiles($ProjectDir)) {
            $name = [System.IO.Path]::GetFileName($f)
            if ($name -like '*.bak') {
                if (Move-LegacyItem -ProjDir $ProjectDir -BackupRoot $backupRoot -Rel $name) {
                    if (-not $backedUp.Contains($name)) { [void]$backedUp.Add($name) }
                }
            }
        }
        Set-Prop -Object $state -Name 'backedUpFiles' -Value ([object[]]$backedUp.ToArray())
        Set-Prop -Object $state -Name 'status' -Value 'backed_up'
        Write-MigrationState -State $state

        # 金鑰映射
        $extracted = Get-SecretsFromLegacy -BackupRoot $backupRoot
        $existingSecrets = Read-EnvFile -Path $secretsPath
        $conflicts = New-Object System.Collections.ArrayList
        if ($existingSecrets.Count -gt 0) {
            foreach ($k in $extracted.Keys) {
                if ($existingSecrets.Contains($k)) {
                    $cur = [string]$existingSecrets[$k]
                    $leg = [string]$extracted[$k]
                    if ($cur -ne $leg) {
                        [void]$conflicts.Add([pscustomobject]@{ Key = $k; Current = $cur; Legacy = $leg })
                    }
                }
            }
        }

        if ($conflicts.Count -gt 0) {
            $tmpLines = New-Object System.Collections.ArrayList
            [void]$tmpLines.Add('# secrets.env 衝突差異（值已遮蔽；請人工合併 secrets.env 後刪除本檔再重跑 migrate-v02.ps1）')
            foreach ($c in $conflicts) {
                [void]$tmpLines.Add(('# {0}: current={1} legacy={2}' -f $c.Key, (Mask-Secret -Value $c.Current), (Mask-Secret -Value $c.Legacy)))
            }
            Write-TextAtomic -Path $conflictTmp -Content (($tmpLines.ToArray() -join "`n") + "`n")
            Set-Prop -Object $state -Name 'status' -Value 'pending_merge'
            Set-Prop -Object $state -Name 'conflictResolved' -Value $false
            Write-MigrationState -State $state
            foreach ($c in $conflicts) {
                Write-Output ('CONFLICT {0}: current={1} legacy={2}' -f $c.Key, (Mask-Secret -Value $c.Current), (Mask-Secret -Value $c.Legacy))
            }
            Stop-Migrate ('secrets.env 存在 {0} 項金鑰衝突；已寫出 secrets.env.conflict.tmp（值遮蔽）。請人工合併並刪除該 tmp 後重跑。' -f $conflicts.Count)
        }

        # 無衝突：合併（既有鍵保留，補上新鍵）
        $merged = New-Object System.Collections.Specialized.OrderedDictionary ([System.StringComparer]::Ordinal)
        foreach ($k in $extracted.Keys) { $merged[$k] = [string]$extracted[$k] }
        foreach ($k in $existingSecrets.Keys) {
            if (-not $merged.Contains($k)) { $merged[$k] = [string]$existingSecrets[$k] }
        }
        $needWrite = $true
        if ([System.IO.File]::Exists($secretsPath)) {
            $newText = Format-SecretsEnv -Map $merged
            $oldText = Read-Text -Path $secretsPath
            if ($newText -ceq $oldText) { $needWrite = $false }
        }
        if ($needWrite) {
            Write-TextAtomic -Path $secretsPath -Content (Format-SecretsEnv -Map $merged)
        }
        if ([System.IO.File]::Exists($conflictTmp)) { [System.IO.File]::Delete($conflictTmp) }
        Set-Prop -Object $state -Name 'status' -Value 'backed_up'
        Set-Prop -Object $state -Name 'conflictResolved' -Value $true
        Write-MigrationState -State $state
        Write-Output ('Phase 1    : backed_up ({0} legacy item(s) backed up, {1} secret key(s) mapped)' -f $backedUp.Count, $merged.Count)
    } else {
        # ---------------- 狀態二：pending_merge ----------------
        if ([System.IO.File]::Exists($conflictTmp)) {
            $lines = @([System.IO.File]::ReadAllLines($conflictTmp, $script:Utf8NoBom))
            foreach ($l in $lines) { Write-Output $l }
            Stop-Migrate 'secrets.env 衝突尚未解決：secrets.env.conflict.tmp 仍存在。請完成合併並刪除該 tmp 後重跑。'
        }
        if (-not [System.IO.File]::Exists($secretsPath)) {
            Stop-Migrate 'secrets.env 不存在；請先完成金鑰設定後重跑。'
        }
        $valid = $true
        foreach ($raw in ([System.IO.File]::ReadAllLines($secretsPath, $script:Utf8NoBom))) {
            $line = $raw.Trim()
            if ($line.Length -eq 0 -or $line.StartsWith('#')) { continue }
            if ($line.IndexOf('=') -lt 1) { $valid = $false; break }
        }
        if (-not $valid) { Stop-Migrate 'secrets.env 格式不合法（需為 KEY=VALUE）。' }
        Set-Prop -Object $state -Name 'conflictResolved' -Value $true
        Write-MigrationState -State $state
        Write-Output 'Phase 2    : pending_merge resolved (conflictResolved=true)'
    }

    # ---------------- 狀態三：verified ----------------
    $srcFw = Get-Prop -Object $state -Name 'sourceFramework'
    $fromVersion = ''
    if ($null -ne $srcFw) { $fromVersion = [string](Get-Prop -Object $srcFw -Name 'version') }
    if ([string]::IsNullOrWhiteSpace($fromVersion)) { $fromVersion = '0.2.0' }

    Install-MigrationSkeleton -ProjDir $ProjectDir -FwDir $FrameworkDir

    # 首次渲染
    $applyPath = Join-RelPath -Base $ProjectDir -Rel '.codelk/bin/apply-settings.ps1'
    if (-not [System.IO.File]::Exists($applyPath)) { Stop-Migrate '找不到 .codelk/bin/apply-settings.ps1。' }
    Invoke-ApplySettings

    # 安全掃描
    $scan = Invoke-SecretScan -ProjDir $ProjectDir
    if ($scan.HistoryHits.Count -gt 0) {
        Set-Prop -Object $state -Name 'historyKeyWarning' -Value $true
        Write-Host 'WARNING: Git 歷史提交中發現疑似明文憑證（值已遮蔽）；建議立即輪替（Rotate）相關金鑰：' -ForegroundColor Yellow
        foreach ($h in $scan.HistoryHits) {
            Write-Host ('  {0} line {1}: {2}' -f $h.Label, $h.Line, $h.Masked) -ForegroundColor Yellow
        }
    }
    if ($scan.Violations.Count -gt 0) {
        foreach ($h in $scan.Violations) {
            Write-Output ('SECRET  {0} line {1}: {2}' -f $h.Label, $h.Line, $h.Masked)
        }
        Set-Prop -Object $state -Name 'status' -Value 'pending_merge'
        Set-Prop -Object $state -Name 'blockedByScan' -Value $true
        Write-MigrationState -State $state
        Stop-Migrate ('安全掃描發現 {0} 處明文憑證或殘留舊檔（值已遮蔽）；已中止且未提交 manifest。請移除或清理後重跑。' -f $scan.Violations.Count)
    }

    # 提交 manifest、移除 framework.json、寫入 verified
    $txId = Write-NewManifest -ProjDir $ProjectDir -FwDir $FrameworkDir -FwVersion $fwVersion -FromVersion $fromVersion
    $fwJson = [System.IO.Path]::Combine($ProjectDir, 'framework.json')
    if ([System.IO.File]::Exists($fwJson)) {
        try { [System.IO.File]::Delete($fwJson) } catch { }
    }
    Set-Prop -Object $state -Name 'status' -Value 'verified'
    Set-Prop -Object $state -Name 'blockedByScan' -Value $false
    Set-Prop -Object $state -Name 'completedAt' -Value (ConvertTo-IsoUtc -Time (Get-Date))
    Write-MigrationState -State $state

    Write-Output 'Status     : verified'
    Write-Output ('Project    : {0}' -f $ProjectDir)
    Write-Output ('Framework  : v{0} (from v{1})' -f $fwVersion, $fromVersion)
    Write-Output ('Manifest   : .codelk/manifest.json ({0})' -f $txId)
    Write-Output 'Scan       : PASS'
} catch {
    $script:ExitCode = 1
    [Console]::Error.WriteLine('ERROR: ' + $_.Exception.Message)
} finally {
    Exit-CodelkLock
}

exit $script:ExitCode
