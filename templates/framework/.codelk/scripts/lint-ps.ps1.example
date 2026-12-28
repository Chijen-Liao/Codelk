#Requires -Version 5.1
<#
.SYNOPSIS
  Codelk PowerShell 靜態檢查器（PS 5.1+ 相容）。
.DESCRIPTION
  依 .codelk/rules/powershell-standards.md 掃描所有 .ps1（含 .ps1.example）：
    1. 編碼與換行：UTF-8 with BOM（EF BB BF）、全文不得含 CR（LF only）
    2. 版本宣告：前 5 行須含 #Requires -Version 5.1
    3. 禁用 Cmdlet／語法：Get-Content、Set-Content、Out-File、ConvertFrom-Json -AsHashtable，
       以及 PS 7+ 專屬語法（??、??=、三元運算子）
    4. 路徑安全：Test-Path、Copy-Item、Remove-Item、Get-Item、Get-ChildItem 須帶 -LiteralPath
    5. CLI Shim 防呆：Get-Command 的 -Name 不可為裸變數（須顯式組合 .exe／.cmd 等副檔名）
.PARAMETER Root
  掃描根目錄；預設為本腳本所在目錄往上兩層（倉庫根）。
.NOTES
  退出碼：0 = 全數通過；1 = 發現問題。
