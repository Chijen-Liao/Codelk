# Codelk Framework 使用者手冊

> 這份文件屬於 **framework 倉庫**（Codelk-VS）：純機制、不含治理內容。它負責初始化業務專案、維持框架檔同步、承接舊版遷移，並提供可選的全域設定工具。
> 若你拿到的是母版而不是 framework 倉庫，請先看母版的 `docs/GETTING-STARTED.md`。完整體系說明見母版 `docs/MANUAL.md`（母版專屬，不隨派生帶走）。
> 本文件在派生時由 `docs/framework/USER-GUIDE.md` hoist 為 framework 倉庫根層的 `docs/USER-GUIDE.md`。
> 每個步驟都照「目的 → 指令 → 預期輸出 → 驗收 → 常見卡點」排列，可從上往下依序執行。

## 這個倉庫有什麼

| 路徑 | 用途 |
|---|---|
| `scripts/seed-project.ps1` | 由 framework 播種出全新的隔離業務專案骨架（**唯一**開新專案的方法） |
| `scripts/sync-framework.ps1` | 通道 1：把 `start-*.ps1` 與 `.codelk/bin/*.ps1` 同步到 project |
| `scripts/sync-shared.ps1` | 通道 2：把 shared 的規則／角色／技能／`mcp.json` 同步到 project |
| `scripts/migrate-v02.ps1` | 0.2.0 舊專案三階段冪等遷移 |
| `scripts/optional/install-global.ps1` | 可選：把 `secrets.env` 寫入目前使用者的全域工具設定 |
| `.codelk/bin/codelk-common.ps1` | 共用函式庫（鎖、狀態、Hash、原子寫入、活躍會話） |
| `.codelk/bin/apply-settings.ps1` | 渲染 `AGENTS.md` 受控規則索引、三工具 MCP 設定、技能 stub（`.codelk/skills` → 三工具 `skills/`）與三工具 `/model` 選單（Claude `modelPicker`、Gemini `modelConfigs`、Codex `models.codelk.json`） |
| `.codelk/bin/sync-models.ps1` | 查詢端點（Anthropic／OpenAI／Gemini／Ollama）更新 `.codelk/local/models-cache.json`；`apply-settings.ps1` 再據此渲染 `/model` 選單 |
| `.codelk/bin/new-launcher-shortcuts.ps1` | 在專案根目錄生成五支啟動器捷徑（`start-*.lnk`；本機產物、不入庫） |
| `templates/` | 專案骨架範本（`*.example`；由 `seed-project.ps1` 剝除後落至專案） |
| `VERSION` | framework 版本號（`seed-project`／`sync-framework` 寫入專案 manifest 的 `version`） |
| `.codelk/rules/`、`AGENTS.md`／`CLAUDE.md`／`GEMINI.md` | 代理規則入口與每次任務必讀的規範（framework 自己改 `.ps1` 時也會遵守） |
| `docs/USER-GUIDE.md` | 本文件 |

> 開新業務專案請用本倉庫的 `seed-project.ps1`。**不要**用母版的 `export-role.ps1 -Role project`：它沒有 `manifest.json` 與 `.codelk/local/`，不能同步；該 profile 僅供母版維護者驗證／測試。

## 前置需求

- Windows PowerShell 5.1+ 或 PowerShell 7+；執行腳本統一用 `pwsh -NoProfile -File <path>` 或 `powershell.exe -NoProfile -File <path>`（**不要**加 `-ExecutionPolicy Bypass`）。
- Git。
- 在 PATH 中：`claude`、`codex`、`gemini`、`code`（或 `Code.exe`）。
- 若要用 `sync-shared.ps1`，另需一份 shared 派發目錄（由母版 `export-role.ps1 -Role shared` 派生；不需版控，改母版後重新派生覆蓋即可）。

---

## 步驟 1：播種新的業務專案

**目的**：產生一個帶 `manifest.json`、`.codelk/local/`、三工具初始殼與首次渲染的乾淨專案。

```powershell
pwsh -NoProfile -File scripts/seed-project.ps1 -TargetDir E:\MyProject
```

