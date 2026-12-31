#Requires -Version 5.1
<#
.SYNOPSIS
  Codelk 共用函式庫：專案級互斥鎖、render-state.json、SHA-256、原子寫入、受控區塊驗校、會話登錄。
.DESCRIPTION
  由 .codelk/bin/apply-settings.ps1 與根目錄 start-*.ps1 以 dot-source 引入（. .codelk/bin/codelk-common.ps1）。
  呼叫端須先設定 $script:Root（專案根目錄絕對路徑）並依需要設定 $script:LockPath。
  本檔不執行任何動作、不寫入任何檔案、不含任何機密。
#>
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$script:Utf8NoBom = [System.Text.UTF8Encoding]::new($false)
$script:AcquiredLock = $false
$script:LockPath = ''
$script:RendererVersion = '1.1.6'
$script:ManagedStart = '<!-- CODELK:MANAGED:START -->'
$script:ManagedEnd = '<!-- CODELK:MANAGED:END -->'
$script:SkillStubMarker = '<!-- CODELK:SKILL-STUB:auto -->'
$script:AgentMarker = '<!-- CODELK:AGENT:auto -->'
$script:CommandMarker = '<!-- CODELK:COMMAND:auto -->'
$script:CodexAgentMarker = '# CODELK:AGENT:auto'
$script:CodexCommandMarker = '# CODELK:COMMAND:auto'


function Get-Prop {
    param(
        [object]$Object,
        [string]$Name
    )
    if ($null -eq $Object) { return $null }
    if ($Object -is [System.Collections.IDictionary]) {
        if ($Object.Contains($Name)) { return $Object[$Name] }
        return $null
    }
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
    if ($Object -is [System.Collections.IDictionary]) {
        $Object[$Name] = $Value
        return
    }
    [void]$Object.PSObject.Properties.Remove($Name)
    $Object | Add-Member -MemberType NoteProperty -Name $Name -Value $Value -Force
}

