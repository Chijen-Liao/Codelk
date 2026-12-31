# Codelk Project 使用者手冊

> 對象：已經在一個業務專案內工作的人。
> 這份文件是線性流程：照著步驟做即可；需要完整參考時見 framework 倉庫的 `docs/USER-GUIDE.md`（若你手上只有本專案，先照本文件的步驟即可）。
> 本文件可能來自 `seed-project.ps1` 播種（framework 的 `templates/docs/USER-GUIDE.md.example` 複製到專案 `docs/USER-GUIDE.md`），或母版 `export-role.ps1 -Role project` 的 `docs/project/USER-GUIDE.md` hoist 而來；兩者內容相同。

## 先確認你手上的是哪一種 project 目錄

- **有 `.codelk/manifest.json`**：正常播種的業務專案，可以執行接下來所有步驟。
- **沒有 `.codelk/manifest.json`**（也通常沒有 `.claude/`、`.codex/`、`.gemini/` 與 `.codelk/local/`）：這是母版 `export-role.ps1 -Role project` 的快照，**不能同步也不能直接啟動**。請改用 framework 的 `seed-project.ps1` 建立專案（見 framework 的 `docs/USER-GUIDE.md`）。

## 步驟 1：填入金鑰

編輯 `.codelk/local/secrets.env`（該檔不入庫）。格式 `KEY=VALUE`、UTF-8 無 BOM、一行一組、
值不加引號、`#` 開頭為註解。只填你會用到的工具那一組即可：

| 工具 | 鍵 |
|---|---|
| Claude Code | `ANTHROPIC_BASE_URL`、`ANTHROPIC_AUTH_TOKEN`、`ANTHROPIC_MODEL` |
| Codex CLI | `OPENAI_BASE_URL`、`CODELK_API_KEY`（或 `OPENAI_API_KEY`）、`CODEX_MODEL`（或 `OPENAI_MODEL`） |
| Gemini CLI | `GOOGLE_GEMINI_BASE_URL`、`GEMINI_API_KEY`、`GEMINI_MODEL` |
| 其他 | `OLLAMA_BASE_URL`（只給 `sync-models`）、`ANTHROPIC_API_KEY`（備援） |

金鑰只能放在這個檔；不要寫進 `mcp.json`、腳本或任何 `.md`。所有腳本輸出只會顯示遮蔽值。

## 步驟 2：首次渲染與啟動

在專案根目錄執行 `pwsh -NoProfile -File .codelk/bin/apply-settings.ps1`，確認輸出全為 `UNCHANGED`（剛播種完）且 `Mode        : full`。之後分兩種用途：

**日常啟動**（互動式工作階段，不帶參數；或雙擊 `start-*.lnk` 捷徑，不必開 PowerShell）：

```powershell
pwsh -NoProfile -File start-claude.ps1
pwsh -NoProfile -File start-codex.ps1
pwsh -NoProfile -File start-gemini.ps1
pwsh -NoProfile -File start-vs-code.ps1
```

**一次性驗證（冒煙測試）**：送一句 prompt、等 CLI 回覆、立即結束。各 CLI 的非互動旗標不同，不能照抄：

| 工具 | 一次性驗證指令 | 說明 |
|---|---|---|
| Claude Code | `pwsh -NoProfile -File start-claude.ps1 -p "Reply with exactly OK"` | `-p` 即 `--print`（非互動） |
| Codex CLI | `pwsh -NoProfile -File start-codex.ps1 exec "Reply with exactly OK"` | 非互動是子命令 `exec`；**`-p` 在 Codex 是 `--profile`**，不是 prompt。專案尚未 `git init` 時，`start-codex.ps1` 會自動在 `exec` 後補 `--skip-git-repo-check`（Codex CLI 只把 Git 倉庫視為受信任目錄） |
| Gemini CLI | `pwsh -NoProfile -File start-gemini.ps1 -p "Reply with exactly OK"` | `-p` 即 `--prompt`（headless） |
| VS Code | 無一次性模式 | 驗收看視窗是否開啟、環境變數是否為專案隔離值 |

啟動器把 `-File` 之後的參數原樣轉發給 CLI，旗標語意以各 CLI 為準。