若已有 shared 目錄，可加 `-SharedDir <shared>` 播種後立即同步共用資產（輸出多一行 `Shared     : synced (<shared>)`）。

預期輸出（數字依版本而異）：

```text
Target     : E:\MyProject
Framework  : E:\Codelk\dist\framework (v0.1.0)
Templates  : 24
Managed    : 8 file(s)
Manifest   : .codelk/manifest.json (tx-20261225-ab12)
Render     : OK
Shortcuts  : 5 file(s)
```

**驗收**：倒數第二行是 `Render     : OK`、最後一行是 `Shortcuts  : 5 file(s)`（`-NoShortcuts` 時為 `Shortcuts  : skipped`）；`E:\MyProject` 內有 `start-*.ps1`、五支 `start-*.lnk`、`.codelk/bin/`、`.codelk/manifest.json`、`role.json`（`"role": "project"`）、`.codelk/local/secrets.env`、`docs/USER-GUIDE.md` 與 `.codelk/rules/`（`file-naming.md`、`git-tag-policy.md`、`powershell-standards.md` 等）。

**常見卡點**：
- 目標目錄已存在且非空 → 中止；確定清空重建請加 `-Force`（會先清除唯讀屬性；仍有檔案被程式占用時中止並提示關閉該程式）。
- `-FrameworkDir` 不必填（預設為本腳本 `scripts/` 的上一層）；只有 framework 放在別處時才指定。
- `-SharedDir` 不必填；指定時會驗證上游 `role = shared`（不合格在清空目標前中止），並以本 framework 的 `sync-shared.ps1` 同步（寫入 `manifest.shared`、備份、重新渲染）。
- 播種時會呼叫 `.codelk/bin/new-launcher-shortcuts.ps1 -Quiet` 生成五支 `.lnk`（`start-claude.lnk`、`start-codex.lnk`、`start-gemini.lnk`、`start-vs-code.lnk`、`start-vs-code-isolated.lnk`）；捷徑含絕對路徑、不入庫（`.gitignore` 已忽略 `*.lnk`），搬移目錄或換機器後重跑該腳本重建。不想生成可加 `-NoShortcuts`。捷徑生成失敗只印黃色警告，不影響播種結果。
- 播種後請依專案內的 `docs/USER-GUIDE.md` 填金鑰並首次啟動。

**接著**（在專案內，由專案使用者執行）：編輯 `E:\MyProject\.codelk\local\secrets.env`，填入會用到的工具那一組鍵（常見：`ANTHROPIC_BASE_URL`、`ANTHROPIC_AUTH_TOKEN`、`ANTHROPIC_MODEL`、`OPENAI_BASE_URL`、`CODELK_API_KEY`、`CODEX_MODEL`、`GOOGLE_GEMINI_BASE_URL`、`GEMINI_API_KEY`、`GEMINI_MODEL`）；格式 `KEY=VALUE`、UTF-8 無 BOM、值不加引號、`#` 只能整行註解。完整鍵名見母版 `docs/MANUAL.md` 第 5 節。

---

## 步驟 2：同步框架檔到既有專案（通道 1）

**目的**：把本倉庫的 `start-*.ps1` 與 `.codelk/bin/*.ps1` 推送到專案。

```powershell
pwsh -NoProfile -File scripts/sync-framework.ps1 -ProjectDir E:\MyProject
```

**受管檔**：`start-*.ps1`（來源 `templates/start-*.ps1.example`）與 `.codelk/bin/*.ps1`。`templates/` 其他範本不經此通道推送。

**預期輸出（有變更）**：

```text
Mode      : SYNCED
Framework : E:\Codelk\dist\framework (v0.1.0)
Project   : E:\MyProject
TxId      : tx-20261225-xxxx
Written   : 1, Deleted : 0, BackedUp : 1
Managed   : 8 file(s)
```

**預期輸出（無變更）**：

```text
Mode      : UP-TO-DATE
Framework : E:\Codelk\dist\framework (v0.1.0)
Project   : E:\MyProject
Managed   : 8 file(s), no changes
```

**驗收**：`Mode      : SYNCED` 或 `Mode      : UP-TO-DATE`；退出碼 0。

