#Requires -Version 5.1
<#
.SYNOPSIS
  Codelk 模型清單更新器：查詢本機／中繼端點並寫入 .codelk/local/models-cache.json。
.DESCRIPTION
  讀取 .codelk/local/secrets.env（優先）與行程環境變數，查詢以下端點（無設定或無金鑰則靜默略過）：
    - Anthropic / Relay：ANTHROPIC_BASE_URL（預設 https://anthropic.com）
      + ANTHROPIC_AUTH_TOKEN 或 ANTHROPIC_API_KEY → <base>/v1/models
    - OpenAI / Relay：OPENAI_BASE_URL（預設 https://openai.com）
      + OPENAI_API_KEY 或 CODELK_API_KEY → <base>/models
    - Gemini / Relay：GOOGLE_GEMINI_BASE_URL（預設 https://generativelanguage.googleapis.com）
      + GEMINI_API_KEY → <base>/v1beta/models（x-goog-api-key；回應名稱去除 models/ 前綴）
    - Ollama：OLLAMA_BASE_URL（預設 http://localhost:11434）→ <base>/api/tags（短逾時）
  只寫入 .codelk/local/models-cache.json（UTF-8 無 BOM + LF、原子寫入）。
  所有端點皆無設定／無金鑰／不可達時：印出警告並保留既有快取（若無舊檔則建立空快取結構），
  退出碼維持 0。絕不輸出任何金鑰值。
.PARAMETER LockHeld
  呼叫方已持有 .sync.lock；驗證鎖檔存在後沿用，不釋放，並略過活躍會話檢查。
.PARAMETER TimeoutSec
  HTTP 請求逾時秒數（預設 5）。
.PARAMETER OllamaTimeoutSec
  Ollama 探測逾時秒數（預設 2，實際取與 TimeoutSec 的較小值）。
.PARAMETER IncludeOllama
  即使未設定 OLLAMA_BASE_URL 也探測預設 http://localhost:11434（預設行為即如此，保留此參數供明示）。
.PARAMETER SkipOllama
  略過 Ollama 探測。