`start-vs-code.ps1` 預設模式要求目前沒有既存 `Code` 進程；若已開著其他 VS Code，互動式環境會詢問
`要改用隔離實例（-IsolatedProfile）開啟嗎？[Y/n]`，答 `Y` 即改以 `--user-data-dir` 開獨立實例
（設定檔放在 `.codelk/local/vscode-user-data`）。也可直接指定
`pwsh -NoProfile -File start-vs-code.ps1 -IsolatedProfile`（或 `-UserDataDir <dir>` 自訂目錄），
或雙擊 `start-vs-code-isolated.lnk`。

**預期**：`apply-settings.ps1` 印出 `AGENTS.md`、三工具 `MCP`、`SKILL stubs`、`AGENTS/CMDS`、`MODELS`、`rulesIndex`、`render` 行與
`Mode        : full`；一次性驗證指令回覆 `OK` 且退出碼 0。結束後 `.codelk/local/render-state.json` 的
`activeSessions` 應為 `[]`。

啟動器每次都會先驗校渲染產物（過期且無活躍會話時自動重建）、載入 `secrets.env`、設定隔離環境變數；
`-File` 之後的參數會原樣轉發給 CLI。

> **Codex CLI 的受信任目錄**：Codex CLI 只把 Git 倉庫視為受信任目錄（`config.toml` 的 `[projects."<根>"]` 無法取代）。專案尚未 `git init` 時，直接打 `codex` 會報 `Not inside a trusted directory and --skip-git-repo-check was not specified.`；請在專案根目錄 `git init`，或改用 `start-codex.ps1 exec "..."`（啟動器在非 Git 倉庫會自動補 `--skip-git-repo-check`）。

## 步驟 3：改規則或 MCP 後重建渲染

- **規則**：放 `.codelk/rules/*.md`（**根層級**，不遞迴）。渲染後 `AGENTS.md` 的
  `<!-- CODELK:MANAGED:START -->` 區塊會列出這些規則；Claude Code／Codex／Gemini CLI 經
  `CLAUDE.md`／`AGENTS.md`／`GEMINI.md` 讀取。
- **MCP**：編輯 `.codelk/settings/mcp.json`（`mcpServers` 物件；空物件 `{ "mcpServers": {} }` 或缺少 `mcpServers` 鍵都表示無 MCP）。渲染後寫入：
  - `.claude/.claude.json` 頂層 `mcpServers`
  - `.gemini/settings.json` 頂層 `mcpServers`
  - `.codex/config.toml` 的 `# CODELK:MANAGED:START/END` 區塊（`${VAR}` 轉為 `env_vars = ["VAR"]`；
    字面值才寫入 `.env` 表）
  - `.codex/config.toml` 的 Codex gateway 設定（來自 `secrets.env`）：頂層 `# CODELK:MANAGED:TOP:START/END` 區塊的 `model`／`model_provider = "codelk"`，以及 `# CODELK:MANAGED:START/END` 區塊內的 `[model_providers.codelk]`（`base_url`、`env_key = "CODELK_API_KEY"`、`wire_api = "responses"`）與 `[projects."<專案根>"]`（`trust_level = "trusted"`）。這讓 **VS Code 整合終端直接打 `codex`**（沒有 `start-codex.ps1` 的 `-c` 引導參數）也能走 gateway、不要求登入；改 `secrets.env` 的 `CODEX_MODEL`／`OPENAI_BASE_URL` 後重跑 `apply-settings.ps1` 即可。
  - `${VAR}` 佔位符原樣保留，缺值只印黃色警告、不中止、不寫明文。
  - 剛播種的範本 `mcp.json` 是 `{ "mcpServers": {} }`（無 MCP）；需要時再把 Server 定義加進去：`mcpServers` 下每個具名 server 需有 `command` 或 `url`（例如 `{ "command": "npx", "args": ["-y", "<套件>"], "env": { "API_KEY": "${EXAMPLE_API_KEY}" } }` 或 `{ "url": "https://..." }`）；只有值「整串」為 `${VAR}` 的 `env` 項會轉成 Codex 的 `env_vars`。
