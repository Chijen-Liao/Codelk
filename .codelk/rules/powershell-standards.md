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
- **交付前強制靜態檢查**：每次新增或修改任何 `.ps1` / `.ps1.example` 後，必須主動執行 `pwsh -NoProfile -File .codelk/scripts/lint-ps.ps1`，確認退出碼為 0 後方可交付。若本倉庫沒有 `.codelk/scripts/lint-ps.ps1`（例如 framework 派生倉庫，或舊版播種專案），改用母版同名腳本並以 `-Root <倉庫根>` 指定，例如 `pwsh -NoProfile -File <母版>\.codelk\scripts\lint-ps.ps1 -Root <倉庫根>`。

## 6. Windows 外部 CLI 啟動與 Shim 解析防呆
- **禁止直接將無副檔名的 `Get-Command` 結果傳給 `Start-Process`**：Windows 環境下透過 npm 安裝的全域工具（如 `codex`、`gemini`、`claude`）會同時產生 `.cmd` 與 `.ps1` 墊片（Shim），且 `Get-Command` 會優先返回 `.ps1`（`ExternalScript`）。直接將 `.ps1` 傳入 `Start-Process -FilePath` 會觸發 `Win32 錯誤 193（%1 不是有效的 Win32 應用程式）`。
- **標準解析做法**：
  1. 解析外部執行檔時，必須顯式優先查詢實體執行檔與批次檔：`Get-Command "$Name.exe", "$Name.cmd" -ErrorAction SilentlyContinue | Select-Object -First 1`（依序優先 `.exe`、其次 `.cmd`）。
  2. 若確實只能取得 `.ps1`（`CommandType -eq 'ExternalScript'`），必須改以當前 PowerShell 執行檔（`pwsh` 或 `powershell.exe`）搭配 `-NoProfile -File <shimPath>` 啟動，嚴禁直接當作 Win32 可執行檔拉起。
- **靜態檢查**：`.codelk/scripts/lint-ps.ps1` 以 `CLI-001` 檢查 `Get-Command` 的 `-Name` 是否為裸變數（未顯式組合副檔名），避免回歸。
