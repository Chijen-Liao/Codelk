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
    - 依 secrets.env 渲染 Codex gateway 設定到 .codex/config.toml（model/model_provider 於頂層
      # CODELK:MANAGED:TOP:START/END 區塊，[model_providers.codelk] 與專案 trust 於 # CODELK:MANAGED
      區塊）；VS Code 整合終端直接開 codex 時沒有啟動器的 -c 引導參數，須靠此設定才不會要求登入
    - 把 .codelk/skills/<name>/SKILL.md 以「指標 stub」投影到 .claude/skills、.codex/skills、.gemini/skills：
      stub 只含 frontmatter（name／description）與指向 .codelk/skills/<name>/SKILL.md 的指示，正文與附帶
      檔案仍只存在 .codelk/skills（單一真實來源）；工具目錄中非 Codelk 產生（無 CODELK:SKILL-STUB:auto
      標記）的同名 SKILL.md 不覆寫、不記錄、不刪除，只印警告；技能移除後刪除含標記的舊 stub 與空目錄
    - 渲染三工具的 /model 選單（清單來源：models.override.json 的 lists > models-cache.json（auto=true 時依家族
      過濾） > models.override.json 的 models > secrets.env 的預設模型）：
        .claude/settings.json  modelPicker（replaceBuiltInOptions + options）
        .gemini/settings.json  experimental.dynamicModelConfiguration + modelConfigs.modelDefinitions
        .codex/models.codelk.json（過濾後的 Codex catalog）+ .codex/config.toml 頂層 model_catalog_json
      保留各工具設定的其他欄位；清單為空時不建立該工具的模型設定
    - 計算輸入（mcp.json、secrets.env、.codelk/skills、models.override.json、models-cache.json）與三份
      產物受控內容、skill stub、模型 catalog 的 SHA-256，記入 render-state.json 的 render 欄位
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
$script:LockPath = ''
$script:Root = ''
$script:Warnings = New-Object System.Collections.ArrayList
$script:PlaceholderPattern = '\$\{([A-Za-z_][A-Za-z0-9_]*)\}'

. ([System.IO.Path]::Combine($PSScriptRoot, 'codelk-common.ps1'))

function Add-Warn {
    param([string]$Message)
    [void]$script:Warnings.Add($Message)
}

function Stop-Apply {
    param([string]$Message)
    throw $Message
}











# ---------------------------------------------------------------------------
# 專案級互斥鎖
# ---------------------------------------------------------------------------


# ---------------------------------------------------------------------------
# render-state.json
# ---------------------------------------------------------------------------




# ---------------------------------------------------------------------------
# AGENTS.md 受控區塊
# ---------------------------------------------------------------------------
$script:ManagedStart = '<!-- CODELK:MANAGED:START -->'
$script:ManagedEnd = '<!-- CODELK:MANAGED:END -->'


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
$script:TomlTopManagedStart = '# CODELK:MANAGED:TOP:START'
$script:TomlTopManagedEnd = '# CODELK:MANAGED:TOP:END'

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
        return , $keys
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
    return , $keys
}