**衝突（中止時印出清單，磁碟不動）**：

```text
CONFLICT  start-codex.ps1 [Local Modified] 磁碟現況 Hash 與 manifest 紀錄不符
ERROR: 同步中止：1 項衝突未覆寫（可用 -Force <relPath> 或 -ForceAll）。磁碟未變更。
```

| 衝突種類 | 意思 |
|---|---|
| `Local Modified` | 磁碟現況 Hash ≠ manifest 紀錄 |
| `Untracked Collision` | 上游新增檔案，但本地已存在未被 manifest 追蹤的同名檔 |
| `Local Deleted` | 受管檔在本地已刪除，但上游仍有 |
| `Upstream Removed + Local Modified` | 上游已移除，但本地檔案曾被修改 |

**處理**：想保留本地修改就自行合併後再同步；要採用上游就 `-Force start-codex.ps1`（可多個，逗號分隔）或 `-ForceAll`。被覆寫的衝突在清單中標為 `OVERRIDE`，輸出多一行 `Overridden: N conflict(s)`。

**卡點**：
- `找不到目標 .codelk/manifest.json；請先執行 seed-project.ps1 初始化專案。` → 目標不是 seed 出來的專案（或可能是母版 `-Role project` 的快照）。
- `上游必須是 framework 倉庫（role = framework）` → `-FrameworkDir` 指到了母版或他庫。
- `專案仍有活躍會話：<tool> (pid N)；請先結束後再執行。` → 先關閉正在跑的工具。
- `目標必須是 project（或 shared）倉庫` → `-ProjectDir` 指錯。

---

## 步驟 3：同步共用資產到專案（通道 2，需要 shared 派發目錄）

**目的**：把 shared 的規則、角色、技能與 `mcp.json` 推送到專案，並自動重建渲染。

**shared 是什麼、怎麼用**：

- shared 是母版的**共用資產派發產物**（不是可執行的業務專案，沒有啟動器／運行殼／`manifest.json`）；由母版 `export-role.ps1 -Role shared` 派生。內容只在母版改，shared 目錄本身不需版控、不要 `git init` 後手改（會與母版漂移）。
- 專案「使用」shared 的方式是**複製**而非連線：本步驟把 shared 的受管資產複製進專案 `.codelk/`，並在專案 `.codelk/manifest.json` 的 `shared` 區塊記下來源名稱／版本／Hash（這就是目前的「訂閱紀錄」）。同步後專案自給自足，shared 移走或離線不影響啟動。
- **第一次同步**＝接上 shared（即使內容相同、`Written : 0` 也會 `SYNCED` 並填入 manifest 的 `shared` 區塊）。
- **shared 之後更新**：在母版改 `.codelk/rules/**` 等 → 重新派生 shared 覆蓋既有目錄 → 對每個專案再跑一次本步驟；有變更 `SYNCED` 並自動重建渲染，沒變 `UP-TO-DATE`。多個專案各跑一次即可；一份 shared 對應多個專案複本，目前 manifest 只有單一 `shared` 區塊（不支援多來源）。
- **回灌**：專案若有可跨專案共享的技能或規則，由母版維護者手動移植回母版 `.codelk/`、驗證、commit，再重新派生 shared；沒有自動回灌腳本（步驟見母版 `docs/MAINTAINING.md`）。同名但內容不同的檔在下次同步會報 `Untracked Collision`。
- shared 目前內容很薄（三份規則、空 `roles/`、`skills/`、`mcp.json`），第一次同步主要會看到 `manifest.shared` 被填上；等你往母版加規則／技能，專案同步後才看得到新增。**技能**（`.codelk/skills/<name>/SKILL.md`）同步進專案後，自動重建會在三工具目錄產生指標 stub（`SKILL stubs` 行）；技能更名／刪除也會同步移除舊 stub。

```powershell
pwsh -NoProfile -File scripts/sync-shared.ps1 -ProjectDir E:\MyProject -SharedDir E:\Codelk-Shared
```

