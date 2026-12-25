#Requires -Version 5.1
<#
.SYNOPSIS
  Codelk 可選工具：將本機金鑰與端點寫入「目前 Windows 使用者」的全域預設設定（層級 1，不屬核心主線）。
.DESCRIPTION
  與專案隔離模式（start-*.ps1）不同：本工具不依賴任何專案目錄、不使用 .codelk/ SSOT、不寫入版本控制；
  它把 .codelk/local/secrets.env（或 -SecretsPath 指定檔）的設定套用到目前使用者的全域工具設定：
    %USERPROFILE%\.claude\settings.json  <- env: ANTHROPIC_BASE_URL / ANTHROPIC_AUTH_TOKEN / ANTHROPIC_MODEL
    %USERPROFILE%\.codex\config.toml     <- [model_providers.codelk] 受控區塊（base_url）+ model / model_provider
    %USERPROFILE%\.gemini\settings.json  <- model.name（GEMINI_MODEL）
    %USERPROFILE%\.gemini\.env           <- GOOGLE_GEMINI_BASE_URL / GEMINI_API_KEY / GEMINI_MODEL
    User 環境變數 CODELK_API_KEY         <- CODELK_API_KEY 或 OPENAI_API_KEY（供 Codex env_key 使用）
  所有檔案合併寫入（保留使用者自訂欄位），覆寫前先備份；狀態記錄於 %USERPROFILE%\.codelk-global\manifest.json，
  可用 -Uninstall 還原安裝前狀態。輸出永不印出完整金鑰值（只顯示前 4 碼 + ****）。
.PARAMETER TargetHome
  安裝目標的使用者家目錄；預設為 $env:USERPROFILE（測試時可指向暫存目錄）。
.PARAMETER SecretsPath
  金鑰來源（KEY=VALUE、UTF-8 無 BOM、值不加引號）；預設為本腳本往上兩層的 .codelk/local/secrets.env。
.PARAMETER Preview
  只顯示將變更的項目，不寫入任何檔案或環境變數。
.PARAMETER Uninstall
  依 manifest 還原安裝前的檔案與環境變數；安裝後被修改的項目預設保留（需 -Force 才強制還原）。
.PARAMETER Force
  -Uninstall 時即使項目在安裝後被修改仍強制還原。
.PARAMETER SkipEnvVar
  不設定 User 環境變數 CODELK_API_KEY。