- **技能**：把技能放在 `.codelk/skills/<name>/SKILL.md`（唯一真實來源，附帶檔案也放同一目錄）。渲染時會在 `.claude/skills/<name>/SKILL.md`、`.codex/skills/<name>/SKILL.md`、`.gemini/skills/<name>/SKILL.md` 產生**指標 stub**：只帶 `name`／`description` frontmatter 與「執行前先讀 `.codelk/skills/<name>/SKILL.md`」指示，讓 Claude Code／Codex／Gemini 都能列出技能；正文與附帶檔案不複製，由代理按需讀取（需要 Read 權限）。工具目錄中非 Codelk 產生的同名 `SKILL.md` 會保留並警告；不要手改 stub（會被驗校為 `skill stub changed` 並由 `apply-settings.ps1` 重建）。
- **代理與指令**：`.codelk/agents/<name>.md`（frontmatter：`name`、`description`，選用 `tools` 等與正文）渲染為 `.claude/agents/<name>.md`、`.gemini/agents/<name>.md` 與 `.codex/agents/<name>.toml`（Codex 的 `name`／`description`／`developer_instructions`）；`.codelk/commands/<name>.md`（frontmatter `description`，正文用 `$ARGUMENTS`）渲染為 `.claude/commands/<name>.md` 與 `.gemini/commands/<name>.toml`（`$ARGUMENTS` 轉為 `{{args}}`）。子目錄以 `:` 命名空間（`git/commit.md` → `git:commit`）。輸出多一行 `AGENTS/CMDS`；工具目錄中非 Codelk 產生的同名檔不覆寫只警告；來源檔刪除後含 `CODELK:AGENT:auto`／`CODELK:COMMAND:auto` 標記的投影會自動移除。Codex CLI 0.178 沒有專案自訂指令檔，所以 commands 不投影到 `.codex/`。

- **模型選單（`/model`）**：`apply-settings.ps1` 依優先序 `models.override.json` 的 `lists.<tool>`（手寫）→ `models-cache.json`（`auto=true` 時過濾家族）→ `models.<tool>` → `secrets.env` 的預設模型，寫入：
  - `.claude/settings.json` → `modelPicker`（`replaceBuiltInOptions`、`options`）
  - `.gemini/settings.json` → `experimental.dynamicModelConfiguration = true` + `modelConfigs.modelDefinitions`
  - `.codex/models.codelk.json`（過濾後 catalog）+ `.codex/config.toml` 頂層 `model_catalog_json = "models.codelk.json"`
  - 要固定 `/model` 清單就在 `.codelk/settings/models.override.json` 填 `lists`（`"id"` 或 `"id=Label"`）；想自動向端點抓清單先跑 `sync-models.ps1`，再跑 `apply-settings.ps1`。哪裡都沒設定時退回 `secrets.env` 的預設模型（只顯示一個選項）。

```powershell
pwsh -NoProfile -File .codelk/bin/apply-settings.ps1
pwsh -NoProfile -File .codelk/bin/apply-settings.ps1 -RefreshRulesOnly   # 只刷 AGENTS.md 索引
```

## 步驟 4：同步模型清單

只寫 `.codelk/local/models-cache.json`，不輸出金鑰；再跑 `apply-settings.ps1` 才會把清單套進三個 CLI 的 `/model` 選單（`MODELS` 行會顯示各工具數量／來源）：

```powershell
pwsh -NoProfile -File .codelk/bin/sync-models.ps1
pwsh -NoProfile -File .codelk/bin/sync-models.ps1 -SkipOllama
pwsh -NoProfile -File .codelk/bin/apply-settings.ps1
```

## 步驟 5：接收上游更新

同步器在 framework 倉庫，由框架維護者執行：

```powershell
pwsh -NoProfile -File <framework>\scripts\sync-framework.ps1 -ProjectDir <本專案>
pwsh -NoProfile -File <framework>\scripts\sync-shared.ps1 -ProjectDir <本專案> -SharedDir <shared>
```

