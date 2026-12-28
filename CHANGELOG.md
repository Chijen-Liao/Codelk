# Changelog

本專案採用 [Keep a Changelog](https://keepachangelog.com/) 風格，版本號採語意化版本。
變更紀錄依時間倒序排列，最新變更置頂。

## [Unreleased]

### Added
- **啟動器捷徑生成器 `.codelk/bin/new-launcher-shortcuts.ps1`**：在專案根目錄生成五支 Windows 捷徑（`start-claude.lnk`、`start-codex.lnk`、`start-gemini.lnk`、`start-vs-code.lnk`、`start-vs-code-isolated.lnk`），雙擊即可啟動，不必手動開 PowerShell；優先以 `wt.exe -w 0 new-tab` 開新分頁（`|| pause` 讓失敗訊息留在分頁），找不到 `wt.exe` 時退回 PowerShell 主控台視窗；冪等覆寫（`-Force` 安靜覆寫、`-Quiet` 不輸出）；只接受 `role = project` 的專案根。`seed-project.ps1` 播種時預設呼叫（`-NoShortcuts` 可略過，輸出 `Shortcuts  : 5 file(s)`／`skipped`）；專案 `.gitignore` 範本與母版 `.gitignore` 新增 `*.lnk`（本機產物、不入庫）；`.codelk/bin/` 受管檔數 7 → 8。`docs/MANUAL.md`、`docs/GETTING-STARTED.md`、`docs/project/USER-GUIDE.md` 與 `templates/framework/docs/USER-GUIDE.md.example`、`docs/framework/USER-GUIDE.md`、`docs/MAINTAINING.md`、`STRUCTURE.md`、`ARCHITECTURE.md` 同步更新。
- **`start-vs-code.ps1` 既有 VS Code 進程的互動詢問**：預設模式偵測到既存 `Code` 進程且本專案沒有活躍 `vs-code` 會話時，互動式主控台會詢問 `要改用隔離實例（-IsolatedProfile）開啟嗎？[Y/n]`；答 `Y`／Enter 改用隔離實例啟動（與其他 VS Code 並存），答 `n` 照舊拒絕。非互動環境（stdin 被重導）或指定 `-NoPrompt` 時不詢問、直接拒絕。`templates/framework/start-vs-code.ps1.example` 同步；`docs/MANUAL.md`、`docs/GETTING-STARTED.md`、`docs/project/USER-GUIDE.md`、`templates/framework/docs/USER-GUIDE.md.example` 同步更新。
- **`start-vs-code.ps1` 隔離實例模式（`-IsolatedProfile`／`-UserDataDir`）**：以 `--user-data-dir` 啟動獨立 VS Code 主進程，可與其他 VS Code（共用 `%APPDATA%\Code` 的日常實例、其他專案的實例）同時開，環境變數與隔離設定只屬於該實例。`-IsolatedProfile` 固定使用 `.codelk/local/vscode-user-data`；`-UserDataDir <dir>` 自訂目錄（相對路徑以專案根為基準）；兩者不可同時指定。此模式跳過全域 `Code` 進程檢查，改為只擋本專案存活的 `vs-code` 會話與同一 `user-data-dir` 被其他 `Code.exe` 主進程占用（掃描 `Win32_Process` CommandLine，查詢失敗保守拒絕）。預設模式行為不變（任何既存 `Code` 進程即拒絕，錯誤訊息加上改用隔離實例的提示）。`templates/framework/start-vs-code.ps1.example` 同步；`docs/MANUAL.md`、`docs/GETTING-STARTED.md`、`docs/project/USER-GUIDE.md`、`templates/framework/docs/USER-GUIDE.md.example`、`docs/MAINTAINING.md`、`ARCHITECTURE.md` 同步更新。
- **起手路徑 `docs/GETTING-STARTED.md`**：給第一次從 GitHub 取得母版的人，線性走完「派生 framework（可選 shared）→ `seed-project.ps1` 播種 → 填金鑰 → 渲染並啟動 → 收尾」；含預期輸出、驗收與常見卡點，並附「派生 project vs 播種」對照表。`README.md` 新增「你是誰？」分流表。
- **檔案命名與讀者區隔規範**：新增 `.codelk/rules/file-naming.md`（並以 `templates/framework/.codelk/rules/file-naming.md.example` 隨 `seed-project` 帶入專案；`AGENTS.md` 與 `AGENTS.md.example` 規則索引引用）。入口文件全大寫＝人讀（`README.md`、`GETTING-STARTED.md`、`MANUAL.md`、`DERIVATION.md`、`USER-GUIDE.md`）；全小寫 kebab-case＝代理讀（`.codelk/rules/*.md`、`.codelk/docs/*.md`）；`AGENTS.md`／`CLAUDE.md`／`GEMINI.md`／`SKILL.md` 為工具例外。
- **Git Tag 規範 `.codelk/rules/git-tag-policy.md`**（並以 `templates/framework/.codelk/rules/git-tag-policy.md.example` 帶入新專案；`AGENTS.md`／`AGENTS.md.example` 規則索引引用）：只在發佈版本時打 annotated tag（`vX.Y.Z` 與 `VERSION`、`CHANGELOG` 三處一致）；日常變更只留 `[Unreleased]`、不打 tag；禁止移動／刪除已推送 tag。
- **專案內建使用者手冊範本**：`templates/framework/docs/USER-GUIDE.md.example`，`seed-project.ps1` 播種時落為專案 `docs/USER-GUIDE.md`。
- **母版維護者手冊 `docs/MAINTAINING.md`**：母版不是執行環境的說明、檔案歸屬對照、重複檔清單、修改 → lint → 派生／播種暫存驗證 → 發版 → 推送下游的循環、常見疏失與已知缺口；`README.md` 的「你是誰？」與 `docs/MANUAL.md` 開頭連到它。

### Changed
- **文件釐清「日常啟動」與「一次性驗證」的分別**（`docs/GETTING-STARTED.md` 步驟 6、`docs/project/USER-GUIDE.md`、`templates/framework/docs/USER-GUIDE.md.example` 同步、`docs/MANUAL.md` 步驟 4 與第 6 節參數轉發說明）：原本把 `start-claude.ps1 -p "Reply with exactly OK"` 放在「首次渲染與啟動」並只寫「其他工具同理」，容易讓人以為 `-p` 可直接套用到所有啟動器。現在拆成「日常啟動」（不帶參數的互動式工作階段）與「一次性驗證（冒煙測試）」兩組指令，並列各 CLI 的非互動旗標差異：Claude `-p`=`--print`、Gemini `-p`=`--prompt`、Codex 是子命令 `exec`（`-p` 在 Codex 是 `--profile`，當 prompt 傳會報 `invalid --profile value`）、VS Code 無一次性模式。啟動器一律把 `-File` 之後的參數原樣轉發，旗標語意以各 CLI 為準。
- **母版人讀文件改名**：`docs/manual.md` → `docs/MANUAL.md`、`docs/derivation.md` → `docs/DERIVATION.md`，全部現行引用同步更新（歷史 CHANGELOG 條目保留原檔名）。
- **`docs/MANUAL.md` 快速開始主線**：改為派生 framework（必要）與 shared（可選）→ `seed-project.ps1` 播種，不再要求派生 project；新增「`-Role project` 的定位」與「派生 project vs 播種」對照表，更正 project profile 內容描述（不含 `.claude/.codex/.gemini` 初始殼、`.codelk/manifest.json`、`.codelk/local/`）；疑難排解補首次 `sync-shared` 的 `Untracked Collision` 與誤用 `-Role project` 兩列。
- **`docs/framework/USER-GUIDE.md`、`docs/project/USER-GUIDE.md`**：改寫為線性步驟（指令—預期輸出—驗收），補第一次 `sync-shared` 的 `-Force .codelk/settings/mcp.json` 說明與「確認手上是正常播種專案」的前置檢查。
- **`templates/framework/.codelk/settings/mcp.json.example`**：改為 `{ "mcpServers": {} }`，避免新播種專案首次渲染出現 `${EXAMPLE_API_KEY}` 缺值警告。
- **`templates/framework/.codelk/local/secrets.env.example`**：補齊全部鍵名（`CODEX_MODEL`、`OPENAI_MODEL`、`OPENAI_API_KEY`、`GOOGLE_GEMINI_BASE_URL`、`GEMINI_MODEL`、`OLLAMA_BASE_URL`、`ANTHROPIC_API_KEY`），註解改為整行避免被當成值的一部分。
- **`docs/MANUAL.md` 第 7 節依 `apply-settings.ps1` 實際行為逐項校對**：補上 JSON 工具的 `type` 欄位、Codex 不寫 `headers`、`env_vars` 只認整串 `${VAR}`、警告於結果行之後以黃字印出、MCP 行實際欄寬（22）與 `CREATED` 狀態、`rulesIndex`／`render` 狀態為整份 state 變更聯集、空 `mcpServers` 的寫法；空 `mcp.json` 的描述在 project 手冊與範本同步更正。
- **`docs/project/USER-GUIDE.md` 與 `templates/framework/docs/USER-GUIDE.md.example` 對齊**：兩份內容一致（含 MCP server 欄位格式說明）；`docs/MAINTAINING.md` 記為重複檔，改動時一起改。
- **`templates/framework/AGENTS.md.example` 規則條件化**：新播種專案若尚無 `.codelk/rules/powershell-standards.md` 或 `.codelk/scripts/lint-ps.ps1`（需 `sync-shared` 或額外帶入才有），不再指向不存在的檔。
- **規則與長文契約分流**：`file-naming.md`、`git-tag-policy.md` 移至 `.codelk/rules/`（每次任務由 `apply-settings` 自動索引）；`.codelk/docs/` 保留給按需查閱的長文契約。
- **framework profile 補齊代理規則入口**：`role.json` 的 framework owns 新增 `.codelk/rules/**`、`AGENTS.md`、`CLAUDE.md`、`GEMINI.md`；framework 派生倉庫現在也有規則索引。
- **seed 不再與 shared 衝突**：`seed-project.ps1` 將模板建立的共享檔（`.codelk/settings/mcp.json`、`.codelk/rules/file-naming.md`、`.codelk/rules/git-tag-policy.md`、`.codelk/rules/powershell-standards.md`）記入 `manifest.shared.hashes`；`sync-shared.ps1`／`sync-framework.ps1` 的 `Untracked Collision` 改為僅在本地未追蹤同名檔「內容不同」時才報（相同則直接 adopt）。
- **模板補齊共用規則與 lint**：`templates/framework/.codelk/rules/` 新增 `powershell-standards.md.example`；`templates/framework/.codelk/scripts/lint-ps.ps1.example` 讓新播種專案內建 `.codelk/scripts/lint-ps.ps1`（可直接執行）；`docs/MANUAL.md`、`docs/framework/USER-GUIDE.md`、`docs/project/USER-GUIDE.md`、`docs/GETTING-STARTED.md`、`docs/MAINTAINING.md`、`STRUCTURE.md` 的模板清單與範例計數同步更新。
- **`powershell-standards.md` 新增 lint fallback**：沒有 `.codelk/scripts/lint-ps.ps1` 的倉庫（framework 派生倉庫、舊版播種專案）改用母版同名腳本加 `-Root <倉庫根>`；模板 `.example` 同步。

### Fixed
- **工具設定 JSON 含僅大小寫不同的重複鍵時渲染失敗**：Claude Code 執行後會往 `.claude/.claude.json` 的 `projects` 寫入 `"E:/MyProject"` 與 `"e:/MyProject"` 兩個僅大小寫不同的鍵；PowerShell 5.1 與 7 的內建 `ConvertFrom-Json` 都會以「包含具有不同大小寫的鍵／重複的鍵」例外中止，導致 `apply-settings.ps1` 拒絕覆寫（`ERROR: .claude/.claude.json 無法解析為 JSON`）且 `Test-RenderFresh` 報 `output unparseable: .claude/.claude.json`，啟動器（含 `.lnk` 捷徑）每次重試都失敗。`codelk-common.ps1` 新增自製容錯 JSON 解析器 `ConvertFrom-CodelkJson`（PS 5.1+ 相容、回傳大小寫敏感 `OrderedDictionary`、保留所有重複鍵）與 `Get-MapEntries`（同時支援 `PSCustomObject` 與 `IDictionary`），`apply-settings.ps1` 與 `Test-RenderFresh` 改用之並在重寫時原樣保留重複鍵；`rendererVersion` 升為 1.1.1（四支啟動器與 `templates/framework/start-*.ps1.example` 同步）。
- **`(throw ...)` 在 PowerShell 被當成命令名稱**：`codelk-common.ps1` 兩處（取得鎖逾時、`Invoke-ApplySettings` 重建失敗）把 `throw` 包在括號內，執行期報 `術語 'throw' 不會被識別為 Cmdlet...`，使原本的錯誤訊息被覆蓋。改寫為單獨的 `throw` 語句；`lint-ps.ps1` 新增 `SYN-003` 檢查（括號內的 `throw` 會被解析成 `CommandAst`），模板 `.example` 同步。
- **`docs/MANUAL.md`**：MCP 渲染小節補 `ConvertFrom-CodelkJson` 容錯說明與疑難排解列更新；`rendererVersion` 記為 1.1.1。
- **VS Code 整合終端內的 Codex 要求登入（缺 gateway 設定）**：`start-vs-code.ps1` 只注入環境變數，Codex 的 provider／model／trust 設定原本只由 `start-codex.ps1` 以 `-c` 引導參數傳入，因此 VS Code 整合終端直接打 `codex` 時讀到的 `.codex/config.toml` 只有 MCP 受控區塊，會退回預設 provider 並要求登入。`apply-settings.ps1` 的 `.codex/config.toml` 渲染改為依 `secrets.env` 一併寫入 gateway 設定：頂層 `# CODELK:MANAGED:TOP:START/END` 區塊的 `model`（`CODEX_MODEL`／`OPENAI_MODEL`）與 `model_provider = "codelk"`，以及 `# CODELK:MANAGED:START/END` 區塊內的 `[model_providers.codelk]`（`base_url`、`env_key = "CODELK_API_KEY"`、`wire_api = "responses"`）與 `[projects."<專案根>"]`（`trust_level = "trusted"`）。`render-state.json` 的 `inputs` 新增 `.codelk/local/secrets.env`（存在時），`inputHash` 同時涵蓋 `mcp.json` 與 `secrets.env`；`Test-RenderFresh` 驗校 Codex 受控區塊（含頂層區塊）並對 `inputHash` 變動報 `render input changed (mcp.json / secrets.env)`。`codelk-common.ps1` 新增 `Get-CodexGatewayConfig`、`Read-SecretsEnv -Quiet`；`rendererVersion` 升為 1.1.2（四支啟動器與 `templates/framework/start-*.ps1.example` 同步）；`docs/MANUAL.md`、`docs/project/USER-GUIDE.md` 與 `templates/framework/docs/USER-GUIDE.md.example` 同步說明。
- **`seed-project.ps1 -Force`／`export-role.ps1 -Force` 清空目標目錄遇唯讀檔失敗**：Codex CLI 會在專案 `.codex/.tmp/plugins` 留下唯讀的 git pack 檔（`pack-*.idx`／`.pack`／`.rev`，屬性含 `ReadOnly`）；.NET 的 `Directory.Delete($path, $true)` 遇到唯讀檔會直接拋 `Access to the path ... is denied`，導致 `seed-project.ps1 -TargetDir E:\MyProject -Force` 刪到一半中止、目標目錄殘留部分檔案。兩支腳本新增 `Remove-DirectoryTree`：刪除前先遞迴清除 ReadOnly 屬性，並在仍被程式占用時以清楚的訊息中止（提示先關閉 VS Code／Codex／終端機）。`docs/GETTING-STARTED.md`、`docs/MANUAL.md`、`docs/framework/USER-GUIDE.md` 同步說明。

## [0.1.0] - 2026-12-25

首個正式版本：Codelk 母版（template）完整體系 — 依 `role.json` 派生 `framework`／`shared`／`project` 三庫，並提供專案隔離啟動、設定渲染、雙通道同步、遷移與全域設定工具。

### Added
- **母版派生引擎 `scripts/export-role.ps1`**：依 `role.json` 的 profile 派生 `framework`／`shared`／`project` 至 `dist/<role>/`（可用 `-OutDir`）；母版防護（`role == template` 以外拒絕）、excludes 優先於 owns、目錄級規則含 `.gitkeep`、hoist（`templates/<role>/**`、`docs/<role>/**`）、`rootMaps` 落根並併入派生 `owns`、身分坍縮（移除 `profiles`／`rootMaps`）、非空目標覆蓋保護（`-Force`）、派生後 Self-Audit；不執行 `git init`。
- **專案初始化器 `scripts/seed-project.ps1`**：驗證上游 `role = framework` 並讀取 `VERSION`；非空目標需 `-Force`；建立業務專案目錄骨架與 `.gitkeep`；鏡像 framework `templates/`（剝除 `.example`）；複製實體機制檔 `start-*.ps1` 與 `.codelk/bin/*.ps1`；生成 `role.json`（`"role": "project"`）與 `.codelk/manifest.json`（`codelk-manifest.v1`）；取鎖後以 `-LockHeld` 呼叫 `apply-settings.ps1` 完成首次渲染。
- **雙通道同步器**：
  - `scripts/sync-framework.ps1`（通道 1，framework → project／shared）：取目標 `.sync.lock` 並檢查存活 `activeSessions`；無變更短路（`UP-TO-DATE`）；全量衝突預檢（`Local Modified`／`Untracked Collision`／`Local Deleted`／`Upstream Removed + Local Modified`），未以 `-Force <relPath>`／`-ForceAll` 覆寫即中止且磁碟不動；備份至 `.codelk/local/backup/<txId>/`（保留 5 次）；逐檔 `.codelk.tmp` 驗雜湊後原子替換並原子更新 manifest。
  - `scripts/sync-shared.ps1`（通道 2，shared → project）：受管範圍 `.codelk/rules/**`、`.codelk/roles/**`、`.codelk/skills/**`、`.codelk/settings/mcp.json`（排除 `.gitkeep`）；只比對「上游清單 ∪ `manifest.shared.hashes`」，不掃描專案自有檔；同步成功後以 `-LockHeld` 呼叫 `apply-settings.ps1` 刷新渲染。
- **0.2.0 遷移器 `scripts/migrate-v02.ps1`**：`.codelk/local/migration-state.json` 三階段冪等狀態機（`backed_up` → `pending_merge` → `verified`）；備份舊框架檔至 `.codelk/local/legacy-backup/`、抽離金鑰寫入 `secrets.env`（同鍵不同值寫遮蔽的 `secrets.env.conflict.tmp` 並停 `pending_merge`）、安裝新骨架並首次渲染、明文機密掃描（Git Index／Working Tree／未追蹤檔，排除 `.codelk/local/`）、原子提交 `manifest.json`、移除 `framework.json`；支援中斷續跑。
- **可選全域設定寫入器 `scripts/optional/install-global.ps1`**：由 `secrets.env`（可用 `-SecretsPath` 覆寫）把模型閘道設定合併寫入 `-TargetHome`（預設 `$env:USERPROFILE`）的 `.claude/settings.json`、`.codex/config.toml`、`.gemini/settings.json`、`.gemini/.env`，並設定 User 環境變數 `CODELK_API_KEY`（`-SkipEnvVar` 可略過）；變更前備份至 `%USERPROFILE%\.codelk-global\backup\` 並以 `manifest.json`（`codelk-global.v1`）追蹤；冪等重跑（`UNCHANGED`）；支援 `-Preview`、`-Uninstall`（安裝後被修改者預設 `SKIP`，`-Force` 強制還原）；輸出只顯示鍵名與遮蔽值，不輸出完整金鑰；單檔自包含。
- **共用函式庫 `.codelk/bin/codelk-common.ps1`**：集中 `.sync.lock` 取放（陳舊回收、200ms×2s 輪詢）、`render-state.json` 讀寫、SHA-256／Canonical JSON、原子寫入、`activeSessions` 核對、受控區塊驗校（`Test-RenderFresh`）、`Invoke-ApplySettings`、`Read-SecretsEnv`、`Get-CodexBootstrapArgs`、`Add/Remove-ActiveSession` 等函式；`apply-settings.ps1` 與四支 `start-*.ps1` 均以 dot-source 引入。
- **設定渲染器 `.codelk/bin/apply-settings.ps1`**：`.sync.lock` 互斥鎖（`-LockHeld` 重入）、存活會話檢查、`AGENTS.md` 受控區塊規則索引（掃描 `.codelk/rules/*.md` 根層級、`-RefreshRulesOnly`）、母版防護；MCP 合併渲染至 `.claude/.claude.json`（頂層 `mcpServers`）、`.gemini/settings.json`（頂層 `mcpServers`）與 `.codex/config.toml` 受控區塊（`# CODELK:MANAGED:START/END`，`${VAR}` 轉為 `env_vars = [...]`；`mcp.json = {}` 時仍建立含 `"mcpServers": {}` 的設定檔）；`${VAR}` 佔位符原樣保留不展開，缺值僅黃色警告；`render-state.json` 記錄 `rulesIndex` 與 `render`（`rendererVersion` 1.1.0、`inputs`、`outputs`、`managed` 受控內容雜湊），受控內容未變即 `UNCHANGED`。
- **模型清單更新器 `.codelk/bin/sync-models.ps1`**：查詢 Anthropic／Relay、OpenAI／Relay 與本機 Ollama 端點，只寫入 `.codelk/local/models-cache.json`（`codelk-models-cache.v1`，UTF-8 無 BOM + LF、原子寫入）；`-LockHeld`、`-TimeoutSec`、`-OllamaTimeoutSec`、`-SkipOllama`；無設定／無金鑰靜默略過，全部端點不可用時保留舊快取，退出碼 0，不輸出金鑰。
- **四支隔離啟動器** `start-claude.ps1`、`start-codex.ps1`、`start-gemini.ps1`、`start-vs-code.ps1`（與 `templates/framework/start-*.ps1.example` 同步）：取鎖 → 清陳舊會話 → 驗校渲染產物（不符且無活躍會話時自動重建，有活躍會話即中止）→ 載入 `secrets.env`（覆蓋 process env）並設定隔離變數 → 啟動並登錄實際 PID／StartTime 至 `activeSessions` → 結束後清除自己的記錄。
  - Claude Code：`CLAUDE_CONFIG_DIR=<專案>/.claude`。
  - Codex CLI：`CODEX_HOME=<專案>/.codex`；`--no-daemon` 加上由 `secrets.env` 產生的非機密 `-c` 引導參數（`model`、`model_provider="codelk"`、`[model_providers.codelk]`、專案信任）。
  - Gemini CLI：`GEMINI_CLI_HOME=<專案根>`、`GEMINI_CLI_TRUST_WORKSPACE=true`，有金鑰時 `GEMINI_CLI_AUTH_OVERRIDE=gemini-api-key`；輪詢 `Win32_Process` 追蹤實際子 `node.exe` PID。
  - VS Code：單一主進程檢查（既有 `Code` 進程即拒絕）；`CLAUDE_CONFIG_DIR`／`CODEX_HOME`／`GEMINI_CLI_HOME`／`GEMINI_CLI_TRUST_WORKSPACE`／`GEMINI_CLI_AUTH_OVERRIDE` 與 `ELECTRON_NO_ATTACH_CONSOLE=1`；以 `CreateProcessW + DETACHED_PROCESS` 開啟專案根；背景守望程序在 Code 結束後清理會話。
- **PowerShell 靜態檢查器 `.codelk/scripts/lint-ps.ps1`**（PS 5.1+ 相容、零外部依賴）：檢查 UTF-8 with BOM、LF 換行、`#Requires -Version 5.1`、禁用 Cmdlet（`Get-Content`／`Set-Content`／`Out-File`、`ConvertFrom-Json -AsHashtable`）、PS 7+ 語法（`??`／三元運算子）、路徑 Cmdlet 漏帶 `-LiteralPath`、`Get-Command -Name` 未顯式帶副檔名（`CLI-001`）；通過回傳 0、有問題回傳 1。
- **治理規範 `.codelk/rules/powershell-standards.md`**：PS 5.1+ 相容、UTF-8 with BOM + LF、外部檔 UTF-8 無 BOM 讀寫、`-LiteralPath`、機密不硬編碼、禁用 `-ExecutionPolicy Bypass`、交付前必跑 lint、Windows 外部 CLI Shim 解析防呆（§6）；`AGENTS.md` 規則索引引用之。
- **操作手冊（一主兩副）**：母版總手冊 `docs/manual.md`（13 章）；`docs/framework/USER-GUIDE.md` 與 `docs/project/USER-GUIDE.md`（派生時 hoist 為各倉庫的 `docs/USER-GUIDE.md`）。
- **文件與版面**：`ARCHITECTURE.md`（ADR／設計取捨）、`docs/derivation.md`（角色身分證與派生契約）、`README.md`（導覽與快速開始）、`LICENSE`（MIT）、`STRUCTURE.md`（目錄地圖與角色歸屬）；`role.json`（`codelk-role.v1`，三 profile＋`rootMaps`）、`VERSION` 0.1.0、`framework.json`、`.gitattributes`（統一 LF）、`templates/framework/gitignore.project.example`。
- **真機體檢報告 `reports/healthcheck-20261225.md`**：以真實 CLI／端點／金鑰驗證派生→播種→渲染→四啟動器→同步→`sync-models`→`install-global -Preview`，記錄揭露的 10 項缺陷與修復；`start-vs-code.ps1` 真實放行補測通過（隔離變數、會話登錄、併發拒絕、關閉後自動清理）。

### Fixed
- **`start-vs-code.ps1` 啟動成功訊息被吞**：移除啟動前多餘的 `FreeConsole()`（在真實主控台會使 stdout 控制代碼失效，`GetFileType` 由 2 變 0）；`DETACHED_PROCESS` 本身已足夠。
- **VS Code 主行程 log 汙染啟動者終端**：啟動時設 `ELECTRON_NO_ATTACH_CONSOLE=1`，避免 Electron 主行程 `AttachConsole(-1)` 把 `[main …]` log 印回使用者終端。
- **Windows 外部 CLI Shim 解析**：四支啟動器的 `Resolve-CliCommand`／`Find-CodeExe` 改為顯式 `Get-Command -Name @("$Name.exe", "$Name.cmd") -CommandType Application`（`.exe` 優先），僅有 `.ps1` 墊片時改以 PowerShell `-NoProfile -File <shim>` 啟動，避免 `Start-Process` 觸發 `Win32 錯誤 193`；同步修正 `export-role.ps1`／`migrate-v02.ps1`／`seed-project.ps1`／`sync-shared.ps1`／`codelk-common.ps1` 共 5 處 `git`／`pwsh` 裸名稱查詢；`lint-ps.ps1` 新增 `CLI-001`。
- **`Test-RenderFresh` 改驗受控內容**：JSON 只驗 `mcpServers`（Canonical JSON 雜湊）、Codex 只驗 `# CODELK:MANAGED` 區塊，工具執行期改寫同檔其他欄位不再誤判過期而持續重建；`rendererVersion` 升為 1.1.0。
- **Codex／Gemini 隔離引導**：`start-codex.ps1` 由 `secrets.env` 產生非機密 `-c` 引導參數（`model`、`model_provider="codelk"`、`[model_providers.codelk]`、專案信任）；`start-gemini.ps1`／`start-vs-code.ps1` 設 `GEMINI_CLI_TRUST_WORKSPACE=true` 與（有金鑰時）`GEMINI_CLI_AUTH_OVERRIDE=gemini-api-key`；不寫入任何金鑰到設定檔。
- **跨 PowerShell 5.1/7 一致的 JSON 雜湊**：新增 `ConvertTo-CanonicalJson`／`Get-CanonicalJsonHash`（鍵排序、固定轉義、非 ASCII 原樣），避免 `ConvertTo-Json` 兩版轉義差異造成受控雜湊漂移。
- **`mcp.json = {}` 邊界**：`apply-settings.ps1` 一律建立含 `"mcpServers": {}` 的 JSON 設定檔；受控內容相同即 `UNCHANGED`。
- **`seed-project.ps1` 預設 `-FrameworkDir` 多跳一層**：改為 `Split-Path -Parent $PSScriptRoot`（`scripts/` 上一層即 framework 根）。
- **`export-role.ps1` 列出已刪除但未 staged 的追蹤檔**：對 `git ls-files --cached` 條目加磁碟存在性過濾。
- **`apply-settings.ps1` 空 `secrets.env` 崩潰**：`Get-SecretsKeys` 以 `, $keys` 回傳 HashSet 避免展開為 `$null`，`Get-MissingPlaceholders` 加 null 防護。
- **`.gitignore` 與範本匹配**：`.claude/`／`.codex/`／`.gemini/`／`.codelk/local/` 改根錨定並補 `dist/`；`templates/framework/.gitignore` 改 `dir/*` 搭配 `!*.example` 避免 5 個範本被忽略；根 `.gitignore` 以 `!*.example` 精準放行範本檔。

### Changed
- **母版佈局定案**：`role.json`（`codelk-role.v1`，`framework`／`shared`／`project` 三 profile，`rootMaps` 落根 `.gitignore`／`README.md`；framework `owns` 新增 `.codelk/bin/**`；`excludes` 細化 `.codelk/` 各子目錄）、`.codelk/` 沿用 `.claude/` 慣例（不設 `eco/`／`project/` 巢狀分層）、根目錄 `plans/`／`reports/`／`docs/`／`data/{raw,processed}/`／`output/`／`templates/` 分層；`AGENTS.md`／`CLAUDE.md`／`GEMINI.md` 入口與 `templates/framework/*.example` 同步。
- **`.codelk/bin/*` 改為 framework 擁有實體並由 `sync-framework.ps1` 維護**；`start-*.ps1` 由 `templates/framework/start-*.ps1.example` 同步；`templates/framework/gitignore.project.example` 由 `seed-project.ps1` 落為專案 `.gitignore`。
- **腳本編碼與換行統一**：全部 `.ps1`／`.ps1.example` 補 `#Requires -Version 5.1`、轉存 UTF-8 with BOM + LF；`.gitattributes` 統一 `.ps1/.sh/.md/.json/.toml/.yml/.yaml` 為 LF、`.bat/.cmd` 為 CRLF。

[Unreleased]: https://github.com/Chijen-Liao/Codelk/compare/v0.1.0...HEAD
[0.1.0]: https://github.com/Chijen-Liao/Codelk/releases/tag/v0.1.0
