# Codelk Project 使用者手冊

> 這份文件屬於 **業務專案**（由 framework 的 `seed-project.ps1` 播種或由母版 `project` profile 派生）。專案本身就自帶隔離啟動器、設定渲染器與 SSOT；框架與共用資產由 framework 倉庫的同步器推送到此。
> 本文件在派生時由 `docs/project/USER-GUIDE.md` hoist 為專案根層的 `docs/USER-GUIDE.md`。完整體系說明請見母版 `docs/manual.md`。

## 快速開始

### 1. 填入金鑰

編輯 `.codelk/local/secrets.env`（不入庫；格式 `KEY=VALUE`、UTF-8 無 BOM、值不加引號、`#` 開頭為註解）。常用鍵：

| 鍵 | 用途 |
|---|---|
| `ANTHROPIC_BASE_URL`／`ANTHROPIC_AUTH_TOKEN`／`ANTHROPIC_MODEL` | Claude Code 端點、金鑰、模型 |
| `OPENAI_BASE_URL`／`CODELK_API_KEY`／`CODEX_MODEL` | Codex CLI 端點、金鑰、模型（`OPENAI_API_KEY` 可作備援） |
| `GOOGLE_GEMINI_BASE_URL`／`GEMINI_API_KEY`／`GEMINI_MODEL` | Gemini CLI 端點、金鑰、模型 |
| `OLLAMA_BASE_URL` | 本機 Ollama（預設 `http://localhost:11434`），僅 `sync-models` 使用 |
| 其他 `VAR` | 供 `.codelk/settings/mcp.json` 的 `${VAR}` 佔位符檢查存在性（不展開） |

金鑰**只**放在這個檔；不要寫進 `mcp.json`、腳本或提交進 Git。所有腳本輸出只會顯示遮蔽值。

### 2. 啟動工具（隔離模式）

在專案根目錄執行，四支啟動器會各自把工具的設定目錄指到專案內（`.claude/`、`.codex/`、`.gemini/`，皆不入庫）：

```powershell
pwsh -NoProfile -File start-claude.ps1
pwsh -NoProfile -File start-codex.ps1
pwsh -NoProfile -File start-gemini.ps1
pwsh -NoProfile -File start-vs-code.ps1
```

- 啟動器會：取鎖 → 清理陳舊會話 → 驗校渲染產物（過期且無活躍會話時自動重建）→ 載入 `secrets.env`（覆蓋 process env）→ 設定隔離變數 → 啟動 → 登錄活躍會話 → 結束後清理。
- `-File` 之後的參數原樣轉發給 CLI，例如 `pwsh -NoProfile -File start-claude.ps1 -p "hello"`。
- Codex 固定加 `--no-daemon`，並由 `secrets.env` 的 `CODEX_MODEL`（或 `OPENAI_MODEL`）、`OPENAI_BASE_URL` 產生非機密 `-c` 引導參數（`model`、`model_provider="codelk"`、`[model_providers.codelk]` 與本專案信任項）；金鑰本身走行程環境變數 `CODELK_API_KEY`。沒有這些鍵時不注入對應參數，Codex 會使用隔離設定檔的預設值。
- Gemini 啟動時另設 `GEMINI_CLI_TRUST_WORKSPACE=true`，且 `secrets.env` 有 `GEMINI_API_KEY` 時設 `GEMINI_CLI_AUTH_OVERRIDE=gemini-api-key`；端點、金鑰、模型由 `GOOGLE_GEMINI_BASE_URL`／`GEMINI_API_KEY`／`GEMINI_MODEL` 環境變數提供。
- `start-vs-code.ps1` 要求目前沒有既存的 `Code` 進程（否則新視窗會繼承舊主進程環境、隔離失效），會直接拒絕並列出 PID；完全關閉 VS Code 後再執行。它同時設 `CLAUDE_CONFIG_DIR`、`CODEX_HOME`、`GEMINI_CLI_HOME`、`GEMINI_CLI_TRUST_WORKSPACE`（及有金鑰時的 `GEMINI_CLI_AUTH_OVERRIDE`）與 `ELECTRON_NO_ATTACH_CONSOLE=1`（避免 Electron 主行程 log 印回啟動者終端）；成功時終端只印出 `VS Code 已啟動（isolated, pid N）。`。

### 3. 日常設定

- **規則**：放 `.codelk/rules/*.md`（**根層級**、不被遞迴子目錄）。執行渲染後，`AGENTS.md` 的 `<!-- CODELK:MANAGED:START -->` 區塊會自動列出這些規則；Claude Code／Codex／Gemini CLI 經 `CLAUDE.md`／`AGENTS.md`／`GEMINI.md` 讀取。
- **MCP**：編輯 `.codelk/settings/mcp.json`（`mcpServers` 物件，`{}` 表示無 MCP）。渲染後寫入：
  - `.claude/.claude.json` 頂層 `mcpServers`
  - `.gemini/settings.json` 頂層 `mcpServers`
  - `.codex/config.toml` 的 `# CODELK:MANAGED:START/END` 區塊（`${VAR}` 轉為 `env_vars = ["VAR"]`；字面值才寫入 `.env` 表）
  - `${VAR}` 佔位符原樣保留，缺值只會黃色警告、不中止、不寫明文。
- **重建渲染**（改了規則或 `mcp.json` 後，啟動器也會自動偵測）：

  ```powershell
  pwsh -NoProfile -File .codelk/bin/apply-settings.ps1
  pwsh -NoProfile -File .codelk/bin/apply-settings.ps1 -RefreshRulesOnly   # 只刷規則索引
  ```

