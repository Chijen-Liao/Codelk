# 真機三工具最後體檢報告 — 2026-12-25

> 對象：`dist/healthcheck-20261225/`（由 `dist/framework` 以 `seed-project.ps1` 播種的暫存真實專案）
> 目的：以**真實 CLI、真實端點、真實金鑰**驗證 `export-role → seed-project → apply-settings → start-*` 完整鏈路。
> 安全邊界：金鑰只存在於 `dist/healthcheck-20261225/.codelk/local/secrets.env`（`dist/` 已被 `.gitignore` 忽略）；本報告只記鍵名與遮蔽值，不含任何完整金鑰；真實 `%USERPROFILE%` 設定全程**零寫入**（`install-global.ps1` 僅執行 `-Preview`）。

## 一、環境與前置

| 項目 | 值 |
|---|---|
| 日期（UTC） | 2026-12-25 |
| PowerShell 7 | 7.6.7（`pwsh`） |
| Windows PowerShell | 5.1.19041.4648（`powershell.exe`） |
| Claude Code | 2.1.358 |
| Codex CLI | codex-cli 0.178.0 |
| Gemini CLI | 0.74.1 |
| VS Code | 1.151.1 |
| 架構基線 | 母版 `VERSION` 0.1.0；`manifest.json` framework `tx-20261225-6cba`／shared `tx-20261225-5edf`（v0.1.0） |

### 金鑰來源（僅列鍵名；值皆未輸出）

`dist/healthcheck-20261225/.codelk/local/secrets.env` 由本機既有工具設定以程式擷取寫入（UTF-8 無 BOM + LF）：

| 鍵名 | 來源 | 顯示（遮蔽） |
|---|---|---|
| `ANTHROPIC_BASE_URL` | `%USERPROFILE%\.claude\settings.json` → `env` | `http://aihub-api.goertek.com:30080` |
| `ANTHROPIC_AUTH_TOKEN` | 同上 | `132b****` |
| `ANTHROPIC_MODEL` | 同上 | `deepseek-v4.1-flash-ext` |
| `GOOGLE_GEMINI_BASE_URL` | `%USERPROFILE%\.gemini\.env` | `https://yundu.lol` |
| `GEMINI_API_KEY` | 同上 | `sk-2****` |
| `GEMINI_MODEL` | 同上 | `gemini-4-neon` |
| `OPENAI_BASE_URL` | `%USERPROFILE%\.codex\config.toml` → `[model_providers.codelk].base_url` | `http://10.88.18.129:3000/v1` |
| `CODEX_MODEL` | 同上 → 頂層 `model` | `gpt-6.2-sol` |
| `CODELK_API_KEY` | 行程環境變數（User 環境變數） | `sk-f****` |

## 二、第 1 層：派生 → 播種 → 渲染（皆通過）

| 步驟 | 指令 | 結果 |
|---|---|---|
| Lint（基準） | `pwsh -NoProfile -File .codelk/scripts/lint-ps.ps1`／`powershell.exe …` | 兩者 `Scanned 18 file(s), 0 issue(s)`，exit 0 |
| 派生三庫 | `pwsh -NoProfile -File scripts/export-role.ps1 -Role <framework\|shared\|project> -Force` | 三者 `Audit : PASS`；`dist/framework/docs/USER-GUIDE.md`、`dist/project/docs/USER-GUIDE.md` hoist 正確；`docs/manual.md` 不隨派生帶走 |
| 播種專案 | `pwsh -NoProfile -File dist/framework/scripts/seed-project.ps1 -TargetDir E:\Codelk\dist\healthcheck-20261225` | `Templates: 19`、`Managed: 7 file(s)`、`Render: OK`、exit 0；不再需要手填 `-FrameworkDir`（預設為 `scripts/` 上一層） |
| 金鑰檔 | 程式擷取本機真實設定寫入 `.codelk/local/secrets.env` | 9 個鍵；`.gitignore` 命中 `dist/` 不受版控 |
| 渲染 | `pwsh -NoProfile -File .codelk/bin/apply-settings.ps1` | `AGENTS.md UPDATED (2 rule files)`、三工具 MCP `CREATED/UPDATED`、`rendererVersion 1.1.0`、exit 0 |
| 零明文檢查 | 掃描專案（排除 `.codelk/local/`）有無任何金鑰值 | `scanned files: 42, leaks: 0`（後續完整掃描 `6092 files, leaks: 0`）；`.claude/.claude.json`、`.gemini/settings.json`、`.codex/config.toml` 只含 `${VAR}`／`env_vars`，不含金鑰 |
| 佔位符缺值行為 | `mcp.json` 含 `${EXAMPLE_API_KEY}` 而無此鍵 | 黃色警告 `未定義的變數 $EXAMPLE_API_KEY…保留佔位符不展開`，不中止、不寫明文，exit 0 |
| 雙通道初始同步 | `sync-framework.ps1`／`sync-shared.ps1`（`-FrameworkDir dist/framework`、`-SharedDir dist/shared`） | `sync-framework`：`SYNCED tx-20261225-6cba`（Written 1, BackedUp 1）；`sync-shared`：首次因 seed 的 `mcp.json` 未被 manifest 追蹤而報 `CONFLICT … [Untracked Collision]` 並中止（磁碟未動，符合契約），以 `-Force .codelk/settings/mcp.json` 後 `SYNCED tx-20261225-5edf`，`Render: OK` |
| 同步後 UP-TO-DATE | 兩支同步器重跑 | 皆 `Mode : UP-TO-DATE` |

