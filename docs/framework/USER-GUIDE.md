# Codelk Framework 使用者手冊

> 這份文件屬於 **framework 倉庫**（Codelk-VS）：純機制、不含治理內容。它負責初始化業務專案、維持框架檔同步、承接舊版遷移，並提供可選的全域設定工具。
> 若你拿到的是母版而不是 framework 倉庫，請先看母版的 `docs/GETTING-STARTED.md`。完整體系說明見母版 `docs/MANUAL.md`（母版專屬，不隨派生帶走）。
> 本文件在派生時由 `docs/framework/USER-GUIDE.md` hoist 為 framework 倉庫根層的 `docs/USER-GUIDE.md`。

## 這個倉庫有什麼

| 路徑 | 用途 |
|---|---|
| `scripts/seed-project.ps1` | 由 framework 播種出全新的隔離業務專案骨架（**唯一**開新專案的方法） |
| `scripts/sync-framework.ps1` | 通道 1：把 `start-*.ps1` 與 `.codelk/bin/*.ps1` 同步到 project |
| `scripts/sync-shared.ps1` | 通道 2：把 shared 的規則／角色／技能／`mcp.json` 同步到 project |
| `scripts/migrate-v02.ps1` | 0.2.0 舊專案三階段冪等遷移 |
| `scripts/optional/install-global.ps1` | 可選：把 `secrets.env` 寫入目前使用者的全域工具設定 |
| `.codelk/bin/codelk-common.ps1` | 共用函式庫（鎖、狀態、Hash、原子寫入、活躍會話） |
| `.codelk/bin/apply-settings.ps1` | 渲染 `AGENTS.md` 受控規則索引與三工具 MCP 設定 |
| `.codelk/bin/sync-models.ps1` | 查詢端點更新 `.codelk/local/models-cache.json` |
| `templates/` | 專案骨架範本（`*.example`；由 `seed-project.ps1` 剝除後落至專案） |
| `VERSION` | framework 版本號（`seed-project`／`sync-framework` 寫入專案 manifest 的 `version`） |
| `docs/USER-GUIDE.md` | 本文件 |

> 開新業務專案請用本倉庫的 `seed-project.ps1`。**不要**用母版的 `export-role.ps1 -Role project`：它沒有 `manifest.json` 與 `.codelk/local/`，不能同步；該 profile 僅供母版維護者驗證／測試。

## 前置需求

- Windows PowerShell 5.1+ 或 PowerShell 7+；執行腳本統一用 `pwsh -NoProfile -File <path>` 或 `powershell.exe -NoProfile -File <path>`（**不要**加 `-ExecutionPolicy Bypass`）。
- Git。
- 在 PATH 中：`claude`、`codex`、`gemini`、`code`（或 `Code.exe`）。

## 步驟 1：播種新專案

```powershell
pwsh -NoProfile -File scripts/seed-project.ps1 -TargetDir E:\MyProject
```

預期輸出（數字依版本而異）：

```text
Target     : E:\MyProject
Framework  : E:\Codelk\dist\framework (v0.1.0)
Templates  : 21
Managed    : 7 file(s)
Manifest   : .codelk/manifest.json (tx-...)
Render     : OK
```

- `-FrameworkDir` 預設為本腳本 `scripts/` 的上一層（本 framework 倉庫根）。
- 目標目錄已存在且非空時會拒絕；確定清空重建請加 `-Force`。
- 播種完成後專案內已有 `start-*.ps1`、`.codelk/bin/*`、`role.json`、`.codelk/manifest.json`、`.gitignore`、`docs/USER-GUIDE.md`、`.codelk/docs/file-naming.md`，以及三工具初始設定與 `.codelk/local/secrets.env` 範本。
- 接著在 `<專案>/.codelk/local/secrets.env` 填入金鑰（格式 `KEY=VALUE`、UTF-8 無 BOM、值不加引號）。常用鍵名：`ANTHROPIC_BASE_URL`、`ANTHROPIC_AUTH_TOKEN`、`ANTHROPIC_MODEL`、`OPENAI_BASE_URL`、`OPENAI_API_KEY`／`CODELK_API_KEY`、`CODEX_MODEL`／`OPENAI_MODEL`、`GOOGLE_GEMINI_BASE_URL`、`GEMINI_API_KEY`、`GEMINI_MODEL`、`OLLAMA_BASE_URL`。完整鍵名見母版 `docs/MANUAL.md` 第 5 節。

## 步驟 2：同步到既有專案（日常）

兩支同步器都從本 framework 倉庫執行，目標必須是 `role = project` 的專案（`sync-framework` 亦接受 `shared`）。共同行為：取目標 `.codelk/local/.sync.lock`、拒絕存活 `activeSessions`、無變更回報 `Mode      : UP-TO-DATE`、全量衝突預檢不通過即中止且磁碟不動、備份到 `.codelk/local/backup/<txId>/`（保留 5 次）、原子替換檔與 manifest。

### 通道 1：sync-framework

```powershell
pwsh -NoProfile -File scripts/sync-framework.ps1 -ProjectDir E:\MyProject
```

- 受管檔：`start-*.ps1`（來自 `templates/start-*.ps1.example`）與 `.codelk/bin/*.ps1`。
- 衝突種類：`Local Modified`、`Untracked Collision`、`Local Deleted`、`Upstream Removed + Local Modified`。
- 精準覆寫：`-Force start-codex.ps1,.codelk/bin/apply-settings.ps1`；全部覆寫：`-ForceAll`。