- **模型清單**（只寫 `.codelk/local/models-cache.json`，不輸出金鑰）：

  ```powershell
  pwsh -NoProfile -File .codelk/bin/sync-models.ps1
  pwsh -NoProfile -File .codelk/bin/sync-models.ps1 -SkipOllama
  ```

### 4. 接收上游更新

框架與共用資產的同步器在 framework 倉庫；由框架維護者執行：

```powershell
pwsh -NoProfile -File <framework>\scripts\sync-framework.ps1 -ProjectDir <本專案>
pwsh -NoProfile -File <framework>\scripts\sync-shared.ps1 -ProjectDir <本專案> -SharedDir <shared>
```

- 受管檔（`start-*.ps1`、`.codelk/bin/*.ps1`、`.codelk/rules/**` 等）不要手動修改；改了會在下次同步被偵測為 `Local Modified` 衝突。
- 上游更新後，`sync-shared` 會自動重建渲染；`sync-framework` 更新機制檔後可手動跑一次 `apply-settings.ps1` 或直接啟動（啟動器自動重建）。

## 目錄速覽

| 路徑 | 內容 |
|---|---|
| `start-*.ps1` | 四支隔離啟動器（framework 管理） |
| `.codelk/bin/` | `codelk-common.ps1`、`apply-settings.ps1`、`sync-models.ps1`（framework 管理） |
| `.codelk/rules/`、`roles/`、`skills/` | 治理資產（共用部分由 shared 同步） |
| `.codelk/settings/mcp.json` | MCP 定義（工具中立） |
| `.codelk/manifest.json` | 受管檔來源／版本／Hash（入庫） |
| `.codelk/local/` | 私密與狀態（不入庫）：`secrets.env`、`models-cache.json`、`render-state.json`、`.sync.lock`、`backup/` |
| `.claude/`、`.codex/`、`.gemini/` | 三工具隔離運行殼（執行期產生，不入庫） |
| `AGENTS.md`／`CLAUDE.md`／`GEMINI.md` | 代理規則入口與薄包覆 |
| `src/`、`tests/`、`scripts/`、`config/`、`assets/`、`docs/`、`plans/`、`data/`、`output/`、`reports/`、`templates/` | 業務目錄 |
| `docs/USER-GUIDE.md` | 本文件 |

## 常見問題

| 訊息／現象 | 處理 |
|---|---|
| `母版倉庫（role = template）不執行...` | 這支腳本要在專案（或派生倉庫）執行，不能在母版根目錄 |
| `專案仍有活躍會話：<tool> (pid N)` | 該工具還在執行，先關閉；已不存在的行程會被自動清除 |
| `渲染產物已變更（...），但尚有活躍會話` | 先結束既有工具會話再啟動，或手動跑 `apply-settings.ps1` |
| `渲染重建後驗校仍失敗` | 手動跑 `apply-settings.ps1` 看錯誤；多半是 `mcp.json` 或工具設定 JSON 有誤 |
| `找不到 CLI 指令：<tool>` | 把對應 CLI 加入 PATH |
| `Win32 錯誤 193（%1 不是有效的 Win32 應用程式）` | 啟動器以 `.exe`／`.cmd` 優先解析 CLI；若仍出現，確認 PATH 中的工具墊片（npm 的 `.cmd` 或 `.exe`）存在且可執行 |
| `找不到 VS Code（code 指令或 Code.exe）` | VS Code 命令面板執行「Shell Install 'code' command in PATH」 |
| `偵測到既存 VS Code 進程（PIDs: ...）` | 完全關閉 VS Code 後再跑 `start-vs-code.ps1` |
| 跑完 `start-vs-code.ps1` 出現大量 `[main …]` log 或未看到成功訊息 | 同步最新 `start-vs-code.ps1`（舊版未設 `ELECTRON_NO_ATTACH_CONSOLE=1`／含 `FreeConsole()`）；完全關閉 VS Code 後重跑 |
| `找不到 .codelk/local/secrets.env，將只使用行程環境變數。` | 複製範本並填入金鑰；若刻意用 process env 可忽略 |
| `未定義的變數 ${VAR}...保留佔位符不展開` | 在 `secrets.env` 補上 `VAR=...`，或確認該 MCP 不需要此鍵 |
| `.codelk/settings/mcp.json 無法解析` | 修正 JSON 後重跑 `apply-settings.ps1`（不會覆寫工具設定） |
| `AGENTS.md 受控區塊格式錯誤`／`.codex/config.toml 受控區塊格式錯誤` | 補回配對的 START／END 標記（`<!-- CODELK:MANAGED:START -->`…／`# CODELK:MANAGED:START`…）；不要手動編輯區塊內容 |
| `取得鎖逾時：目前由 <op>（pid N）持有` | 另一支腳本仍在執行；等它結束或確認後結束該 PID |
| `已指定 -LockHeld，但找不到 .sync.lock` | `-LockHeld` 只給父腳本用；手動執行請拿掉 |
| `母版倉庫（role = template）不執行渲染` | 同上：請在專案內執行 |
| `上游必須是 framework 倉庫`／`找不到目標 .codelk/manifest.json` | 同步器用法錯誤或目標非 seed 專案；見 framework 倉庫的 `docs/USER-GUIDE.md` |
| `secrets.env 存在 N 項金鑰衝突`／`安全掃描發現 N 處明文憑證` | 舊版遷移（`migrate-v02.ps1`）相關；見 framework 倉庫的 `docs/USER-GUIDE.md` |