**受管範圍（檔案級白名單）**：`.codelk/rules/**`、`.codelk/roles/**`、`.codelk/skills/**`、`.codelk/agents/**`、`.codelk/commands/**`、`.codelk/settings/mcp.json`（自動排除 `.gitkeep`）。只比對「上游清單 ∪ `manifest.shared.hashes`」，不掃描專案自有檔；不觸碰 shared 自身的 `CLAUDE.md`、`VERSION`、`role.json`、`LICENSE`、`CHANGELOG.md`、`.gitattributes`。`-SourceName` 可指定寫入 `manifest.shared.name` 的名稱。

**預期輸出（成功）**：

```text
Mode      : SYNCED
Shared    : E:\Codelk-Shared (v0.1.0, name=Codelk-Shared)
Project   : E:\MyProject
TxId      : tx-20261225-xxxx
Written   : 2, Deleted : 0, BackedUp : 1
Managed   : 4 file(s)
Render    : OK
```

**驗收**：`Mode      : SYNCED` 且 `Render    : OK`；退出碼 0。

**第一次對播種出的專案執行時**：`seed-project` 已把模板建立的共享檔（`.codelk/settings/mcp.json`、`.codelk/rules/file-naming.md`、`.codelk/rules/git-tag-policy.md`、`.codelk/rules/powershell-standards.md`）記入 `manifest.shared.hashes`，所以不會再因 `mcp.json` 誤報 `Untracked Collision`；若這些檔案與 shared 版本不同，會顯示一般差異（依 `Local Modified` 或正常更新處理）。

**卡點**：
- `Render    : WARNING`（退出碼 1）→ 資產已提交，但 `apply-settings.ps1` 失敗；到專案內手動跑 `.codelk/bin/apply-settings.ps1` 看錯誤。
- `找不到目標 .codelk/manifest.json`、`專案仍有活躍會話`、`上游必須是 shared 倉庫`：同步驟 2。
- `CONFLICT <relPath> [Untracked Collision]`：上游有檔案、本地也有同名檔但**內容不同**且不在 manifest 中；確認要採用上游時加 `-Force <relPath>`。

**回退**：同步前備份在 `<專案>/.codelk/local/backup/<txId>/`（保留最近 5 次，保留目錄結構）；從那裡把檔案複製回原位即可回退。重要變更前請先在專案 commit。

---

## 步驟 4：遷移 0.2.0 舊專案

**目的**：把根目錄散置 `start-*.ps1`、`apply-settings.ps1`、`.env`、`framework.json` 的舊版專案遷成新結構。

```powershell
pwsh -NoProfile -File scripts/migrate-v02.ps1 -ProjectDir E:\OldProject
```

**三階段（冪等，可中斷續跑；狀態在 `.codelk/local/migration-state.json`）**：

| 狀態 | 動作 | 輸出 |
|---|---|---|
| `backed_up` | 備份舊框架檔至 `.codelk/local/legacy-backup/`；從舊設定抽出金鑰寫入 `secrets.env` | `Phase 1    : backed_up (N legacy item(s) backed up, M secret key(s) mapped)` |
| `pending_merge` | 等待人工合併 `secrets.env.conflict.tmp`；刪除 tmp 後重跑即通過 | `Phase 2    : pending_merge resolved (conflictResolved=true)` |
| `verified` | 安裝新骨架、首次渲染、明文機密掃描、提交 manifest、移除 `framework.json` | 見下方成功輸出 |

**預期輸出（完成）**：

```text
Status     : verified
Project    : E:\OldProject
Framework  : v0.1.0 (from v0.2.0)
Manifest   : .codelk/manifest.json (tx-20261225-xxxx)
Scan       : PASS
```

**驗收**：`Status     : verified` 且 `Scan       : PASS`；退出碼 0。

**已完成再跑**：`Status     : verified (already migrated)`，退出碼 0。
**中斷收尾**：manifest 已提交但狀態不是 `verified` → `Status     : verified (manifest already committed; cleanup completed)`。