- **shared 是怎麼被「使用」的**：shared 是母版 `.codelk/` 共用資產的派發產物（不是可執行專案、不獨立版控），`sync-shared` 把它的受管資產（`.codelk/rules/**`、`.codelk/roles/**`、`.codelk/skills/**`、`.codelk/agents/**`、`.codelk/commands/**`、`.codelk/settings/mcp.json`）**複製**進本專案的 `.codelk/`，並在 `.codelk/manifest.json` 的 `shared` 區塊記下來源名稱／版本／Hash。之後專案自給自足，shared 目錄移走或離線都不影響啟動。專案若有可共享的技能或規則，由母版維護者手動移植回母版、重新派生 shared 後再同步。
- **第一次同步**＝接上 shared（即使內容相同、`Written : 0` 也會 `SYNCED` 並填上 manifest）；**之後 shared 更新**＝由 framework 端再跑一次同一條命令（有變更 `SYNCED` 並自動重建 `AGENTS.md` 與三工具設定；沒變 `UP-TO-DATE`）。若是新播種的專案，也可以在播種時直接加 `-SharedDir <shared>` 一步接上（等同播種後立即跑一次 `sync-shared`）。
- 受管檔（`start-*.ps1`、`.codelk/bin/*.ps1`、`.codelk/rules/**` 等）不要手動修改；改了會在下次同步被偵測為 `Local Modified` 衝突，需 `-Force <relPath>` 才能採用上游版。
- 專案自有檔（`.codelk/rules/domain-rules.md`、`project-rules.md`、`src/` 等）不在 shared 受管清單，同步不會覆蓋或刪除。
- `sync-shared` 成功後會自動重建渲染；`sync-framework` 更新機制檔後可手動跑一次 `apply-settings.ps1` 或直接啟動（啟動器自動重建）。
- `seed-project` 會把模板建立的共享檔（`.codelk/settings/mcp.json`、`.codelk/rules/file-naming.md`、`.codelk/rules/git-tag-policy.md`、`.codelk/rules/powershell-standards.md`）記入 `.codelk/manifest.json` 的 `shared.hashes`，所以第一次 `sync-shared` 不會誤報 `Untracked Collision`；若內容與 shared 不同，會以 `Local Modified` 或 normal 更新處理。

## 步驟 6：日常目錄與命名

| 路徑 | 內容 |
|---|---|
| `start-*.ps1` | 四支隔離啟動器（framework 管理） |
| `start-*.lnk` | 五支啟動器捷徑（本機產物、不入庫；由 `.codelk/bin/new-launcher-shortcuts.ps1` 生成／重建） |
| `.codelk/bin/` | `codelk-common.ps1`、`apply-settings.ps1`、`sync-models.ps1`、`new-launcher-shortcuts.ps1`（framework 管理） |
| `.codelk/rules/`、`roles/`、`skills/` | 治理資產（`rules/` 為每次任務必讀的強制規範，例如 `file-naming.md`、`git-tag-policy.md`、`powershell-standards.md`；`skills/<name>/SKILL.md` 為技能唯一真實來源；共用部分由 shared 同步） |
| `.codelk/scripts/` | 代理用腳本（`lint-ps.ps1`；新播種專案已內建） |
| `.codelk/docs/` | 給代理按需查閱的長文契約（小寫 kebab-case） |
| `.codelk/settings/mcp.json` | MCP 定義（工具中立） |
| `.codelk/manifest.json` | 受管檔來源／版本／Hash（入庫） |
| `.codelk/local/` | 私密與狀態（不入庫）：`secrets.env`、`models-cache.json`、`render-state.json`、`.sync.lock`、`backup/`、`vscode-user-data/`（`-IsolatedProfile` 的獨立 VS Code 設定檔） |
| `.claude/`、`.codex/`、`.gemini/` | 三工具隔離運行殼（執行期產生，不入庫；`.claude/skills`、`.codex/skills`、`.gemini/skills` 的 `SKILL.md` 為渲染器產生的指標 stub） |
| `AGENTS.md`／`CLAUDE.md`／`GEMINI.md` | 代理規則入口與薄包覆 |
| `src/`、`tests/`、`scripts/`、`config/`、`assets/`、`docs/`、`plans/`、`data/`、`output/`、`reports/`、`templates/` | 業務目錄 |
| `docs/USER-GUIDE.md` | 本文件 |

命名約定：給人的入口文件用全大寫（`docs/USER-GUIDE.md`、`README.md`）；給代理的治理文件用全小寫 kebab-case（`.codelk/rules/*.md`、`.codelk/docs/*.md`）。工具強制命名的 `AGENTS.md`、`CLAUDE.md`、`GEMINI.md`、`SKILL.md` 維持全大寫。