## 三、第 2 層：真實三工具隔離啟動（皆通過）

測試指令皆在 `dist/healthcheck-20261225` 下執行。每個工具驗證：真實啟動並完成一次推論、隔離目錄落在專案內、`activeSessions` 執行中有登錄且結束後清空、渲染驗校不誤判、不寫入真實 `%USERPROFILE%`。

| 工具 | 指令（經啟動器） | 結果 | 隔離／會話證據 |
|---|---|---|---|
| Claude Code | `pwsh -NoProfile -File start-claude.ps1 -p "Reply with exactly OK"` | `OK`，exit 0；連跑兩次皆無「渲染產物需重建」 | `.claude/` 產生 `.claude.json`（含執行期欄位 `firstStartTime`、`pluginUsage` 等）、`projects/E--Codelk-dist-healthcheck-20261225`、`sessions/`；`%USERPROFILE%\.claude` 未新增 session；執行中 `activeSessions` 為 `[{"tool":"claude","pid":…}]`，結束後 `[]` |
| Codex CLI | `pwsh -NoProfile -File start-codex.ps1 exec "Reply with exactly OK and nothing else." < /dev/null` | `model: gpt-6.2-sol`、`provider: codelk`、`OK`，exit 0；第二次無「渲染產物需重建」 | `.codex/` 下產生 `logs_*.sqlite`、`goals_*.sqlite`、`installation_id`、`skills/` 等；`%USERPROFILE%\.codex` 未寫入本次設定；`activeSessions` 執行中被拒絕期間有登錄、結束後 `[]` |
| Gemini CLI | `pwsh -NoProfile -File start-gemini.ps1 -p "Reply with exactly OK and nothing else."` | `OK`，exit 0；第二次無「渲染產物需重建」 | `.gemini/` 產生 `history/`、`projects.json`、`installation_id`、`tmp/`；`%USERPROFILE%\.gemini` 未寫入；`activeSessions` 追蹤到實際子 `node.exe` PID（例 `[{"tool":"gemini","pid":…}]`），結束後 `[]` |
| VS Code | `pwsh -NoProfile -File start-vs-code.ps1` | **拒絕路徑**（符合設計）：`ERROR: 偵測到既存 VS Code 進程（PIDs: 5792, 10752, …）；請先完全結束 VS Code 再執行本腳本。` exit 1；鎖已釋放（無 `.sync.lock` 殘留）。關閉所有 VS Code 後補測**真實放行**：終端印出 `VS Code 已啟動（isolated, pid 25532）。`，exit 0，無 `[main …]` log 外洩 | 放行實測：`activeSessions` 登錄 `vs-code (pid 26992/25532)`（含 `processStartTime`）；新視窗終端確認 `CLAUDE_CONFIG_DIR=<專案>\.claude`、`CODEX_HOME=<專案>\.codex`、`GEMINI_CLI_HOME=<專案>`、`GEMINI_CLI_TRUST_WORKSPACE=true`、`GEMINI_CLI_AUTH_OVERRIDE=gemini-api-key`、`CODELK_API_KEY` 有值、`ANTHROPIC_MODEL=deepseek-v4.1-flash-ext`、`GEMINI_MODEL=gemini-4-neon`；會話存活期間 `apply-settings.ps1` 回 `ERROR: 專案仍有活躍會話：vs-code (pid 26760)；請先結束後再執行。`；關閉視窗後 `Code` 進程數 0、`activeSessions` 自動清空、`apply-settings.ps1` 回 `UNCHANGED` |

