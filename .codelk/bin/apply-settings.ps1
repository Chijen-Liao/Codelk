#Requires -Version 5.1
<#
.SYNOPSIS
  Codelk 設定同步器：專案級互斥鎖 + 會話檢查 + AGENTS.md 受控規則索引 + 三工具 MCP 合併渲染。
.DESCRIPTION
  階段一：
    - 取得 .codelk/local/.sync.lock（陳舊鎖回收、200ms×2s 輪詢、-LockHeld 重入）
    - 檢查 render-state.json 的 activeSessions：獨立執行時若有存活會話即拒絕；順手清除陳舊紀錄
    - 掃描 .codelk/rules/*.md（根層級）生成 AGENTS.md 的 CODELK:MANAGED 受控區塊
    - 更新 render-state.json 的 rulesIndex 欄位（指紋、受控區塊雜湊、檔案清單）
    - -RefreshRulesOnly：只更新 AGENTS.md 區塊與 rulesIndex，不觸碰 render 欄位
  階段二：
    - 讀取 .codelk/settings/mcp.json，驗證 ${VAR} 佔位符（缺值僅黃色警告；絕不寫入明文）
    - 合併寫入三工具 MCP 設定（保留各自既有欄位，源碼中不含任何機密展開）：
        .claude/.claude.json   頂層 mcpServers（env 保留 ${VAR}）
        .gemini/settings.json  頂層 mcpServers（env 保留 ${VAR}）
        .codex/config.toml     受控區塊 # CODELK:MANAGED:START/END；${VAR} 轉為 env_vars
    - 計算輸入（mcp.json）與三份產物受控內容的 SHA-256，記入 render-state.json 的 render 欄位
.PARAMETER LockHeld
  呼叫方已持有 .sync.lock；驗證鎖檔存在後沿用，不釋放，並略過自身的活躍會話檢查。
.PARAMETER RefreshRulesOnly
  僅刷新 AGENTS.md 受控區塊與 rulesIndex 欄位。
#>
[CmdletBinding()]
param(
    [switch]$LockHeld,
    [switch]$RefreshRulesOnly
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$script:Utf8NoBom = [System.Text.UTF8Encoding]::new($false)
$script:ExitCode = 0
$script:AcquiredLock = $false
$script:LockPath = ''
$script:Root = ''
$script:RendererVersion = '1.0.0'
$script:Warnings = New-Object System.Collections.ArrayList
$script:PlaceholderPattern = '\$\{([A-Za-z_][A-Za-z0-9_]*)\}'

function Add-Warn {
    param([string]$Message)
    [void]$script:Warnings.Add($Message)
}

function Stop-Apply {
    param([string]$Message)
    throw $Message
}

function Get-Prop {
    param(
        [object]$Object,
        [string]$Name
    )
    if ($null -eq $Object) { return $null }
    $p = $Object.PSObject.Properties[$Name]
    if ($null -eq $p) { return $null }
    return $p.Value
}

function Set-Prop {
    param(
        [object]$Object,
        [string]$Name,
        [object]$Value
    )
    [void]$Object.PSObject.Properties.Remove($Name)
    $Object | Add-Member -MemberType NoteProperty -Name $Name -Value $Value -Force
}

function Read-Text {
    param([string]$Path)
    return [System.IO.File]::ReadAllText($Path, $script:Utf8NoBom)
}

function Write-TextAtomic {
    param(
        [string]$Path,
        [string]$Content
    )
    $dir = [System.IO.Path]::GetDirectoryName($Path)
    if (-not [string]::IsNullOrEmpty($dir) -and -not [System.IO.Directory]::Exists($dir)) {
        [void][System.IO.Directory]::CreateDirectory($dir)
    }
    $tmp = [System.IO.Path]::Combine($dir, ('.' + [System.IO.Path]::GetFileName($Path) + '.tmp.' + $PID))
    [System.IO.File]::WriteAllText($tmp, $Content, $script:Utf8NoBom)
    try {
        if ([System.IO.File]::Exists($Path)) {
            # File.Replace 需要非空備份路徑（.NET Framework 不接受 null）；替換後立即刪除備份
            $bak = [System.IO.Path]::Combine($dir, ('.' + [System.IO.Path]::GetFileName($Path) + '.replace.' + $PID))
            [System.IO.File]::Replace($tmp, $Path, $bak)
            if ([System.IO.File]::Exists($bak)) {
                [System.IO.File]::Delete($bak)
            }
        } else {
            [System.IO.File]::Move($tmp, $Path)
        }
    } catch {
        if ([System.IO.File]::Exists($tmp)) {
            [System.IO.File]::Delete($tmp)
        }
        throw
    }
}

function Get-Sha256Hex {
    param([string]$Text)
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try {
        $bytes = $script:Utf8NoBom.GetBytes($Text)
        $hash = $sha.ComputeHash($bytes)
        return ([System.BitConverter]::ToString($hash) -replace '-', '').ToLowerInvariant()
    } finally {
        $sha.Dispose()
    }
}

function Get-FileSha256 {
    param([string]$Path)
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try {
        $bytes = [System.IO.File]::ReadAllBytes($Path)
        $hash = $sha.ComputeHash($bytes)
        return ([System.BitConverter]::ToString($hash) -replace '-', '').ToLowerInvariant()
    } finally {
        $sha.Dispose()
    }
}

function ConvertTo-IsoUtc {
    param([datetime]$Time)
    return $Time.ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ss.fffZ')
}

function Get-IsoString {
    # PS 7 的 ConvertFrom-Json 會把 ISO 日期字串轉成 DateTime；統一正規化為 UTC ISO 字串
    param([object]$Value)
    if ($null -eq $Value) { return '' }
    if ($Value -is [datetime]) {
        return (ConvertTo-IsoUtc -Time ([datetime]$Value))
    }
    if ($Value -is [datetimeoffset]) {
        return ([datetimeoffset]$Value).UtcDateTime.ToString('yyyy-MM-ddTHH:mm:ss.fffZ')
    }
    return [string]$Value
}

function Get-ProcessStartIso {
    param([int]$ProcessId)
    $proc = $null
    try {
        $proc = Get-Process -Id $ProcessId -ErrorAction SilentlyContinue
    } catch {
        return $null
    }
    if ($null -eq $proc) { return $null }
    try {
        return ConvertTo-IsoUtc -Time $proc.StartTime
    } catch {
        return $null
    }
}

function Test-ProcessAlive {
    param(
        [object]$ProcessId,
        [string]$StartIso
    )
    if ($null -eq $ProcessId) { return $false }
    $idNum = 0
    if (-not [int]::TryParse([string]$ProcessId, [ref]$idNum)) { return $false }
    $actual = Get-ProcessStartIso -ProcessId $idNum
    if ($null -eq $actual) { return $false }
    if ([string]::IsNullOrWhiteSpace($StartIso)) { return $true }
    return ($actual -eq $StartIso)
}

# ---------------------------------------------------------------------------
# 專案級互斥鎖
# ---------------------------------------------------------------------------
function Enter-CodelkLock {
    param([string]$Path, [string]$Operation)
    $dir = [System.IO.Path]::GetDirectoryName($Path)
    if (-not [System.IO.Directory]::Exists($dir)) {
        [void][System.IO.Directory]::CreateDirectory($dir)
    }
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
            } catch {
                $parsed = $false
            }
            if ($parsed -and (Test-ProcessAlive -ProcessId $holderPid -StartIso $holderStart)) {
                if ((Get-Date) -ge $deadline) {
                    Stop-Apply ("取得鎖逾時：目前由 {0}（pid {1}）持有，請稍後再試。" -f $holderOp, $holderPid)
                }
                Start-Sleep -Milliseconds 200
                continue
            }
            # 陳舊或損壞的鎖：回收
            try {
                [System.IO.File]::Delete($Path)
            } catch {
                # 可能已被其他進程移除；下一輪重試
            }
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
            if ([System.IO.File]::Exists($tmp)) {
                [System.IO.File]::Delete($tmp)
            }
            Start-Sleep -Milliseconds 50
        }
    }
}

function Exit-CodelkLock {
    if ($script:AcquiredLock -and [System.IO.File]::Exists($script:LockPath)) {
        try {
            [System.IO.File]::Delete($script:LockPath)
        } catch {
            # 忽略釋放失敗
        }
    }
    $script:AcquiredLock = $false
}

# ---------------------------------------------------------------------------
# render-state.json
# ---------------------------------------------------------------------------
function Get-StatePath {
    return [System.IO.Path]::Combine([System.IO.Path]::Combine([System.IO.Path]::Combine($script:Root, '.codelk'), 'local'), 'render-state.json')
}

function Read-RenderState {
    $path = Get-StatePath
    if (-not [System.IO.File]::Exists($path)) {
        return [pscustomobject]@{}
    }
    $text = Read-Text -Path $path
    if ([string]::IsNullOrWhiteSpace($text)) {
        return [pscustomobject]@{}
    }
    $doc = $text | ConvertFrom-Json
    if ($null -eq $doc) {
        return [pscustomobject]@{}
    }
    # 正規化 activeSessions 的 processStartTime，避免 PS 7 的 DateTime 轉換造成格式漂移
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

# ---------------------------------------------------------------------------
# AGENTS.md 受控區塊
# ---------------------------------------------------------------------------
$script:ManagedStart = '<!-- CODELK:MANAGED:START -->'
$script:ManagedEnd = '<!-- CODELK:MANAGED:END -->'

function Get-RuleFiles {
    $rulesDir = [System.IO.Path]::Combine([System.IO.Path]::Combine($script:Root, '.codelk'), 'rules')
    if (-not [System.IO.Directory]::Exists($rulesDir)) {
        return @()
    }
    $files = [System.IO.Directory]::GetFiles($rulesDir)
    $rel = New-Object System.Collections.ArrayList
    foreach ($f in $files) {
        $name = [System.IO.Path]::GetFileName($f)
        if ($name.EndsWith('.md', [System.StringComparison]::OrdinalIgnoreCase)) {
            [void]$rel.Add(('.codelk/rules/' + $name))
        }
    }
    return @($rel.ToArray() | Sort-Object)
}

function Build-ManagedBlock {
    param([string[]]$RuleFiles)
    $lines = New-Object System.Collections.ArrayList
    [void]$lines.Add($script:ManagedStart)
    [void]$lines.Add('## Active Governance & Rules')
    [void]$lines.Add('')
    [void]$lines.Add('Before starting any task, you MUST read the following rule files in priority order (later rules override earlier ones on conflict):')
    [void]$lines.Add('')
    if ($null -eq $RuleFiles -or $RuleFiles.Count -eq 0) {
        [void]$lines.Add('(No rule files found under `.codelk/rules/`.)')
    } else {
        $i = 1
        foreach ($rf in $RuleFiles) {
            [void]$lines.Add(('{0}. `{1}`' -f $i, $rf))
            $i++
        }
    }
    [void]$lines.Add($script:ManagedEnd)
    return ($lines.ToArray() -join "`n")
}

function Update-AgentsManagedBlock {
    param([string]$BlockText)
    $path = [System.IO.Path]::Combine($script:Root, 'AGENTS.md')
    $original = ''
    if ([System.IO.File]::Exists($path)) {
        $original = Read-Text -Path $path
    }
    $nl = "`n"
    if ($original.Contains("`r`n")) { $nl = "`r`n" }
    $rendered = $BlockText -replace "`r`n", "`n"
    if ($nl -ne "`n") { $rendered = $rendered -replace "`n", $nl }

    $startIdx = $original.IndexOf($script:ManagedStart, [System.StringComparison]::Ordinal)
    $endIdx = -1
    if ($startIdx -ge 0) {
        $endIdx = $original.IndexOf($script:ManagedEnd, $startIdx, [System.StringComparison]::Ordinal)
    }
    if ($startIdx -ge 0 -and $endIdx -lt 0) {
        Stop-Apply 'AGENTS.md 受控區塊格式錯誤：找到 START 但找不到 END。'
    }
    if ($startIdx -lt 0 -and $original.IndexOf($script:ManagedEnd, [System.StringComparison]::Ordinal) -ge 0) {
        Stop-Apply 'AGENTS.md 受控區塊格式錯誤：找到 END 但找不到 START。'
    }

    if ($startIdx -ge 0) {
        $tail = $endIdx + $script:ManagedEnd.Length
        $updated = $original.Substring(0, $startIdx) + $rendered + $original.Substring($tail)
    } else {
        $trimmed = $original.TrimEnd([char[]]@("`r", "`n"))
        if ($trimmed.Length -gt 0) {
            $updated = $trimmed + $nl + $nl + $rendered + $nl
        } else {
            $updated = $rendered + $nl
        }
    }

    if ($updated -ceq $original -and [System.IO.File]::Exists($path)) {
        return $false
    }
    Write-TextAtomic -Path $path -Content $updated
    return $true
}

function Get-RulesIndex {
    param([string[]]$RuleFiles)
    $entries = New-Object System.Collections.ArrayList
    foreach ($rf in $RuleFiles) {
        $abs = [System.IO.Path]::Combine($script:Root, ($rf -replace '/', [System.IO.Path]::DirectorySeparatorChar))
        $hash = ''
        if ([System.IO.File]::Exists($abs)) {
            $hash = Get-FileSha256 -Path $abs
        }
        [void]$entries.Add(($rf + ':' + $hash))
    }
    $fingerprintText = ($entries.ToArray() -join "`n")
    return [pscustomobject][ordered]@{
        files       = [object[]]@($RuleFiles)
        fingerprint = ('sha256:' + (Get-Sha256Hex -Text $fingerprintText))
    }
}

# ---------------------------------------------------------------------------
# 階段二：三工具 MCP 合併渲染
# ---------------------------------------------------------------------------
$script:TomlManagedStart = '# CODELK:MANAGED:START'
$script:TomlManagedEnd = '# CODELK:MANAGED:END'

function ConvertTo-JsonText {
    param([object]$Value)
    $json = $Value | ConvertTo-Json -Depth 12
    $json = $json -replace "`r`n", "`n"
    if (-not $json.EndsWith("`n")) { $json = $json + "`n" }
    return $json
}

function Get-PlaceholderName {
    # 若字串為 "${VAR}" 則回傳 VAR，否則回傳空字串
    param([string]$Value)
    if ($null -eq $Value) { return '' }
    $m = [regex]::Match($Value, '^\$\{([A-Za-z_][A-Za-z0-9_]*)\}$')
    if ($m.Success) { return $m.Groups[1].Value }
    return ''
}

function Get-SecretsKeys {
    $path = [System.IO.Path]::Combine([System.IO.Path]::Combine([System.IO.Path]::Combine($script:Root, '.codelk'), 'local'), 'secrets.env')
    $keys = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::Ordinal)
    if (-not [System.IO.File]::Exists($path)) {
        return $keys
    }
    foreach ($raw in ([System.IO.File]::ReadAllLines($path, $script:Utf8NoBom))) {
        $line = $raw.Trim()
        if ($line.Length -eq 0) { continue }
        if ($line.StartsWith('#')) { continue }
        $eq = $line.IndexOf('=')
        if ($eq -lt 1) { continue }
        $k = $line.Substring(0, $eq).Trim()
        $v = $line.Substring($eq + 1).Trim()
        if ($k.Length -gt 0 -and $v.Length -gt 0) {
            [void]$keys.Add($k)
        }
    }
    return $keys
}

function Get-McpSource {
    $path = [System.IO.Path]::Combine([System.IO.Path]::Combine([System.IO.Path]::Combine($script:Root, '.codelk'), 'settings'), 'mcp.json')
    if (-not [System.IO.File]::Exists($path)) {
        return [pscustomobject]@{ Exists = $false; Servers = [pscustomobject]@{}; InputHash = '' }
    }
    $text = Read-Text -Path $path
    $doc = $null
    try {
        $doc = $text | ConvertFrom-Json
    } catch {
        Stop-Apply ('.codelk/settings/mcp.json 無法解析：{0}' -f $_.Exception.Message)
    }
    $servers = Get-Prop -Object $doc -Name 'mcpServers'
    if ($null -eq $servers) {
        $servers = [pscustomobject]@{}
    }
    return [pscustomobject]@{
        Exists    = $true
        Servers   = $servers
        InputHash = 'sha256:' + (Get-Sha256Hex -Text $text)
    }
}

function Get-MissingPlaceholders {
    param([object]$Servers)
    $missing = New-Object System.Collections.ArrayList
    $secretKeys = Get-SecretsKeys
    foreach ($sp in $Servers.PSObject.Properties) {
        $entry = $sp.Value
        foreach ($field in @('env', 'headers')) {
            $map = Get-Prop -Object $entry -Name $field
            if ($null -eq $map) { continue }
            foreach ($mp in $map.PSObject.Properties) {
                $val = [string]$mp.Value
                foreach ($m in [regex]::Matches($val, $script:PlaceholderPattern)) {
                    $name = $m.Groups[1].Value
                    $hasSecret = $secretKeys.Contains($name)
                    $hasEnv = -not [string]::IsNullOrEmpty([System.Environment]::GetEnvironmentVariable($name))
                    if (-not $hasSecret -and -not $hasEnv -and -not $missing.Contains($name)) {
                        [void]$missing.Add($name)
                    }
                }
            }
        }
    }
    return @($missing.ToArray())
}

function ConvertTo-McpEntryForJson {
    # 將中性 mcp.json 的單一 server 定義轉為 Claude/Gemini 可接受的結構（保留 ${VAR} 原樣）
    param([string]$Name, [object]$Entry)
    $out = [ordered]@{}
    $cmd = Get-Prop -Object $Entry -Name 'command'
    $url = Get-Prop -Object $Entry -Name 'url'
    $type = [string](Get-Prop -Object $Entry -Name 'type')
    if ($null -ne $cmd) {
        if ($type -ne '') { $out['type'] = $type } else { $out['type'] = 'stdio' }
        $out['command'] = [string]$cmd
        $args = Get-Prop -Object $Entry -Name 'args'
        $argList = New-Object System.Collections.ArrayList
        if ($null -ne $args) { foreach ($a in @($args)) { [void]$argList.Add([string]$a) } }
        $out['args'] = [object[]]$argList.ToArray()
        $envMap = Get-Prop -Object $Entry -Name 'env'
        $envOut = [ordered]@{}
        if ($null -ne $envMap) { foreach ($p in $envMap.PSObject.Properties) { $envOut[$p.Name] = [string]$p.Value } }
        $out['env'] = [pscustomobject]$envOut
    } elseif ($null -ne $url) {
        if ($type -ne '') { $out['type'] = $type } else { $out['type'] = 'http' }
        $out['url'] = [string]$url
        $hdr = Get-Prop -Object $Entry -Name 'headers'
        if ($null -ne $hdr) {
            $hdrOut = [ordered]@{}
            foreach ($p in $hdr.PSObject.Properties) { $hdrOut[$p.Name] = [string]$p.Value }
            $out['headers'] = [pscustomobject]$hdrOut
        }
    } else {
        return $null
    }
    return [pscustomobject]$out
}

function ConvertTo-JsonToolObject {
    param([string]$Tool, [object]$Servers)
    $out = [ordered]@{}
    foreach ($sp in $Servers.PSObject.Properties) {
        $name = $sp.Name
        $entry = $sp.Value
        $cmd = Get-Prop -Object $entry -Name 'command'
        $url = Get-Prop -Object $entry -Name 'url'
        if ($null -eq $cmd -and $null -eq $url) {
            Add-Warn ('{0}: MCP server {1} 缺少 command 或 url，已略過。' -f $Tool, $name)
            continue
        }
        if ($null -ne $url -and $Tool -eq 'gemini') {
            $hasType = ($null -ne (Get-Prop -Object $entry -Name 'type'))
            if (-not $hasType) {
                $wrapped = [pscustomobject]@{}
                foreach ($p in $entry.PSObject.Properties) { Set-Prop -Object $wrapped -Name $p.Name -Value $p.Value }
                Set-Prop -Object $wrapped -Name 'type' -Value 'http'
                $entry = $wrapped
            }
        }
        $converted = ConvertTo-McpEntryForJson -Name $name -Entry $entry
        if ($null -eq $converted) { continue }
        $out[$name] = $converted
    }
    return [pscustomobject]$out
}

function Render-JsonToolSettings {
    param(
        [string]$RelPath,
        [string]$Tool,
        [object]$Servers
    )
    $abs = [System.IO.Path]::Combine($script:Root, ($RelPath -replace '/', [System.IO.Path]::DirectorySeparatorChar))
    $exists = [System.IO.File]::Exists($abs)
    $doc = $null
    if ($exists) {
        $text = Read-Text -Path $abs
        if (-not [string]::IsNullOrWhiteSpace($text)) {
            try {
                $doc = $text | ConvertFrom-Json
            } catch {
                Stop-Apply ('{0} 無法解析為 JSON，拒絕覆寫：{1}' -f $RelPath, $_.Exception.Message)
            }
        }
    }
    if ($null -eq $doc) { $doc = [pscustomobject]@{} }

    $rendered = ConvertTo-JsonToolObject -Tool $Tool -Servers $Servers
    Set-Prop -Object $doc -Name 'mcpServers' -Value $rendered

    $newText = ConvertTo-JsonText -Value $doc
    $managedText = ConvertTo-JsonText -Value $rendered
    $oldText = ''
    if ($exists) { $oldText = Read-Text -Path $abs }
    if ($exists -and ($newText -ceq $oldText)) {
        $fileHash = Get-FileSha256 -Path $abs
        return [pscustomobject]@{ RelPath = $RelPath; Status = 'UNCHANGED'; FileHash = ('sha256:' + $fileHash); ManagedHash = ('sha256:' + (Get-Sha256Hex -Text $managedText)) }
    }
    if (-not $exists -and (DocIsEmpty -Doc $doc -Rendered $rendered)) {
        return [pscustomobject]@{ RelPath = $RelPath; Status = 'UNCHANGED'; FileHash = ('sha256:' + (Get-Sha256Hex -Text $newText)); ManagedHash = ('sha256:' + (Get-Sha256Hex -Text $managedText)) }
    }
    Write-TextAtomic -Path $abs -Content $newText
    $status = 'CREATED'
    if ($exists) { $status = 'UPDATED' }
    return [pscustomobject]@{ RelPath = $RelPath; Status = $status; FileHash = ('sha256:' + (Get-Sha256Hex -Text $newText)); ManagedHash = ('sha256:' + (Get-Sha256Hex -Text $managedText)) }
}

function DocIsEmpty {
    param([object]$Doc, [object]$Rendered)
    if ($null -ne $Rendered -and @($Rendered.PSObject.Properties).Count -gt 0) { return $false }
    return (@($Doc.PSObject.Properties).Count -le 1)
}

function ConvertTo-TomlString {
    param([string]$Value)
    $s = $Value.Replace('\', '\\').Replace('"', '\"')
    $s = $s -replace "`r", '\r'
    $s = $s -replace "`n", '\n'
    $s = $s -replace "`t", '\t'
    return ('"' + $s + '"')
}

function ConvertTo-TomlKey {
    param([string]$Key)
    if ($Key -match '^[A-Za-z0-9_-]+$') { return $Key }
    return (ConvertTo-TomlString -Value $Key)
}

function Get-TomlKeyRegex {
    # 產出可匹配 [mcp_servers.<name>] 表頭的 regex 片段（接受裸鍵或引號鍵）
    param([string]$Key)
    $esc = [regex]::Escape($Key).Replace('\ ', '\ ')
    $bare = $esc
    $quoted = '"' + $esc + '"'
    return '(?:' + $bare + '|' + $quoted + ')'
}

function Get-TomlUnmanagedServers {
    # 掃描受控區塊外的手寫 [mcp_servers.<name>] 表頭，回傳名稱集合
    param([string]$Text)
    $set = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::Ordinal)
    $hasManaged = $false
    $outside = $Text
    $sIdx = $Text.IndexOf($script:TomlManagedStart, [System.StringComparison]::Ordinal)
    if ($sIdx -ge 0) {
        $eIdx = $Text.IndexOf($script:TomlManagedEnd, $sIdx, [System.StringComparison]::Ordinal)
        if ($eIdx -ge 0) {
            $outside = $Text.Substring(0, $sIdx) + $Text.Substring($eIdx + $script:TomlManagedEnd.Length)
            $hasManaged = $true
        }
    }
    foreach ($line in ($outside -split "`n")) {
        $t = $line.Trim()
        if (-not $t.StartsWith('[')) { continue }
        $m = [regex]::Match($t, '^\[\[\s*mcp_servers\.([^\]]+?)\s*\]\]$')
        if (-not $m.Success) {
            $m = [regex]::Match($t, '^\[\s*mcp_servers\.([^\]]+?)\s*\]$')
        }
        if (-not $m.Success) { continue }
        $rawKey = $m.Groups[1].Value.Trim()
        # 只取第一段（表頭可能是 mcp_servers.<name> 或 mcp_servers.<name>.env）
        $name = ''
        if ($rawKey.StartsWith('"')) {
            $q = [regex]::Match($rawKey, '^"((?:[^"\\]|\\.)*)"')
            if ($q.Success) {
                $name = $q.Groups[1].Value.Replace('\"', '"').Replace('\\', '\')
            }
        } else {
            $dot = $rawKey.IndexOf('.')
            if ($dot -ge 0) { $name = $rawKey.Substring(0, $dot) } else { $name = $rawKey }
            $name = $name.Trim()
        }
        if ($name.Length -gt 0) { [void]$set.Add($name) }
    }
    return [pscustomobject]@{ Unmanaged = $set; HasManaged = $hasManaged; Outside = $outside }
}

function Build-CodexManagedBlock {
    param([object]$Servers)
    $lines = New-Object System.Collections.ArrayList
    [void]$lines.Add($script:TomlManagedStart)
    [void]$lines.Add('# 以下區塊由 .codelk/bin/apply-settings.ps1 依 .codelk/settings/mcp.json 生成，請勿手動編輯。')
    foreach ($sp in $Servers.PSObject.Properties) {
        $name = $sp.Name
        $entry = $sp.Value
        $cmd = Get-Prop -Object $entry -Name 'command'
        $url = Get-Prop -Object $entry -Name 'url'
        if ($null -eq $cmd -and $null -eq $url) {
            Add-Warn ('codex: MCP server {0} 缺少 command 或 url，已略過。' -f $name)
            continue
        }
        $key = ConvertTo-TomlKey -Key $name
        if ($null -ne $url) {
            [void]$lines.Add('')
            [void]$lines.Add(('[mcp_servers.{0}]' -f $key))
            [void]$lines.Add(('url = {0}' -f (ConvertTo-TomlString -Value ([string]$url))))
            $bearer = Get-Prop -Object $entry -Name 'bearer_token_env_var'
            if ($null -ne $bearer -and ([string]$bearer).Length -gt 0) {
                [void]$lines.Add(('bearer_token_env_var = {0}' -f (ConvertTo-TomlString -Value ([string]$bearer))))
            }
            continue
        }
        [void]$lines.Add('')
        [void]$lines.Add(('[mcp_servers.{0}]' -f $key))
        [void]$lines.Add(('command = {0}' -f (ConvertTo-TomlString -Value ([string]$cmd))))
        $args = Get-Prop -Object $entry -Name 'args'
        $argList = New-Object System.Collections.ArrayList
        if ($null -ne $args) { foreach ($a in @($args)) { [void]$argList.Add((ConvertTo-TomlString -Value ([string]$a))) } }
        [void]$lines.Add(('args = [{0}]' -f ($argList.ToArray() -join ', ')))

        $envVars = New-Object System.Collections.ArrayList
        $literalEnv = New-Object System.Collections.ArrayList
        $envMap = Get-Prop -Object $entry -Name 'env'
        if ($null -ne $envMap) {
            foreach ($p in $envMap.PSObject.Properties) {
                $val = [string]$p.Value
                $ph = Get-PlaceholderName -Value $val
                if ($ph -ne '') {
                    if (-not $envVars.Contains($ph)) { [void]$envVars.Add($ph) }
                } else {
                    [void]$literalEnv.Add([pscustomobject]@{ Key = $p.Name; Value = $val })
                }
            }
        }
        if ($envVars.Count -gt 0) {
            $quotedVars = New-Object System.Collections.ArrayList
            foreach ($ev in $envVars) { [void]$quotedVars.Add((ConvertTo-TomlString -Value $ev)) }
            [void]$lines.Add(('env_vars = [{0}]' -f ($quotedVars.ToArray() -join ', ')))
        }
        if ($literalEnv.Count -gt 0) {
            [void]$lines.Add('')
            [void]$lines.Add(('[mcp_servers.{0}.env]' -f $key))
            foreach ($le in $literalEnv) {
                [void]$lines.Add(('{0} = {1}' -f (ConvertTo-TomlKey -Key $le.Key), (ConvertTo-TomlString -Value $le.Value)))
            }
        }
    }
    [void]$lines.Add($script:TomlManagedEnd)
    return ($lines.ToArray() -join "`n")
}

function Render-CodexConfig {
    param(
        [string]$RelPath,
        [object]$Servers
    )
    $abs = [System.IO.Path]::Combine($script:Root, ($RelPath -replace '/', [System.IO.Path]::DirectorySeparatorChar))
    $exists = [System.IO.File]::Exists($abs)
    $oldText = ''
    if ($exists) { $oldText = Read-Text -Path $abs }
    $oldNl = "`n"
    if ($oldText.Contains("`r`n")) { $oldNl = "`r`n" }

    # 偵測受控區塊外的手寫同名 server；同名者跳過（避免 TOML 重複表名）
    # 注意：PowerShell 變數大小寫不敏感，區域變數不可命名為 $servers（會與參數 $Servers 衝突）
    $oldScan = Get-TomlUnmanagedServers -Text $oldText
    $keptServers = [pscustomobject]@{}
    foreach ($sp in $Servers.PSObject.Properties) {
        if ($oldScan.Unmanaged.Contains($sp.Name)) {
            Add-Warn ('.codex/config.toml 受控區塊外已存在手寫 [mcp_servers.{0}]，已略過此 server。' -f $sp.Name)
            continue
        }
        Set-Prop -Object $keptServers -Name $sp.Name -Value $sp.Value
    }

    $block = (Build-CodexManagedBlock -Servers $keptServers) -replace "`r`n", "`n"
    if ($oldNl -ne "`n") { $block = $block -replace "`n", $oldNl }

    $sIdx = $oldText.IndexOf($script:TomlManagedStart, [System.StringComparison]::Ordinal)
    $eIdx = -1
    if ($sIdx -ge 0) {
        $eIdx = $oldText.IndexOf($script:TomlManagedEnd, $sIdx, [System.StringComparison]::Ordinal)
    }
    if ($sIdx -ge 0 -and $eIdx -lt 0) {
        Stop-Apply '.codex/config.toml 受控區塊格式錯誤：找到 START 但找不到 END。'
    }
    if ($sIdx -lt 0 -and $oldText.IndexOf($script:TomlManagedEnd, [System.StringComparison]::Ordinal) -ge 0) {
        Stop-Apply '.codex/config.toml 受控區塊格式錯誤：找到 END 但找不到 START。'
    }

    if ($sIdx -ge 0) {
        $tail = $eIdx + $script:TomlManagedEnd.Length
        $updated = $oldText.Substring(0, $sIdx) + $block + $oldText.Substring($tail)
    } else {
        $trimmed = $oldText.TrimEnd([char[]]@("`r", "`n"))
        if ($trimmed.Length -gt 0) {
            $updated = $trimmed + $oldNl + $oldNl + $block + $oldNl
        } else {
            $updated = $block + $oldNl
        }
    }

    $managedText = $block -replace "`r`n", "`n"
    $fileHash = 'sha256:' + (Get-Sha256Hex -Text $updated)
    $managedHash = 'sha256:' + (Get-Sha256Hex -Text ($managedText + "`n"))
    if ($exists -and ($updated -ceq $oldText)) {
        return [pscustomobject]@{ RelPath = $RelPath; Status = 'UNCHANGED'; FileHash = $fileHash; ManagedHash = $managedHash }
    }
    Write-TextAtomic -Path $abs -Content $updated
    $status = 'CREATED'
    if ($exists) { $status = 'UPDATED' }
    return [pscustomobject]@{ RelPath = $RelPath; Status = $status; FileHash = $fileHash; ManagedHash = $managedHash }
}

# ---------------------------------------------------------------------------
# 主流程
# ---------------------------------------------------------------------------
try {
    $binDir = $PSScriptRoot
    $codelkDir = Split-Path -Parent $binDir
    $script:Root = Split-Path -Parent $codelkDir
    if ([string]::IsNullOrWhiteSpace($script:Root)) {
        Stop-Apply '無法判定專案根目錄。'
    }
    $script:Root = [System.IO.Path]::GetFullPath($script:Root)

    # 母版防護：role.json 的 role 為 template 時拒絕寫入
    $rolePath = [System.IO.Path]::Combine($script:Root, 'role.json')
    if ([System.IO.File]::Exists($rolePath)) {
        $roleDoc = $null
        try {
            $roleDoc = (Read-Text -Path $rolePath) | ConvertFrom-Json
        } catch {
            Stop-Apply 'role.json 無法解析，拒絕執行。'
        }
        $roleVal = [string](Get-Prop -Object $roleDoc -Name 'role')
        if ($roleVal -eq 'template') {
            Stop-Apply '母版倉庫（role = template）不執行渲染；請在派生倉庫或 dist/project 中執行。'
        }
    }

    $localDir = [System.IO.Path]::Combine($codelkDir, 'local')
    $script:LockPath = [System.IO.Path]::Combine($localDir, '.sync.lock')

    $operation = 'apply-settings'
    if ($RefreshRulesOnly) { $operation = 'apply-settings -RefreshRulesOnly' }

    if ($LockHeld) {
        if (-not [System.IO.File]::Exists($script:LockPath)) {
            Stop-Apply '已指定 -LockHeld，但找不到 .sync.lock；請由持鎖的父腳本呼叫。'
        }
    } else {
        Enter-CodelkLock -Path $script:LockPath -Operation $operation
    }

    $state = Read-RenderState

    if (-not $LockHeld) {
        $liveSessions = @(Get-LiveActiveSessions -State $state)
        if ($liveSessions.Count -gt 0) {
            $desc = @($liveSessions | ForEach-Object {
                $tool = [string](Get-Prop -Object $_ -Name 'tool')
                $spid = Get-Prop -Object $_ -Name 'pid'
                if ([string]::IsNullOrWhiteSpace($tool)) { $tool = 'unknown' }
                ('{0} (pid {1})' -f $tool, $spid)
            }) -join ', '
            Stop-Apply ('專案仍有活躍會話：{0}；請先結束後再執行。' -f $desc)
        }
    }

    # 重新讀取（陳舊會話清理可能已寫回）
    $state = Read-RenderState

    $ruleFiles = @(Get-RuleFiles)
    $blockText = Build-ManagedBlock -RuleFiles $ruleFiles
    $blockHash = 'sha256:' + (Get-Sha256Hex -Text ($blockText -replace "`r`n", "`n"))
    $agentsChanged = Update-AgentsManagedBlock -BlockText $blockText

    $newIndex = Get-RulesIndex -RuleFiles $ruleFiles
    $finalIndex = [pscustomobject][ordered]@{
        files       = $newIndex.files
        fingerprint = $newIndex.fingerprint
        blockHash   = $blockHash
    }
    $oldIndex = Get-Prop -Object $state -Name 'rulesIndex'
    $oldJson = ''
    if ($null -ne $oldIndex) { $oldJson = ($oldIndex | ConvertTo-Json -Depth 6 -Compress) }
    $newJson = ($finalIndex | ConvertTo-Json -Depth 6 -Compress)
    $stateChanged = ($oldJson -ne $newJson)
    if ($stateChanged) {
        Set-Prop -Object $state -Name 'rulesIndex' -Value $finalIndex
    }

    $agentsStatus = 'UNCHANGED'
    if ($agentsChanged) { $agentsStatus = 'UPDATED' }

    Write-Output ('AGENTS.md   : {0} ({1} rule file(s))' -f $agentsStatus, $ruleFiles.Count)

    if ($RefreshRulesOnly) {
        if ($stateChanged) {
            Write-RenderState -State $state
        }
        $stateStatus = 'UNCHANGED'
        if ($stateChanged) { $stateStatus = 'UPDATED' }
        Write-Output ('rulesIndex  : {0} ({1})' -f $stateStatus, $finalIndex.fingerprint)
        Write-Output 'Mode        : RefreshRulesOnly (render untouched)'
    } else {
        # ---------------- 階段二：三工具 MCP 合併渲染 ----------------
        $mcp = Get-McpSource
        if ($mcp.Exists) {
            $missingVars = Get-MissingPlaceholders -Servers $mcp.Servers
            foreach ($mv in $missingVars) {
                Add-Warn ('未定義的變數 ${0}（secrets.env 與行程環境皆無值）；保留佔位符不展開。' -f $mv)
            }
        }

        $claudeRel = '.claude/.claude.json'
        $geminiRel = '.gemini/settings.json'
        $codexRel = '.codex/config.toml'

        $claudeResult = Render-JsonToolSettings -RelPath $claudeRel -Tool 'claude' -Servers $mcp.Servers
        $geminiResult = Render-JsonToolSettings -RelPath $geminiRel -Tool 'gemini' -Servers $mcp.Servers
        $codexResult = Render-CodexConfig -RelPath $codexRel -Servers $mcp.Servers

        $outputs = [ordered]@{}
        $managed = [ordered]@{}
        foreach ($res in @($claudeResult, $geminiResult, $codexResult)) {
            $outputs[$res.RelPath] = $res.FileHash
            $managed[$res.RelPath] = $res.ManagedHash
        }

        $inputHash = 'sha256:' + (Get-Sha256Hex -Text ('absent'))
        $inputs = [ordered]@{}
        if ($mcp.Exists) {
            $inputHash = $mcp.InputHash
            $inputs['.codelk/settings/mcp.json'] = $mcp.InputHash
        }

        $newRender = [pscustomobject][ordered]@{
            rendererVersion = $script:RendererVersion
            root            = ($script:Root -replace '\\', '/')
            inputHash       = $inputHash
            inputs          = [pscustomobject]$inputs
            outputs         = [pscustomobject]$outputs
            managed         = [pscustomobject]$managed
        }
        $oldRender = Get-Prop -Object $state -Name 'render'
        $oldRenderJson = ''
        if ($null -ne $oldRender) { $oldRenderJson = (ConvertTo-JsonText -Value $oldRender) }
        $newRenderJson = (ConvertTo-JsonText -Value $newRender)
        $renderChanged = ($oldRenderJson -ne $newRenderJson)
        if ($renderChanged) {
            Set-Prop -Object $state -Name 'render' -Value $newRender
        }

        if ($stateChanged -or $renderChanged) {
            Write-RenderState -State $state
        }

        foreach ($res in @($claudeResult, $geminiResult, $codexResult)) {
            Write-Output ('MCP {0,-22} : {1}' -f $res.RelPath, $res.Status)
        }
        $stateStatus = 'UNCHANGED'
        if ($stateChanged -or $renderChanged) { $stateStatus = 'UPDATED' }
        Write-Output ('rulesIndex  : {0} ({1})' -f $stateStatus, $finalIndex.fingerprint)
        Write-Output ('render      : {0} ({1})' -f $stateStatus, $inputHash)
        Write-Output 'Mode        : full'
    }

    foreach ($w in $script:Warnings) {
        Write-Host ('WARNING: ' + $w) -ForegroundColor Yellow
    }
} catch {
    $script:ExitCode = 1
    [Console]::Error.WriteLine('ERROR: ' + $_.Exception.Message)
} finally {
    if (-not $LockHeld) {
        Exit-CodelkLock
    }
}

exit $script:ExitCode