#>
[CmdletBinding()]
param(
    [string]$Root = ''
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

if ([string]::IsNullOrWhiteSpace($Root)) {
    $codelkDir = Split-Path -Parent $PSScriptRoot
    $Root = Split-Path -Parent $codelkDir
}
$Root = [System.IO.Path]::GetFullPath($Root)

$skipDirs = @('.git', 'dist', 'node_modules', '.venv', 'venv')
$dangerousCmdlets = @('get-content', 'set-content', 'out-file')
$literalPathCmdlets = @('test-path', 'copy-item', 'remove-item', 'get-item', 'get-childitem')

function Add-Issue {
    param(
        [System.Collections.ArrayList]$List,
        [string]$Rel,
        [int]$Line,
        [string]$Rule,
        [string]$Message
    )
    [void]$List.Add([pscustomobject]@{
        File    = $Rel
        Line    = $Line
        Rule    = $Rule
        Message = $Message
    })
}

function Get-TargetFiles {
    param([string]$Dir)
    $result = New-Object System.Collections.ArrayList
    $stack = New-Object System.Collections.Stack
    $stack.Push($Dir)
    while ($stack.Count -gt 0) {
        $cur = [string]$stack.Pop()
        foreach ($f in [System.IO.Directory]::GetFiles($cur)) {
            $name = [System.IO.Path]::GetFileName($f)
            if ($name.EndsWith('.ps1', [System.StringComparison]::OrdinalIgnoreCase) -or
                $name.EndsWith('.ps1.example', [System.StringComparison]::OrdinalIgnoreCase)) {
                [void]$result.Add($f)
            }
        }
        foreach ($d in [System.IO.Directory]::GetDirectories($cur)) {
            $dn = [System.IO.Path]::GetFileName($d)
            if ($skipDirs -notcontains $dn) {
                $stack.Push($d)
            }
        }
    }
    return $result
}

function Test-PsFile {
    param(
        [string]$Path,
        [string]$RootPath,
        [System.Collections.ArrayList]$Issues
    )
    $rel = $Path.Substring($RootPath.Length).TrimStart([char[]]@('\', '/'))
    $bytes = [System.IO.File]::ReadAllBytes($Path)

    # 1. 編碼與換行
    $hasBom = ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF)
    if (-not $hasBom) {
        Add-Issue -List $Issues -Rel $rel -Line 1 -Rule 'ENC-001' -Message '缺少 UTF-8 BOM（EF BB BF）'
    }
    $firstCr = -1
    for ($i = 0; $i -lt $bytes.Length; $i++) {
        if ($bytes[$i] -eq 13) {
            $firstCr = $i
            break
        }
    }
    if ($firstCr -ge 0) {
        $crLine = 1
        for ($i = 0; $i -lt $firstCr; $i++) {
            if ($bytes[$i] -eq 10) { $crLine++ }
        }
        Add-Issue -List $Issues -Rel $rel -Line $crLine -Rule 'ENC-002' -Message '含 CR（\r），須為 LF 換行'
    }

    $offset = 0
    if ($hasBom) { $offset = 3 }
    $text = [System.Text.Encoding]::UTF8.GetString($bytes, $offset, $bytes.Length - $offset)
    $lines = $text -split "`n"

    # 2. 版本宣告（前 5 行）
    $limit = [Math]::Min(5, $lines.Length)
    $hasRequires = $false
    for ($i = 0; $i -lt $limit; $i++) {
        if ($lines[$i] -match '^#Requires\s+-Version\s+5\.1\b') {
            $hasRequires = $true
            break
        }
    }
    if (-not $hasRequires) {
        Add-Issue -List $Issues -Rel $rel -Line 1 -Rule 'REQ-001' -Message '前 5 行缺少 #Requires -Version 5.1'
    }

    # 3./4. AST 與 Token 檢查
    $tokens = $null
    $parseErrors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseInput($text, [ref]$tokens, [ref]$parseErrors)
    if ($null -ne $parseErrors -and $parseErrors.Count -gt 0) {
        foreach ($e in $parseErrors) {
            Add-Issue -List $Issues -Rel $rel -Line $e.Extent.StartLineNumber -Rule 'SYN-000' -Message ("語法錯誤：{0}" -f $e.Message)
        }
    }

    foreach ($t in $tokens) {
        $kind = $t.Kind.ToString()
        if ($kind -eq 'QuestionQuestion' -or $kind -eq 'QuestionQuestionEquals' -or
            $t.Text -eq '??' -or $t.Text -eq '??=') {
            Add-Issue -List $Issues -Rel $rel -Line $t.Extent.StartLineNumber -Rule 'SYN-001' -Message '禁用 PS 7+ 空值合併運算子（?? / ??=）'
        }
    }

    $ternaryNodes = $ast.FindAll({ param($n) $n.GetType().Name -eq 'TernaryExpressionAst' }, $true)
    foreach ($n in $ternaryNodes) {
        Add-Issue -List $Issues -Rel $rel -Line $n.Extent.StartLineNumber -Rule 'SYN-002' -Message '禁用 PS 7+ 三元運算子（條件 ? a : b）'
    }

    $cmdNodes = $ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.CommandAst] }, $true)
    foreach ($c in $cmdNodes) {
        $name = $c.GetCommandName()
        if ($null -eq $name -or $name.Length -eq 0) { continue }
        $short = $name
        $bs = $short.LastIndexOf('\')
        if ($bs -ge 0) { $short = $short.Substring($bs + 1) }
        $lower = $short.ToLowerInvariant()
        $line = $c.Extent.StartLineNumber

        $paramNames = New-Object System.Collections.ArrayList
        foreach ($el in $c.CommandElements) {
            if ($el -is [System.Management.Automation.Language.CommandParameterAst]) {
                [void]$paramNames.Add($el.ParameterName)
            }
        }

        if ($lower -eq 'throw') {
            # SYN-003：(throw "...") 在 PowerShell 會被解析成「執行名叫 throw 的命令」，
            # 執行期報「術語 'throw' 不會被識別為 Cmdlet」；throw 必須是語句而不是運算式。
            Add-Issue -List $Issues -Rel $rel -Line $line -Rule 'SYN-003' -Message 'throw 不可放在括號內當運算式（會被當成命令名稱）；改寫成單獨的 throw 語句'
        }
        if ($dangerousCmdlets -contains $lower) {
            Add-Issue -List $Issues -Rel $rel -Line $line -Rule 'CMD-001' -Message ("禁用 {0}；請改用 [System.IO.File] API 以 UTF-8 無 BOM 讀寫" -f $short)
        }
        if ($lower -eq 'convertfrom-json' -and ($paramNames -contains 'AsHashtable')) {
            Add-Issue -List $Issues -Rel $rel -Line $line -Rule 'CMD-002' -Message '禁用 ConvertFrom-Json -AsHashtable（PS 6+ 才有）'
        }
        if ($literalPathCmdlets -contains $lower) {
            $hasLiteral = $false
            foreach ($p in $paramNames) {
                if ($p -ieq 'LiteralPath') { $hasLiteral = $true; break }
            }
            if (-not $hasLiteral) {
                Add-Issue -List $Issues -Rel $rel -Line $line -Rule 'PATH-001' -Message ("{0} 呼叫未帶 -LiteralPath" -f $short)
            }
        }
        if ($lower -eq 'get-command') {
            # CLI-001：Get-Command 的 -Name 必須顯式帶副檔名（.exe／.cmd）或需經 PowerShell 啟動 .ps1 墊片；
            # 裸變數或裸名稱在 Windows 會優先回傳 npm 的 .ps1 墊片（ExternalScript），不可直接交給 Start-Process。
            $elems = @($c.CommandElements)
            $nameArg = $null
            $isParam = $false
            for ($i = 1; $i -lt $elems.Count; $i++) {
                $el = $elems[$i]
                if ($el -is [System.Management.Automation.Language.CommandParameterAst]) {
                    if ($el.ParameterName -ieq 'Name') {
                        if ($i + 1 -lt $elems.Count) { $nameArg = $elems[$i + 1] }
                        $isParam = $true
                        break
                    }
                    $isParam = $true
                    continue
                }
                if (-not $isParam) {
                    # 位置參數：第一個非參數元素即 -Name 的值
                    $nameArg = $el
                    $isParam = $true
                    continue
                }
            }
            $bare = $false
            if ($null -ne $nameArg) {
                if ($nameArg -is [System.Management.Automation.Language.VariableExpressionAst]) {
                    $bare = $true
                } elseif ($nameArg -is [System.Management.Automation.Language.StringConstantExpressionAst]) {
                    if ($nameArg.Value -notmatch '\.(exe|cmd|bat|com|ps1)$') { $bare = $true }
                } elseif ($nameArg -is [System.Management.Automation.Language.ExpandableStringExpressionAst]) {
                    if ($nameArg.Value -notmatch '\.(exe|cmd|bat|com|ps1)$') { $bare = $true }
                } elseif ($nameArg -is [System.Management.Automation.Language.ArrayExpressionAst] -or
                          $nameArg -is [System.Management.Automation.Language.ArrayLiteralAst]) {
                    $items = @()
                    if ($nameArg -is [System.Management.Automation.Language.ArrayExpressionAst]) {
                        if ($null -ne $nameArg.SubExpression) { $items = @($nameArg.SubExpression.Statements | ForEach-Object { $_.PipelineElements[0].Expression }) }
                    } else {
                        $items = @($nameArg.Elements)
                    }
                    foreach ($it in $items) {
                        if ($it -is [System.Management.Automation.Language.VariableExpressionAst]) { $bare = $true }
                        elseif ($it -is [System.Management.Automation.Language.StringConstantExpressionAst]) {
                            if ($it.Value -notmatch '\.(exe|cmd|bat|com|ps1)$') { $bare = $true }
                        }
                    }
                }
            }
            if ($bare) {
                Add-Issue -List $Issues -Rel $rel -Line $line -Rule 'CLI-001' -Message 'Get-Command 的 -Name 必須顯式帶副檔名（如 ($Name + ''.exe'')／($Name + ''.cmd'')）；.ps1 墊片須改以 PowerShell -NoProfile -File 啟動'
            }
        }
    }
}

if (-not [System.IO.Directory]::Exists($Root)) {
    [Console]::Error.WriteLine("Root 不存在：{0}" -f $Root)
    exit 2
}

$files = @(Get-TargetFiles -Dir $Root)
$issues = New-Object System.Collections.ArrayList
foreach ($f in $files) {
    Test-PsFile -Path $f -RootPath $Root -Issues $issues
}

foreach ($it in $issues) {
    Write-Output ("{0}:{1} [{2}] {3}" -f $it.File, $it.Line, $it.Rule, $it.Message)
}
Write-Output ("----")
Write-Output ("Scanned {0} file(s), {1} issue(s)." -f $files.Count, $issues.Count)
if ($issues.Count -gt 0) { exit 1 }
exit 0