### 2.1 併發保護（以真實 Gemini 執行中驗證）

| 測試 | 預期 | 實際 |
|---|---|---|
| Gemini 執行中呼叫 `apply-settings.ps1` | 拒絕 | `ERROR: 專案仍有活躍會話：gemini (pid …)；請先結束後再執行。` |
| Gemini 執行中呼叫 `sync-framework.ps1` | 拒絕 | `ERROR: 專案仍有活躍會話：gemini (pid …)；請先結束後再執行。` |
| 工具結束後再跑 mock 檢查 | 可執行 | `activeSessions` 回 `[]`，後續 `apply-settings`／同步正常 |

### 2.2 相容性（Windows PowerShell 5.1）

| 測試 | 結果 |
|---|---|
| `powershell.exe -NoProfile -File .codelk/bin/apply-settings.ps1` | 三份 MCP `UNCHANGED`、`rulesIndex UNCHANGED`、`render UNCHANGED`（與 pwsh 7 結果一致，不再互相重寫） |
| `powershell.exe -NoProfile -File start-claude.ps1 -p "Reply with exactly OK"` | `OK`，exit 0；無「渲染產物需重建」；結束後 `activeSessions: []` |
| `powershell.exe -NoProfile -File start-codex.ps1 exec …` | `provider: codelk`、`OK`，exit 0 |
| `powershell.exe -NoProfile -File start-gemini.ps1 -p …` | `OK`，exit 0 |
| Canonical JSON 雜湊 | 含 `& < > '` 與中文的同一物件，pwsh 7 與 PS 5.1 產出相同字串與相同 `sha256:4bff199e10b2f147a05cf52017f21edeef74bb4d7b89572be98120da40fe09e4` |

## 四、第 3 層：端點與同步冒煙（皆通過）

| 項目 | 指令 | 結果 |
|---|---|---|
| 模型清單（全 provider） | `pwsh -NoProfile -File .codelk/bin/sync-models.ps1` | `anthropic : FAILED 响应状态代码未指示成功: 404 (Not Found)。 @ http://aihub-api.goertek.com:30080/v1/models`；`openai : OK 6 model(s) @ http://10.88.18.129:3000/v1/models`（`gpt-6-luna`、`gpt-6.1-terra`、`gpt-6.2-astra` …）；`ollama : SKIPPED unreachable @ http://localhost:11434/api/tags`；`Cache : UPDATED`，exit 0 |
| 模型清單（`-SkipOllama`） | 同上 | 結果相同（ollama `SKIPPED -SkipOllama`），exit 0 |
| 快取結構 | 檢視 `models-cache.json` | `schema codelk-models-cache.v1`、`updatedAt 2026-12-25T03:29:21.179Z`、`anthropic:0`、`openai:6`、`ollama:0`；輸出無金鑰 |
| Anthropic 端點說明 | 探測 `GET /v1/models`、`/models`、`/v1/messages`（帶真金鑰，只看 HTTP 碼） | 皆 404：該閘道未提供模型列表 API；腳本依設計記為 `FAILED` 並保留其他 provider，exit 0。**非腳本缺陷** |
| `sync-framework.ps1` | 重跑 | `Mode : UP-TO-DATE` |
| `sync-shared.ps1` | 重跑 | `Mode : UP-TO-DATE` |
| `install-global.ps1 -Preview` | `pwsh -NoProfile -File dist/framework/scripts/optional/install-global.ps1 -TargetHome <真實 %USERPROFILE%> -SecretsPath <healthcheck secrets> -Preview -SkipEnvVar` | `.claude/settings.json UNCHANGED`；`.codex/config.toml UPDATE model=gpt-6.2-sol, model_providers.codelk.base_url=… (preview)`；`.gemini/settings.json UNCHANGED`；`.gemini/.env UNCHANGED`；`Preview only - nothing changed.`，exit 0 |
| 零污染核對 | 比對真實家目錄四檔 mtime、檢查 `~/.codelk-global` | 四檔 mtime 仍為 `Dec 23 15:48`（未動）；無 `~/.codelk-global` |

## 五、真機體檢發現並修復的缺陷

