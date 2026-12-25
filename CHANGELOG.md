# Changelog

本專案採用 [Keep a Changelog](https://keepachangelog.com/) 風格，版本號採語意化版本。
變更紀錄依時間倒序排列，最新變更置頂。

## [Unreleased]

### Added
- **操作手冊（一主兩副）**：母版總手冊 `docs/manual.md`（13 章：快速開始、概念模型、各腳本用法、疑難排解、參數與檔案速查）；`docs/framework/USER-GUIDE.md` 與 `docs/project/USER-GUIDE.md` 於派生時 hoist 為各倉庫的 `docs/USER-GUIDE.md`；`README.md` 快速導覽與快速開始、`STRUCTURE.md` 目錄樹／角色歸屬同步；移除 `docs/{framework,project}/.gitkeep`。
- **真機三工具體檢報告 `reports/healthcheck-20261225.md`**：以 `dist/healthcheck-20261225`（真實 CLI／端點／金鑰）驗證派生→播種→渲染→四啟動器→同步→`sync-models`→`install-global -Preview`，並記錄體檢揭露的 7 項缺陷與修復。
- **實作 `scripts/optional/install-global.ps1`（可選全域設定寫入器）**：由 `.codelk/local/secrets.env`（可用 `-SecretsPath` 覆寫）把模型閘道設定合併寫入目標家目錄（`-TargetHome`，預設 `$env:USERPROFILE`）的既有設定：`.claude/settings.json`（`env` 的 `ANTHROPIC_BASE_URL`／`ANTHROPIC_AUTH_TOKEN`／`ANTHROPIC_MODEL`，保留其他欄位）、`.codex/config.toml`（頂層 `model`／`model_provider` 與 `# CODELK:MANAGED` 區塊內 `[model_providers.codelk]`：`base_url`／`env_key="CODELK_API_KEY"`／`wire_api="responses"`）、`.gemini/settings.json`（`model.name`）與 `.gemini/.env`（`GOOGLE_GEMINI_BASE_URL`／`GEMINI_API_KEY`／`GEMINI_MODEL`）；另外設定 User 環境變數 `CODELK_API_KEY`（可由 `-SkipEnvVar` 略過）。變更前一律備份至 `%USERPROFILE%\.codelk-global\backup\` 並在 `%USERPROFILE%\.codelk-global\manifest.json`（`codelk-global.v1`）記錄 `existed`／`backup`／`installedHash`；重跑時未變更項目回報 `UNCHANGED`（冪等）；支援 `-Preview`（只顯示不寫入）、`-Uninstall`（依 manifest 還原備份／刪除新建檔／還原或移除環境變數；安裝後被修改者預設 `SKIP`，`-Force` 強制覆寫並在完成後移除 `.codelk-global`）；輸出只顯示鍵名與遮蔽值（前 4 碼 + `****`），不輸出任何完整金鑰；單檔自包含（不 dot-source `codelk-common.ps1`，不依賴專案 SSOT）。
- **實作 `scripts/migrate-v02.ps1`（0.2.0 → 新版遷移器）**：`.codelk/local/migration-state.json` 三階段冪等狀態機（`backed_up` → `pending_merge` → `verified`）；狀態一備份舊根目錄框架檔（`privacy-settings.conf`、`.env`、舊 `start-*.ps1`、舊 `apply-settings.ps1` 等）至 `.codelk/local/legacy-backup/`，從舊設定／舊啟動器抽離金鑰寫入 `secrets.env`（UTF-8 無 BOM + LF），同鍵不同值寫 `secrets.env.conflict.tmp`（遮蔽）並停 `pending_merge`；狀態二確認衝突已解決後續跑；狀態三安裝新版骨架（`start-*.ps1`、`.codelk/bin/*`、`role.json`、乾淨運行殼設定）、`apply-settings.ps1 -LockHeld` 首次渲染、明文機密掃描（Git Index／Working Tree／未追蹤檔，排除 `.codelk/local/`；命中遮蔽前 4 碼並中止，不提交 manifest）、原子提交 `manifest.json`、移除 `framework.json`、寫入 `verified`；歷史提交金鑰僅警告並記 `historyKeyWarning`；支援中斷續跑與「manifest 已提交但未收尾」分支。
- **實作 `.codelk/bin/sync-models.ps1`（模型清單更新器）**：讀取 `.codelk/local/secrets.env`（優先）與行程環境變數，查詢 Anthropic／Relay（`<base>/v1/models`）、OpenAI／Relay（`<base>/models`）與本機 Ollama（`<base>/api/tags`）；無設定或無金鑰靜默跳過；`-LockHeld` 重入、`-TimeoutSec`（預設 5）與 `-OllamaTimeoutSec`（預設 2）、`-SkipOllama`；只寫入 `.codelk/local/models-cache.json`（`codelk-models-cache.v1`、UTC `updatedAt`、各 provider `endpoint`／`models`，UTF-8 無 BOM + LF、原子寫入）；全部端點無設定／無金鑰／不可達時保留舊快取（無舊檔則建立空結構）、退出碼 0；不輸出任何金鑰值。
- **實作 `scripts/sync-shared.ps1`（通道 2：共用資產同步器）**：驗證上游 `role = shared`、目標 `role = project`；受管範圍僅 `.codelk/rules/**`、`.codelk/roles/**`、`.codelk/skills/**`、`.codelk/settings/mcp.json`（排除 `.gitkeep`；不碰 shared 自身的 `CLAUDE.md`、`VERSION`、`role.json`、`LICENSE`、`CHANGELOG.md`、`.gitattributes`）；只比對「上游清單 ∪ `manifest.shared.hashes`」，不掃描專案自有檔；取鎖與活躍會話檢查、無變更短路、四類衝突預檢與 `-Force`／`-ForceAll`、備份滾動（5 次）、`.codelk.tmp` 驗雜湊後原子替換／刪除、原子更新 `manifest.json` 的 `shared` 區塊（保留 `framework` 與其他欄位）；`SYNCED` 後於釋放鎖前以 `-LockHeld` 呼叫 `apply-settings.ps1` 刷新 `AGENTS.md` 索引與三工具設定。
- **實作 `scripts/sync-framework.ps1`（通道 1：基礎設施同步器）**：驗證上游 `role = framework`、目標 `role = project`／`shared`（拒絕 template）；取目標 `.sync.lock` 並檢查存活 `activeSessions`；無變更短路（版本與全部受管檔 Hash 一致 → `UP-TO-DATE`，不備份不改 manifest）；全量衝突預檢（`Local Modified`／`Untracked Collision`／`Local Deleted`／`Upstream Removed + Local Modified`），有衝突且未以 `-Force <relPath>`／`-ForceAll` 覆寫即列出全部衝突並中止、磁碟不動；通過後備份至 `.codelk/local/backup/<txId>/`（保留最近 5 次）、逐檔 `.codelk.tmp` 驗雜湊後原子替換或刪除、原子更新 `manifest.json` 的 `framework` 區塊；dot-source `.codelk/bin/codelk-common.ps1`。
- **實作 `scripts/seed-project.ps1`（專案初始化器）**：驗證上游 `role = framework` 並讀取 `VERSION`；目標目錄非空需 `-Force`；建立業務專案目錄骨架與 `.gitkeep`；鏡像 framework `templates/`（剝除 `.example`，排除 `README.md.example`／`README-shared.md.example`／`.gitignore`／`gitignore.project.example`）；複製實體機制檔 `start-*.ps1` 與 `.codelk/bin/*.ps1`；生成專案 `role.json`（`"role": "project"`）與 `.codelk/manifest.json`（`codelk-manifest.v1`，`framework` 區塊含 7 個受管檔 SHA-256、空 `shared` 區塊）；取鎖後以 `-LockHeld` 呼叫 `apply-settings.ps1` 完成首次渲染。
- **新增 `templates/framework/gitignore.project.example`**：與母版根 `.gitignore` 同步（保留 `/.codelk/local/`、`/.claude/`、`/.codex/`、`/.gemini/` 根錨定與 `data/`／`output/` 的 `.gitkeep` 反向規則），由 `seed-project.ps1` 落為專案根 `.gitignore`；`STRUCTURE.md` 目錄樹同步註記。
- **修正 `apply-settings.ps1` 空 `secrets.env` 崩潰**：`Get-SecretsKeys` 以 `, $keys` 回傳 HashSet（避免 PowerShell 將空集合展開為 `$null`），`Get-MissingPlaceholders` 加 null 防護；無任何有效鍵時不再拋出「不能對值為 Null 的表達式調用方法」。
- **抽離共用函式庫 `.codelk/bin/codelk-common.ps1`**：集中 `.sync.lock` 取放（陳舊回收、200ms×2s 輪詢）、`render-state.json` 讀寫、SHA-256、原子寫入、`activeSessions` 核對、受控區塊驗校（`Test-RenderFresh`）、`Invoke-ApplySettings`、`Read-SecretsEnv`、`Add/Remove-ActiveSession` 等 23 支函式；`apply-settings.ps1` 與四支 `start-*.ps1` 改以 dot-source 引入（移除各自重複的 17～23 支函式）。
- **`role.json` framework profile 調整**：`owns` 新增 `.codelk/bin/**`（framework 倉庫直接擁有 `.codelk/bin/*.ps1` 實體，避免與 `templates/` 雙份維護）；`excludes` 的 `.codelk/` 細化為 `.codelk/agents/`、`commands/`、`rules/`、`roles/`、`skills/`、`settings/`、`docs/`、`scripts/`、`local/`；`STRUCTURE.md` 目錄樹與角色歸屬表同步補上 `.codelk/bin/codelk-common.ps1`。
- **實作四支隔離啟動器與範本同步**：`start-claude.ps1`、`start-codex.ps1`、`start-gemini.ps1`、`start-vs-code.ps1`（UTF-8 with BOM + LF、PS 5.1+、無硬編碼金鑰）。共同流程：取 `.sync.lock` → 清陳舊 `activeSessions` → 驗校渲染產物（不符時：無活躍會話則以 `-LockHeld` 呼叫 `apply-settings.ps1` 重建，有活躍會話則中止）→ 載入 `secrets.env`（覆蓋 process env）並設定隔離變數（`CLAUDE_CONFIG_DIR`／`CODEX_HOME`／`GEMINI_CLI_HOME`）→ 啟動並將實際 PID 登錄 `activeSessions` → 釋放鎖並等待 → 結束後清理自己的記錄。`start-gemini.ps1` 輪詢 `Win32_Process` 追蹤子 `node.exe` PID（找不到退回包裝程序 PID）；`start-vs-code.ps1` 保留單一 `Code` 主進程檢查、以 `CreateProcessW + DETACHED_PROCESS` 啟動、背景程序在 Code 結束後清理會話。`templates/framework/start-*.ps1.example` 與根目錄四支內容一致，移除舊版硬編碼金鑰佔位。
- **`.codelk/bin/apply-settings.ps1` 階段二（MCP 合併渲染）**：讀取 `.codelk/settings/mcp.json`；`${VAR}` 佔位符一律原樣保留不展開（`secrets.env` 僅檢查存在性，缺值黃色警告）；合併寫入 `.claude/.claude.json` 頂層 `mcpServers`（保留既有欄位，不動 `settings.json`）、`.gemini/settings.json` 頂層 `mcpServers`、`.codex/config.toml` 受控區塊（`# CODELK:MANAGED:START/END`，`${VAR}` 轉為 `env_vars = [...]`，字面值才寫入 `.env` 表；區塊外同名 `[mcp_servers.<name>]` 警告並略過；HTTP 以 `url` 輸出）；`render-state.json` 新增 `render` 欄位（`rendererVersion`／`root`／`inputHash`／`inputs`／`outputs`／`managed`），內容未變為 `UNCHANGED`。
- **實作 `.codelk/bin/apply-settings.ps1` 階段一**：`.sync.lock` 互斥鎖（陳舊鎖回收、200ms×2s 輪詢、`-LockHeld` 重入）、`activeSessions` 存活檢查（有活躍會話拒絕執行並清陳舊紀錄）、`AGENTS.md` 受控區塊自動索引（掃描 `.codelk/rules/*.md` 根層級，排除 `roles/`；原子寫入）、`render-state.json` 的 `rulesIndex`（`files`／`fingerprint`／`blockHash`）、`-RefreshRulesOnly`、母版防護（`role == template` 拒絕寫入）；MCP 渲染留待階段二。
- **實作 `scripts/export-role.ps1`（母版派生引擎）**：依 `role.json` 派生 framework／shared／project 至 `dist/<role>/`（可用 `-OutDir`）；母版防護、excludes 優先篩選、hoist、rootMaps 落根並併入派生 `owns`、身份坍縮（移除 `profiles`／`rootMaps`，並自 `excludes` 移除被 rootMaps 覆蓋的 `README.md`）、非空目標覆蓋保護（`-Force`）、派生後邊界驗證（Self-Audit）；不執行 `git init`。
- **新增 PowerShell 靜態檢查器 `.codelk/scripts/lint-ps.ps1`**（PS 5.1+ 相容，零外部依賴）：掃描全倉 `.ps1`/`.ps1.example`，以位元組檢查 UTF-8 with BOM 與 LF、前 5 行 `#Requires -Version 5.1`，以 AST 檢查禁用 Cmdlet（`Get-Content`／`Set-Content`／`Out-File`、`ConvertFrom-Json -AsHashtable`）、PS 7+ 語法（`??`／三元運算子）與路徑 Cmdlet 漏帶 `-LiteralPath`；通過回傳 0、有問題回傳 1。

### Fixed
- **真機體檢修復的 7 項缺陷**（詳見 `reports/healthcheck-20261225.md` 第五節）：`Test-RenderFresh` 改驗受控內容（`managed`；JSON 以 Canonical JSON 計算、Codex 驗 `# CODELK:MANAGED` 區塊），工具執行期改寫同檔其他欄位不再誤判過期；`start-codex.ps1` 由 `secrets.env` 產生非機密 `-c` 引導參數（`model`、`model_provider="codelk"`、`[model_providers.codelk]`、專案信任）；`start-gemini.ps1`／`start-vs-code.ps1` 設 `GEMINI_CLI_TRUST_WORKSPACE=true` 與（有金鑰時）`GEMINI_CLI_AUTH_OVERRIDE=gemini-api-key`；新增跨 PowerShell 5.1/7 一致的 `ConvertTo-CanonicalJson`／`Get-CanonicalJsonHash`；`apply-settings.ps1` 在 `mcp.json = {}` 時仍建立 JSON 設定檔且受控內容相同即 `UNCHANGED`；修正 `seed-project.ps1` 預設 `-FrameworkDir` 多跳一層；`export-role.ps1` 來源清單過濾已刪除但未 staged 的追蹤檔。`rendererVersion` 升為 `1.1.0`（四支 `start-*.ps1` 與範本同步）。

### Changed
- **規則索引化 PowerShell 規範**：.codelk/rules/powershell-standards.md 新增第 5 節「執行與自動化檢查契約」（禁用 -ExecutionPolicy Bypass，統一 pwsh -NoProfile -File／powershell.exe -NoProfile -File；交付前須執行 .codelk/scripts/lint-ps.ps1）；AGENTS.md 與 	emplates/framework/AGENTS.md.example 新增規則索引指向該規範。
- **補完派生契約規格**：`docs/derivation.md` 新增「規格決策（export-role.ps1 實作契約）」6 條（`.gitattributes` 與 `rootMaps` 正交、hoist 與自描述對齊、`.gitkeep` 與目錄級匹配、派生後 role.json 移除 `rootMaps`、輸出落點 `dist/<role>/` 與 `-Force` 覆蓋保護、不自動 `git init`），同步修訂規則 3／4／7。
- **新增 `.codelk/rules/powershell-standards.md`**：PS 5.1+ 相容與跨語系防呆規範（`#Requires -Version 5.1`、禁用 PS 7+ 專屬語法、UTF-8 with BOM + LF、外部檔 UTF-8 無 BOM 讀寫、`-LiteralPath`、機密不硬編碼）；所有 `.ps1` 佔位檔與 4 個 `start-*.ps1.example` 補上 `#Requires -Version 5.1` 並轉存 UTF-8 with BOM。
- **新增 `.gitattributes` 統一換行符**：根目錄 `.gitattributes`（`* text=auto eol=lf`，`.ps1/.sh/.md/.json/.toml/.yml/.yaml` 為 LF、`.bat/.cmd` 為 CRLF），避免跨平台換行符差異破壞檔案 SHA-256 Hash，確保同步 Hash 一致；同步加入 `role.json` 三 profile 的 `owns` 與 `STRUCTURE.md` 目錄樹／角色歸屬表。
- **修正 `templates/framework/.gitignore` 誤擋範本檔**：該檔位於子目錄時，原本的 `/.claude/`、`/.codelk/local/` 等根錨定規則會以 `templates/framework/` 為基準，導致 5 個 `.example` 範本被忽略；改為 `dir/*` 搭配 `!*.example` 反向規則（派生至 framework 根目錄後排除效果不變）。
- **清理 `AGENTS.md` 舊目錄殘留**：移除 v9 三分法（`.codelk/eco/rules/`、`.codelk/project/rules/` 等巢狀分層）的過時敘述，改為 `.codelk/` 沿用 `.claude/` 慣例、共用與專案資產並存並由 `.codelk/manifest.json` 追蹤；同步更新 `templates/framework/AGENTS.md.example`；`README.md`「目前狀態」移除「尚未 `git init`」的敘述。
- **補上 `README.md` 與 `LICENSE` 內容**：README 說明母版定位、三個 profile 與文件導覽；LICENSE 採用 MIT（Copyright (c) 2026 Chi-Jen.Liao <cjen.liao@gmail.com>）。
- **`.gitignore` 根錨定修正**：根與 `templates/framework/.gitignore` 的 `.claude/`、`.codex/`、`.gemini/`、`.codelk/local/` 改為 `/.claude/`、`/.codex/`、`/.gemini/`、`/.codelk/local/`（避免深層匹配誤擋 `templates/` 內 `.example`）；根 `.gitignore` 補 `dist/`；`role.json` 的 `name` 統一為 `Codelk`；刪除 `.codelk/bin/.gitkeep`。
- **文件拆分**：`STRUCTURE.md` 瘦身為目錄地圖；新增 `ARCHITECTURE.md`（ADR／設計取捨）與 `docs/derivation.md`（派生契約）；歷史紀錄移入 `CHANGELOG.md`；刪除逐檔狀態表；`project.owns` 加入 `ARCHITECTURE.md`。
- **同步 `role.json` 範例與 rootMaps**：`role.json` 新增 `rootMaps`（framework：`.gitignore`／`README.md`；shared：`.gitignore`／`README.md`）；第三節 JSON 區塊改為與實檔同步；派生規則新增第 6 條根目錄落點規則。
- **`start-*.ps1`、`.codelk/bin/*.ps1` 改為 `# TODO` 註解佔位**（原 0 bytes）；變更紀錄標題下加註「依時間倒序排列，最新變更置頂」。
- **轉為母版（template）佈局**：新增 `role.json`（codelk-role.v1，三角色 profiles：framework／shared／project）、`scripts/export-role.ps1`（佔位）、framework 腳本 5 支佔位、`VERSION`、`framework.json`、`.codelk/roles/`、`docs/{framework,project}/`；`templates/` 拆為 `templates/framework/`（含 4 支 `start-*.ps1.example`、3 支設定範本、`AGENTS/CLAUDE/GEMINI.md.example`、README 範本、framework 專用 `.gitignore`、原有 9 個 `.codelk` 範本）與 `templates/project/`（4 個業務文件範本）。
- **`.gitignore` 修正**：`!templates/**` 改為精準的 `!*.example`（避免範本目錄內暫存檔被強制放行）；`.vscode/*` 補團隊設定白名單（`settings.json`、`tasks.json`、`launch.json`、`extensions.json`），與 `start-vs-code.ps1` 協作預留。
- **`.gitignore` 補通用暫存排除**：作業系統暫存（`.DS_Store`、`Thumbs.db`、`Desktop.ini`）、Python（`__pycache__/`、`.venv/` 等）、Node（`node_modules/`）、編輯器（`.vscode/`、`.idea/`、`*.swp`）；因尚未選定專案語言，先全部預留。
- **`.gitignore` 加反向規則**：`!templates/**`、`!templates/**/*.example`，避免範本檔（如未來 `config.local.json.example`）被 `*.local.*` 等規則誤擋。
- **新增 `CHANGELOG.md`**（Keep a Changelog 骨架）與 **`LICENSE`**（空檔待填；私有可省略，開源／對外發布前必填）。
- **不新增 `CONSTITUTION.md`**（採納第三方建議）：避免與 `AGENTS.md`（AI 規則入口）、`STRUCTURE.md`（架構規範）、`.codelk/rules/`（規則本文）重疊；核心紅線應作為 `AGENTS.md` 的置頂區塊，或放 `.codelk/rules/00-constitution.md` 並由 `AGENTS.md` 索引，以維持 SSOT。
- **建立 `templates/` 下 `.example` 範本**（鏡像目標路徑，13 個）：`.codelk/{agents,commands,local,rules,settings,skills}` 下 9 個，加上 `docs/doc.md.example`、`plans/plan.md.example`、`reports/report.md.example`、`tests/test-plan.md.example`；移除 `templates/.gitkeep`。不設 `templates/.codelk/project/`（與「不設 project/ 獨立資料夾」的決定一致）。
- **新增根目錄 `templates/`（`.gitkeep`）**：專案範本目錄（檔案／文件／程式碼模板）；與 `Codelk-VS` 的 `templates/`（框架播種範本）同名不同層，本專案的為專案自有範本。
- **移除 `eco/` 命名調整**：本專案不設 `eco/` 或同義的獨立資料夾；v9 版圖依原文保留 `eco/` 命名，僅作藍圖對照。本專案的納入方式見第五節。
- **新增空檔佔位**：根目錄 `start-claude.ps1`、`start-codex.ps1`、`start-gemini.ps1`、`start-vs-code.ps1`，以及 `.codelk/bin/apply-settings.ps1`、`.codelk/bin/sync-models.ps1`（0 bytes，待實作填入）；並繪入目錄樹與狀態表。
- **術語調整**：「播種器／播種」改為「初始化器／初始化生成」。
- **加入 v9 完整體系版圖（三庫全貌）與資料流**：一張圖涵蓋 v9 三庫原文命名（`Codelk-VS`、`Codelk-Ecosystem`、`Codelk-Project`），並補「v9 術語對照」與「母版 vs v9 對照表」。
- **佔位檔改為最小合法內容**：`.codelk/settings/mcp.json`、`.claude/settings.json`、`.gemini/settings.json` 由 0 bytes 改為 `{}`，`.codex/config.toml` 改為單行註解。
- **新增 `.codelk/settings/mcp.json`**：工具中立的設定 SSOT，由 `apply-settings.ps1` 統一轉譯派發給三個運行殼。
- **新增根目錄 `README.md`（0 bytes）**：給人類開發者的快速上手指南；與 `STRUCTURE.md`（架構規範）、`AGENTS.md`（給 AI 的規則）職責分離。
- **`.codelk/plans/` 移至根目錄 `plans/`**：計畫屬專案層級文件，不放進代理專用區。
- **移除 `.codelk/memories/`**：決策記憶屬專案層級，歸根目錄 `docs/`；`.codelk/` 不重複。
- **保留 `.codelk/docs/`、`.codelk/scripts/`**：與根目錄同名，但依「根目錄＝專案的、`.codelk/`＝給代理的」區分。
- **刪除 `knowledge/`**：非通用專案目錄，屬 Codelk-Lattice 知識管線專屬。
- **`data/` 改為 `data/raw/` + `data/processed/`，並新增 `output/`**：輸入（原始／中間）與輸出分離；實際內容由 `.gitignore` 排除，只保留目錄結構入庫。
- **`report/` → `reports/`**：改為複數，與 `Codelk-Lattice` 的 `reports/` 慣例一致。
- **`.codelk/` 由 v9 三分法改為 `.claude/` 慣例佈局**：`agents/`、`skills/`、`commands/`、`rules/`、`docs/`、`scripts/`、`bin/`、`local/`；不設 `eco/`、`project/` 等巢狀分層名稱。

<!-- 版本比較連結：初始化 Git 遠端後填入實際 URL，格式如下（發布 vX.Y.Z 時同步新增對應連結）
[Unreleased]: https://<host>/<owner>/<repo>/compare/vX.Y.Z...HEAD
-->