function Get-McpSource {
    $path = [System.IO.Path]::Combine([System.IO.Path]::Combine([System.IO.Path]::Combine($script:Root, '.codelk'), 'settings'), 'mcp.json')
    if (-not [System.IO.File]::Exists($path)) {
        return [pscustomobject]@{ Exists = $false; Servers = [pscustomobject]@{}; InputHash = '' }
    }
    $text = Read-Text -Path $path
    $doc = $null
    try {
        $doc = ConvertFrom-CodelkJson -Text $text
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
    foreach ($sp in @(Get-MapEntries -Object $Servers)) {
        $entry = $sp.Value
        foreach ($field in @('env', 'headers')) {
            $map = Get-Prop -Object $entry -Name $field
            if ($null -eq $map) { continue }
            foreach ($mp in @(Get-MapEntries -Object $map)) {
                $val = [string]$mp.Value
                foreach ($m in [regex]::Matches($val, $script:PlaceholderPattern)) {
                    $name = $m.Groups[1].Value
                    $hasSecret = ($null -ne $secretKeys) -and $secretKeys.Contains($name)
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
        if ($null -ne $envMap) { foreach ($p in @(Get-MapEntries -Object $envMap)) { $envOut[$p.Name] = [string]$p.Value } }
        $out['env'] = [pscustomobject]$envOut
    } elseif ($null -ne $url) {
        if ($type -ne '') { $out['type'] = $type } else { $out['type'] = 'http' }
        $out['url'] = [string]$url
        $hdr = Get-Prop -Object $Entry -Name 'headers'
        if ($null -ne $hdr) {
            $hdrOut = [ordered]@{}
            foreach ($p in @(Get-MapEntries -Object $hdr)) { $hdrOut[$p.Name] = [string]$p.Value }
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
    foreach ($sp in @(Get-MapEntries -Object $Servers)) {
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
                foreach ($p in @(Get-MapEntries -Object $entry)) { Set-Prop -Object $wrapped -Name $p.Name -Value $p.Value }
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
        [object]$Servers,
        [object[]]$ModelEntries = @(),
        [bool]$PruneModels = $false
    )
    $abs = [System.IO.Path]::Combine($script:Root, ($RelPath -replace '/', [System.IO.Path]::DirectorySeparatorChar))
    $exists = [System.IO.File]::Exists($abs)
    $oldText = ''
    $doc = $null
    if ($exists) {
        $oldText = Read-Text -Path $abs
        if (-not [string]::IsNullOrWhiteSpace($oldText)) {
            try {
                $doc = ConvertFrom-CodelkJson -Text $oldText
            } catch {
                Stop-Apply ('{0} 無法解析為 JSON，拒絕覆寫：{1}' -f $RelPath, $_.Exception.Message)
            }
        }
    }
    $isGemini = ($Tool -eq 'gemini')
    $hasModels = ($isGemini -and $null -ne $ModelEntries -and @($ModelEntries).Count -gt 0)
    $origDoc = $doc
    if ($null -eq $doc) { $doc = New-Object System.Collections.Specialized.OrderedDictionary ([System.StringComparer]::Ordinal) }

    $rendered = ConvertTo-JsonToolObject -Tool $Tool -Servers $Servers

    # 先算出舊檔的受控內容雜湊（在修改 $doc 之前）
    $oldManagedHash = ''
    if ($exists -and $null -ne $origDoc) {
        if ($isGemini) {
            $oldManagedHash = Get-GeminiManagedHash -Doc $origDoc -IncludeModels $true
        } else {
            $origServers = Get-Prop -Object $origDoc -Name 'mcpServers'
            if ($null -eq $origServers) { $origServers = [pscustomobject]@{} }
            $oldManagedHash = Get-CanonicalJsonHash -Value $origServers
        }
    }

    if ($isGemini -and $hasModels) {
        $expObj = Get-Prop -Object $doc -Name 'experimental'
        if ($null -eq $expObj -or -not ($expObj -is [System.Collections.IDictionary])) {
            $expObj = New-Object System.Collections.Specialized.OrderedDictionary ([System.StringComparer]::Ordinal)
        }
        Set-Prop -Object $expObj -Name 'dynamicModelConfiguration' -Value $true
        Set-Prop -Object $doc -Name 'experimental' -Value $expObj
        $mcObj = Get-Prop -Object $doc -Name 'modelConfigs'
        if ($null -eq $mcObj -or -not ($mcObj -is [System.Collections.IDictionary])) {
            $mcObj = New-Object System.Collections.Specialized.OrderedDictionary ([System.StringComparer]::Ordinal)
        }
        $defsObj = New-Object System.Collections.Specialized.OrderedDictionary ([System.StringComparer]::Ordinal)
        foreach ($e in @($ModelEntries)) {
            $id = [string](Get-Prop -Object $e -Name 'Id')
            $label = [string](Get-Prop -Object $e -Name 'Label')
            if ([string]::IsNullOrWhiteSpace($label)) { $label = $id }
            $defsObj[$id] = [pscustomobject][ordered]@{
                displayName       = $label
                tier              = (Get-GeminiTier -Id $id)
                family            = (Get-GeminiFamily -Id $id)
                isPreview         = $false
                isVisible         = $true
                dialogDescription = 'Listed from relay model list'
            }
        }
        Set-Prop -Object $mcObj -Name 'modelDefinitions' -Value $defsObj
        Set-Prop -Object $doc -Name 'modelConfigs' -Value $mcObj
    } elseif ($isGemini -and $PruneModels -and $doc -is [System.Collections.IDictionary]) {
        # 先前由本渲染器寫入、現在清單變空：移除受控模型鍵（保留其他設定）
        $expObj = Get-Prop -Object $doc -Name 'experimental'
        if ($null -ne $expObj -and $expObj -is [System.Collections.IDictionary]) {
            if ($expObj.Contains('dynamicModelConfiguration')) { $expObj.Remove('dynamicModelConfiguration') }
            if ($expObj.Count -eq 0) { $doc.Remove('experimental') }
        }
        $mcObj = Get-Prop -Object $doc -Name 'modelConfigs'
        if ($null -ne $mcObj -and $mcObj -is [System.Collections.IDictionary]) {
            if ($mcObj.Contains('modelDefinitions')) { $mcObj.Remove('modelDefinitions') }
            if ($mcObj.Count -eq 0) { $doc.Remove('modelConfigs') }
        }
    }
    Set-Prop -Object $doc -Name 'mcpServers' -Value $rendered

    if ($isGemini) {
        $managedHash = Get-GeminiManagedHash -Doc $doc -IncludeModels $true
    } else {
        $managedHash = Get-CanonicalJsonHash -Value $rendered
    }

    # 受控內容相同即視為 UNCHANGED：工具執行期可能改寫同檔其他欄位或排版，
    # 不因這些差異重寫整個檔案（避免與執行期狀態互踩）。
    if ($exists -and $oldManagedHash -eq $managedHash) {
        $fileHash = Get-FileSha256 -Path $abs
        return [pscustomobject]@{ RelPath = $RelPath; Status = 'UNCHANGED'; FileHash = ('sha256:' + $fileHash); ManagedHash = $managedHash }
    }

    $newText = ConvertTo-JsonText -Value $doc
    # 即使 mcpServers 為空也建立檔案：render-state 的受控雜湊驗校需要該檔存在。
    Write-TextAtomic -Path $abs -Content $newText
    $status = 'CREATED'
    if ($exists) { $status = 'UPDATED' }
    return [pscustomobject]@{ RelPath = $RelPath; Status = $status; FileHash = ('sha256:' + (Get-Sha256Hex -Text $newText)); ManagedHash = $managedHash }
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

function Build-CodexTopBlock {
    # TOML 頂層鍵（必須位於第一個 [table] 之前）：依 secrets.env 的 gateway 設定寫入 model/model_provider，
    # 並在產生 models.codelk.json 時寫入 model_catalog_json。
    param([object]$Gateway, [string]$CatalogFile = '')
    $model = ''
    $baseUrl = ''
    if ($null -ne $Gateway) {
        $model = [string](Get-Prop -Object $Gateway -Name 'Model')
        $baseUrl = [string](Get-Prop -Object $Gateway -Name 'BaseUrl')
    }
    if ([string]::IsNullOrWhiteSpace($model) -and [string]::IsNullOrWhiteSpace($baseUrl) -and [string]::IsNullOrWhiteSpace($CatalogFile)) { return '' }
    $lines = New-Object System.Collections.ArrayList
    [void]$lines.Add($script:TomlTopManagedStart)
    [void]$lines.Add('# 下列鍵由 .codelk/bin/apply-settings.ps1 依 .codelk/local/secrets.env 與模型設定生成，請勿手動編輯。')
    if (-not [string]::IsNullOrWhiteSpace($model)) {
        [void]$lines.Add(('model = {0}' -f (ConvertTo-TomlString -Value $model)))
    }
    if (-not [string]::IsNullOrWhiteSpace($baseUrl)) {
        [void]$lines.Add('model_provider = "codelk"')
    }
    if (-not [string]::IsNullOrWhiteSpace($CatalogFile)) {
        [void]$lines.Add(('model_catalog_json = {0}' -f (ConvertTo-TomlString -Value $CatalogFile)))
    }
    [void]$lines.Add($script:TomlTopManagedEnd)
    return ($lines.ToArray() -join "`n")
}

function Build-CodexManagedBlock {
    param(
        [object]$Servers,
        [object]$Gateway
    )
    $lines = New-Object System.Collections.ArrayList
    [void]$lines.Add($script:TomlManagedStart)
    [void]$lines.Add('# 以下區塊由 .codelk/bin/apply-settings.ps1 依 .codelk/settings/mcp.json 與 .codelk/local/secrets.env 生成，請勿手動編輯。')
    $gwBaseUrl = ''
    if ($null -ne $Gateway) { $gwBaseUrl = [string](Get-Prop -Object $Gateway -Name 'BaseUrl') }
    if (-not [string]::IsNullOrWhiteSpace($gwBaseUrl)) {
        [void]$lines.Add('')
        [void]$lines.Add('[model_providers.codelk]')
        [void]$lines.Add('name = "Codelk Gateway"')
        [void]$lines.Add(('base_url = {0}' -f (ConvertTo-TomlString -Value $gwBaseUrl)))
        [void]$lines.Add('env_key = "CODELK_API_KEY"')
        [void]$lines.Add('wire_api = "responses"')
    }
    [void]$lines.Add('')
    [void]$lines.Add(('[projects.{0}]' -f (ConvertTo-TomlString -Value ($script:Root.ToLowerInvariant()))))
    [void]$lines.Add('trust_level = "trusted"')
    foreach ($sp in @(Get-MapEntries -Object $Servers)) {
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
            foreach ($p in @(Get-MapEntries -Object $envMap)) {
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
        [object]$Servers,
        [object]$Gateway,
        [string]$CatalogFile = ''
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
    foreach ($sp in @(Get-MapEntries -Object $Servers)) {
        if ($oldScan.Unmanaged.Contains($sp.Name)) {
            Add-Warn ('.codex/config.toml 受控區塊外已存在手寫 [mcp_servers.{0}]，已略過此 server。' -f $sp.Name)
            continue
        }
        Set-Prop -Object $keptServers -Name $sp.Name -Value $sp.Value
    }

    $block = (Build-CodexManagedBlock -Servers $keptServers -Gateway $Gateway) -replace "`r`n", "`n"
    if ($oldNl -ne "`n") { $block = $block -replace "`n", $oldNl }

    # 頂層受控區塊（model/model_provider 必須在首個 [table] 之前；區塊本身不帶 table 標頭）
    $topBlock = (Build-CodexTopBlock -Gateway $Gateway -CatalogFile $CatalogFile) -replace "`r`n", "`n"
    if ($oldNl -ne "`n" -and $topBlock.Length -gt 0) { $topBlock = $topBlock -replace "`n", $oldNl }
    $tsIdx = $oldText.IndexOf($script:TomlTopManagedStart, [System.StringComparison]::Ordinal)
    $teIdx = -1
    if ($tsIdx -ge 0) {
        $teIdx = $oldText.IndexOf($script:TomlTopManagedEnd, $tsIdx, [System.StringComparison]::Ordinal)
    }
    if ($tsIdx -ge 0 -and $teIdx -lt 0) {
        Stop-Apply '.codex/config.toml 頂層受控區塊格式錯誤：找到 START 但找不到 END。'
    }
    if ($tsIdx -lt 0 -and $oldText.IndexOf($script:TomlTopManagedEnd, [System.StringComparison]::Ordinal) -ge 0) {
        Stop-Apply '.codex/config.toml 頂層受控區塊格式錯誤：找到 END 但找不到 START。'
    }
    if ($tsIdx -ge 0) {
        $topTail = $teIdx + $script:TomlTopManagedEnd.Length
        if ($topBlock.Length -gt 0) {
            $updatedTop = $oldText.Substring(0, $tsIdx) + $topBlock + $oldText.Substring($topTail)
        } else {
            # 設定已清空：移除頂層區塊（含後方空行）
            $rest = $oldText.Substring($topTail)
            if ($rest.StartsWith($oldNl + $oldNl)) { $rest = $rest.Substring($oldNl.Length * 2) }
            elseif ($rest.StartsWith($oldNl)) { $rest = $rest.Substring($oldNl.Length) }
            $updatedTop = $oldText.Substring(0, $tsIdx) + $rest
        }
    } elseif ($topBlock.Length -gt 0) {
        $trimmedTop = $oldText.TrimEnd([char[]]@("`r", "`n"))
        if ($trimmedTop.Length -gt 0) {
            $updatedTop = $topBlock + $oldNl + $oldNl + $trimmedTop + $oldNl
        } else {
            $updatedTop = $topBlock + $oldNl
        }
    } else {
        $updatedTop = $oldText
    }

    $sIdx = $updatedTop.IndexOf($script:TomlManagedStart, [System.StringComparison]::Ordinal)
    $eIdx = -1
    if ($sIdx -ge 0) {
        $eIdx = $updatedTop.IndexOf($script:TomlManagedEnd, $sIdx, [System.StringComparison]::Ordinal)
    }
    if ($sIdx -ge 0 -and $eIdx -lt 0) {
        Stop-Apply '.codex/config.toml 受控區塊格式錯誤：找到 START 但找不到 END。'
    }
    if ($sIdx -lt 0 -and $updatedTop.IndexOf($script:TomlManagedEnd, [System.StringComparison]::Ordinal) -ge 0) {
        Stop-Apply '.codex/config.toml 受控區塊格式錯誤：找到 END 但找不到 START。'
    }

    # 舊受控區塊內可能被工具插入了外來表（例如 Codex CLI 的 [tui]）；重寫時搬到區塊之外保留。
    # 若區塊外已有同名表頭（工具在別處也寫了同一個表），不重複附加，避免 TOML 重複表名。
    $foreignBlocks = @()
    if ($sIdx -ge 0) {
        $oldBlock = $updatedTop.Substring($sIdx, ($eIdx + $script:TomlManagedEnd.Length) - $sIdx)
        $foreignBlocks = @((Split-CodexManagedBlock -BlockText $oldBlock -Root $script:Root).Foreign)
    }
    if ($sIdx -ge 0) {
        $tail = $eIdx + $script:TomlManagedEnd.Length
        $updated = $updatedTop.Substring(0, $sIdx) + $block + $updatedTop.Substring($tail)
    } else {
        $trimmed = $updatedTop.TrimEnd([char[]]@("`r", "`n"))
        if ($trimmed.Length -gt 0) {
            $updated = $trimmed + $oldNl + $oldNl + $block + $oldNl
        } else {
            $updated = $block + $oldNl
        }
    }
    if ($foreignBlocks.Count -gt 0) {
        $append = New-Object System.Collections.ArrayList
        foreach ($fb in $foreignBlocks) {
            $fbLines = @($fb -split "`n")
            $hdr = ''
            foreach ($fl in $fbLines) {
                if ($fl.Trim().StartsWith('[')) { $hdr = $fl.Trim(); break }
            }
            $already = $false
            if ($hdr.Length -gt 0) {
                foreach ($ul in @($updated -split "`n")) {
                    if ($ul.Trim() -eq $hdr) { $already = $true; break }
                }
            }
            if (-not $already) { [void]$append.Add($fb) }
        }
        if ($append.Count -gt 0) {
            $foreignText = ($append.ToArray() -join ($oldNl + $oldNl))
            if ($oldNl -ne "`n") { $foreignText = $foreignText -replace "`n", $oldNl }
            $trimmed = $updated.TrimEnd([char[]]@("`r", "`n"))
            $updated = $trimmed + $oldNl + $oldNl + $foreignText + $oldNl
        }
    }

    $managedText = ($block -replace "`r`n", "`n")
    if ($topBlock.Length -gt 0) {
        $managedText = ($topBlock -replace "`r`n", "`n") + "`n`n" + $managedText
    }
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

function Render-ClaudeModelSettings {
    # 寫入 .claude/settings.json 的 modelPicker（Claude Code 隔離模式下 .claude/ 為 CLAUDE_CONFIG_DIR；
    # 依 CLAUDE_CONFIG_DIR 規則 .claude/settings.json 等同 user settings，modelPicker 有效）。
    # 以受控欄位 modelPicker 是否相符判斷 UNCHANGED；保留工具或其他欄位。
    param([object]$Entries, [bool]$ReplaceBuiltInOptions)
    $rel = '.claude/settings.json'
    $abs = [System.IO.Path]::Combine($script:Root, ($rel -replace '/', [System.IO.Path]::DirectorySeparatorChar))
    $exists = [System.IO.File]::Exists($abs)
    $oldText = ''
    $doc = $null
    $isEmpty = ($null -eq $Entries -or @($Entries).Count -eq 0)
    if (-not $exists -and $isEmpty) {
        return [pscustomobject]@{ RelPath = $rel; Status = 'SKIPPED'; FileHash = ''; ManagedHash = '' }
    }
    if ($exists) {
        $oldText = Read-Text -Path $abs
        if (-not [string]::IsNullOrWhiteSpace($oldText)) {
            try {
                $doc = ConvertFrom-CodelkJson -Text $oldText
            } catch {
                Stop-Apply ('{0} 無法解析為 JSON，拒絕覆寫：{1}' -f $rel, $_.Exception.Message)
            }
        }
    }
    $origDoc = $doc
    if ($null -eq $doc) { $doc = New-Object System.Collections.Specialized.OrderedDictionary ([System.StringComparer]::Ordinal) }

    $oldManaged = ''
    if ($exists -and $null -ne $origDoc) {
        $oldManaged = Get-ClaudeModelManagedHash -Doc $origDoc
    }
    if ($null -ne $Entries -and @($Entries).Count -gt 0) {
        $opts = New-Object System.Collections.ArrayList
        foreach ($e in @($Entries)) {
            $o = [ordered]@{ model = [string](Get-Prop -Object $e -Name 'Id') }
            $label = [string](Get-Prop -Object $e -Name 'Label')
            if (-not [string]::IsNullOrWhiteSpace($label)) { $o['label'] = $label }
            [void]$opts.Add([pscustomobject]$o)
        }
        $mp = [pscustomobject][ordered]@{
            replaceBuiltInOptions = [bool]$ReplaceBuiltInOptions
            options               = [object[]]$opts.ToArray()
        }
        Set-Prop -Object $doc -Name 'modelPicker' -Value $mp
    } elseif ($doc -is [System.Collections.IDictionary] -and $doc.Contains('modelPicker')) {
        # 先前由本渲染器寫入、現在清單為空：移除受控欄位
        $doc.Remove('modelPicker')
    }
    $newManaged = Get-ClaudeModelManagedHash -Doc $doc
    if ($exists -and $oldManaged -eq $newManaged) {
        $fileHash = Get-FileSha256 -Path $abs
        return [pscustomobject]@{ RelPath = $rel; Status = 'UNCHANGED'; FileHash = ('sha256:' + $fileHash); ManagedHash = $newManaged; FileExisted = $true }
    }
    $newText = ConvertTo-JsonText -Value $doc
    Write-TextAtomic -Path $abs -Content $newText
    $status = 'CREATED'
    if ($exists) { $status = 'UPDATED' }
    return [pscustomobject]@{ RelPath = $rel; Status = $status; FileHash = ('sha256:' + (Get-Sha256Hex -Text $newText)); ManagedHash = $newManaged; FileExisted = $exists }
}

function Get-CodexBuiltinCatalogPool {
    # 呼叫 `codex debug models` 取得內建 model catalog（用於過濾後的 models.codelk.json 模板）。
    # 與 Codelk-VS 相同的解析方式：優先 .exe／.cmd 實體，.ps1 墊片改以 PowerShell 啟動；
    # 以 CODEX_HOME 指向暫存目錄避免污染專案 .codex。查詢失敗回傳空 pool（不中止）。
    $pool = [ordered]@{}
    $codexApp = @(Get-Command -Name @('codex.exe', 'codex.cmd') -CommandType Application -ErrorAction SilentlyContinue) | Select-Object -First 1
    $codexShim = $null
    if ($null -eq $codexApp) {
        $codexShim = Get-Command -Name 'codex.ps1' -ErrorAction SilentlyContinue | Where-Object { $_.CommandType -eq 'ExternalScript' } | Select-Object -First 1
        if ($null -eq $codexShim) { return $pool }
    }
    $tmp = [System.IO.Path]::Combine([System.IO.Path]::GetTempPath(), ('codelk-catalog-' + [System.Guid]::NewGuid().ToString('N')))
    [void][System.IO.Directory]::CreateDirectory($tmp)
    $outFile = [System.IO.Path]::Combine($tmp, 'catalog.json')
    $errFile = [System.IO.Path]::Combine($tmp, 'stderr.txt')
    $oldHome = [System.Environment]::GetEnvironmentVariable('CODEX_HOME')
    $oldEap = $ErrorActionPreference
    try {
        [System.Environment]::SetEnvironmentVariable('CODEX_HOME', $tmp, 'Process')
        $ErrorActionPreference = 'Continue'
        $exitCode = 1
        if ($null -ne $codexApp) {
            $p = Start-Process -FilePath $codexApp.Source -ArgumentList @('debug', 'models') -NoNewWindow -PassThru -Wait -RedirectStandardOutput $outFile -RedirectStandardError $errFile
            $exitCode = $p.ExitCode
        } else {
            $psExe = ''
            try { $psExe = (Get-Process -Id $PID).Path } catch { $psExe = '' }
            if ([string]::IsNullOrEmpty($psExe)) {
                $psCmd = @(Get-Command -Name @('pwsh.exe', 'powershell.exe') -CommandType Application -ErrorAction SilentlyContinue) | Select-Object -First 1
                if ($null -ne $psCmd) { $psExe = [string]$psCmd.Source }
            }
            if ([string]::IsNullOrEmpty($psExe)) { return $pool }
            $p = Start-Process -FilePath $psExe -ArgumentList @('-NoProfile', '-File', [string]$codexShim.Source, 'debug', 'models') -NoNewWindow -PassThru -Wait -RedirectStandardOutput $outFile -RedirectStandardError $errFile
            $exitCode = $p.ExitCode
        }
        if ($exitCode -eq 0 -and [System.IO.File]::Exists($outFile)) {
            $out = [System.IO.File]::ReadAllText($outFile, $script:Utf8NoBom)
            if (-not [string]::IsNullOrWhiteSpace($out)) {
                try {
                    $j = $out | ConvertFrom-Json
                    $models = Get-Prop -Object $j -Name 'models'
                    if ($null -ne $models) {
                        foreach ($m in @($models)) {
                            $slug = [string](Get-Prop -Object $m -Name 'slug')
                            if ($slug.Length -gt 0) { $pool[$slug] = $m }
                        }
                    }
                } catch { }
            }
        }
    } finally {
        $ErrorActionPreference = $oldEap
        if ($null -eq $oldHome) { [System.Environment]::SetEnvironmentVariable('CODEX_HOME', $null, 'Process') }
        else { [System.Environment]::SetEnvironmentVariable('CODEX_HOME', $oldHome, 'Process') }
        try { [System.IO.Directory]::Delete($tmp, $true) } catch { }
    }
    return $pool
}

function ConvertTo-CodexCatalogEntry {
    # 由 catalog pool 產生單一模型的 catalog 條目：優先用完全相同 slug 的項目；
    # 否則以同前綴（前 4 碼）或第一個模型為模板，產生一個複製後覆寫 slug／display_name 的項目。
    # 若 pool 為空，回傳最小合法項目（slug／display_name）。
    param([object]$Pool, [string]$Id, [string]$Label)
    $pool = $Pool
    $tpl = $null
    if ($null -ne $pool -and $pool.Contains($Id)) {
        $tpl = $pool[$Id]
    } else {
        $found = $false
        if ($null -ne $pool -and $Id.Length -ge 4) {
            $prefix = $Id.Substring(0, 4).ToLowerInvariant()
            foreach ($k in $pool.Keys) {
                if (([string]$k).ToLowerInvariant().StartsWith($prefix)) { $tpl = $pool[$k]; $found = $true; break }
            }
        }
        if (-not $found -and $null -ne $pool -and $pool.Count -gt 0) {
            $firstKey = @($pool.Keys)[0]
            $tpl = $pool[$firstKey]
        }
    }
    if ($null -eq $tpl) {
        $display = $Id
        if (-not [string]::IsNullOrWhiteSpace($Label)) { $display = $Label }
        return [pscustomobject][ordered]@{ slug = $Id; display_name = $display }
    }
    # 深拷貝：把 PSCustomObject 轉為 OrderedDictionary 再轉回，避免跨 PowerShell 版本序列化差異
    $json = $tpl | ConvertTo-Json -Depth 30
    $copy = ConvertFrom-CodelkJson -Text $json
    if (-not ($copy -is [System.Collections.IDictionary])) { $copy = $null }
    if ($null -eq $copy) {
        $display = $Id
        if (-not [string]::IsNullOrWhiteSpace($Label)) { $display = $Label }
        return [pscustomobject][ordered]@{ slug = $Id; display_name = $display }
    }
    $copy['slug'] = $Id
    if (-not [string]::IsNullOrWhiteSpace($Label)) { $copy['display_name'] = $Label }
    else { $copy['display_name'] = $Id }
    return $copy
}

function Render-CodexModelCatalog {
    # 產生 .codex/models.codelk.json（過濾後的 Codex catalog）並在 .codex/config.toml 寫入
    # model_catalog_json = "models.codelk.json"（若非空清單）。回傳 RelPath／Status／FileHash／ManagedHash。
    param([object[]]$Entries)
    $rel = '.codex/models.codelk.json'
    $abs = [System.IO.Path]::Combine($script:Root, ($rel -replace '/', [System.IO.Path]::DirectorySeparatorChar))
    $pool = [ordered]@{}
    if ($null -ne $Entries -and @($Entries).Count -gt 0) {
        $pool = Get-CodexBuiltinCatalogPool
    }
    $models = New-Object System.Collections.ArrayList
    if ($null -ne $Entries) {
        foreach ($e in @($Entries)) {
            $id = [string](Get-Prop -Object $e -Name 'Id')
            if ($id.Length -eq 0) { continue }
            $label = [string](Get-Prop -Object $e -Name 'Label')
            [void]$models.Add((ConvertTo-CodexCatalogEntry -Pool $pool -Id $id -Label $label))
        }
    }
    if ($models.Count -eq 0) {
        # 清單為空：移除先前撰寫的 catalog 檔（若有）
        if ([System.IO.File]::Exists($abs)) {
            try { [System.IO.File]::Delete($abs) } catch { }
            return [pscustomobject]@{ RelPath = $rel; Status = 'UPDATED'; FileHash = ''; ManagedHash = '' }
        }
        return [pscustomobject]@{ RelPath = $rel; Status = 'UNCHANGED'; FileHash = ''; ManagedHash = '' }
    }
    $catalogObj = [pscustomobject][ordered]@{ models = [object[]]$models.ToArray() }
    # 用 canonical JSON（鍵排序、跨 PS 版本一致）序列化
    $newText = (ConvertTo-CanonicalJson -Value $catalogObj) + "`n"
    $newHash = 'sha256:' + (Get-Sha256Hex -Text $newText)
    $exists = [System.IO.File]::Exists($abs)
    if ($exists) {
        $oldHash = 'sha256:' + (Get-FileSha256 -Path $abs)
        if ($oldHash -eq $newHash) {
            return [pscustomobject]@{ RelPath = $rel; Status = 'UNCHANGED'; FileHash = $newHash; ManagedHash = $newHash }
        }
    }
    Write-TextAtomic -Path $abs -Content $newText
    $status = 'CREATED'
    if ($exists) { $status = 'UPDATED' }
    return [pscustomobject]@{ RelPath = $rel; Status = $status; FileHash = $newHash; ManagedHash = $newHash }
}

function Render-SkillStubs {
    # 把 .codelk/skills/<name>/SKILL.md 以「指標 stub」投影到三工具 skills 目錄。
    # stub 只帶 frontmatter（name／description）與指向 .codelk/skills/<name>/SKILL.md 的指示；
    # 正文與附帶檔案仍只存在 .codelk/skills（單一真實來源）。工具目錄中非本渲染器產生的
    # 同名 SKILL.md 不覆寫、不記錄、不刪除，只警告。
    param([object]$OldStubMap)
    $expected = [ordered]@{}
    $created = 0
    $updated = 0
    $unchanged = 0
    $skipped = 0
    $deleted = 0
    $skills = @(Get-CodelkSkills)
    $tools = @('.claude/skills', '.codex/skills', '.gemini/skills')
    $warnedNonCodelk = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::Ordinal)
    foreach ($sk in $skills) {
        $dirName = [string](Get-Prop -Object $sk -Name 'DirName')
        $content = (Build-SkillStubContent -Skill $sk) -replace "`r`n", "`n"
        $contentHash = 'sha256:' + (Get-Sha256Hex -Text $content)
        foreach ($toolRel in $tools) {
            $rel = $toolRel + '/' + $dirName + '/SKILL.md'
            $abs = [System.IO.Path]::Combine($script:Root, ($rel -replace '/', [System.IO.Path]::DirectorySeparatorChar))
            $exists = [System.IO.File]::Exists($abs)
            if ($exists) {
                $old = Read-Text -Path $abs
                if ($old.IndexOf($script:SkillStubMarker, [System.StringComparison]::Ordinal) -lt 0) {
                    # 非 Codelk 產生的 skill：保留使用者內容，不列入受管 stub
                    Add-Warn ('{0} 已存在且非 Codelk 產生（無 {1} 標記），已保留、不覆寫。' -f $rel, $script:SkillStubMarker)
                    [void]$warnedNonCodelk.Add($rel)
                    $skipped++
                    continue
                }
                $oldNorm = ($old -replace "`r`n", "`n")
                if ($oldNorm -ceq $content) {
                    $unchanged++
                    $expected[$rel] = $contentHash
                    continue
                }
            }
            Write-TextAtomic -Path $abs -Content $content
            if ($exists) { $updated++ } else { $created++ }
            $expected[$rel] = $contentHash
        }
    }
    # 已移除技能的舊 stub：只刪含有 Codelk 標記者
    if ($null -ne $OldStubMap) {
        foreach ($e in @(Get-MapEntries -Object $OldStubMap)) {
            $rel = [string]$e.Name
            if ($expected.Contains($rel)) { continue }
            if ($warnedNonCodelk.Contains($rel)) { continue }
            $abs = [System.IO.Path]::Combine($script:Root, ($rel -replace '/', [System.IO.Path]::DirectorySeparatorChar))
            if (-not [System.IO.File]::Exists($abs)) { continue }
            $old = Read-Text -Path $abs
            if ($old.IndexOf($script:SkillStubMarker, [System.StringComparison]::Ordinal) -lt 0) {
                Add-Warn ('{0} 為非 Codelk 產生，已保留、不刪除。' -f $rel)
                continue
            }
            try {
                [System.IO.File]::Delete($abs)
                $deleted++
                # 順手移除空的技能目錄（僅在該技能目錄已無任何檔案時）
                $parentDir = [System.IO.Path]::GetDirectoryName($abs)
                if ([System.IO.Directory]::Exists($parentDir) -and [System.IO.Directory]::GetFileSystemEntries($parentDir).Length -eq 0) {
                    [System.IO.Directory]::Delete($parentDir, $false)
                }
            } catch {
                Add-Warn ('無法刪除舊 skill stub：{0}（{1}）' -f $rel, $_.Exception.Message)
            }
        }
    }
    $changed = ($created + $updated + $deleted) -gt 0
    return [pscustomobject]@{
        Stubs     = [pscustomobject]$expected
        Skills    = $skills.Count
        Created   = $created
        Updated   = $updated
        Unchanged = $unchanged
        Deleted   = $deleted
        Changed   = $changed
        Status    = $(if ($changed) { 'UPDATED' } else { 'UNCHANGED' })
    }
}

function Render-AgentsAndCommands {
    # 把 .codelk/agents/<id>.md 與 .codelk/commands/<id>.md 投影到三工具目錄：
    #   agents   : .claude/agents/<id>.md、.gemini/agents/<id>.md（YAML frontmatter + body）
    #              .codex/agents/<id>.toml（name／description／developer_instructions）
    #   commands : .claude/commands/<id>.md（frontmatter description + body；$ARGUMENTS 原樣）
    #              .gemini/commands/<id>.toml（description + prompt，$ARGUMENTS 轉 {{args}}）
    #              Codex CLI 0.178 不支援專案自訂指令檔，故不投影 commands。
    # 工具目錄中非 Codelk 產生（無對應標記）的同名檔不覆寫、不記錄、不刪除，只警告；
    # 已移除資產的舊投影（含標記者）會刪除並清空目錄。
    param([object]$OldAgentMap, [object]$OldCommandMap)
    $expectedAgents = [ordered]@{}
    $expectedCommands = [ordered]@{}
    $stats = @{ Created = 0; Updated = 0; Unchanged = 0; Deleted = 0 }
    $warned = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::Ordinal)

    foreach ($ag in @(Get-CodelkAgents)) {
        $id = [string]$ag.DirName
        $md = (Build-CodelkAgentMarkdown -Agent $ag -Marker $script:AgentMarker) -replace "`r`n", "`n"
        $toml = (Build-CodelkAgentToml -Agent $ag) -replace "`r`n", "`n"
        $mdHash = 'sha256:' + (Get-Sha256Hex -Text $md)
        $tomlHash = 'sha256:' + (Get-Sha256Hex -Text $toml)
        $targets = @(
            @{ Rel = ('.claude/agents/' + $id + '.md'); Content = $md; Hash = $mdHash; Marker = $script:AgentMarker },
            @{ Rel = ('.gemini/agents/' + $id + '.md'); Content = $md; Hash = $mdHash; Marker = $script:AgentMarker },
            @{ Rel = ('.codex/agents/' + $id + '.toml'); Content = $toml; Hash = $tomlHash; Marker = $script:CodexAgentMarker }
        )
        foreach ($t in $targets) {
            $rel = [string]$t.Rel
            $abs = [System.IO.Path]::Combine($script:Root, ($rel -replace '/', [System.IO.Path]::DirectorySeparatorChar))
            $exists = [System.IO.File]::Exists($abs)
            if ($exists) {
                $old = Read-Text -Path $abs
                if ($old.IndexOf([string]$t.Marker, [System.StringComparison]::Ordinal) -lt 0) {
                    Add-Warn ('{0} 已存在且非 Codelk 產生（無 {1} 標記），已保留、不覆寫。' -f $rel, [string]$t.Marker)
                    [void]$warned.Add($rel)
                    continue
                }
                $oldNorm = ($old -replace "`r`n", "`n")
                if ($oldNorm -ceq [string]$t.Content) {
                    $stats.Unchanged++
                    $expectedAgents[$rel] = [string]$t.Hash
                    continue
                }
            }
            Write-TextAtomic -Path $abs -Content ([string]$t.Content)
            if ($exists) { $stats.Updated++ } else { $stats.Created++ }
            $expectedAgents[$rel] = [string]$t.Hash
        }
    }

    foreach ($cm in @(Get-CodelkCommands)) {
        $id = [string]$cm.Name
        $md = (Build-CodelkCommandMarkdown -Command $cm -Marker $script:CommandMarker) -replace "`r`n", "`n"
        $toml = (Build-CodelkCommandToml -Command $cm) -replace "`r`n", "`n"
        $mdHash = 'sha256:' + (Get-Sha256Hex -Text $md)
        $tomlHash = 'sha256:' + (Get-Sha256Hex -Text $toml)
        $relClaude = '.claude/commands/' + $id + '.md'
        $relGemini = '.gemini/commands/' + $id + '.toml'
        foreach ($t in @(
            @{ Rel = $relClaude; Content = $md; Hash = $mdHash; Marker = $script:CommandMarker },
            @{ Rel = $relGemini; Content = $toml; Hash = $tomlHash; Marker = $script:CodexCommandMarker }
        )) {
            $rel = [string]$t.Rel
            $abs = [System.IO.Path]::Combine($script:Root, ($rel -replace '/', [System.IO.Path]::DirectorySeparatorChar))
            $exists = [System.IO.File]::Exists($abs)
            if ($exists) {
                $old = Read-Text -Path $abs
                if ($old.IndexOf([string]$t.Marker, [System.StringComparison]::Ordinal) -lt 0) {
                    Add-Warn ('{0} 已存在且非 Codelk 產生（無 {1} 標記），已保留、不覆寫。' -f $rel, [string]$t.Marker)
                    [void]$warned.Add($rel)
                    continue
                }
                $oldNorm = ($old -replace "`r`n", "`n")
                if ($oldNorm -ceq [string]$t.Content) {
                    $stats.Unchanged++
                    $expectedCommands[$rel] = [string]$t.Hash
                    continue
                }
            }
            Write-TextAtomic -Path $abs -Content ([string]$t.Content)
            if ($exists) { $stats.Updated++ } else { $stats.Created++ }
            $expectedCommands[$rel] = [string]$t.Hash
        }
    }

    # 已移除資產的舊投影：只刪含對應標記者
    foreach ($pair in @(
        @{ Map = $OldAgentMap; Expected = $expectedAgents; Markers = @($script:AgentMarker, $script:CodexAgentMarker); Label = 'agent' },
        @{ Map = $OldCommandMap; Expected = $expectedCommands; Markers = @($script:CommandMarker, $script:CodexCommandMarker); Label = 'command' }
    )) {
        $oldMap = $pair.Map
        if ($null -eq $oldMap) { continue }
        foreach ($e in @(Get-MapEntries -Object $oldMap)) {
            $rel = [string]$e.Name
            $expected = $pair.Expected
            if ($expected.Contains($rel)) { continue }
            if ($warned.Contains($rel)) { continue }
            $abs = [System.IO.Path]::Combine($script:Root, ($rel -replace '/', [System.IO.Path]::DirectorySeparatorChar))
            if (-not [System.IO.File]::Exists($abs)) { continue }
            $old = Read-Text -Path $abs
            $hasMarker = $false
            foreach ($mk in @($pair.Markers)) {
                if ($old.IndexOf([string]$mk, [System.StringComparison]::Ordinal) -ge 0) { $hasMarker = $true; break }
            }
            if (-not $hasMarker) {
                Add-Warn ('{0} 為非 Codelk 產生，已保留、不刪除。' -f $rel)
                continue
            }
            try {
                [System.IO.File]::Delete($abs)
                $stats.Deleted++
                $parentDir = [System.IO.Path]::GetDirectoryName($abs)
                if ([System.IO.Directory]::Exists($parentDir) -and [System.IO.Directory]::GetFileSystemEntries($parentDir).Length -eq 0) {
                    [System.IO.Directory]::Delete($parentDir, $false)
                }
            } catch {
                Add-Warn ('無法刪除舊 {0} 投影：{1}（{2}）' -f $pair.Label, $rel, $_.Exception.Message)
            }
        }
    }

    $changed = ($stats.Created + $stats.Updated + $stats.Deleted) -gt 0
    return [pscustomobject]@{
        Agents     = [pscustomobject]$expectedAgents
        Commands   = [pscustomobject]$expectedCommands
        AgentCount = @(Get-CodelkAgents).Count
        CommandCount = @(Get-CodelkCommands).Count
        Created    = $stats.Created
        Updated    = $stats.Updated
        Unchanged  = $stats.Unchanged
        Deleted    = $stats.Deleted
        Changed    = $changed
        Status     = $(if ($changed) { 'UPDATED' } else { 'UNCHANGED' })
    }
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

        $secrets = Read-SecretsEnv -Quiet
        $gateway = Get-CodexGatewayConfig -Secrets $secrets

        # 模型選單（/model）：models.override.json > models-cache.json（auto=true 時依家族過濾） > 預設模型
        $modelOverride = Get-CodelkModelOverride
        if ($modelOverride.Exists -and -not $modelOverride.Valid) {
            Add-Warn ('.codelk/settings/models.override.json 無法解析（{0}）；已忽略，改用 models-cache.json／預設模型。' -f $modelOverride.Error)
            $invalidHash = $modelOverride.InputHash
            $modelOverride = [pscustomobject]@{
                Exists                = $false
                Valid                 = $false
                Error                 = $modelOverride.Error
                InputHash             = $invalidHash
                Auto                  = $true
                ReplaceBuiltInOptions = $true
                Models                = [pscustomobject]@{ claude = ''; codex = ''; gemini = '' }
                Lists                 = [pscustomobject]@{ claude = @(); codex = @(); gemini = @() }
            }
        }
        $modelCache = Get-CodelkModelCache
        $modelEntries = @{}
        $modelSources = @{}
        foreach ($toolKey in @('claude', 'codex', 'gemini')) {
            $defModel = Get-CodelkDefaultModel -Tool $toolKey -Secrets $secrets
            $resolved = Resolve-CodelkModelEntries -Tool $toolKey -Override $modelOverride -Cache $modelCache -DefaultModel $defModel
            $modelEntries[$toolKey] = @($resolved.Entries)
            $modelSources[$toolKey] = [string]$resolved.Source
        }

        $claudeResult = Render-JsonToolSettings -RelPath $claudeRel -Tool 'claude' -Servers $mcp.Servers
        $geminiResult = Render-JsonToolSettings -RelPath $geminiRel -Tool 'gemini' -Servers $mcp.Servers -ModelEntries $modelEntries['gemini'] -PruneModels $true

        $claudeModelResult = Render-ClaudeModelSettings -Entries $modelEntries['claude'] -ReplaceBuiltInOptions ([bool]$modelOverride.ReplaceBuiltInOptions)
        $codexCatalogResult = Render-CodexModelCatalog -Entries $modelEntries['codex']
        $codexCatalogFile = ''
        $codexCatalogPath = [System.IO.Path]::Combine([System.IO.Path]::Combine($script:Root, '.codex'), 'models.codelk.json')
        if ($codexCatalogResult.Status -ne 'SKIPPED' -and [System.IO.File]::Exists($codexCatalogPath)) {
            $codexCatalogFile = 'models.codelk.json'
        }
        $codexResult = Render-CodexConfig -RelPath $codexRel -Servers $mcp.Servers -Gateway $gateway -CatalogFile $codexCatalogFile

        $oldRenderForStubs = Get-Prop -Object $state -Name 'render'
        $oldStubMap = $null
        $oldAgentMap = $null
        $oldCommandMap = $null
        if ($null -ne $oldRenderForStubs) {
            $oldStubMap = Get-Prop -Object $oldRenderForStubs -Name 'skills'
            $oldAgentMap = Get-Prop -Object $oldRenderForStubs -Name 'agents'
            $oldCommandMap = Get-Prop -Object $oldRenderForStubs -Name 'commands'
        }
        $stubResult = Render-SkillStubs -OldStubMap $oldStubMap
        $assetResult = Render-AgentsAndCommands -OldAgentMap $oldAgentMap -OldCommandMap $oldCommandMap

        $outputs = [ordered]@{}
        $managed = [ordered]@{}
        foreach ($res in @($claudeResult, $geminiResult, $codexResult)) {
            $outputs[$res.RelPath] = $res.FileHash
            $managed[$res.RelPath] = $res.ManagedHash
        }
        if ($null -ne $claudeModelResult -and $claudeModelResult.Status -ne 'SKIPPED') {
            $outputs[$claudeModelResult.RelPath] = $claudeModelResult.FileHash
            $managed[$claudeModelResult.RelPath] = $claudeModelResult.ManagedHash
        }
        if ($null -ne $codexCatalogResult -and $codexCatalogResult.Status -ne 'SKIPPED' -and -not [string]::IsNullOrEmpty($codexCatalogResult.FileHash)) {
            $outputs[$codexCatalogResult.RelPath] = $codexCatalogResult.FileHash
            $managed[$codexCatalogResult.RelPath] = $codexCatalogResult.ManagedHash
        }

        $inputHash = 'sha256:' + (Get-Sha256Hex -Text ('absent'))
        $inputs = [ordered]@{}
        if ($mcp.Exists) {
            $inputHash = $mcp.InputHash
            $inputs['.codelk/settings/mcp.json'] = $mcp.InputHash
        }
        $secretsPath = [System.IO.Path]::Combine([System.IO.Path]::Combine($codelkDir, 'local'), 'secrets.env')
        if ([System.IO.File]::Exists($secretsPath)) {
            $secretsHash = 'sha256:' + (Get-Sha256Hex -Text (Read-Text -Path $secretsPath))
            $inputs['.codelk/local/secrets.env'] = $secretsHash
            $inputHash = 'sha256:' + (Get-Sha256Hex -Text ($inputHash + "`n" + $secretsHash))
        }
        $skillsInputHash = Get-CodelkSkillsInputHash
        $inputs['.codelk/skills'] = $skillsInputHash
        $inputHash = 'sha256:' + (Get-Sha256Hex -Text ($inputHash + "`n" + $skillsInputHash))
        $agentsInputHash = Get-CodelkAgentsInputHash
        $inputs['.codelk/agents'] = $agentsInputHash
        $inputHash = 'sha256:' + (Get-Sha256Hex -Text ($inputHash + "`n" + $agentsInputHash))
        $commandsInputHash = Get-CodelkCommandsInputHash
        $inputs['.codelk/commands'] = $commandsInputHash
        $inputHash = 'sha256:' + (Get-Sha256Hex -Text ($inputHash + "`n" + $commandsInputHash))
        $modelsInputHash = Get-CodelkModelsInputHash -Override $modelOverride -Cache $modelCache
        $inputs['.codelk/settings/models.override.json'] = $modelOverride.InputHash
        $inputs['.codelk/local/models-cache.json'] = $modelCache.InputHash
        $inputHash = 'sha256:' + (Get-Sha256Hex -Text ($inputHash + "`n" + $modelsInputHash))

        $newRender = [pscustomobject][ordered]@{
            rendererVersion = $script:RendererVersion
            root            = ($script:Root -replace '\\', '/')
            inputHash       = $inputHash
            inputs          = [pscustomobject]$inputs
            outputs         = [pscustomobject]$outputs
            managed         = [pscustomobject]$managed
            skills          = $stubResult.Stubs
            agents          = $assetResult.Agents
            commands        = $assetResult.Commands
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
        Write-Output ('SKILL stubs : {0} ({1} skill(s), {2} stub(s))' -f $stubResult.Status, $stubResult.Skills, @(Get-MapEntries -Object $stubResult.Stubs).Count)
        $assetFileCount = @(Get-MapEntries -Object $assetResult.Agents).Count + @(Get-MapEntries -Object $assetResult.Commands).Count
        Write-Output ('AGENTS/CMDS : {0} ({1} agent(s), {2} command(s); {3} file(s))' -f $assetResult.Status, $assetResult.AgentCount, $assetResult.CommandCount, $assetFileCount)
        $modelSummary = @(
            ('claude={0}/{1}' -f @($modelEntries['claude']).Count, $modelSources['claude']),
            ('codex={0}/{1}' -f @($modelEntries['codex']).Count, $modelSources['codex']),
            ('gemini={0}/{1}' -f @($modelEntries['gemini']).Count, $modelSources['gemini'])
        ) -join ', '
        $modelChanged = ($claudeModelResult.Status -ne 'UNCHANGED') -or ($geminiResult.Status -ne 'UNCHANGED') -or (($codexCatalogResult.Status -ne 'UNCHANGED') -and ($codexCatalogResult.Status -ne 'SKIPPED'))
        $modelStatus = 'UNCHANGED'
        if ($modelChanged) { $modelStatus = 'UPDATED' }
        Write-Output ('MODELS      : {0} ({1})' -f $modelStatus, $modelSummary)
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