#>
[CmdletBinding()]
param(
    [string]$TargetHome = '',

    [string]$SecretsPath = '',

    [switch]$Preview,

    [switch]$Uninstall,

    [switch]$Force,

    [switch]$SkipEnvVar
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$script:Utf8NoBom = [System.Text.UTF8Encoding]::new($false)
$script:ExitCode = 0
$script:ManagedStart = '# CODELK:MANAGED:START'
$script:ManagedEnd = '# CODELK:MANAGED:END'

function Stop-Global {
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

function Get-FileSha256Hex {
    param([string]$Path)
    if (-not [System.IO.File]::Exists($Path)) { return '' }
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

function Mask-Secret {
    param([string]$Value)
    if ([string]::IsNullOrEmpty($Value)) { return '(empty)' }
    if ($Value.Length -le 8) { return '********' }
    return ($Value.Substring(0, 4) + '****')
}

function Read-SecretsFile {
    param([string]$Path)
    $dict = New-Object System.Collections.Specialized.OrderedDictionary ([System.StringComparer]::Ordinal)
    if (-not [System.IO.File]::Exists($Path)) { return $dict }
    foreach ($raw in [System.IO.File]::ReadAllLines($Path, $script:Utf8NoBom)) {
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
        if ($k.Length -gt 0 -and $v.Length -gt 0) { $dict[$k] = $v }
    }
    return $dict
}

function Get-ConfigValue {
    param([object]$Secrets, [string]$Name)
    if ($null -eq $Secrets) { return '' }
    if ($Secrets.Contains($Name)) { return ([string]$Secrets[$Name]).Trim() }
    return ''
}

function ConvertTo-JsonText {
    param([object]$Value)
    $json = $Value | ConvertTo-Json -Depth 12
    $json = $json -replace "`r`n", "`n"
    if (-not $json.EndsWith("`n")) { $json = $json + "`n" }
    return $json
}

function ConvertTo-TomlString {
    param([string]$Value)
    $s = $Value.Replace('\', '\\').Replace('"', '\"')
    return ('"' + $s + '"')
}

# ---------------------------------------------------------------------------
# manifest
# ---------------------------------------------------------------------------
function Get-ManifestPaths {
    $dir = [System.IO.Path]::Combine($script:TargetHome, '.codelk-global')
    return [pscustomobject]@{
        Dir      = $dir
        Manifest = [System.IO.Path]::Combine($dir, 'manifest.json')
        Backup   = [System.IO.Path]::Combine($dir, 'backup')
    }
}

function Read-Manifest {
    $paths = Get-ManifestPaths
    if (-not [System.IO.File]::Exists($paths.Manifest)) { return $null }
    try {
        $text = Read-Text -Path $paths.Manifest
        if ([string]::IsNullOrWhiteSpace($text)) { return $null }
        return ($text | ConvertFrom-Json)
    } catch {
        return $null
    }
}

function Write-Manifest {
    param([object]$Manifest)
    $paths = Get-ManifestPaths
    Write-TextAtomic -Path $paths.Manifest -Content (ConvertTo-JsonText -Value $Manifest)
}

function Get-FileEntry {
    param([object]$Manifest, [string]$Rel)
    $files = Get-Prop -Object $Manifest -Name 'files'
    if ($null -eq $files) { return $null }
    foreach ($f in @($files)) {
        if ([string](Get-Prop -Object $f -Name 'rel') -ieq $Rel) { return $f }
    }
    return $null
}

function Get-EnvEntry {
    param([object]$Manifest, [string]$Name)
    $envs = Get-Prop -Object $Manifest -Name 'env'
    if ($null -eq $envs) { return $null }
    foreach ($e in @($envs)) {
        if ([string](Get-Prop -Object $e -Name 'name') -ieq $Name) { return $e }
    }
    return $null
}

function Get-RelHomePath {
    param([string]$Rel)
    $cur = $script:TargetHome
    foreach ($part in ($Rel -split '/')) {
        if ($part.Length -gt 0) { $cur = [System.IO.Path]::Combine($cur, $part) }
    }
    return $cur
}

function Backup-BeforeChange {
    param(
        [object]$Manifest,
        [string]$Rel,
        [string]$AbsPath
    )
    $entry = Get-FileEntry -Manifest $Manifest -Rel $Rel
    if ($null -ne $entry) { return $entry }
    $paths = Get-ManifestPaths
    $existed = [System.IO.File]::Exists($AbsPath)
    $backupName = ''
    if ($existed) {
        $backupName = ($Rel -replace '/', '__') + '.bak'
        $backupPath = [System.IO.Path]::Combine($paths.Backup, $backupName)
        if (-not [System.IO.Directory]::Exists($paths.Backup)) { [void][System.IO.Directory]::CreateDirectory($paths.Backup) }
        if (-not [System.IO.File]::Exists($backupPath)) {
            [System.IO.File]::Copy($AbsPath, $backupPath, $true)
        }
    }
    $newEntry = [pscustomobject][ordered]@{
        rel           = $Rel
        existed       = $existed
        backup        = $backupName
        installedHash = ''
    }
    $files = New-Object System.Collections.ArrayList
    $existing = Get-Prop -Object $Manifest -Name 'files'
    if ($null -ne $existing) { foreach ($f in @($existing)) { [void]$files.Add($f) } }
    [void]$files.Add($newEntry)
    Set-Prop -Object $Manifest -Name 'files' -Value ([object[]]$files.ToArray())
    return $newEntry
}

function Set-FileInstalled {
    param([object]$Entry, [string]$AbsPath)
    $h = Get-FileSha256Hex -Path $AbsPath
    Set-Prop -Object $Entry -Name 'installedHash' -Value ('sha256:' + $h)
}

function Get-Report {
    param([string]$Status, [string]$Rel, [string]$Detail)
    return ('{0,-8} {1,-28} {2}' -f $Status, $Rel, $Detail)
}

# ---------------------------------------------------------------------------
# 各工具的全域設定合併
# ---------------------------------------------------------------------------
function Update-ClaudeSettings {
    param([object]$Manifest, [object]$Secrets)
    $rel = '.claude/settings.json'
    $abs = Get-RelHomePath -Rel $rel
    $doc = $null
    if ([System.IO.File]::Exists($abs)) {
        try { $doc = (Read-Text -Path $abs) | ConvertFrom-Json } catch { Stop-Global ("{0} 無法解析為 JSON，拒絕覆寫。" -f $rel) }
    }
    if ($null -eq $doc) { $doc = [pscustomobject]@{} }

    $envObj = Get-Prop -Object $doc -Name 'env'
    if ($null -eq $envObj) { $envObj = [pscustomobject]@{} }
    $changed = New-Object System.Collections.ArrayList
    foreach ($key in @('ANTHROPIC_BASE_URL', 'ANTHROPIC_AUTH_TOKEN', 'ANTHROPIC_MODEL')) {
        $val = Get-ConfigValue -Secrets $Secrets -Name $key
        if ([string]::IsNullOrWhiteSpace($val)) { continue }
        $old = [string](Get-Prop -Object $envObj -Name $key)
        if ($old -ceq $val) { continue }
        Set-Prop -Object $envObj -Name $key -Value $val
        $show = $val
        if ($key -match '(?i)TOKEN|KEY|SECRET') { $show = Mask-Secret -Value $val }
        [void]$changed.Add(('{0}={1}' -f $key, $show))
    }
    Set-Prop -Object $doc -Name 'env' -Value $envObj
    if ($changed.Count -eq 0) {
        return [pscustomobject]@{ Status = 'UNCHANGED'; Rel = $rel; Detail = 'no changes' }
    }
    $detail = ($changed.ToArray() -join ', ')
    if ($Preview) { return [pscustomobject]@{ Status = 'UPDATE'; Rel = $rel; Detail = $detail + ' (preview)' } }
    $entry = Backup-BeforeChange -Manifest $Manifest -Rel $rel -AbsPath $abs
    Write-TextAtomic -Path $abs -Content (ConvertTo-JsonText -Value $doc)
    Set-FileInstalled -Entry $entry -AbsPath $abs
    return [pscustomobject]@{ Status = 'UPDATE'; Rel = $rel; Detail = $detail }
}

function Set-TomlTopLevelKey {
    param([string]$Text, [string]$Key, [string]$Value)
    $line = ('{0} = {1}' -f $Key, (ConvertTo-TomlString -Value $Value))
    $lines = @($Text -split "`n")
    $firstTable = -1
    $found = -1
    for ($i = 0; $i -lt $lines.Count; $i++) {
        $t = $lines[$i].Trim()
        if ($t.StartsWith('[')) { $firstTable = $i; break }
        if ($t -match ('^' + [regex]::Escape($Key) + '\s*=')) { $found = $i }
    }
    if ($found -ge 0) {
        $lines[$found] = $line
        return ($lines -join "`n")
    }
    if ($firstTable -ge 0) {
        $before = @($lines[0..($firstTable - 1)])
        $after = @($lines[$firstTable..($lines.Count - 1)])
        return ((@($before) + @($line) + @($after)) -join "`n")
    }
    $trimmed = $Text.TrimEnd([char[]]@("`r", "`n"))
    if ($trimmed.Length -eq 0) { return ($line + "`n") }
    return ($trimmed + "`n" + $line + "`n")
}

function Update-CodexConfig {
    param([object]$Manifest, [object]$Secrets)
    $rel = '.codex/config.toml'
    $abs = Get-RelHomePath -Rel $rel
    $oldText = ''
    if ([System.IO.File]::Exists($abs)) { $oldText = Read-Text -Path $abs }
    $baseUrl = Get-ConfigValue -Secrets $Secrets -Name 'OPENAI_BASE_URL'
    $model = Get-ConfigValue -Secrets $Secrets -Name 'CODEX_MODEL'
    if ([string]::IsNullOrWhiteSpace($model)) { $model = Get-ConfigValue -Secrets $Secrets -Name 'OPENAI_MODEL' }
    if ([string]::IsNullOrWhiteSpace($baseUrl) -and [string]::IsNullOrWhiteSpace($model)) {
        return [pscustomobject]@{ Status = 'UNCHANGED'; Rel = $rel; Detail = 'no changes' }
    }

    $changed = New-Object System.Collections.ArrayList
    $updated = $oldText
    if (-not [string]::IsNullOrWhiteSpace($model)) {
        $updated = Set-TomlTopLevelKey -Text $updated -Key 'model' -Value $model
        [void]$changed.Add('model=' + $model)
    }
    if (-not [string]::IsNullOrWhiteSpace($baseUrl)) {
        $updated = Set-TomlTopLevelKey -Text $updated -Key 'model_provider' -Value 'codelk'
        $block = @(
            $script:ManagedStart,
            '# 以下區塊由 install-global.ps1 生成，請勿手動編輯。',
            '[model_providers.codelk]',
            'name = "Codelk Gateway"',
            ('base_url = ' + (ConvertTo-TomlString -Value $baseUrl)),
            'env_key = "CODELK_API_KEY"',
            'wire_api = "responses"',
            $script:ManagedEnd
        ) -join "`n"
        $sIdx = $updated.IndexOf($script:ManagedStart, [System.StringComparison]::Ordinal)
        $eIdx = -1
        if ($sIdx -ge 0) { $eIdx = $updated.IndexOf($script:ManagedEnd, $sIdx, [System.StringComparison]::Ordinal) }
        if ($sIdx -ge 0 -and $eIdx -lt 0) { Stop-Global ('.codex/config.toml 受控區塊格式錯誤：找到 START 但找不到 END。') }
        if ($sIdx -lt 0 -and $updated.IndexOf($script:ManagedEnd, [System.StringComparison]::Ordinal) -ge 0) {
            Stop-Global '.codex/config.toml 受控區塊格式錯誤：找到 END 但找不到 START。'
        }
        if ($sIdx -ge 0) {
            $updated = $updated.Substring(0, $sIdx) + $block + $updated.Substring($eIdx + $script:ManagedEnd.Length)
        } else {
            $trimmed = $updated.TrimEnd([char[]]@("`r", "`n"))
            if ($trimmed.Length -gt 0) { $updated = $trimmed + "`n`n" + $block + "`n" } else { $updated = $block + "`n" }
        }
        [void]$changed.Add('model_providers.codelk.base_url=' + $baseUrl)
    }
    if ($updated -ceq $oldText) {
        return [pscustomobject]@{ Status = 'UNCHANGED'; Rel = $rel; Detail = 'no changes' }
    }
    $detail = ($changed.ToArray() -join ', ')
    if ($Preview) { return [pscustomobject]@{ Status = 'UPDATE'; Rel = $rel; Detail = $detail + ' (preview)' } }
    $entry = Backup-BeforeChange -Manifest $Manifest -Rel $rel -AbsPath $abs
    Write-TextAtomic -Path $abs -Content $updated
    Set-FileInstalled -Entry $entry -AbsPath $abs
    return [pscustomobject]@{ Status = 'UPDATE'; Rel = $rel; Detail = $detail }
}

function Update-GeminiSettings {
    param([object]$Manifest, [object]$Secrets)
    $rel = '.gemini/settings.json'
    $abs = Get-RelHomePath -Rel $rel
    $model = Get-ConfigValue -Secrets $Secrets -Name 'GEMINI_MODEL'
    if ([string]::IsNullOrWhiteSpace($model)) {
        return [pscustomobject]@{ Status = 'UNCHANGED'; Rel = $rel; Detail = 'no changes' }
    }
    $doc = $null
    if ([System.IO.File]::Exists($abs)) {
        try { $doc = (Read-Text -Path $abs) | ConvertFrom-Json } catch { Stop-Global ("{0} 無法解析為 JSON，拒絕覆寫。" -f $rel) }
    }
    if ($null -eq $doc) { $doc = [pscustomobject]@{} }
    $modelObj = Get-Prop -Object $doc -Name 'model'
    if ($null -eq $modelObj -or $modelObj -isnot [pscustomobject]) { $modelObj = [pscustomobject]@{} }
    $old = [string](Get-Prop -Object $modelObj -Name 'name')
    if ($old -ceq $model) {
        return [pscustomobject]@{ Status = 'UNCHANGED'; Rel = $rel; Detail = 'no changes' }
    }
    Set-Prop -Object $modelObj -Name 'name' -Value $model
    Set-Prop -Object $doc -Name 'model' -Value $modelObj
    if ($Preview) { return [pscustomobject]@{ Status = 'UPDATE'; Rel = $rel; Detail = ('model.name=' + $model + ' (preview)') } }
    $entry = Backup-BeforeChange -Manifest $Manifest -Rel $rel -AbsPath $abs
    Write-TextAtomic -Path $abs -Content (ConvertTo-JsonText -Value $doc)
    Set-FileInstalled -Entry $entry -AbsPath $abs
    return [pscustomobject]@{ Status = 'UPDATE'; Rel = $rel; Detail = ('model.name=' + $model) }
}

function Update-GeminiEnv {
    param([object]$Manifest, [object]$Secrets)
    $rel = '.gemini/.env'
    $abs = Get-RelHomePath -Rel $rel
    $keys = @('GOOGLE_GEMINI_BASE_URL', 'GEMINI_API_KEY', 'GEMINI_MODEL')
    $current = Read-SecretsFile -Path $abs
    $changed = New-Object System.Collections.ArrayList
    $out = New-Object System.Collections.ArrayList
    foreach ($k in $keys) {
        $val = Get-ConfigValue -Secrets $Secrets -Name $k
        if ([string]::IsNullOrWhiteSpace($val)) {
            if ($current.Contains($k)) { [void]$out.Add(('{0}={1}' -f $k, [string]$current[$k])) }
            continue
        }
        $old = ''
        if ($current.Contains($k)) { $old = [string]$current[$k] }
        if ($old -ceq $val) {
            [void]$out.Add(('{0}={1}' -f $k, $val))
        } else {
            [void]$out.Add(('{0}={1}' -f $k, $val))
            $show = $val
            if ($k -match '(?i)KEY|TOKEN|SECRET') { $show = Mask-Secret -Value $val }
            [void]$changed.Add(('{0}={1}' -f $k, $show))
        }
    }
    if ($changed.Count -eq 0) {
        return [pscustomobject]@{ Status = 'UNCHANGED'; Rel = $rel; Detail = 'no changes' }
    }
    $detail = ($changed.ToArray() -join ', ')
    if ($Preview) { return [pscustomobject]@{ Status = 'UPDATE'; Rel = $rel; Detail = $detail + ' (preview)' } }
    $entry = Backup-BeforeChange -Manifest $Manifest -Rel $rel -AbsPath $abs
    Write-TextAtomic -Path $abs -Content (($out.ToArray() -join "`n") + "`n")
    Set-FileInstalled -Entry $entry -AbsPath $abs
    return [pscustomobject]@{ Status = 'UPDATE'; Rel = $rel; Detail = $detail }
}

function Update-UserEnvVar {
    param([object]$Manifest, [string]$Name, [string]$Value)
    if ($SkipEnvVar -or [string]::IsNullOrWhiteSpace($Value)) {
        return [pscustomobject]@{ Status = 'SKIP'; Rel = ('env:' + $Name); Detail = 'not set' }
    }
    $cur = [Environment]::GetEnvironmentVariable($Name, 'User')
    $curStr = ''
    if ($null -ne $cur) { $curStr = [string]$cur }
    if ($curStr -ceq $Value) {
        return [pscustomobject]@{ Status = 'UNCHANGED'; Rel = ('env:' + $Name); Detail = 'already set' }
    }
    $detail = ('{0} -> {1}' -f (Mask-Secret -Value $curStr), (Mask-Secret -Value $Value))
    if ($Preview) { return [pscustomobject]@{ Status = 'UPDATE'; Rel = ('env:' + $Name); Detail = $detail + ' (preview)' } }
    $entry = Get-EnvEntry -Manifest $Manifest -Name $Name
    if ($null -eq $entry) {
        $entry = [pscustomobject][ordered]@{
            name          = $Name
            existed       = ($null -ne $cur)
            value         = $curStr
            installedHash = ''
        }
        $envs = New-Object System.Collections.ArrayList
        $existing = Get-Prop -Object $Manifest -Name 'env'
        if ($null -ne $existing) { foreach ($e in @($existing)) { [void]$envs.Add($e) } }
        [void]$envs.Add($entry)
        Set-Prop -Object $Manifest -Name 'env' -Value ([object[]]$envs.ToArray())
    }
    [Environment]::SetEnvironmentVariable($Name, $Value, 'User')
    Set-Prop -Object $entry -Name 'installedHash' -Value ('sha256:' + (Get-Sha256Hex -Text $Value))
    return [pscustomobject]@{ Status = 'UPDATE'; Rel = ('env:' + $Name); Detail = $detail }
}

# ---------------------------------------------------------------------------
# 還原
# ---------------------------------------------------------------------------
function Invoke-Uninstall {
    $manifest = Read-Manifest
    if ($null -eq $manifest) {
        Write-Output 'No manifest found - nothing to uninstall.'
        return
    }
    $paths = Get-ManifestPaths
    $skipped = 0
    $reports = New-Object System.Collections.ArrayList

    $envs = Get-Prop -Object $manifest -Name 'env'
    if ($null -ne $envs) {
        foreach ($e in @($envs)) {
            $name = [string](Get-Prop -Object $e -Name 'name')
            $cur = [Environment]::GetEnvironmentVariable($name, 'User')
            $curStr = ''
            if ($null -ne $cur) { $curStr = [string]$cur }
            $installedHash = [string](Get-Prop -Object $e -Name 'installedHash')
            if (-not $Force -and $installedHash -ne '' -and ('sha256:' + (Get-Sha256Hex -Text $curStr)) -ne $installedHash) {
                [void]$reports.Add((Get-Report -Status 'SKIP' -Rel ('env:' + $name) -Detail ('changed after install (now ' + (Mask-Secret -Value $curStr) + '); use -Force to restore')))
                $skipped++
                continue
            }
            if ([bool](Get-Prop -Object $e -Name 'existed')) {
                $oldVal = [string](Get-Prop -Object $e -Name 'value')
                [void]$reports.Add((Get-Report -Status 'RESTORE' -Rel ('env:' + $name) -Detail (Mask-Secret -Value $oldVal)))
                if (-not $Preview) { [Environment]::SetEnvironmentVariable($name, $oldVal, 'User') }
            } else {
                [void]$reports.Add((Get-Report -Status 'REMOVE' -Rel ('env:' + $name) -Detail 'user env var'))
                if (-not $Preview) { [Environment]::SetEnvironmentVariable($name, $null, 'User') }
            }
        }
    }

    $files = Get-Prop -Object $manifest -Name 'files'
    if ($null -ne $files) {
        foreach ($f in @($files)) {
            $rel = [string](Get-Prop -Object $f -Name 'rel')
            $abs = Get-RelHomePath -Rel $rel
            $installedHash = [string](Get-Prop -Object $f -Name 'installedHash')
            $curHash = 'sha256:' + (Get-FileSha256Hex -Path $abs)
            $modified = ([System.IO.File]::Exists($abs) -and $installedHash -ne '' -and $curHash -ne $installedHash)
            if (-not $Force -and $modified) {
                [void]$reports.Add((Get-Report -Status 'SKIP' -Rel $rel -Detail 'changed after install; use -Force to restore'))
                $skipped++
                continue
            }
            if ([bool](Get-Prop -Object $f -Name 'existed')) {
                $backupName = [string](Get-Prop -Object $f -Name 'backup')
                $backupPath = [System.IO.Path]::Combine($paths.Backup, $backupName)
                if ($backupName.Length -gt 0 -and [System.IO.File]::Exists($backupPath)) {
                    [void]$reports.Add((Get-Report -Status 'RESTORE' -Rel $rel -Detail 'from backup'))
                    if (-not $Preview) { [System.IO.File]::Copy($backupPath, $abs, $true) }
                } else {
                    [void]$reports.Add((Get-Report -Status 'SKIP' -Rel $rel -Detail 'backup missing'))
                    $skipped++
                }
            } else {
                if ([System.IO.File]::Exists($abs)) {
                    [void]$reports.Add((Get-Report -Status 'DELETE' -Rel $rel -Detail 'created by install'))
                    if (-not $Preview) { [System.IO.File]::Delete($abs) }
                } else {
                    [void]$reports.Add((Get-Report -Status 'DELETE' -Rel $rel -Detail '(already absent)'))
                }
            }
        }
    }

    foreach ($r in $reports) { Write-Output $r }
    if ($Preview) {
        Write-Output 'Preview only - nothing changed.'
        return
    }
    if ($skipped -gt 0) {
        Write-Output ('Uninstall incomplete: {0} item(s) kept. Manifest kept at {1}; re-run with -Force to override.' -f $skipped, $paths.Manifest)
        return
    }
    if ([System.IO.Directory]::Exists($paths.Dir)) {
        try { [System.IO.Directory]::Delete($paths.Dir, $true) } catch { }
    }
    Write-Output 'Uninstall done.'
}

# ---------------------------------------------------------------------------
# 主流程
# ---------------------------------------------------------------------------
try {
    if ([string]::IsNullOrWhiteSpace($TargetHome)) { $TargetHome = $env:USERPROFILE }
    if ([string]::IsNullOrWhiteSpace($TargetHome)) { Stop-Global '無法判定目標家目錄（請指定 -TargetHome）。' }
    $script:TargetHome = [System.IO.Path]::GetFullPath($TargetHome)
    if (-not [System.IO.Directory]::Exists($script:TargetHome)) {
        Stop-Global ('目標家目錄不存在：{0}' -f $script:TargetHome)
    }

    if ($Uninstall) {
        Invoke-Uninstall
        exit $script:ExitCode
    }

    if ([string]::IsNullOrWhiteSpace($SecretsPath)) {
        $repoRoot = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
        $SecretsPath = [System.IO.Path]::Combine([System.IO.Path]::Combine([System.IO.Path]::Combine($repoRoot, '.codelk'), 'local'), 'secrets.env')
    }
    $SecretsPath = [System.IO.Path]::GetFullPath($SecretsPath)
    if (-not [System.IO.File]::Exists($SecretsPath)) {
        Stop-Global ('找不到金鑰來源：{0}（請先建立 .codelk/local/secrets.env 或以 -SecretsPath 指定）' -f $SecretsPath)
    }
    $secrets = Read-SecretsFile -Path $SecretsPath

    $manifest = Read-Manifest
    if ($null -eq $manifest) {
        $manifest = [pscustomobject][ordered]@{
            schema      = 'codelk-global.v1'
            installedAt = (ConvertTo-IsoUtc -Time (Get-Date))
            targetHome  = $script:TargetHome
            files       = [object[]]@()
            env         = [object[]]@()
        }
    }

    $results = New-Object System.Collections.ArrayList
    [void]$results.Add((Update-ClaudeSettings -Manifest $manifest -Secrets $secrets))
    [void]$results.Add((Update-CodexConfig -Manifest $manifest -Secrets $secrets))
    [void]$results.Add((Update-GeminiSettings -Manifest $manifest -Secrets $secrets))
    [void]$results.Add((Update-GeminiEnv -Manifest $manifest -Secrets $secrets))

    $codexKey = Get-ConfigValue -Secrets $secrets -Name 'CODELK_API_KEY'
    if ([string]::IsNullOrWhiteSpace($codexKey)) { $codexKey = Get-ConfigValue -Secrets $secrets -Name 'OPENAI_API_KEY' }
    [void]$results.Add((Update-UserEnvVar -Manifest $manifest -Name 'CODELK_API_KEY' -Value $codexKey))

    $changed = 0
    foreach ($r in $results) {
        Write-Output (Get-Report -Status $r.Status -Rel $r.Rel -Detail $r.Detail)
        if ($r.Status -eq 'UPDATE') { $changed++ }
    }

    if ($Preview) {
        Write-Output 'Preview only - nothing changed.'
    } else {
        Write-Manifest -Manifest $manifest
        Write-Output ('Manifest  : {0}' -f (Get-ManifestPaths).Manifest)
        Write-Output ('Changed   : {0} item(s)' -f $changed)
    }
} catch {
    $script:ExitCode = 1
    [Console]::Error.WriteLine('ERROR: ' + $_.Exception.Message)
}

exit $script:ExitCode
