#Requires -Version 5.1
<#
.SYNOPSIS
  Codelk 設定同步器：專案級互斥鎖 + 會話檢查 + AGENTS.md 受控規則索引。
.DESCRIPTION
  階段一（本版）：
    - 取得 .codelk/local/.sync.lock（陳舊鎖回收、200ms×2s 輪詢、-LockHeld 重入）
    - 檢查 render-state.json 的 activeSessions：獨立執行時若有存活會話即拒絕；順手清除陳舊紀錄
    - 掃描 .codelk/rules/*.md（根層級）生成 AGENTS.md 的 CODELK:MANAGED 受控區塊
    - 更新 render-state.json 的 rulesIndex 欄位（指紋、受控區塊雜湊、檔案清單）
    - -RefreshRulesOnly：只更新 AGENTS.md 區塊與 rulesIndex，不觸碰 render 欄位
  MCP 設定渲染（.claude.json／.codex/config.toml／.gemini/settings.json）與 render 欄位
  將於階段二補上；本版不寫入任何機密。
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
        Write-RenderState -State $state
    }

    $agentsStatus = 'UNCHANGED'
    if ($agentsChanged) { $agentsStatus = 'UPDATED' }
    $stateStatus = 'UNCHANGED'
    if ($stateChanged) { $stateStatus = 'UPDATED' }

    Write-Output ('AGENTS.md   : {0} ({1} rule file(s))' -f $agentsStatus, $ruleFiles.Count)
    Write-Output ('rulesIndex  : {0} ({1})' -f $stateStatus, $finalIndex.fingerprint)
    if ($RefreshRulesOnly) {
        Write-Output 'Mode        : RefreshRulesOnly (render untouched)'
    } else {
        Write-Output 'Mode        : full (MCP rendering pending stage 2; render untouched)'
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