| # | 缺陷 | 症狀 | 修復 |
|---|---|---|---|
| 1 | `Test-RenderFresh` 以整檔雜湊（`outputs`）驗證 | 真實 Claude Code 啟動後改寫 `.claude/.claude.json`（加入 `firstStartTime`、`pluginUsage` 等），下次啟動誤判「output mismatch」→ 持續自動重建（有其他會話時甚至誤拒） | `codelk-common.ps1`：改驗 `managed` 受控內容——JSON 只驗 `mcpServers`（以 Canonical JSON 雜湊），Codex 只驗 `# CODELK:MANAGED` 區塊；`rendererVersion` 升 `1.1.0` |
| 2 | Codex 隔離模式缺非機密引導設定 | `Untrusted project-local configuration…`、無 `model_provider` 而無法用真實端點 | `codelk-common.ps1` 新增 `Get-CodexBootstrapArgs`：由 `secrets.env` 產生 `-c` 參數（`model`、`model_provider="codelk"`、`[model_providers.codelk]`、本專案信任項）。`start-codex.ps1` 與範本同步更新；`start-vs-code.ps1` 亦已更新 |
| 3 | Gemini 隔離模式缺少信任與認證型別 | 初次 `Invalid auth method selected.`（exit 41）；補 settings 後 `Gemini CLI is not running in a trusted directory` | `start-gemini.ps1`（與 `start-vs-code.ps1`）：設 `GEMINI_CLI_TRUST_WORKSPACE=true`，`GEMINI_API_KEY` 有值時設 `GEMINI_CLI_AUTH_OVERRIDE=gemini-api-key`；不寫入任何金鑰到設定檔 |
| 4 | `ConvertTo-Json` 跨版本不一致 | PS 5.1 會把 `< > & '` 轉義成 `\u0026` 等，PS 7 不轉義 → 兩版間受控雜湊漂移 | `codelk-common.ps1` 新增 `ConvertTo-CanonicalJson`／`Get-CanonicalJsonHash`（鍵排序、固定轉義、非 ASCII 原樣），兩版結果一致 |
| 5 | `mcp.json = {}` 時 JSON 設定檔不建立 | 渲染跳過建檔但 `render-state.json` 已記受控雜湊 → 下次驗校回報 `output missing` | `apply-settings.ps1` 移除 `DocIsEmpty` 跳過，一律建立含 `"mcpServers": {}` 的檔案；JSON 渲染改為「受控內容相同即 `UNCHANGED`」 |
| 6 | `seed-project.ps1` 預設 `-FrameworkDir` 多跳一層 | 不帶 `-FrameworkDir` 時 `找不到 framework 的 role.json：…\dist\role.json` | 改為 `Split-Path -Parent $PSScriptRoot`（`scripts/` 上一層即 framework 根），help 文字同步 |
| 7 | `export-role.ps1` 列出已刪除但未 staged 的追蹤檔 | 刪除 `docs/{framework,project}/.gitkeep` 後 `ERROR: 來源檔不存在` | `Get-SourceFiles` 對 `git ls-files --cached` 條目加磁碟存在性過濾 |
| 8 | Windows CLI Shim 解析（外部規範回饋） | 裸名稱 `Get-Command` 在 Windows 會優先回傳 npm 的 `.ps1` 墊片（`ExternalScript`），直接交給 `Start-Process` 會觸發 `Win32 錯誤 193`（本機 `gemini` 即解析為 `gemini.ps1`） | 四支啟動器 `Resolve-CliCommand`／`Find-CodeExe` 改為顯式 `Get-Command -Name @("$Name.exe", "$Name.cmd") -CommandType Application`（`.exe` 優先）；僅有 `.ps1` 時改以目前 PowerShell `-NoProfile -File <shim>` 啟動。`.codelk/rules/powershell-standards.md` 新增 §6；`lint-ps.ps1` 新增 `CLI-001`；另修正 5 處 `git`／`pwsh` 裸名稱查詢（`export-role`／`migrate-v02`／`seed-project`／`sync-shared`／`codelk-common`） |
| 9 | `start-vs-code.ps1` 成功訊息被吞（VS Code 真實放行補測發現） | 啟動成功但終端未印出「VS Code 已啟動（isolated, pid N）」：啟動前呼叫的 `FreeConsole()` 使主控台 stdout 控制代碼失效（`GetFileType` 由 2 變 0） | 移除 `FreeConsole()`（`DETACHED_PROCESS` 本身已足夠）；`templates/framework/start-vs-code.ps1.example` 同步 |
| 10 | `start-vs-code.ps1` 啟動後 Electron log 汙染啟動者終端（VS Code 真實放行補測發現） | 終端出現大量 `[main …]`／`update#setState` log：Electron 主行程預設 `AttachConsole(-1)` 附著回啟動者主控台（`STARTF_USESTDHANDLES`＝0／INVALID 皆無法阻止） | 啟動時設 `ELECTRON_NO_ATTACH_CONSOLE=1`；只影響 Code.exe 主行程 console 附著，不影響 GUI／整合終端；`docs/manual.md` 環境變數表與疑難排解同步 |

