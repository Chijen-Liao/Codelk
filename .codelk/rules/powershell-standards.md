# PowerShell 腳本開發規範（PS 5.1+ 相容與跨語系防呆）

本倉庫內所有 `.ps1` 腳本（含 `scripts/`、`.codelk/bin/` 與根目錄 `start-*.ps1`）必須同時相容 **Windows PowerShell 5.1** 與 **PowerShell 7+**，並確保繁簡中文內容、中文路徑及跨平台 SHA-256 Hash 計算 100% 一致。

## 1. 語法相容性
- **版本宣告**：所有 `.ps1` 腳本頂部必須宣告 `#Requires -Version 5.1`。
- **禁用 PS 7+ 專屬語法**：嚴禁使用 Null 合併運算子（`??`、`??=`）、三元運算子（`?:`）、管線鏈運算子（`&&`、`||`）以及 `ConvertFrom-Json -AsHashtable`。

## 2. 編碼與換行符鐵律（防亂碼與 Hash 漂移）
- **`.ps1` 腳本自身儲存**：統一存為 **UTF-8 with BOM** 且換行符為 **LF**（確保 PS 5.1 正確解析腳本內的繁簡中文字串，同時維持跨平台 Git Hash 一致）。
- **讀寫外部資料檔（JSON / TOML / MD / `.env` / 程式碼）**：
  - 嚴禁使用 `Get-Content` / `Set-Content` / `Out-File -Encoding UTF8`（PS 5.1 預設非 UTF-8 或會強制寫入 BOM 破壞 JSON 解析）。
  - 必須一律使用 .NET 原生 API 進行 **UTF-8 無 BOM** 讀寫：
    ```powershell
    $utf8NoBom = [System.Text.UTF8Encoding]::new($false)
    $content = [System.IO.File]::ReadAllText($path, $utf8NoBom)
    [System.IO.File]::WriteAllText($path, $content, $utf8NoBom)
    ```

## 3. 中文與特殊字元路徑安全
- **強制使用 `-LiteralPath`**：所有檔案與目錄操作（`Test-Path`、`Get-Item`、`Get-ChildItem`、`Copy-Item`、`Remove-Item`）一律優先使用 `-LiteralPath`，避免路徑中的中文、空格或方括號 `[]` 被誤判為萬用字元。
- **路徑組合**：使用 `Join-Path` 或 `[System.IO.Path]::Combine()`，禁止硬編碼反斜線 `\` 拼接。

## 4. 機密與隔離原則
- 嚴禁在 `.ps1` 腳本中硬編碼任何 API Key 或本機絕對路徑；機密一律於執行期從 `.codelk/local/secrets.env` 動態讀取並注入當前行程環境變數。

## 5. 執行與自動化檢查契約
- **禁止使用 `-ExecutionPolicy Bypass`**：執行或測試任何 `.ps1` 腳本時，統一使用 `pwsh -NoProfile -File <path>` 與 `powershell.exe -NoProfile -File <path>`（不加 `-ExecutionPolicy Bypass`，避免觸發環境安全策略攔截）。
- **交付前強制靜態檢查**：每次新增或修改任何 `.ps1` / `.ps1.example` 後，必須主動執行 `pwsh -NoProfile -File .codelk/scripts/lint-ps.ps1`，確認退出碼為 0 後方可交付。