#>
[CmdletBinding()]
param(
    [switch]$LockHeld,
    [int]$TimeoutSec = 5,
    [int]$OllamaTimeoutSec = 2,
    [switch]$IncludeOllama,
    [switch]$SkipOllama
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$script:Utf8NoBom = [System.Text.UTF8Encoding]::new($false)
$script:ExitCode = 0
$script:Root = ''
$script:LockPath = ''
$script:AcquiredLock = $false

. ([System.IO.Path]::Combine($PSScriptRoot, 'codelk-common.ps1'))

function Stop-Models {
    param([string]$Message)
    throw $Message
}

function Get-ConfigValue {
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

function Invoke-JsonGet {
    param(
        [string]$Url,
        [hashtable]$Headers,
        [int]$RequestTimeoutSec
    )
    $params = @{
        Uri         = $Url
        Method      = 'Get'
        TimeoutSec  = $RequestTimeoutSec
        ErrorAction = 'Stop'
    }
    if ($null -ne $Headers -and $Headers.Count -gt 0) { $params['Headers'] = $Headers }
    try {
        $data = Invoke-RestMethod @params
        return [pscustomobject]@{ Ok = $true; Data = $data; Error = '' }
    } catch {
        return [pscustomobject]@{ Ok = $false; Data = $null; Error = $_.Exception.Message }
    }
}

function Get-ModelIdsFromResponse {
    param([object]$Data)
    $ids = New-Object System.Collections.ArrayList
    if ($null -eq $Data) { return @() }
    $items = $null
    $dataProp = Get-Prop -Object $Data -Name 'data'
    $modelsProp = Get-Prop -Object $Data -Name 'models'
    if ($null -ne $dataProp) {
        $items = @($dataProp)
    } elseif ($null -ne $modelsProp) {
        $items = @($modelsProp)
    } elseif ($Data -is [System.Array]) {
        $items = @($Data)
    }
    if ($null -ne $items) {
        foreach ($item in $items) {
            $id = ''
            if ($item -is [string]) {
                $id = $item
            } else {
                $idProp = Get-Prop -Object $item -Name 'id'
                if ($null -eq $idProp -or [string]$idProp -eq '') { $idProp = Get-Prop -Object $item -Name 'name' }
                if ($null -ne $idProp) { $id = [string]$idProp }
            }
            if ($id.Length -gt 0 -and -not $ids.Contains($id)) { [void]$ids.Add($id) }
        }
    }
    return @($ids.ToArray())
}

function Get-OldProviderEntry {
    param(
        [object]$OldCache,
        [string]$Provider
    )
    $providers = Get-Prop -Object $OldCache -Name 'providers'
    if ($null -eq $providers) { return $null }
    return (Get-Prop -Object $providers -Name $Provider)
}

try {
    $binDir = $PSScriptRoot
    $codelkDir = Split-Path -Parent $binDir
    $script:Root = Split-Path -Parent $codelkDir
    if ([string]::IsNullOrWhiteSpace($script:Root)) { Stop-Models '無法判定專案根目錄。' }
    $script:Root = [System.IO.Path]::GetFullPath($script:Root)

    # 母版防護
    $rolePath = [System.IO.Path]::Combine($script:Root, 'role.json')
    if ([System.IO.File]::Exists($rolePath)) {
        $roleDoc = $null
        try { $roleDoc = (Read-Text -Path $rolePath) | ConvertFrom-Json } catch { Stop-Models 'role.json 無法解析，拒絕執行。' }
        if ([string](Get-Prop -Object $roleDoc -Name 'role') -eq 'template') {
            Stop-Models '母版倉庫（role = template）不執行 sync-models；請在派生倉庫或 dist/project 中執行。'
        }
    }

    $localDir = [System.IO.Path]::Combine($codelkDir, 'local')
    $script:LockPath = [System.IO.Path]::Combine($localDir, '.sync.lock')

    if ($LockHeld) {
        if (-not [System.IO.File]::Exists($script:LockPath)) {
            Stop-Models '已指定 -LockHeld，但找不到 .sync.lock；請由持鎖的父腳本呼叫。'
        }
    } else {
        Enter-CodelkLock -Path $script:LockPath -Operation 'sync-models'
    }

    if (-not $LockHeld) {
        $state = Read-RenderState
        $liveSessions = @(Get-LiveActiveSessions -State $state)
        if ($liveSessions.Count -gt 0) {
            $desc = @($liveSessions | ForEach-Object {
                $t = [string](Get-Prop -Object $_ -Name 'tool')
                $p = Get-Prop -Object $_ -Name 'pid'
                if ([string]::IsNullOrWhiteSpace($t)) { $t = 'unknown' }
                ('{0} (pid {1})' -f $t, $p)
            }) -join ', '
            Stop-Models ('專案仍有活躍會話：{0}；請先結束後再執行。' -f $desc)
        }
    }

    if ($TimeoutSec -lt 1) { $TimeoutSec = 1 }
    $ollamaTimeout = [Math]::Min($TimeoutSec, [Math]::Max(1, $OllamaTimeoutSec))

    $secrets = Read-SecretsEnv

    $cachePath = [System.IO.Path]::Combine($localDir, 'models-cache.json')
    $oldCache = $null
    $oldExists = [System.IO.File]::Exists($cachePath)
    if ($oldExists) {
        try {
            $oldText = Read-Text -Path $cachePath
            if (-not [string]::IsNullOrWhiteSpace($oldText)) { $oldCache = $oldText | ConvertFrom-Json }
        } catch {
            $oldCache = $null
        }
    }

    $providerNames = @('anthropic', 'openai', 'gemini', 'ollama')
    $entries = [ordered]@{}
    foreach ($pn in $providerNames) {
        $oldEntry = Get-OldProviderEntry -OldCache $oldCache -Provider $pn
        $oldEndpoint = ''
        $oldModels = @()
        if ($null -ne $oldEntry) {
            $oldEndpoint = [string](Get-Prop -Object $oldEntry -Name 'endpoint')
            $m = Get-Prop -Object $oldEntry -Name 'models'
            if ($null -ne $m) { $oldModels = @($m) }
        }
        $entries[$pn] = [pscustomobject][ordered]@{
            endpoint = $oldEndpoint
            models   = [object[]]$oldModels
        }
    }

    $results = New-Object System.Collections.ArrayList
    $successCount = 0

    # TLS 1.2（PS 5.1 相容）
    try {
        [System.Net.ServicePointManager]::SecurityProtocol = [System.Net.ServicePointManager]::SecurityProtocol -bor [System.Net.SecurityProtocolType]::Tls12
    } catch { }

    # ---------------- Anthropic / Relay ----------------
    $anthBase = Get-ConfigValue -Secrets $secrets -Name 'ANTHROPIC_BASE_URL'
    if ([string]::IsNullOrWhiteSpace($anthBase)) { $anthBase = 'https://anthropic.com' }
    $anthToken = Get-ConfigValue -Secrets $secrets -Name 'ANTHROPIC_AUTH_TOKEN'
    if ([string]::IsNullOrWhiteSpace($anthToken)) { $anthToken = Get-ConfigValue -Secrets $secrets -Name 'ANTHROPIC_API_KEY' }
    if ([string]::IsNullOrWhiteSpace($anthToken)) {
        [void]$results.Add([pscustomobject]@{ Provider = 'anthropic'; Status = 'SKIPPED'; Detail = 'no credentials' })
    } else {
        $anthUrl = $anthBase.TrimEnd('/')
        if ($anthUrl.EndsWith('/v1')) { $anthUrl = $anthUrl + '/models' } else { $anthUrl = $anthUrl + '/v1/models' }
        $anthHeaders = @{
            'x-api-key'         = $anthToken
            'anthropic-version' = '2023-06-01'
            'Authorization'     = 'Bearer ' + $anthToken
        }
        $r = Invoke-JsonGet -Url $anthUrl -Headers $anthHeaders -RequestTimeoutSec $TimeoutSec
        if ($r.Ok) {
            $ids = @(Get-ModelIdsFromResponse -Data $r.Data)
            $entries['anthropic'] = [pscustomobject][ordered]@{ endpoint = $anthUrl; models = [object[]]$ids }
            $successCount++
            [void]$results.Add([pscustomobject]@{ Provider = 'anthropic'; Status = 'OK'; Detail = ('{0} model(s) @ {1}' -f $ids.Count, $anthUrl) })
        } else {
            [void]$results.Add([pscustomobject]@{ Provider = 'anthropic'; Status = 'FAILED'; Detail = ('{0} @ {1}' -f $r.Error, $anthUrl) })
        }
    }

    # ---------------- OpenAI / Relay ----------------
    $oaiBase = Get-ConfigValue -Secrets $secrets -Name 'OPENAI_BASE_URL'
    if ([string]::IsNullOrWhiteSpace($oaiBase)) { $oaiBase = 'https://openai.com' }
    $oaiKey = Get-ConfigValue -Secrets $secrets -Name 'OPENAI_API_KEY'
    if ([string]::IsNullOrWhiteSpace($oaiKey)) { $oaiKey = Get-ConfigValue -Secrets $secrets -Name 'CODELK_API_KEY' }
    if ([string]::IsNullOrWhiteSpace($oaiKey)) {
        [void]$results.Add([pscustomobject]@{ Provider = 'openai'; Status = 'SKIPPED'; Detail = 'no credentials' })
    } else {
        $oaiUrl = $oaiBase.TrimEnd('/') + '/models'
        $oaiHeaders = @{ 'Authorization' = 'Bearer ' + $oaiKey }
        $r = Invoke-JsonGet -Url $oaiUrl -Headers $oaiHeaders -RequestTimeoutSec $TimeoutSec
        if ($r.Ok) {
            $ids = @(Get-ModelIdsFromResponse -Data $r.Data)
            $entries['openai'] = [pscustomobject][ordered]@{ endpoint = $oaiUrl; models = [object[]]$ids }
            $successCount++
            [void]$results.Add([pscustomobject]@{ Provider = 'openai'; Status = 'OK'; Detail = ('{0} model(s) @ {1}' -f $ids.Count, $oaiUrl) })
        } else {
            [void]$results.Add([pscustomobject]@{ Provider = 'openai'; Status = 'FAILED'; Detail = ('{0} @ {1}' -f $r.Error, $oaiUrl) })
        }
    }

    # ---------------- Gemini / Relay ----------------
    $gemBase = Get-ConfigValue -Secrets $secrets -Name 'GOOGLE_GEMINI_BASE_URL'
    if ([string]::IsNullOrWhiteSpace($gemBase)) { $gemBase = 'https://generativelanguage.googleapis.com' }
    $gemKey = Get-ConfigValue -Secrets $secrets -Name 'GEMINI_API_KEY'
    if ([string]::IsNullOrWhiteSpace($gemKey)) {
        [void]$results.Add([pscustomobject]@{ Provider = 'gemini'; Status = 'SKIPPED'; Detail = 'no credentials' })
    } else {
        $gemUrl = $gemBase.TrimEnd('/')
        if ($gemUrl.EndsWith('/v1beta')) { $gemUrl = $gemUrl + '/models' } else { $gemUrl = $gemUrl + '/v1beta/models' }
        $gemHeaders = @{ 'x-goog-api-key' = $gemKey }
        $r = Invoke-JsonGet -Url $gemUrl -Headers $gemHeaders -RequestTimeoutSec $TimeoutSec
        if ($r.Ok) {
            $ids = @(Get-ModelIdsFromResponse -Data $r.Data)
            $gemIds = New-Object System.Collections.ArrayList
            foreach ($id in $ids) {
                $s = ([string]$id).Trim()
                if ($s.StartsWith('models/')) { $s = $s.Substring(7) }
                if ($s.Length -gt 0 -and -not $gemIds.Contains($s)) { [void]$gemIds.Add($s) }
            }
            $entries['gemini'] = [pscustomobject][ordered]@{ endpoint = $gemUrl; models = [object[]]$gemIds.ToArray() }
            $successCount++
            [void]$results.Add([pscustomobject]@{ Provider = 'gemini'; Status = 'OK'; Detail = ('{0} model(s) @ {1}' -f $gemIds.Count, $gemUrl) })
        } else {
            [void]$results.Add([pscustomobject]@{ Provider = 'gemini'; Status = 'FAILED'; Detail = ('{0} @ {1}' -f $r.Error, $gemUrl) })
        }
    }

    # ---------------- Ollama ----------------
    if ($SkipOllama) {
        [void]$results.Add([pscustomobject]@{ Provider = 'ollama'; Status = 'SKIPPED'; Detail = '-SkipOllama' })
    } else {
        $ollBase = Get-ConfigValue -Secrets $secrets -Name 'OLLAMA_BASE_URL'
        if ([string]::IsNullOrWhiteSpace($ollBase)) { $ollBase = 'http://localhost:11434' }
        $ollUrl = $ollBase.TrimEnd('/') + '/api/tags'
        $r = Invoke-JsonGet -Url $ollUrl -Headers @{} -RequestTimeoutSec $ollamaTimeout
        if ($r.Ok) {
            $ids = @(Get-ModelIdsFromResponse -Data $r.Data)
            $entries['ollama'] = [pscustomobject][ordered]@{ endpoint = $ollUrl; models = [object[]]$ids }
            $successCount++
            [void]$results.Add([pscustomobject]@{ Provider = 'ollama'; Status = 'OK'; Detail = ('{0} model(s) @ {1}' -f $ids.Count, $ollUrl) })
        } else {
            [void]$results.Add([pscustomobject]@{ Provider = 'ollama'; Status = 'SKIPPED'; Detail = ('unreachable @ {0}' -f $ollUrl) })
        }
    }

    $cacheStatus = 'UNCHANGED'
    if ($successCount -eq 0) {
        if ($oldExists) {
            $cacheStatus = 'PRESERVED (existing cache kept)'
            Write-Host 'WARNING: 所有端點皆無設定、無金鑰或不可達；保留既有 models-cache.json。' -ForegroundColor Yellow
        } else {
            $emptyProviders = [ordered]@{}
            foreach ($pn in $providerNames) {
                $emptyProviders[$pn] = [pscustomobject][ordered]@{ endpoint = ''; models = [object[]]@() }
            }
            $emptyCache = [pscustomobject][ordered]@{
                schema    = 'codelk-models-cache.v1'
                updatedAt = (ConvertTo-IsoUtc -Time (Get-Date))
                providers = [pscustomobject]$emptyProviders
            }
            $emptyJson = ($emptyCache | ConvertTo-Json -Depth 8) -replace "`r`n", "`n"
            if (-not $emptyJson.EndsWith("`n")) { $emptyJson = $emptyJson + "`n" }
            Write-TextAtomic -Path $cachePath -Content $emptyJson
            $cacheStatus = 'CREATED (empty)'
            Write-Host 'WARNING: 所有端點皆無設定、無金鑰或不可達；已建立空 models-cache.json。' -ForegroundColor Yellow
        }
    } else {
        $newCache = [pscustomobject][ordered]@{
            schema    = 'codelk-models-cache.v1'
            updatedAt = (ConvertTo-IsoUtc -Time (Get-Date))
            providers = [pscustomobject]$entries
        }
        $cacheJson = ($newCache | ConvertTo-Json -Depth 8) -replace "`r`n", "`n"
        if (-not $cacheJson.EndsWith("`n")) { $cacheJson = $cacheJson + "`n" }
        Write-TextAtomic -Path $cachePath -Content $cacheJson
        $cacheStatus = 'UPDATED'
    }

    foreach ($res in $results) {
        Write-Output ('{0,-10} : {1,-8} {2}' -f $res.Provider, $res.Status, $res.Detail)
    }
    Write-Output ('Cache      : {0} ({1})' -f $cacheStatus, $cachePath)
} catch {
    $script:ExitCode = 1
    [Console]::Error.WriteLine('ERROR: ' + $_.Exception.Message)
} finally {
    if (-not $LockHeld) {
        Exit-CodelkLock
    }
}

exit $script:ExitCode