**卡點**：
- `secrets.env 存在 N 項金鑰衝突；已寫出 secrets.env.conflict.tmp` → 打開 `.codelk/local/secrets.env.conflict.tmp`（值已遮蔽），人工合併到 `.codelk/local/secrets.env`，刪除 tmp 後重跑。
- `安全掃描發現 N 處明文憑證或殘留舊檔（值已遮蔽）` → 依列出的 `SECRET <檔案> line N: <遮蔽值>` 清理該位置後重跑；狀態停在 `pending_merge`，不會提交 manifest。
- Git 歷史提交中掃到幾處金鑰 → 只印黃色警告並記 `historyKeyWarning=true`，不改寫歷史；請自行輪替金鑰。
- 目標為母版或 framework、或存在存活 `activeSessions` → 拒絕執行。

---

## 步驟 5（可選）：寫入全域工具設定

**目的**：讓不經 `start-*.ps1` 啟動的工具（直接開全域 CLI、或在資料夾按右鍵以 VS Code 開啟後於整合終端打 `claude`／`codex`／`gemini`）也能用同一組端點。`start-*.ps1` 的專案隔離模式仍是主要方式。

**前置：先建立金鑰來源**。`install-global.ps1` 預設讀 `<framework>\.codelk\local\secrets.env`，但 `export-role.ps1 -Role framework` 只帶 `templates/.codelk/local/secrets.env.example`，**不會**自動生成這個檔：

```powershell
Copy-Item templates\.codelk\local\secrets.env.example .codelk\local\secrets.env
# 編輯 .codelk\local\secrets.env（KEY=VALUE；被 framework .gitignore 忽略，不入庫）
```

也可以用 `-SecretsPath <path>` 指向任一已播種專案的 `.codelk/local/secrets.env`。

**先預覽（不寫任何檔案或環境變數）**：

```powershell
pwsh -NoProfile -File scripts/optional/install-global.ps1 -Preview
```

預期輸出（每列為 `狀態  目標  說明`，值皆遮蔽）：

```text
UPDATE   .claude/settings.json        ANTHROPIC_BASE_URL, ANTHROPIC_AUTH_TOKEN, ANTHROPIC_MODEL (preview)
UPDATE   .codex/config.toml           model=gpt-6.2-sol, model_providers.codelk.base_url=https://... (preview)
UPDATE   .gemini/settings.json        model.name=gemini-4-neon (preview)
UPDATE   .gemini/.env                 GOOGLE_GEMINI_BASE_URL, GEMINI_API_KEY, GEMINI_MODEL (preview)
UPDATE   env:CODELK_API_KEY           sk-f**** -> sk-f**** (preview)
Preview only - nothing changed.
```

（實際欄位順序與內容依你的 `secrets.env` 而定；無變更的列會是 `UNCHANGED <目標> no changes`。）

**正式寫入（先備份）**：

```powershell
pwsh -NoProfile -File scripts/optional/install-global.ps1
```

預期結尾：

```text
Manifest  : C:\Users\<你>\.codelk-global\manifest.json
Changed   : 5 item(s)
```

**驗收**：輸出只有鍵名與遮蔽值（前 4 碼 + `****`），重跑一次各列皆 `UNCHANGED`（冪等）。

**注意**：合併寫入會保留你自己的其他欄位，但 `install-global.ps1` 管理的鍵（`ANTHROPIC_*`、`model`、`model_provider`、`[model_providers.codelk]`、`model.name`、Gemini `.env` 三鍵、`CODELK_API_KEY`）會被覆蓋成 `secrets.env` 的值。若機器上已有手工維護的全域設定，**必先看 `-Preview` 差異**；`-Uninstall` 會連 User 環境變數 `CODELK_API_KEY` 一起還原（不是只刪檔）。生效範圍是本機、本 Windows 使用者。

**寫入對象**：`%USERPROFILE%\.claude\settings.json`（`env`：`ANTHROPIC_BASE_URL`、`ANTHROPIC_AUTH_TOKEN`、`ANTHROPIC_MODEL`）、`%USERPROFILE%\.codex\config.toml`（頂層 `model`、`model_provider = "codelk"` 與 `# CODELK:MANAGED:START/END` 區塊內 `[model_providers.codelk]`）、`%USERPROFILE%\.gemini\settings.json`（`model.name`）、`%USERPROFILE%\.gemini\.env`（`GOOGLE_GEMINI_BASE_URL`、`GEMINI_API_KEY`、`GEMINI_MODEL`）與 User 環境變數 `CODELK_API_KEY`（`-SkipEnvVar` 略過）。所有檔案皆合併寫入、保留使用者自訂欄位。