### 通道 2：sync-shared

```powershell
pwsh -NoProfile -File scripts/sync-shared.ps1 -ProjectDir E:\MyProject -SharedDir E:\Codelk-Shared
```

- 受管範圍：`.codelk/rules/**`、`.codelk/roles/**`、`.codelk/skills/**`、`.codelk/settings/mcp.json`（排除 `.gitkeep`）；不掃描專案自有檔。
- `-SourceName` 可指定寫入 `manifest.shared.name` 的名稱。
- `SYNCED` 後會自動呼叫 `.codelk/bin/apply-settings.ps1` 刷新渲染（輸出多一行 `Render    : OK`）。
- **第一次**對播種出的專案執行會報 `CONFLICT .codelk/settings/mcp.json [Untracked Collision]` 並中止（磁碟未動）：該檔由 seed 寫入但未記在 manifest。確認採用 shared 版本時加 `-Force .codelk/settings/mcp.json` 再跑一次。

### 回退

同步前備份在 `<專案>/.codelk/local/backup/<txId>/`（保留最近 5 次）；從那裡把檔案複製回原位即可回退。重要變更前請先在專案 commit。

## 步驟 3：遷移 0.2.0 專案

```powershell
pwsh -NoProfile -File scripts/migrate-v02.ps1 -ProjectDir E:\OldProject
```

- 狀態存於 `<專案>/.codelk/local/migration-state.json`，三階段冪等：`backed_up` → `pending_merge` → `verified`。
- 遇到 `secrets.env` 同鍵不同值：寫出 `.codelk/local/secrets.env.conflict.tmp`（值遮蔽）並停在 `pending_merge`；人工合併後刪除 tmp 再重跑。
- 明文機密安全掃描命中（Git index／working tree／未追蹤檔，排除 `.codelk/local/`）：遮蔽前 4 碼並中止，清理後重跑。
- 已完成再跑會輸出 `Status     : verified (already migrated)`。

## 步驟 4（可選）：全域設定（install-global.ps1）

```powershell
pwsh -NoProfile -File scripts/optional/install-global.ps1 -Preview   # 先看將變更什麼
pwsh -NoProfile -File scripts/optional/install-global.ps1            # 正式寫入（會先備份）
pwsh -NoProfile -File scripts/optional/install-global.ps1 -Uninstall [-Force] [-Preview]
```

- 寫入對象：`%USERPROFILE%\.claude\settings.json`、`.codex\config.toml`、`.gemini\settings.json`、`.gemini\.env` 與 User 環境變數 `CODELK_API_KEY`（`-SkipEnvVar` 可略過）。
- 備份與 manifest 在 `%USERPROFILE%\.codelk-global\`；輸出只顯示遮蔽值。
- `-SecretsPath` 可指定金鑰來源；`-TargetHome` 可指向暫存目錄做測試。
- 它不依賴任何專案；`start-*.ps1` 專案隔離模式仍是主要使用方式。

## 步驟 5：發版與檢查

```powershell
# 修改任何 .ps1 / .ps1.example 後執行靜態檢查（兩者都要 exit 0）
# lint-ps.ps1 在母版倉庫的 .codelk/scripts/lint-ps.ps1；framework 倉庫本身不含此檔
pwsh -NoProfile -File <母版>\.codelk\scripts\lint-ps.ps1 -Root <framework 倉庫根>
powershell.exe -NoProfile -File <母版>\.codelk\scripts\lint-ps.ps1 -Root <framework 倉庫根>
```

- 規則：腳本 UTF-8 with BOM + LF、`#Requires -Version 5.1`、禁用 `Get-Content`／`Set-Content`／`Out-File`、外部檔讀寫用 `.NET` UTF-8 無 BOM API、路徑一律 `-LiteralPath`。
- 發版前更新 `VERSION`（framework 與 shared 共用同一版號來源）；同步器會把新版本寫入專案 `manifest.json`。
- 不要手動修改專案內由 framework 管理的 `start-*.ps1` 與 `.codelk/bin/*.ps1`──同步時會被視為 `Local Modified` 衝突。

## 常見問題

| 訊息 | 處理 |
|---|---|
| `上游必須是 framework 倉庫（role = framework）` | 確認在 framework 倉庫執行，或 `-FrameworkDir` 指向正確根目錄 |
| `找不到目標 .codelk/manifest.json；請先執行 seed-project.ps1 初始化專案。` | 目標尚未播種 |
| `同步中止：N 項衝突未覆寫...磁碟未變更` | 看 `CONFLICT <relPath> [Kind]`；要採用上游就加 `-Force <relPath>` 或 `-ForceAll`，否則自行合併後重跑 |
| `CONFLICT .codelk/settings/mcp.json [Untracked Collision]`（首次 sync-shared） | 確認採用 shared 版本後加 `-Force .codelk/settings/mcp.json` |
| `專案仍有活躍會話` | 先關閉正在執行的工具（`start-*.ps1` 的會話） |
| `取得鎖逾時：目前由 <op>（pid N）持有` | 另一支腳本仍在執行；等它結束或確認後結束該 PID |
| `secrets.env 存在 N 項金鑰衝突...` | 合併 `secrets.env.conflict.tmp` 到 `secrets.env`、刪除 tmp、重跑 `migrate-v02.ps1` |
| `安全掃描發現 N 處明文憑證或殘留舊檔` | 依訊息列出的位置清理後重跑 |