> 修復後：`lint-ps.ps1` 雙版本 `Scanned 18 file(s), 0 issue(s)`；三 profile 重派生 `Audit : PASS`；`sync-framework` 已把修正同步進 healthcheck 專案（`tx-20261225-8c0b`，再次執行 `UP-TO-DATE`）。
> Shim 修正後的再次真機驗證：`pwsh` 與 `powershell.exe` 下 `start-claude.ps1`、`start-codex.ps1`、`start-gemini.ps1` 皆回 `OK`（exit 0）；`start-vs-code.ps1` 仍正確拒絕（既有 Code 進程）；`activeSessions` 於結束後為 `[]`。另以暫存 `.ps1` 墊片（僅有 `.ps1`、無 `.exe`／`.cmd`）驗證 fallback：兩版 PowerShell 皆以 `-NoProfile -File` 啟動成功並回傳墊片 exit code。

## 六、手冊交付（第一階段）

| 文件 | 位置 | 說明 |
|---|---|---|
| 母版總手冊 | `docs/manual.md` | 13 章：快速開始、概念模型、`export-role`／`seed-project`／`secrets.env`／四啟動器／`apply-settings`／雙通道同步／`sync-models`／`migrate-v02`／`install-global`、疑難排解、參數與檔案速查 |
| framework 使用者手冊 | `docs/framework/USER-GUIDE.md` | 派生時 hoist 為 framework 倉庫的 `docs/USER-GUIDE.md` |
| project 使用者手冊 | `docs/project/USER-GUIDE.md` | 派生時 hoist 為 project 倉庫的 `docs/USER-GUIDE.md` |
| 索引 | `README.md` 快速導覽／快速開始；`STRUCTURE.md` 目錄樹與角色歸屬 | 加入三份手冊連結；移除 `docs/{framework,project}/.gitkeep`（目錄已含實檔） |

## 七、未執行／留待後續

| 項目 | 原因／備註 |
|---|---|
| `start-vs-code.ps1` 真實放行 | 已於關閉所有 VS Code 後補測通過（見第二節）；補測揭露缺陷 #9／#10（`FreeConsole()` 吞掉成功訊息、Electron log 汙染終端），已修復並同步範本與 healthcheck 專案 |
| `migrate-v02.ps1` | 真機無 0.2.0 舊專案；沿用合成 fixture 的三場景結果（見 CHANGELOG／先前提交） |
| `install-global.ps1` 真實寫入／`-Uninstall` | 依決策只跑 `-Preview`；寫入與還原路徑已在沙盒 `-TargetHome` 測通 |
| Anthropic `/v1/models` | 閘道回 404，屬端點能力限制；腳本退化行為（exit 0、其他 provider 保留、無金鑰輸出）已驗證 |
| 暫存目錄清理 | `E:\hc-clean-1798167936` 為本輪測試殘留（Codex 暫存 clone 鎖住），因安全檢查未自動刪除，請人工移除；`dist/healthcheck-20261225/` 依約定保留至體檢結束後由你決定是否刪除 |

## 八、結論

- 第 1 層（派生／播種／渲染／零明文）全數通過。
- 第 2 層：Claude Code、Codex CLI、Gemini CLI 皆以**真實端點與金鑰**完成推論、隔離目錄正確、會話追蹤與併發拒絕正確、雙 PowerShell 版本一致；VS Code 正確執行單一主進程拒絕，並於關閉所有 VS Code 後補測通過真實放行（隔離變數、會話登錄、併發拒絕、關閉後自動清理皆正確）。
- 第 3 層：`sync-models`、雙通道 UP-TO-DATE、`install-global -Preview` 通過；真實 `%USERPROFILE%` 零寫入。
- 體檢揭露並已修復 10 項缺陷（渲染驗校、Codex／Gemini 隔離引導、跨版本 JSON 雜湊、`mcp.json={}` 邊界、`seed-project` 預設路徑、`export-role` 來源清單、Windows CLI Shim 解析、VS Code 啟動輸出被吞與 Electron log 汙染終端）。