function Get-MapEntries {
    # 統一回傳鍵值清單（Name/Value），同時支援 PSCustomObject 與 IDictionary（ConvertFrom-CodelkJson 的 OrderedDictionary）
    param([object]$Object)
    $result = New-Object System.Collections.ArrayList
    if ($null -eq $Object) { return @() }
    if ($Object -is [System.Collections.IDictionary]) {
        foreach ($k in $Object.Keys) {
            [void]$result.Add([pscustomobject]@{ Name = [string]$k; Value = $Object[$k] })
        }
        return @($result.ToArray())
    }
    foreach ($p in $Object.PSObject.Properties) {
        [void]$result.Add([pscustomobject]@{ Name = [string]$p.Name; Value = $p.Value })
    }
    return @($result.ToArray())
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

function ConvertFrom-CodelkJson {
    # 容錯 JSON 解析（PS 5.1／7 皆可用）：回傳大小寫敏感（Ordinal）的 OrderedDictionary。
    # 用途：工具執行期寫出的設定檔可能含僅大小寫不同的重複鍵（例如 Claude Code 的
    # .claude/.claude.json 的 projects 同時出現 "E:/MyProject" 與 "e:/MyProject"），
    # PowerShell 內建 ConvertFrom-Json 會拋出重複鍵例外而無法解析。
    # 參數：-Text 為完整 JSON 字串；物件→OrderedDictionary、陣列→ArrayList、字串→已解碼字串、
    # 數字→long（整數）或 double、布林→bool、null→$null。格式錯誤時 throw。
    param([string]$Text)
    if ($null -eq $Text) { return $null }
    if ($Text.Length -gt 0 -and [int]$Text[0] -eq 0xFEFF) { $Text = $Text.Substring(1) }
    $script:JsonT = $Text
    $script:JsonP = 0
    $script:JsonN = $Text.Length

    $script:JsonSkipWs = {
        while ($script:JsonP -lt $script:JsonN) {
            $c = $script:JsonT[$script:JsonP]
            if ($c -eq ' ' -or $c -eq "`t" -or $c -eq "`r" -or $c -eq "`n") { $script:JsonP++ } else { break }
        }
    }

    $script:JsonParseString = {
        & $script:JsonSkipWs
        $start = $script:JsonP
        if ($script:JsonP -ge $script:JsonN -or $script:JsonT[$script:JsonP] -ne '"') {
            throw ('JSON 物件鍵必須是字串（位置 {0}）' -f $start)
        }
        $script:JsonP++
        $sb = New-Object System.Text.StringBuilder
        while ($script:JsonP -lt $script:JsonN) {
            $c = $script:JsonT[$script:JsonP]
            if ($c -eq '"') { $script:JsonP++; return $sb.ToString() }
            if ($c -eq '\') {
                $script:JsonP++
                if ($script:JsonP -ge $script:JsonN) { throw 'JSON 字串跳脫不完整' }
                $e = $script:JsonT[$script:JsonP]
                $script:JsonP++
                if ($e -eq '"') { [void]$sb.Append('"') }
                elseif ($e -eq '\') { [void]$sb.Append('\') }
                elseif ($e -eq '/') { [void]$sb.Append('/') }
                elseif ($e -eq 'b') { [void]$sb.Append([char]8) }
                elseif ($e -eq 'f') { [void]$sb.Append([char]12) }
                elseif ($e -eq 'n') { [void]$sb.Append([char]10) }
                elseif ($e -eq 'r') { [void]$sb.Append([char]13) }
                elseif ($e -eq 't') { [void]$sb.Append([char]9) }
                elseif ($e -eq 'u') {
                    if ($script:JsonP + 4 -gt $script:JsonN) { throw 'JSON \\u 跳脫不完整' }
                    $hex = $script:JsonT.Substring($script:JsonP, 4)
                    $code = [System.Convert]::ToInt32($hex, 16)
                    [void]$sb.Append([char]$code)
                    $script:JsonP += 4
                }
                else { throw ('JSON 未知跳脫字元（位置 {0}）' -f $script:JsonP) }
            } else {
                [void]$sb.Append($c)
                $script:JsonP++
            }
        }
        throw 'JSON 字串未閉合'
    }

    $script:JsonParseNumber = {
        & $script:JsonSkipWs
        $start = $script:JsonP
        while ($script:JsonP -lt $script:JsonN) {
            $c = $script:JsonT[$script:JsonP]
            if (($c -ge '0' -and $c -le '9') -or $c -eq '-' -or $c -eq '+' -or $c -eq '.' -or $c -eq 'e' -or $c -eq 'E') { $script:JsonP++ } else { break }
        }
        $tok = $script:JsonT.Substring($start, $script:JsonP - $start)
        if ($tok.Length -eq 0) { throw ('JSON 數值語法錯誤（位置 {0}）' -f $start) }
        $longVal = 0
        if ([long]::TryParse($tok, [System.Globalization.NumberStyles]::Integer, [System.Globalization.CultureInfo]::InvariantCulture, [ref]$longVal)) { return $longVal }
        $dblVal = 0.0
        if ([double]::TryParse($tok, [System.Globalization.NumberStyles]::Float, [System.Globalization.CultureInfo]::InvariantCulture, [ref]$dblVal)) { return $dblVal }
        throw ('JSON 數值語法錯誤（位置 {0}）' -f $start)
    }

    $script:JsonParseValue = $null
    $script:JsonParseObject = {
        $script:JsonP++ # {
        $d = New-Object System.Collections.Specialized.OrderedDictionary ([System.StringComparer]::Ordinal)
        & $script:JsonSkipWs
        if ($script:JsonP -lt $script:JsonN -and $script:JsonT[$script:JsonP] -eq '}') { $script:JsonP++; return , $d }
        while ($true) {
            $k = & $script:JsonParseString
            & $script:JsonSkipWs
            if ($script:JsonP -ge $script:JsonN -or $script:JsonT[$script:JsonP] -ne ':') { throw ('JSON 缺少冒號（位置 {0}）' -f $script:JsonP) }
            $script:JsonP++
            $v = & $script:JsonParseValue
            $d[$k] = $v
            & $script:JsonSkipWs
            if ($script:JsonP -ge $script:JsonN) { throw 'JSON 物件未閉合' }
            $c = $script:JsonT[$script:JsonP]
            if ($c -eq ',') { $script:JsonP++; continue }
            if ($c -eq '}') { $script:JsonP++; return , $d }
            throw ('JSON 物件語法錯誤（位置 {0}）' -f $script:JsonP)
        }
    }

    $script:JsonParseArray = {
        $script:JsonP++ # [
        $list = New-Object System.Collections.ArrayList
        & $script:JsonSkipWs
        if ($script:JsonP -lt $script:JsonN -and $script:JsonT[$script:JsonP] -eq ']') { $script:JsonP++; return , $list }
        while ($true) {
            $v = & $script:JsonParseValue
            [void]$list.Add($v)
            & $script:JsonSkipWs
            if ($script:JsonP -ge $script:JsonN) { throw 'JSON 陣列未閉合' }
            $c = $script:JsonT[$script:JsonP]
            if ($c -eq ',') { $script:JsonP++; continue }
            if ($c -eq ']') { $script:JsonP++; return , $list }
            throw ('JSON 陣列語法錯誤（位置 {0}）' -f $script:JsonP)
        }
    }

    $script:JsonParseValue = {
        & $script:JsonSkipWs
        if ($script:JsonP -ge $script:JsonN) { throw 'JSON 意外結束' }
        $c = $script:JsonT[$script:JsonP]
        if ($c -eq '{') { return (& $script:JsonParseObject) }
        if ($c -eq '[') { return (& $script:JsonParseArray) }
        if ($c -eq '"') { return (& $script:JsonParseString) }
        if ($c -eq 't') { $script:JsonP += 4; return $true }
        if ($c -eq 'f') { $script:JsonP += 5; return $false }
        if ($c -eq 'n') { $script:JsonP += 4; return $null }
        return (& $script:JsonParseNumber)
    }

    $result = & $script:JsonParseValue
    & $script:JsonSkipWs
    if ($script:JsonP -ne $script:JsonN) { throw ('JSON 尾端有額外內容（位置 {0}）' -f $script:JsonP) }
    return , $result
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

function ConvertTo-CanonicalJsonString {
    # 產生與 PowerShell 版本無關的 JSON 字串字面值（不轉義 & < > '，非 ASCII 原樣輸出）
    param([string]$Text)
    $sb = New-Object System.Text.StringBuilder
    [void]$sb.Append('"')
    foreach ($ch in $Text.ToCharArray()) {
        $code = [int]$ch
        if ($ch -eq '"') { [void]$sb.Append('\"') }
        elseif ($ch -eq '\') { [void]$sb.Append('\\') }
        elseif ($code -eq 8) { [void]$sb.Append('\b') }
        elseif ($code -eq 9) { [void]$sb.Append('\t') }
        elseif ($code -eq 10) { [void]$sb.Append('\n') }
        elseif ($code -eq 12) { [void]$sb.Append('\f') }
        elseif ($code -eq 13) { [void]$sb.Append('\r') }
        elseif ($code -lt 32) { [void]$sb.Append(('\u{0:x4}' -f $code)) }
        else { [void]$sb.Append($ch) }
    }
    [void]$sb.Append('"')
    return $sb.ToString()
}

function ConvertTo-CanonicalJson {
    # 確定性 JSON 序列化：物件鍵以 Ordinal 排序、無多餘空白；
    # 目的為跨 PowerShell 5.1 / 7 產生相同字串，供受控內容雜湊使用。
    param([object]$Value)
    if ($null -eq $Value) { return 'null' }
    if ($Value -is [string]) { return (ConvertTo-CanonicalJsonString -Text ([string]$Value)) }
    if ($Value -is [bool]) {
        if ($Value) { return 'true' }
        return 'false'
    }
    if ($Value -is [int] -or $Value -is [long] -or $Value -is [double] -or $Value -is [decimal] -or $Value -is [single]) {
        return [System.Convert]::ToString($Value, [System.Globalization.CultureInfo]::InvariantCulture)
    }
    if ($Value -is [System.Collections.IDictionary]) {
        $keys = New-Object System.Collections.ArrayList
        foreach ($k in $Value.Keys) { [void]$keys.Add([string]$k) }
        $keys.Sort([System.StringComparer]::Ordinal)
        $parts = New-Object System.Collections.ArrayList
        foreach ($k in $keys) {
            [void]$parts.Add((ConvertTo-CanonicalJsonString -Text $k) + ':' + (ConvertTo-CanonicalJson -Value $Value[$k]))
        }
        return ('{' + ($parts.ToArray() -join ',') + '}')
    }
    if ($Value -is [System.Collections.IEnumerable]) {
        $items = New-Object System.Collections.ArrayList
        foreach ($item in $Value) {
            [void]$items.Add((ConvertTo-CanonicalJson -Value $item))
        }
        return ('[' + ($items.ToArray() -join ',') + ']')
    }
    $props = @($Value.PSObject.Properties | Where-Object { $_.MemberType -eq 'NoteProperty' })
    $names = New-Object System.Collections.ArrayList
    foreach ($p in $props) { [void]$names.Add([string]$p.Name) }
    $names.Sort([System.StringComparer]::Ordinal)
    $parts = New-Object System.Collections.ArrayList
    foreach ($n in $names) {
        $pv = Get-Prop -Object $Value -Name $n
        [void]$parts.Add((ConvertTo-CanonicalJsonString -Text $n) + ':' + (ConvertTo-CanonicalJson -Value $pv))
    }
    return ('{' + ($parts.ToArray() -join ',') + '}')
}

function Get-CanonicalJsonHash {
    # 受控 JSON 內容的雜湊（與 PowerShell 版本無關）
    param([object]$Value)
    $text = ConvertTo-CanonicalJson -Value $Value
    return ('sha256:' + (Get-Sha256Hex -Text ($text + "`n")))
}

function Get-CodelkValue {
    # secrets.env 優先，其次行程環境變數（與 sync-models / install-global 的讀取順序一致）
    param(
        [object]$Secrets,
        [string]$Name
    )
    if ($null -ne $Secrets -and $Secrets.Contains($Name)) {
        $v = [string]$Secrets[$Name]
        if (-not [string]::IsNullOrWhiteSpace($v)) { return $v.Trim() }
    }
    $envVal = [System.Environment]::GetEnvironmentVariable($Name)
    if (-not [string]::IsNullOrWhiteSpace($envVal)) { return $envVal.Trim() }
    return ''
}

function Get-CodexBootstrapArgs {
    # 由 secrets.env 產生 Codex CLI 的非機密啟動參數（-c 旗標）：
    #   model / model_provider / [model_providers.codelk]（端點與 env_key 名稱，不含金鑰值）
    #   以及本專案目錄的 trust_level = "trusted"（隔離 CODEX_HOME 為專案專屬）
    param([object]$Secrets)
    $list = New-Object System.Collections.ArrayList
    $model = Get-CodelkValue -Secrets $Secrets -Name 'CODEX_MODEL'
    if ([string]::IsNullOrWhiteSpace($model)) { $model = Get-CodelkValue -Secrets $Secrets -Name 'OPENAI_MODEL' }
    $baseUrl = Get-CodelkValue -Secrets $Secrets -Name 'OPENAI_BASE_URL'
    if (-not [string]::IsNullOrWhiteSpace($model)) {
        [void]$list.Add('-c')
        [void]$list.Add(('model="{0}"' -f ($model.Replace('\', '\\').Replace('"', '\"'))))
    }
    if (-not [string]::IsNullOrWhiteSpace($baseUrl)) {
        [void]$list.Add('-c')
        [void]$list.Add('model_provider="codelk"')
        [void]$list.Add('-c')
        [void]$list.Add('model_providers.codelk.name="Codelk Gateway"')
        [void]$list.Add('-c')
        [void]$list.Add(('model_providers.codelk.base_url="{0}"' -f ($baseUrl.Replace('\', '\\').Replace('"', '\"'))))
        [void]$list.Add('-c')
        [void]$list.Add('model_providers.codelk.env_key="CODELK_API_KEY"')
        [void]$list.Add('-c')
        [void]$list.Add('model_providers.codelk.wire_api="responses"')
    }
    $rootEsc = $script:Root.Replace('\', '\\').Replace('"', '\"')
    [void]$list.Add('-c')
    [void]$list.Add(('projects."{0}".trust_level="trusted"' -f $rootEsc))
    return @($list.ToArray())
}

function Get-CodexGatewayConfig {
    # 由 secrets.env 推導 Codex 的 gateway 設定（非機密；與 Get-CodexBootstrapArgs 的 -c 參數一致）。
    # 供 apply-settings.ps1 寫入 .codex/config.toml：VS Code 整合終端直接開 codex 時，
    # 沒有啟動器的 -c 引導參數，必須靠 config.toml 的 model/model_provider/[model_providers.codelk]。
    # 回傳：Model、BaseUrl（皆可能為空字串，空表示未設定不產生對應設定）。
    param([object]$Secrets)
    $model = Get-CodelkValue -Secrets $Secrets -Name 'CODEX_MODEL'
    if ([string]::IsNullOrWhiteSpace($model)) { $model = Get-CodelkValue -Secrets $Secrets -Name 'OPENAI_MODEL' }
    $baseUrl = Get-CodelkValue -Secrets $Secrets -Name 'OPENAI_BASE_URL'
    return [pscustomobject]@{ Model = $model; BaseUrl = $baseUrl }
}

function Split-CodexManagedBlock {
    # 把 Codex 受控區塊（# CODELK:MANAGED:START/END 之間）拆成：
    #   Normalized：渲染器擁有的區段（START + 受控區段 + END），用於計算受控內容雜湊；
    #   Foreign   ：工具執行期插入區塊內的外來表（例如 Codex CLI 的 [tui]），重寫時搬出區塊外保留。
    # 受控區段判定：表頭為 [model_providers.codelk]、[projects."<root>"]（不分大小寫），或 [mcp_servers.*]。
    param([string]$BlockText, [string]$Root)
    $sMarker = '# CODELK:MANAGED:START'
    $eMarker = '# CODELK:MANAGED:END'
    $text = ($BlockText -replace "`r`n", "`n")
    $sIdx = $text.IndexOf($sMarker, [System.StringComparison]::Ordinal)
    $eIdx = $text.IndexOf($eMarker, [System.StringComparison]::Ordinal)
    if ($sIdx -lt 0 -or $eIdx -lt 0 -or $eIdx -lt $sIdx) {
        return [pscustomobject]@{ Normalized = $text; Foreign = @() }
    }
    $inner = $text.Substring($sIdx + $sMarker.Length, $eIdx - ($sIdx + $sMarker.Length))
    $rootEsc = $Root.ToLowerInvariant().Replace('\', '\\').Replace('"', '\"')
    $projectsHeader = '[projects."' + $rootEsc + '"]'
    $lines = @($inner -split "`n")
    $groups = New-Object System.Collections.ArrayList
    $foreign = New-Object System.Collections.ArrayList
    $cur = New-Object System.Collections.ArrayList
    $curForeign = $false
    $flush = {
        if ($cur.Count -gt 0) {
            $s = 0
            while ($s -lt $cur.Count -and $cur[$s].Trim().Length -eq 0) { $s++ }
            $e = $cur.Count - 1
            while ($e -ge $s -and $cur[$e].Trim().Length -eq 0) { $e-- }
            if ($e -ge $s) {
                $body = @(); for ($i = $s; $i -le $e; $i++) { $body += $cur[$i] }
                if ($curForeign) { [void]$foreign.Add(($body -join "`n")) }
                else { [void]$groups.Add(($body -join "`n")) }
            }
        }
        $cur.Clear()
    }
    foreach ($line in $lines) {
        $t = $line.Trim()
        if ($t.StartsWith('[')) {
            & $flush
            $curForeign = -not (($t -eq '[model_providers.codelk]') -or ($t -ieq $projectsHeader) -or $t.StartsWith('[mcp_servers.') -or $t.StartsWith('[[mcp_servers.'))
        }
        [void]$cur.Add($line)
    }
    & $flush
    $bodyText = ($groups.ToArray() -join "`n`n")
    return [pscustomobject]@{
        Normalized = ($sMarker + "`n" + $bodyText + "`n" + $eMarker)
        Foreign    = [string[]]$foreign.ToArray()
    }
}

function Get-CodexManagedBlockNormalized {
    # 回傳 Codex 受控區塊的標準化文字（排除工具插入區塊內的外來表），用於受控內容雜湊。
    param([string]$BlockText, [string]$Root)
    return (Split-CodexManagedBlock -BlockText $BlockText -Root $Root).Normalized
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
                $doc = ConvertFrom-CodelkJson -Text (Read-Text -Path $Path)
                $holderPid = Get-Prop -Object $doc -Name 'pid'
                $holderStart = Get-IsoString -Value (Get-Prop -Object $doc -Name 'processStartTime')
                $holderOp = [string](Get-Prop -Object $doc -Name 'operation')
                $parsed = $true
            } catch {
                $parsed = $false
            }
            if ($parsed -and (Test-ProcessAlive -ProcessId $holderPid -StartIso $holderStart)) {
                if ((Get-Date) -ge $deadline) {
                    throw ("取得鎖逾時：目前由 {0}（pid {1}）持有，請稍後再試。" -f $holderOp, $holderPid)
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
    $doc = ConvertFrom-CodelkJson -Text $text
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

function Get-RulesFingerprint {
    param([string[]]$RuleFiles)
    $entries = New-Object System.Collections.ArrayList
    foreach ($rf in $RuleFiles) {
        $abs = [System.IO.Path]::Combine($script:Root, ($rf -replace '/', [System.IO.Path]::DirectorySeparatorChar))
        $hash = ''
        if ([System.IO.File]::Exists($abs)) { $hash = Get-FileSha256 -Path $abs }
        [void]$entries.Add(($rf + ':' + $hash))
    }
    $fingerprintText = ($entries.ToArray() -join "`n")
    return ('sha256:' + (Get-Sha256Hex -Text $fingerprintText))
}

function ConvertFrom-SkillFrontmatter {
    # 解析 SKILL.md 的 YAML frontmatter（只取 name／description 單行值；無法解析時回傳空值）
    param([string]$Text)
    $result = [ordered]@{ Name = ''; Description = '' }
    if ($null -eq $Text) { return $result }
    $t = $Text
    if ($t.Length -gt 0 -and [int]$t[0] -eq 0xFEFF) { $t = $t.Substring(1) }
    $lines = @($t -split "`r?`n")
    if ($lines.Count -lt 2) { return $result }
    if ($lines[0].Trim() -ne '---') { return $result }
    $end = -1
    for ($i = 1; $i -lt $lines.Count; $i++) {
        if ($lines[$i].Trim() -eq '---') { $end = $i; break }
    }
    if ($end -lt 0) { return $result }
    for ($i = 1; $i -lt $end; $i++) {
        $line = [string]$lines[$i]
        $trim = $line.Trim()
        if ($trim.Length -eq 0 -or $trim.StartsWith('#')) { continue }
        $colon = $line.IndexOf(':')
        if ($colon -lt 1) { continue }
        $key = $line.Substring(0, $colon).Trim().ToLowerInvariant()
        $val = $line.Substring($colon + 1).Trim()
        if ($val.Length -ge 2) {
            $first = $val.Substring(0, 1)
            $last = $val.Substring($val.Length - 1, 1)
            if (($first -eq '"' -and $last -eq '"') -or ($first -eq "'" -and $last -eq "'")) {
                $val = $val.Substring(1, $val.Length - 2)
                if ($first -eq '"') {
                    $val = $val.Replace('\"', '"').Replace('\\', '\')
                }
            }
        }
        if ($key -eq 'name') { $result['Name'] = $val }
        elseif ($key -eq 'description') { $result['Description'] = $val }
    }
    return $result
}

function ConvertTo-SkillYamlQuoted {
    # 產生雙引號 YAML 字串值（單行；換行轉空白）
    param([string]$Value)
    $s = [string]$Value
    $s = $s -replace "`r", ' '
    $s = $s -replace "`n", ' '
    $s = $s.Replace('\', '\\').Replace('"', '\"')
    return ('"' + $s + '"')
}

function Get-CodelkSkills {
    # 掃描 .codelk/skills/<name>/SKILL.md（直接子目錄），回傳技能清單
    param()
    $skillsDir = [System.IO.Path]::Combine([System.IO.Path]::Combine($script:Root, '.codelk'), 'skills')
    $list = New-Object System.Collections.ArrayList
    if (-not [System.IO.Directory]::Exists($skillsDir)) {
        return @()
    }
    foreach ($dir in [System.IO.Directory]::GetDirectories($skillsDir)) {
        $dirName = [System.IO.Path]::GetFileName($dir)
        if ([string]::IsNullOrWhiteSpace($dirName)) { continue }
        if ($dirName.StartsWith('.')) { continue }
        $skillFile = [System.IO.Path]::Combine($dir, 'SKILL.md')
        if (-not [System.IO.File]::Exists($skillFile)) { continue }
        $text = Read-Text -Path $skillFile
        $fm = ConvertFrom-SkillFrontmatter -Text $text
        $name = [string]$fm['Name']
        if ([string]::IsNullOrWhiteSpace($name)) { $name = $dirName }
        $desc = [string]$fm['Description']
        $desc = ($desc -replace "`r", ' ' -replace "`n", ' ').Trim()
        [void]$list.Add([pscustomobject]@{
            DirName     = $dirName
            Name        = $name
            Description = $desc
            RelPath     = ('.codelk/skills/' + $dirName + '/SKILL.md')
        })
    }
    return @($list.ToArray() | Sort-Object -Property DirName)
}

function Build-SkillStubContent {
    # 產生工具端 stub SKILL.md 內容（指標；真正定義留在 .codelk/skills/<dir>/SKILL.md）
    param([object]$Skill)
    $dirName = [string](Get-Prop -Object $Skill -Name 'DirName')
    $name = [string](Get-Prop -Object $Skill -Name 'Name')
    $desc = [string](Get-Prop -Object $Skill -Name 'Description')
    $realRel = '.codelk/skills/' + $dirName + '/SKILL.md'
    $descOut = $desc
    if ($descOut.Length -gt 0) {
        $descOut = $descOut + '（Codelk 指標：執行前先讀 ' + $realRel + '）'
    } else {
        $descOut = 'Codelk 指標：執行前先讀 ' + $realRel
    }
    $lines = New-Object System.Collections.ArrayList
    [void]$lines.Add('---')
    [void]$lines.Add('name: ' + (ConvertTo-SkillYamlQuoted -Value $name))
    [void]$lines.Add('description: ' + (ConvertTo-SkillYamlQuoted -Value $descOut))
    [void]$lines.Add('---')
    [void]$lines.Add('')
    [void]$lines.Add($script:SkillStubMarker)
    [void]$lines.Add(('# {0}（Codelk 技能指標）' -f $name))
    [void]$lines.Add('')
    [void]$lines.Add(('本檔由 Codelk 自動產生（`apply-settings.ps1`），真正的技能定義在專案根的 `{0}`。' -f $realRel))
    [void]$lines.Add(('開始執行此技能前，必須先讀取 `{0}`；該目錄是此技能的 base 目錄，附帶檔案與腳本路徑都相對於它。' -f $realRel))
    [void]$lines.Add('')
    return ($lines.ToArray() -join "`n")
}

function Get-CodelkSkillsInputHash {
    # .codelk/skills 的輸入雜湊（技能檔清單與內容）；用於判斷 stub 是否需重建
    $entries = New-Object System.Collections.ArrayList
    foreach ($sk in @(Get-CodelkSkills)) {
        $rel = [string](Get-Prop -Object $sk -Name 'RelPath')
        $abs = [System.IO.Path]::Combine($script:Root, ($rel -replace '/', [System.IO.Path]::DirectorySeparatorChar))
        $hash = ''
        if ([System.IO.File]::Exists($abs)) { $hash = Get-FileSha256 -Path $abs }
        [void]$entries.Add(([string](Get-Prop -Object $sk -Name 'DirName') + ':' + $hash))
    }
    if ($entries.Count -eq 0) {
        return ('sha256:' + (Get-Sha256Hex -Text ('absent')))
    }
    return ('sha256:' + (Get-Sha256Hex -Text ($entries.ToArray() -join "`n")))
}

function ConvertTo-CodelkTomlString {
    # 產生 TOML 基本字串（雙引號，逸出反斜線、雙引號與控制字元）
    param([string]$Value)
    $s = [string]$Value
    $s = $s.Replace('\', '\\').Replace('"', '\"')
    $s = $s -replace "`r", '\r'
    $s = $s -replace "`n", '\n'
    $s = $s -replace "`t", '\t'
    return ('"' + $s + '"')
}

function ConvertFrom-CodelkFrontmatter {
    # 解析 Markdown 的 YAML frontmatter，回傳單行鍵值（key 小寫）與 body（frontmatter 之後的內容）。
    # 支援單行值（可帶雙引號／單引號）與 YAML 區塊序列（tools: 後接 "  - value" 行）。
    param([string]$Text)
    $result = [ordered]@{ Fields = @{}; Lists = @{}; Body = ''; HasFrontmatter = $false }
    if ($null -eq $Text) { return $result }
    $t = $Text
    if ($t.Length -gt 0 -and [int]$t[0] -eq 0xFEFF) { $t = $t.Substring(1) }
    $t = $t -replace "`r`n", "`n"
    $lines = @($t -split "`n")
    if ($lines.Count -lt 2) { $result['Body'] = $t; return $result }
    if ($lines[0].Trim() -ne '---') { $result['Body'] = $t; return $result }
    $end = -1
    for ($i = 1; $i -lt $lines.Count; $i++) {
        if ($lines[$i].Trim() -eq '---') { $end = $i; break }
    }
    if ($end -lt 0) { $result['Body'] = $t; return $result }
    $result['HasFrontmatter'] = $true
    $currentListKey = ''
    for ($i = 1; $i -lt $end; $i++) {
        $line = [string]$lines[$i]
        $trim = $line.Trim()
        if ($trim.Length -eq 0 -or $trim.StartsWith('#')) { continue }
        if ($trim.StartsWith('- ') -or $trim -eq '-') {
            if ($currentListKey.Length -gt 0) {
                $item = $trim.Substring(1).Trim()
                $item = ConvertFrom-CodelkYamlScalar -Value $item
                $items = New-Object System.Collections.ArrayList
                if ($result['Lists'].ContainsKey($currentListKey)) {
                    foreach ($x in @($result['Lists'][$currentListKey])) { [void]$items.Add($x) }
                }
                if ($item.Length -gt 0) { [void]$items.Add($item) }
                $result['Lists'][$currentListKey] = @($items.ToArray())
            }
            continue
        }
        $currentListKey = ''
        $colon = $line.IndexOf(':')
        if ($colon -lt 1) { continue }
        $key = $line.Substring(0, $colon).Trim().ToLowerInvariant()
        $val = $line.Substring($colon + 1).Trim()
        if ($val.Length -eq 0) {
            # 可能是區塊序列的開頭（tools:\n  - Read）
            $currentListKey = $key
            if (-not $result['Lists'].ContainsKey($key)) { $result['Lists'][$key] = @() }
            $result['Fields'][$key] = @()
            continue
        }
        $val = ConvertFrom-CodelkYamlScalar -Value $val
        $result['Fields'][$key] = $val
    }
    if ($end + 1 -lt $lines.Count) {
        $result['Body'] = (@($lines[($end + 1)..($lines.Count - 1)]) -join "`n")
    }
    return $result
}

function ConvertFrom-CodelkYamlScalar {
    # 去引號並還原基本逸出（單行 YAML 值）
    param([string]$Value)
    $v = [string]$Value
    if ($v.Length -ge 2) {
        $first = $v.Substring(0, 1)
        $last = $v.Substring($v.Length - 1, 1)
        if ($first -eq '"' -and $last -eq '"') {
            $v = $v.Substring(1, $v.Length - 2)
            $v = $v.Replace('\"', '"').Replace('\\', '\')
        } elseif ($first -eq "'" -and $last -eq "'") {
            $v = $v.Substring(1, $v.Length - 2).Replace("''", "'")
        }
    }
    return $v
}

function Get-CodelkAssetFiles {
    # 掃描 .codelk/<kind> 下的 *.md（直接子目錄不遞迴，但支援 <kind>/<sub>/<name>.md 的相對路徑）。
    # kind 為 'agents' 或 'commands'；回傳相對路徑（.codelk/agents/<rel>）清單（排序、忽略 .gitkeep 與點開頭檔案）。
    param([string]$Kind)
    $baseDir = [System.IO.Path]::Combine([System.IO.Path]::Combine($script:Root, '.codelk'), $Kind)
    $list = New-Object System.Collections.ArrayList
    if (-not [System.IO.Directory]::Exists($baseDir)) { return @() }
    foreach ($f in [System.IO.Directory]::GetFiles($baseDir, '*', [System.IO.SearchOption]::AllDirectories)) {
        $rel = $f.Substring($baseDir.Length).TrimStart([char[]]@('\', '/')) -replace '\\', '/'
        if ($rel.StartsWith('.')) { continue }
        $name = [System.IO.Path]::GetFileName($rel)
        if ($name.StartsWith('.')) { continue }
        if (-not $name.EndsWith('.md', [System.StringComparison]::OrdinalIgnoreCase)) { continue }
        [void]$list.Add(($Kind + '/' + $rel))
    }
    return @($list.ToArray() | Sort-Object)
}

function Get-CodelkAgents {
    # 解析 .codelk/agents/**/*.md：回傳 DirName（不含 .md 的檔名，保留子目錄以 : 連接）、RelPath、frontmatter、Body
    $baseDir = [System.IO.Path]::Combine([System.IO.Path]::Combine($script:Root, '.codelk'), 'agents')
    $list = New-Object System.Collections.ArrayList
    foreach ($rel in @(Get-CodelkAssetFiles -Kind 'agents')) {
        $abs = [System.IO.Path]::Combine([System.IO.Path]::Combine($script:Root, '.codelk'), ($rel -replace '/', [System.IO.Path]::DirectorySeparatorChar))
        if (-not [System.IO.File]::Exists($abs)) { continue }
        $text = Read-Text -Path $abs
        $fm = ConvertFrom-CodelkFrontmatter -Text $text
        $fileName = [System.IO.Path]::GetFileName($rel)
        $stem = $fileName.Substring(0, $fileName.Length - 3)
        $sub = ''
        $inner = $rel.Substring('agents/'.Length)
        $slash = $inner.LastIndexOf('/')
        if ($slash -ge 0) { $sub = $inner.Substring(0, $slash) }
        $id = $stem
        if ($sub.Length -gt 0) { $id = ($sub -replace '/', ':') + ':' + $stem }
        $fields = $fm['Fields']
        $name = [string]$fields['name']
        if ([string]::IsNullOrWhiteSpace($name)) { $name = $id }
        $desc = [string]$fields['description']
        $desc = ($desc -replace "`r", ' ' -replace "`n", ' ').Trim()
        $tools = @()
        if ($fm['Lists'].ContainsKey('tools')) { $tools = @($fm['Lists']['tools']) }
        if ($tools.Count -eq 0 -and $fields.ContainsKey('tools')) {
            $scalarTools = [string]$fields['tools']
            if (-not [string]::IsNullOrWhiteSpace($scalarTools)) {
                $parts = @($scalarTools -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_.Length -gt 0 })
                $tools = @($parts)
            }
        }
        [void]$list.Add([pscustomobject]@{
            Id          = $id
            DirName     = $id
            Name        = $name
            Description = $desc
            Tools       = @($tools)
            Frontmatter = [ordered]@{ Fields = $fields; Lists = $fm['Lists'] }
            Body        = [string]$fm['Body']
            RelPath     = ('.codelk/' + $rel)
            AbsPath     = $abs
            FileHash    = ('sha256:' + (Get-FileSha256 -Path $abs))
        })
    }
    return @($list.ToArray() | Sort-Object -Property Id)
}

function Get-CodelkCommands {
    # 解析 .codelk/commands/**/*.md：回傳 Name（含 : 命名空間）、RelPath、frontmatter、Body
    $list = New-Object System.Collections.ArrayList
    foreach ($rel in @(Get-CodelkAssetFiles -Kind 'commands')) {
        $abs = [System.IO.Path]::Combine([System.IO.Path]::Combine($script:Root, '.codelk'), ($rel -replace '/', [System.IO.Path]::DirectorySeparatorChar))
        if (-not [System.IO.File]::Exists($abs)) { continue }
        $text = Read-Text -Path $abs
        $fm = ConvertFrom-CodelkFrontmatter -Text $text
        $inner = $rel.Substring('commands/'.Length)
        $fileName = [System.IO.Path]::GetFileName($rel)
        $stem = $fileName.Substring(0, $fileName.Length - 3)
        $sub = ''
        $slash = $inner.LastIndexOf('/')
        if ($slash -ge 0) { $sub = $inner.Substring(0, $slash) }
        $id = $stem
        if ($sub.Length -gt 0) { $id = ($sub -replace '/', ':') + ':' + $stem }
        $fields = $fm['Fields']
        $desc = [string]$fields['description']
        $desc = ($desc -replace "`r", ' ' -replace "`n", ' ').Trim()
        $body = [string]$fm['Body']
        $body = $body -replace "^`n+", ''
        $body = $body.TrimEnd()
        [void]$list.Add([pscustomobject]@{
            Id          = $id
            Name        = $id
            Description = $desc
            Body        = $body
            RelPath     = ('.codelk/' + $rel)
            AbsPath     = $abs
            FileHash    = ('sha256:' + (Get-FileSha256 -Path $abs))
        })
    }
    return @($list.ToArray() | Sort-Object -Property Id)
}

function Get-CodelkAssetInputHash {
    # .codelk/<kind>（agents／commands）輸入雜湊：由 Id 與檔內容組成
    param([string]$Kind)
    $entries = New-Object System.Collections.ArrayList
    if ($Kind -eq 'agents') {
        foreach ($a in @(Get-CodelkAgents)) {
            [void]$entries.Add(([string]$a.Id + ':' + [string]$a.FileHash))
        }
    } elseif ($Kind -eq 'commands') {
        foreach ($c in @(Get-CodelkCommands)) {
            [void]$entries.Add(([string]$c.Id + ':' + [string]$c.FileHash))
        }
    }
    if ($entries.Count -eq 0) {
        return ('sha256:' + (Get-Sha256Hex -Text ('absent')))
    }
    return ('sha256:' + (Get-Sha256Hex -Text ($entries.ToArray() -join "`n")))
}

function Get-CodelkAgentsInputHash {
    return (Get-CodelkAssetInputHash -Kind 'agents')
}

function Get-CodelkCommandsInputHash {
    return (Get-CodelkAssetInputHash -Kind 'commands')
}

function Build-CodelkAgentMarkdown {
    # 產生工具端 Claude／Gemini 的 agent 定義（.md + YAML frontmatter），保留原 frontmatter 與 body
    param([object]$Agent, [string]$Marker)
    $fields = @{}
    if ($null -ne $Agent.Frontmatter) { $fields = $Agent.Frontmatter['Fields'] }
    $known = @('name', 'description', 'tools')
    $lines = New-Object System.Collections.ArrayList
    [void]$lines.Add('---')
    [void]$lines.Add(('name: {0}' -f (ConvertTo-SkillYamlQuoted -Value ([string]$Agent.Name))))
    if ($Agent.Description.Length -gt 0) {
        [void]$lines.Add(('description: {0}' -f (ConvertTo-SkillYamlQuoted -Value ([string]$Agent.Description))))
    }
    foreach ($k in @($fields.Keys | Sort-Object)) {
        if ($known -contains $k) { continue }
        $v = $fields[$k]
        if ($v -is [System.Array]) {
            if (@($v).Count -eq 0) { continue }
            [void]$lines.Add(($k + ':'))
            foreach ($it in @($v)) { [void]$lines.Add(('  - ' + (ConvertTo-SkillYamlQuoted -Value ([string]$it)))) }
        } else {
            [void]$lines.Add(('{0}: {1}' -f $k, (ConvertTo-SkillYamlQuoted -Value ([string]$v))))
        }
    }
    $tools = @()
    if ($null -ne $Agent.Tools) { $tools = @($Agent.Tools) }
    if ($tools.Count -gt 0) {
        [void]$lines.Add('tools:')
        foreach ($t in $tools) { [void]$lines.Add(('  - ' + (ConvertTo-SkillYamlQuoted -Value ([string]$t)))) }
    } else {
        $scalarTools = ''
        if ($fields.ContainsKey('tools')) { $scalarTools = [string]$fields['tools'] }
        if (-not [string]::IsNullOrWhiteSpace($scalarTools)) {
            [void]$lines.Add(('tools: {0}' -f $scalarTools))
        }
    }
    [void]$lines.Add('---')
    [void]$lines.Add($Marker)
    [void]$lines.Add('')
    $body = ([string]$Agent.Body) -replace "^`n+", ''
    $body = $body.TrimEnd()
    if ($body.Length -gt 0) { [void]$lines.Add($body) }
    [void]$lines.Add('')
    return ($lines.ToArray() -join "`n")
}

function Build-CodelkAgentToml {
    # 產生 Codex 的 agent 定義（.codex/agents/<id>.toml）：name／description／developer_instructions
    param([object]$Agent)
    $body = ([string]$Agent.Body) -replace "^`n+", ''
    $body = $body.TrimEnd()
    $lines = New-Object System.Collections.ArrayList
    [void]$lines.Add($script:CodexAgentMarker)
    [void]$lines.Add(('# {0}：本檔由 Codelk 自動產生（apply-settings.ps1），來源為 .codelk/agents/{1}.md' -f $Agent.Name, $Agent.DirName))
    [void]$lines.Add(('name = {0}' -f (ConvertTo-CodelkTomlString -Value ([string]$Agent.Name))))
    $desc = [string]$Agent.Description
    if ([string]::IsNullOrWhiteSpace($desc)) { $desc = ('Codelk agent: ' + [string]$Agent.Name) }
    [void]$lines.Add(('description = {0}' -f (ConvertTo-CodelkTomlString -Value $desc)))
    [void]$lines.Add(('developer_instructions = {0}' -f (ConvertTo-CodelkTomlString -Value $body)))
    [void]$lines.Add('')
    return ($lines.ToArray() -join "`n")
}

function Build-CodelkCommandMarkdown {
    # 產生 Claude 的指令定義（.claude/commands/<id>.md，frontmatter description + body 使用 $ARGUMENTS）
    param([object]$Command, [string]$Marker)
    $lines = New-Object System.Collections.ArrayList
    [void]$lines.Add('---')
    if ($Command.Description.Length -gt 0) {
        [void]$lines.Add(('description: {0}' -f (ConvertTo-SkillYamlQuoted -Value ([string]$Command.Description))))
    }
    [void]$lines.Add('---')
    [void]$lines.Add($Marker)
    [void]$lines.Add('')
    $body = [string]$Command.Body
    if ($body.Length -gt 0) { [void]$lines.Add($body) }
    [void]$lines.Add('')
    return ($lines.ToArray() -join "`n")
}

function ConvertTo-CodelkGeminiCommandBody {
    # Gemini 指令 body：把 Claude 風格的 $ARGUMENTS／$1 轉成 Gemini 的 {{args}}（無佔位符時附加 {{args}}）
    param([string]$Body)
    $b = [string]$Body
    $has = $false
    if ($b -match '\$ARGUMENTS\b') { $has = $true }
    if ($b -match '\$[1-9]\b') { $has = $true }
    if ($b -match '\{\{args\}\}') { $has = $true }
    if ($has) {
        $b = [regex]::Replace($b, '\$ARGUMENTS\b', '{{args}}')
        return $b
    }
    $t = $b.TrimEnd()
    if ($t.Length -eq 0) { return '{{args}}' }
    return ($t + "`n`n" + '{{args}}')
}

function Build-CodelkCommandToml {
    # 產生 Gemini 的指令定義（.gemini/commands/<id>.toml，使用 {{args}}）
    param([object]$Command)
    $lines = New-Object System.Collections.ArrayList
    [void]$lines.Add($script:CodexCommandMarker)
    if ($Command.Description.Length -gt 0) {
        [void]$lines.Add(('description = {0}' -f (ConvertTo-CodelkTomlString -Value ([string]$Command.Description))))
    }
    $body = ConvertTo-CodelkGeminiCommandBody -Body ([string]$Command.Body)
    [void]$lines.Add(('prompt = {0}' -f (ConvertTo-CodelkTomlString -Value $body)))
    [void]$lines.Add('')
    return ($lines.ToArray() -join "`n")
}


function ConvertFrom-CodelkModelList {
    # 解析 models.override.json 的 lists.<tool>：元素可為字串（"id" 或 "id=Label"）或 {model/id, label}
    param([object]$Value)
    $out = New-Object System.Collections.ArrayList
    if ($null -eq $Value) { return @() }
    $items = @()
    if ($Value -is [string]) { $items = @([string]$Value) }
    elseif ($Value -is [System.Collections.IDictionary]) { $items = @($Value) }
    elseif ($Value -is [System.Collections.IEnumerable]) { $items = @($Value) }
    else { $items = @($Value) }
    foreach ($item in $items) {
        $id = ''
        $label = ''
        if ($item -is [string]) {
            $s = [string]$item
            $eq = $s.IndexOf('=')
            if ($eq -gt 0) {
                $id = $s.Substring(0, $eq).Trim()
                $label = $s.Substring($eq + 1).Trim()
            } else {
                $id = $s.Trim()
            }
        } else {
            $id = [string](Get-Prop -Object $item -Name 'model')
            if ([string]::IsNullOrWhiteSpace($id)) { $id = [string](Get-Prop -Object $item -Name 'id') }
            $label = [string](Get-Prop -Object $item -Name 'label')
            $id = $id.Trim()
            $label = $label.Trim()
        }
        if ($id.Length -eq 0) { continue }
        $dup = $false
        foreach ($e in $out) { if ([string]$e.Id -eq $id) { $dup = $true; break } }
        if ($dup) { continue }
        [void]$out.Add([pscustomobject]@{ Id = $id; Label = $label })
    }
    return @($out.ToArray())
}

function Get-CodelkModelOverride {
    # 讀取 .codelk/settings/models.override.json（模型選單設定；文件：models.override.json）
    # 欄位：auto（預設 true，允許採用 models-cache.json 的清單）、replaceBuiltInOptions（Claude 用，預設 true）、
    #       models.{claude,codex,gemini}（預設模型／清單 fallback）、lists.{claude,codex,gemini}（手寫清單）。
    $result = [pscustomobject]@{
        Exists                = $false
        Valid                 = $true
        Error                 = ''
        InputHash             = ('sha256:' + (Get-Sha256Hex -Text 'absent'))
        Auto                  = $true
        ReplaceBuiltInOptions = $true
        Models                = [pscustomobject]@{ claude = ''; codex = ''; gemini = '' }
        Lists                 = [pscustomobject]@{ claude = @(); codex = @(); gemini = @() }
    }
    $path = [System.IO.Path]::Combine([System.IO.Path]::Combine([System.IO.Path]::Combine($script:Root, '.codelk'), 'settings'), 'models.override.json')
    if (-not [System.IO.File]::Exists($path)) { return $result }
    $text = Read-Text -Path $path
    $result.Exists = $true
    $result.InputHash = 'sha256:' + (Get-Sha256Hex -Text $text)
    $doc = $null
    try {
        $doc = ConvertFrom-CodelkJson -Text $text
    } catch {
        $result.Valid = $false
        $result.Error = $_.Exception.Message
        return $result
    }
    if ($null -eq $doc -or -not ($doc -is [System.Collections.IDictionary])) {
        $result.Valid = $false
        $result.Error = '根層必須是 JSON 物件'
        return $result
    }
    $autoRaw = Get-Prop -Object $doc -Name 'auto'
    if ($null -ne $autoRaw) { $result.Auto = [bool]$autoRaw }
    $repRaw = Get-Prop -Object $doc -Name 'replaceBuiltInOptions'
    if ($null -ne $repRaw) { $result.ReplaceBuiltInOptions = [bool]$repRaw }
    $modelsDoc = Get-Prop -Object $doc -Name 'models'
    $listsDoc = Get-Prop -Object $doc -Name 'lists'
    $newModels = [ordered]@{ claude = ''; codex = ''; gemini = '' }
    $newLists = [ordered]@{ claude = @(); codex = @(); gemini = @() }
    foreach ($tool in @('claude', 'codex', 'gemini')) {
        $m = Get-Prop -Object $modelsDoc -Name $tool
        if ($null -ne $m) { $newModels[$tool] = ([string]$m).Trim() }
        if ($listsDoc -is [System.Collections.IDictionary]) {
            $listVal = Get-Prop -Object $listsDoc -Name $tool
            $newLists[$tool] = @(ConvertFrom-CodelkModelList -Value $listVal)
        }
    }
    $result.Models = [pscustomobject]$newModels
    $result.Lists = [pscustomobject]$newLists
    return $result
}

function Get-CodelkModelCache {
    # 讀取 .codelk/local/models-cache.json（sync-models.ps1 產生的遠端模型清單快取）
    # InputHash 只涵蓋各 provider 的模型 id 清單（忽略 updatedAt，避免每次同步都無謂重建）
    $result = [pscustomobject]@{
        Exists    = $false
        Valid     = $true
        InputHash = ('sha256:' + (Get-Sha256Hex -Text 'absent'))
        Providers = [pscustomobject]@{ anthropic = @(); openai = @(); gemini = @(); ollama = @() }
    }
    $path = [System.IO.Path]::Combine([System.IO.Path]::Combine([System.IO.Path]::Combine($script:Root, '.codelk'), 'local'), 'models-cache.json')
    if (-not [System.IO.File]::Exists($path)) { return $result }
    $result.Exists = $true
    $text = Read-Text -Path $path
    $doc = $null
    try {
        $doc = ConvertFrom-CodelkJson -Text $text
    } catch {
        $result.Valid = $false
        $result.InputHash = 'sha256:' + (Get-Sha256Hex -Text ('invalid:' + $text))
        return $result
    }
    $providersDoc = Get-Prop -Object $doc -Name 'providers'
    $lines = New-Object System.Collections.ArrayList
    $newProviders = [ordered]@{ anthropic = @(); openai = @(); gemini = @(); ollama = @() }
    foreach ($pn in @('anthropic', 'openai', 'gemini', 'ollama')) {
        $arr = New-Object System.Collections.ArrayList
        $entry = Get-Prop -Object $providersDoc -Name $pn
        $m = Get-Prop -Object $entry -Name 'models'
        if ($null -ne $m) {
            foreach ($x in @($m)) {
                $s = ([string]$x).Trim()
                if ($s.Length -gt 0) { [void]$arr.Add($s) }
            }
        }
        $newProviders[$pn] = @($arr.ToArray())
        [void]$lines.Add($pn + ':' + ($arr.ToArray() -join ','))
    }
    $result.Providers = [pscustomobject]$newProviders
    $result.InputHash = 'sha256:' + (Get-Sha256Hex -Text ($lines.ToArray() -join "`n"))
    return $result
}

function Get-CodelkDefaultModel {
    # 各工具的預設模型（來自 secrets.env／行程環境變數）
    param([string]$Tool, [object]$Secrets)
    if ($Tool -eq 'claude') { return (Get-CodelkValue -Secrets $Secrets -Name 'ANTHROPIC_MODEL') }
    if ($Tool -eq 'codex') {
        $m = Get-CodelkValue -Secrets $Secrets -Name 'CODEX_MODEL'
        if ([string]::IsNullOrWhiteSpace($m)) { $m = Get-CodelkValue -Secrets $Secrets -Name 'OPENAI_MODEL' }
        return $m
    }
    if ($Tool -eq 'gemini') { return (Get-CodelkValue -Secrets $Secrets -Name 'GEMINI_MODEL') }
    return ''
}

function Resolve-CodelkModelEntries {
    # 解析某工具的 /model 選單項目：lists（手寫） > models-cache（auto=true 時依家族過濾） > 預設模型
    param(
        [string]$Tool,
        [object]$Override,
        [object]$Cache,
        [string]$DefaultModel
    )
    $manual = @()
    if ($null -ne $Override) {
        $lists = Get-Prop -Object $Override -Name 'Lists'
        if ($null -ne $lists) { $manual = @(Get-Prop -Object $lists -Name $Tool) }
    }
    if ($manual.Count -gt 0) {
        return [pscustomobject]@{ Source = 'manual'; Entries = @($manual) }
    }
    $auto = $true
    if ($null -ne $Override) { $auto = [bool](Get-Prop -Object $Override -Name 'Auto') }
    $pref = ''
    if ($null -ne $Override) {
        $pref = [string](Get-Prop -Object (Get-Prop -Object $Override -Name 'Models') -Name $Tool)
    }
    if ([string]::IsNullOrWhiteSpace($pref)) { $pref = $DefaultModel }
    if ($auto -and $null -ne $Cache -and [bool](Get-Prop -Object $Cache -Name 'Exists') -and [bool](Get-Prop -Object $Cache -Name 'Valid')) {
        $provider = 'anthropic'
        if ($Tool -eq 'codex') { $provider = 'openai' }
        elseif ($Tool -eq 'gemini') { $provider = 'gemini' }
        $ids = @(Get-Prop -Object (Get-Prop -Object $Cache -Name 'Providers') -Name $provider)
        if ($ids.Count -gt 0) {
            $pattern = '(?i)(claude|opus|sonnet|haiku|fable)'
            if ($Tool -eq 'codex') { $pattern = '(?i)(^gpt-|^o[0-9]|codex)' }
            elseif ($Tool -eq 'gemini') { $pattern = '(?i)(gemini|gemma|learnlm)' }
            $matched = @($ids | Where-Object { ([string]$_) -match $pattern })
            $use = $matched
            if ($matched.Count -eq 0) { $use = @($ids) }
            $entries = New-Object System.Collections.ArrayList
            $seen = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::Ordinal)
            if (-not [string]::IsNullOrWhiteSpace($pref)) {
                $p = $pref.Trim()
                if ($seen.Add($p)) { [void]$entries.Add([pscustomobject]@{ Id = $p; Label = '' }) }
            }
            foreach ($id in $use) {
                $s = ([string]$id).Trim()
                if ($s.Length -gt 0 -and $seen.Add($s)) { [void]$entries.Add([pscustomobject]@{ Id = $s; Label = '' }) }
            }
            if ($entries.Count -gt 0) {
                return [pscustomobject]@{ Source = 'cache'; Entries = @($entries.ToArray()) }
            }
        }
    }
    if (-not [string]::IsNullOrWhiteSpace($pref)) {
        return [pscustomobject]@{ Source = 'default'; Entries = @([pscustomobject]@{ Id = $pref.Trim(); Label = '' }) }
    }
    return [pscustomobject]@{ Source = 'none'; Entries = @() }
}

function Get-GeminiManagedHash {
    # .gemini/settings.json 受控內容（mcpServers、dynamicModelConfiguration／modelDefinitions）的 canonical 雜湊
    param([object]$Doc, [bool]$IncludeModels = $true)
    $servers = Get-Prop -Object $Doc -Name 'mcpServers'
    if ($null -eq $servers) { $servers = [pscustomobject]@{} }
    if ($IncludeModels) {
        $exp = Get-Prop -Object $Doc -Name 'experimental'
        $dyn = $null
        if ($null -ne $exp) { $dyn = Get-Prop -Object $exp -Name 'dynamicModelConfiguration' }
        $mc = Get-Prop -Object $Doc -Name 'modelConfigs'
        $defs = $null
        if ($null -ne $mc) { $defs = Get-Prop -Object $mc -Name 'modelDefinitions' }
        $shape = [pscustomobject][ordered]@{
            mcpServers                = $servers
            dynamicModelConfiguration = $dyn
            modelDefinitions          = $defs
        }
        return (Get-CanonicalJsonHash -Value $shape)
    }
    return (Get-CanonicalJsonHash -Value $servers)
}

function Get-ClaudeModelManagedHash {
    # .claude/settings.json 受控內容（modelPicker）的 canonical 雜湊
    param([object]$Doc)
    $mp = Get-Prop -Object $Doc -Name 'modelPicker'
    return (Get-CanonicalJsonHash -Value ([pscustomobject][ordered]@{ modelPicker = $mp }))
}

function Get-GeminiTier {
    param([string]$Id)
    if ($Id -match '(?i)flash-lite') { return 'flash-lite' }
    if ($Id -match '(?i)flash') { return 'flash' }
    if ($Id -match '(?i)pro') { return 'pro' }
    return 'custom'
}

function Get-CodelkModelsInputHash {
    # 模型輸入（models.override.json 全文 + models-cache.json 的 provider 模型清單）合併雜湊
    param([object]$Override, [object]$Cache)
    $o = $Override
    if ($null -eq $o) { $o = Get-CodelkModelOverride }
    $c = $Cache
    if ($null -eq $c) { $c = Get-CodelkModelCache }
    $oh = [string](Get-Prop -Object $o -Name 'InputHash')
    $ch = [string](Get-Prop -Object $c -Name 'InputHash')
    return ('sha256:' + (Get-Sha256Hex -Text ($oh + "`n" + $ch)))
}

function Get-GeminiFamily {
    param([string]$Id)
    if ($Id -match '^(gemini-\d+(?:\.\d+)?)') { return $Matches[1] }
    if ($Id -match '^(gemma-\d+(?:\.\d+)?)') { return $Matches[1] }
    return 'custom'
}

function Test-RenderFresh {
    $reasons = New-Object System.Collections.ArrayList
    $state = Read-RenderState

    # rulesIndex 與 AGENTS.md 受控區塊
    $ruleFiles = @(Get-RuleFiles)
    $expectedFp = Get-RulesFingerprint -RuleFiles $ruleFiles
    $rulesIndex = Get-Prop -Object $state -Name 'rulesIndex'
    if ($null -eq $rulesIndex) {
        [void]$reasons.Add('rulesIndex missing')
    } else {
        if ([string](Get-Prop -Object $rulesIndex -Name 'fingerprint') -ne $expectedFp) {
            [void]$reasons.Add('rules fingerprint changed')
        }
        $agentsPath = [System.IO.Path]::Combine($script:Root, 'AGENTS.md')
        if (-not [System.IO.File]::Exists($agentsPath)) {
            [void]$reasons.Add('AGENTS.md missing')
        } else {
            $agentsText = Read-Text -Path $agentsPath
            $sIdx = $agentsText.IndexOf($script:ManagedStart, [System.StringComparison]::Ordinal)
            $eIdx = -1
            if ($sIdx -ge 0) { $eIdx = $agentsText.IndexOf($script:ManagedEnd, $sIdx, [System.StringComparison]::Ordinal) }
            if ($sIdx -lt 0 -or $eIdx -lt 0) {
                [void]$reasons.Add('AGENTS.md managed block missing')
            } else {
                $block = $agentsText.Substring($sIdx, $eIdx - $sIdx + $script:ManagedEnd.Length)
                $blockHash = 'sha256:' + (Get-Sha256Hex -Text ($block -replace "`r`n", "`n"))
                if ($blockHash -ne [string](Get-Prop -Object $rulesIndex -Name 'blockHash')) {
                    [void]$reasons.Add('AGENTS.md managed block hash mismatch')
                }
            }
        }
    }

    # render（MCP 設定產物）
    $render = Get-Prop -Object $state -Name 'render'
    if ($null -eq $render) {
        [void]$reasons.Add('render missing')
    } else {
        if ([string](Get-Prop -Object $render -Name 'rendererVersion') -ne $script:RendererVersion) {
            [void]$reasons.Add('rendererVersion changed')
        }
        $normRoot = ($script:Root -replace '\\', '/')
        if ([string](Get-Prop -Object $render -Name 'root') -ne $normRoot) {
            [void]$reasons.Add('project root changed')
        }
        $mcpPath = [System.IO.Path]::Combine([System.IO.Path]::Combine([System.IO.Path]::Combine($script:Root, '.codelk'), 'settings'), 'mcp.json')
        $mcpInput = 'sha256:' + (Get-Sha256Hex -Text ('absent'))
        if ([System.IO.File]::Exists($mcpPath)) {
            $mcpInput = 'sha256:' + (Get-Sha256Hex -Text (Read-Text -Path $mcpPath))
        }
        $expectedInput = $mcpInput
        $secretsPath = [System.IO.Path]::Combine([System.IO.Path]::Combine([System.IO.Path]::Combine($script:Root, '.codelk'), 'local'), 'secrets.env')
        if ([System.IO.File]::Exists($secretsPath)) {
            $secretsHash = 'sha256:' + (Get-Sha256Hex -Text (Read-Text -Path $secretsPath))
            $expectedInput = 'sha256:' + (Get-Sha256Hex -Text ($mcpInput + "`n" + $secretsHash))
        }
        $skillsInput = Get-CodelkSkillsInputHash
        $expectedInput = 'sha256:' + (Get-Sha256Hex -Text ($expectedInput + "`n" + $skillsInput))
        $agentsInput = Get-CodelkAgentsInputHash
        $expectedInput = 'sha256:' + (Get-Sha256Hex -Text ($expectedInput + "`n" + $agentsInput))
        $commandsInput = Get-CodelkCommandsInputHash
        $expectedInput = 'sha256:' + (Get-Sha256Hex -Text ($expectedInput + "`n" + $commandsInput))
        $modelsInput = Get-CodelkModelsInputHash
        $expectedInput = 'sha256:' + (Get-Sha256Hex -Text ($expectedInput + "`n" + $modelsInput))
        if ([string](Get-Prop -Object $render -Name 'inputHash') -ne $expectedInput) {
            [void]$reasons.Add('render input changed (mcp.json / secrets.env / skills / agents / commands / models)')
        }
        $managed = Get-Prop -Object $render -Name 'managed'
        if ($null -eq $managed) {
            [void]$reasons.Add('render managed missing')
        } else {
            # JSON 工具設定：JSON 檔比對受控內容（工具執行期可能改寫同檔其他欄位，屬正常）
            foreach ($rel in @('.claude/.claude.json', '.gemini/settings.json')) {
                $expectedHash = [string](Get-Prop -Object $managed -Name $rel)
                $abs = [System.IO.Path]::Combine($script:Root, ($rel -replace '/', [System.IO.Path]::DirectorySeparatorChar))
                if ($expectedHash.Length -eq 0 -or -not [System.IO.File]::Exists($abs)) {
                    [void]$reasons.Add(('output missing: ' + $rel))
                    continue
                }
                $doc = $null
                try {
                    $doc = ConvertFrom-CodelkJson -Text (Read-Text -Path $abs)
                } catch {
                    [void]$reasons.Add(('output unparseable: ' + $rel))
                    continue
                }
                $actual = ''
                if ($rel -eq '.gemini/settings.json') {
                    $actual = Get-GeminiManagedHash -Doc $doc -IncludeModels $true
                } else {
                    $servers = Get-Prop -Object $doc -Name 'mcpServers'
                    if ($null -eq $servers) { $servers = [pscustomobject]@{} }
                    $actual = Get-CanonicalJsonHash -Value $servers
                }
                if ($actual -ne $expectedHash) {
                    [void]$reasons.Add(('managed content changed: ' + $rel))
                }
            }
            # Claude 模型選單（.claude/settings.json 的 modelPicker）
            $claudeSettingsRel = '.claude/settings.json'
            $claudeSettingsExpected = [string](Get-Prop -Object $managed -Name $claudeSettingsRel)
            if ($claudeSettingsExpected.Length -gt 0) {
                $csAbs = [System.IO.Path]::Combine($script:Root, ($claudeSettingsRel -replace '/', [System.IO.Path]::DirectorySeparatorChar))
                if (-not [System.IO.File]::Exists($csAbs)) {
                    [void]$reasons.Add(('output missing: ' + $claudeSettingsRel))
                } else {
                    $csDoc = $null
                    try {
                        $csDoc = ConvertFrom-CodelkJson -Text (Read-Text -Path $csAbs)
                    } catch {
                        [void]$reasons.Add(('output unparseable: ' + $claudeSettingsRel))
                    }
                    if ($null -ne $csDoc) {
                        $actualCs = Get-ClaudeModelManagedHash -Doc $csDoc
                        if ($actualCs -ne $claudeSettingsExpected) {
                            [void]$reasons.Add(('managed content changed: ' + $claudeSettingsRel))
                        }
                    }
                }
            }
            # Codex 模型 catalog 檔（.codex/models.codelk.json）
            $codexCatalogRel = '.codex/models.codelk.json'
            $codexCatalogExpected = [string](Get-Prop -Object $managed -Name $codexCatalogRel)
            if ($codexCatalogExpected.Length -gt 0) {
                $ccAbs = [System.IO.Path]::Combine($script:Root, ($codexCatalogRel -replace '/', [System.IO.Path]::DirectorySeparatorChar))
                if (-not [System.IO.File]::Exists($ccAbs)) {
                    [void]$reasons.Add(('output missing: ' + $codexCatalogRel))
                } else {
                    $ccHash = 'sha256:' + (Get-FileSha256 -Path $ccAbs)
                    if ($ccHash -ne $codexCatalogExpected) {
                        [void]$reasons.Add(('managed content changed: ' + $codexCatalogRel))
                    }
                }
            }
            # Codex TOML：只驗證 # CODELK:MANAGED:START/END 受控區塊
            $codexRel = '.codex/config.toml'
            $codexExpected = [string](Get-Prop -Object $managed -Name $codexRel)
            $codexAbs = [System.IO.Path]::Combine($script:Root, ($codexRel -replace '/', [System.IO.Path]::DirectorySeparatorChar))
            if ($codexExpected.Length -eq 0 -or -not [System.IO.File]::Exists($codexAbs)) {
                [void]$reasons.Add(('output missing: ' + $codexRel))
            } else {
                $codexText = Read-Text -Path $codexAbs
                $ts = $codexText.IndexOf('# CODELK:MANAGED:START', [System.StringComparison]::Ordinal)
                $te = -1
                if ($ts -ge 0) { $te = $codexText.IndexOf('# CODELK:MANAGED:END', $ts, [System.StringComparison]::Ordinal) }
                if ($ts -lt 0 -or $te -lt 0) {
                    [void]$reasons.Add('codex managed block missing')
                } else {
                    $blockText = $codexText.Substring($ts, $te - $ts + '# CODELK:MANAGED:END'.Length)
                    $blockText = $blockText -replace "`r`n", "`n"
                    # 工具執行期可能把自己的 TOML 表插進受控區塊內（例如 Codex CLI 的 [tui]）；
                    # 只比對渲染器擁有的區段，外來表不算受控內容變更。
                    $blockText = Get-CodexManagedBlockNormalized -BlockText $blockText -Root $script:Root
                    $topStart = '# CODELK:MANAGED:TOP:START'
                    $topEnd = '# CODELK:MANAGED:TOP:END'
                    $tts = $codexText.IndexOf($topStart, [System.StringComparison]::Ordinal)
                    if ($tts -ge 0) {
                        $tte = $codexText.IndexOf($topEnd, $tts, [System.StringComparison]::Ordinal)
                        if ($tte -ge 0) {
                            $topText = $codexText.Substring($tts, $tte - $tts + $topEnd.Length)
                            $topText = $topText -replace "`r`n", "`n"
                            $blockText = $topText + "`n`n" + $blockText
                        }
                    }
                    $actualHash = 'sha256:' + (Get-Sha256Hex -Text ($blockText + "`n"))
                    if ($actualHash -ne $codexExpected) {
                        [void]$reasons.Add(('managed content changed: ' + $codexRel))
                    }
                }
            }
            # 技能 stub：驗證 render.skills 清單中的每個指標檔仍存在且為同一內容（非 Codelk 產生者不計）
            $skillsMap = Get-Prop -Object $render -Name 'skills'
            if ($null -ne $skillsMap) {
                foreach ($e in @(Get-MapEntries -Object $skillsMap)) {
                    $rel = [string]$e.Name
                    $expectedHash = [string]$e.Value
                    $abs = [System.IO.Path]::Combine($script:Root, ($rel -replace '/', [System.IO.Path]::DirectorySeparatorChar))
                    if (-not [System.IO.File]::Exists($abs)) {
                        [void]$reasons.Add(('skill stub missing: ' + $rel))
                        continue
                    }
                    $stubText = (Read-Text -Path $abs) -replace "`r`n", "`n"
                    $actualHash = 'sha256:' + (Get-Sha256Hex -Text $stubText)
                    if ($actualHash -ne $expectedHash) {
                        [void]$reasons.Add(('skill stub changed: ' + $rel))
                    }
                }
                foreach ($sk in @(Get-CodelkSkills)) {
                    $dirName = [string](Get-Prop -Object $sk -Name 'DirName')
                    foreach ($toolRel in @('.claude/skills', '.codex/skills', '.gemini/skills')) {
                        $rel = $toolRel + '/' + $dirName + '/SKILL.md'
                        if ($null -eq (Get-Prop -Object $skillsMap -Name $rel)) {
                            $abs = [System.IO.Path]::Combine($script:Root, ($rel -replace '/', [System.IO.Path]::DirectorySeparatorChar))
                            if (-not [System.IO.File]::Exists($abs)) {
                                [void]$reasons.Add(('skill stub missing: ' + $rel))
                            }
                        }
                    }
                }
            }
            # 代理與指令的投影檔：驗證 render.agents／render.commands 清單中的每個檔仍存在且為同一內容
            foreach ($assetKey in @('agents', 'commands')) {
                $assetLabel = 'agent'
                if ($assetKey -eq 'commands') { $assetLabel = 'command' }
                $assetMap = Get-Prop -Object $render -Name $assetKey
                if ($null -eq $assetMap) { continue }
                foreach ($e in @(Get-MapEntries -Object $assetMap)) {
                    $rel = [string]$e.Name
                    $expectedHash = [string]$e.Value
                    $abs = [System.IO.Path]::Combine($script:Root, ($rel -replace '/', [System.IO.Path]::DirectorySeparatorChar))
                    if (-not [System.IO.File]::Exists($abs)) {
                        [void]$reasons.Add(($assetLabel + ' projection missing: ' + $rel))
                        continue
                    }
                    $textNorm = (Read-Text -Path $abs) -replace "`r`n", "`n"
                    $actualHash = 'sha256:' + (Get-Sha256Hex -Text $textNorm)
                    if ($actualHash -ne $expectedHash) {
                        [void]$reasons.Add(($assetLabel + ' projection changed: ' + $rel))
                    }
                }
            }
        }
    }

    return [pscustomobject]@{ Fresh = ($reasons.Count -eq 0); Reasons = [string[]]$reasons.ToArray() }
}

function Invoke-ApplySettings {
    $applyPath = [System.IO.Path]::Combine([System.IO.Path]::Combine([System.IO.Path]::Combine($script:Root, '.codelk'), 'bin'), 'apply-settings.ps1')
    if (-not [System.IO.File]::Exists($applyPath)) {
        throw '找不到 .codelk/bin/apply-settings.ps1。'
    }
    $psExe = ''
    try { $psExe = (Get-Process -Id $PID).Path } catch { $psExe = '' }
    if ([string]::IsNullOrEmpty($psExe) -or -not [System.IO.File]::Exists($psExe)) {
        $pwshCmd = Get-Command -Name 'pwsh.exe' -CommandType Application -ErrorAction SilentlyContinue
        if ($null -ne $pwshCmd) { $psExe = $pwshCmd.Source } else { $psExe = 'powershell.exe' }
    }
    & $psExe -NoProfile -File $applyPath -LockHeld
    if ($LASTEXITCODE -ne 0) {
        throw ('apply-settings.ps1 重建失敗（exit {0}）。' -f $LASTEXITCODE)
    }
}

function Read-SecretsEnv {
    param([switch]$Quiet)
    $dict = New-Object System.Collections.Specialized.OrderedDictionary ([System.StringComparer]::Ordinal)
    $path = [System.IO.Path]::Combine([System.IO.Path]::Combine([System.IO.Path]::Combine($script:Root, '.codelk'), 'local'), 'secrets.env')
    if (-not [System.IO.File]::Exists($path)) {
        if (-not $Quiet) {
            Write-Host 'WARNING: 找不到 .codelk/local/secrets.env，將只使用行程環境變數。' -ForegroundColor Yellow
        }
        return $dict
    }
    foreach ($raw in [System.IO.File]::ReadAllLines($path, $script:Utf8NoBom)) {
        $line = $raw.Trim()
        if ($line.Length -eq 0) { continue }
        if ($line.StartsWith('#')) { continue }
        $eq = $line.IndexOf('=')
        if ($eq -lt 1) { continue }
        $k = $line.Substring(0, $eq).Trim()
        $v = $line.Substring($eq + 1).Trim()
        if ($v.Length -ge 2) {
            $first = $v.Substring(0, 1)
            $last = $v.Substring($v.Length - 1, 1)
            if (($first -eq '"' -and $last -eq '"') -or ($first -eq "'" -and $last -eq "'")) {
                $v = $v.Substring(1, $v.Length - 2)
            }
        }
        if ($k.Length -gt 0 -and $v.Length -gt 0) { $dict[$k] = $v }
    }
    return $dict
}

function Add-ActiveSession {
    param([string]$Tool, [int]$ProcessId, [string]$StartIso)
    $state = Read-RenderState
    $list = New-Object System.Collections.ArrayList
    $existing = Get-Prop -Object $state -Name 'activeSessions'
    if ($null -ne $existing) { foreach ($s in @($existing)) { [void]$list.Add($s) } }
    [void]$list.Add([pscustomobject][ordered]@{
        tool             = $Tool
        pid              = $ProcessId
        processStartTime = $StartIso
    })
    Set-Prop -Object $state -Name 'activeSessions' -Value ([object[]]$list.ToArray())
    Write-RenderState -State $state
}

function Remove-ActiveSession {
    param([string]$Tool, [int]$ProcessId, [string]$StartIso)
    try {
        Enter-CodelkLock -Path $script:LockPath -Operation 'start-cleanup'
        $state = Read-RenderState
        $existing = Get-Prop -Object $state -Name 'activeSessions'
        if ($null -ne $existing) {
            $kept = New-Object System.Collections.ArrayList
            foreach ($s in @($existing)) {
                $spid = Get-Prop -Object $s -Name 'pid'
                $sstart = Get-IsoString -Value (Get-Prop -Object $s -Name 'processStartTime')
                $stool = [string](Get-Prop -Object $s -Name 'tool')
                $same = ($stool -eq $Tool -and [string]$spid -eq [string]$ProcessId -and $sstart -eq $StartIso)
                if (-not $same) { [void]$kept.Add($s) }
            }
            Set-Prop -Object $state -Name 'activeSessions' -Value ([object[]]$kept.ToArray())
            Write-RenderState -State $state
        }
    } catch {
        Write-Host ('WARNING: 清理 activeSessions 失敗：{0}' -f $_.Exception.Message) -ForegroundColor Yellow
    } finally {
        Exit-CodelkLock
    }
}