**其他參數**：`-SecretsPath <path>`（金鑰來源，預設為本腳本往上兩層 repo 根的 `.codelk/local/secrets.env`）、`-TargetHome <path>`（測試用目標家目錄）。

**還原**：

```powershell
pwsh -NoProfile -File scripts/optional/install-global.ps1 -Uninstall -Preview   # 先看會還原什麼
pwsh -NoProfile -File scripts/optional/install-global.ps1 -Uninstall           # 依 manifest 還原
```

預期結尾 `Uninstall done.`；安裝後被修改的項目會回報 `SKIP` 並保留 manifest，需加 `-Force` 才強制還原。
**卡點**：`Uninstall incomplete: N item(s) kept.` → 有項目安裝後被改過；確認差異後再加 `-Force`。備份與狀態在 `%USERPROFILE%\.codelk-global\`。

---

## 步驟 6：發版與檢查

**改了任何 `.ps1` / `.ps1.example` 後**（兩者都要退出碼 0）：

```powershell
pwsh -NoProfile -File <母版>\.codelk\scripts\lint-ps.ps1 -Root <framework 倉庫根>
powershell.exe -NoProfile -File <母版>\.codelk\scripts\lint-ps.ps1 -Root <framework 倉庫根>
```

預期：`Scanned N file(s), 0 issue(s).`（framework 倉庫的 `.codelk/scripts/` 目前不含 `lint-ps.ps1`，需用母版的；新播種的專案已內建 `.codelk/scripts/lint-ps.ps1`。此即 `powershell-standards.md` §5 的 fallback）。

**發版**：更新 `VERSION`（framework 與 shared 共用同一版號來源）並記 `CHANGELOG.md`；同步器會把新版本寫入專案 `manifest.json`。

**鐵律**：不要手動修改專案內由 framework 管理的 `start-*.ps1` 與 `.codelk/bin/*.ps1`——同步時會被視為 `Local Modified` 衝突。腳本規範（UTF-8 with BOM + LF、`#Requires -Version 5.1`、禁用 `Get-Content`／`Set-Content`／`Out-File`、外部檔 UTF-8 無 BOM、`-LiteralPath`）見本倉庫（與母版同步）`.codelk/rules/powershell-standards.md`。

---

## 常見問題

| 訊息 | 處理 |
|---|---|
| `上游必須是 framework 倉庫（role = framework）` | 確認在 framework 倉庫執行，或 `-FrameworkDir` 指向正確根目錄 |
| `找不到目標 .codelk/manifest.json；請先執行 seed-project.ps1 初始化專案。` | 目標尚未播種 |
| `同步中止：N 項衝突未覆寫...磁碟未變更` | 看 `CONFLICT <relPath> [Kind]`；要採用上游就加 `-Force <relPath>` 或 `-ForceAll`，否則自行合併後重跑 |
| `CONFLICT <relPath> [Untracked Collision]` | 本地已有同名的未追蹤檔且內容與上游不同；確認採用上游就加 `-Force <relPath>` |
| `專案仍有活躍會話` | 先關閉正在執行的工具（`start-*.ps1` 的會話） |
| `取得鎖逾時：目前由 <op>（pid N）持有` | 另一支腳本仍在執行；等它結束或確認後結束該 PID |
| `secrets.env 存在 N 項金鑰衝突...` | 合併 `secrets.env.conflict.tmp` 到 `secrets.env`、刪除 tmp、重跑 `migrate-v02.ps1` |
| `安全掃描發現 N 處明文憑證或殘留舊檔` | 依訊息列出的位置清理後重跑 |
| `Uninstall incomplete: N item(s) kept.` | 安裝後被改過；確認差異後加 `-Force` 還原 |
| `找不到金鑰來源：...`（install-global） | 先建立 `.codelk/local/secrets.env`，或以 `-SecretsPath` 指定 |