## 常見問題

| 訊息／現象 | 處理 |
|---|---|
| `母版倉庫（role = template）不執行...` | 這支腳本要在專案（或派生倉庫）執行，不能在母版根目錄 |
| 沒有 `.codelk/manifest.json`、`apply-settings` 或啟動器失敗 | 你手上可能是 `-Role project` 的快照；改用 framework 的 `seed-project.ps1` |
| `專案仍有活躍會話：<tool> (pid N)` | 該工具還在執行，先關閉；已不存在的行程會被自動清除 |
| `渲染產物已變更（...），但尚有活躍會話` | 先結束既有工具會話再啟動，或手動跑 `apply-settings.ps1` |
| `渲染重建後驗校仍失敗` | 手動跑 `apply-settings.ps1` 看錯誤；多半是 `mcp.json` 或工具設定 JSON 有誤 |
| `skill stub changed`／`skill stub missing` | `.claude/skills`、`.codex/skills`、`.gemini/skills` 的指標 stub 被改或刪；重跑 `apply-settings.ps1`（或直接啟動器）重建，不要手改 stub |
| `agent projection changed`／`command projection changed`（或 `missing`） | `.claude/agents`、`.gemini/agents`、`.codex/agents`、`.claude/commands`、`.gemini/commands` 的投影檔被改或刪；重跑 `apply-settings.ps1` 重建，不要手改投影檔（修改 `.codelk/agents`／`.codelk/commands` 來源檔） |
| Codex CLI 報 `host executable was not found`（`codex-code-mode-host.exe`）／`codex-windows-sandbox-setup.exe ... program not found` | `codex.exe` 缺少同包附屬執行檔（常見於只複製單一 `codex.exe`）；改用 npm `@openai/codex` 完整目錄，或把同包 `codex-code-mode-host.exe`、`codex-windows-sandbox-setup.exe` 複製到 `codex.exe` 旁 |
| Codex CLI 報 `CreateProcessWithLogonW failed: 1385` | 全域 `[windows] sandbox = "elevated"` 被 Windows 帳號政策擋下；在 `.codex/config.toml` 或 `-c` 改 `windows.sandbox="unelevated"` |
| `找不到 CLI 指令：<tool>` | 把對應 CLI 加入 PATH |
| `Win32 錯誤 193（%1 不是有效的 Win32 應用程式）` | 啟動器以 `.exe`／`.cmd` 優先解析 CLI；若仍出現，確認 PATH 中的工具墊片（npm 的 `.cmd` 或 `.exe`）存在且可執行 |
| `Not inside a trusted directory and --skip-git-repo-check was not specified.`（Codex CLI） | 專案尚未 `git init`；Codex CLI 只把 Git 倉庫視為受信任目錄，`config.toml` 的 `[projects."<根>"]` 無法取代。在專案根目錄 `git init`，或改用 `start-codex.ps1 exec "..."`（會自動補 `--skip-git-repo-check`） |
| `找不到 VS Code（code 指令或 Code.exe）` | VS Code 命令面板執行「Shell Install 'code' command in PATH」 |
| `偵測到既存 VS Code 進程（PIDs: ...）` | 答 `Y` 改用隔離實例；或完全關閉 VS Code 後再跑 `start-vs-code.ps1`；或改用 `start-vs-code.ps1 -IsolatedProfile`（或 `-UserDataDir <dir>`）開啟獨立實例 |
| `要改用隔離實例（-IsolatedProfile）開啟嗎？[Y/n]` | 答 `Y`／Enter 以隔離實例開啟；答 `n` 拒絕（exit 1）；非互動環境不會出現此提示（自動拒絕） |
| `本專案已有活躍 VS Code 會話（PIDs: ...）` | 本專案先前由啟動器開啟的視窗仍在執行；先關閉該視窗再重跑 |
| `指定的 user-data-dir 已被其他 VS Code 實例使用（<dir>）` | 該目錄已被其他 `Code.exe` 主進程占用；關閉該實例或改用 `-UserDataDir` 指定不同目錄 |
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
