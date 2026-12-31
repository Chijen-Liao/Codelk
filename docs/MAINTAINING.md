# Codelk 母版維護者手冊

> 對象：維護本倉庫（**母版**，`role.json` 的 `"role": "template"`）的人。
> 第一次使用母版、想建立業務專案的人請看 [docs/GETTING-STARTED.md](GETTING-STARTED.md)；完整功能參考見 [docs/MANUAL.md](MANUAL.md)。
> 這份文件只講「在母版裡改東西 → 驗證 → 發佈」的循環。

## 先理解：母版不是執行環境

- 母版是**原始碼倉庫**，只允許執行 `scripts/export-role.ps1` 派生角色倉庫。`seed-project.ps1`、`sync-framework.ps1`、`sync-shared.ps1`、`.codelk/bin/apply-settings.ps1`、`.codelk/bin/sync-models.ps1` 與 `start-*.ps1` 在母版根目錄都會被「母版防護」（`role = template`）拒絕。
- 母版根目錄有 `start-*.ps1` 與 `.codelk/`，但**沒有** `.codelk/manifest.json`、沒有 `.codelk/local/secrets.env`，也不需要金鑰。
- **沒有隔離啟動器、沒有渲染產物**：`apply-settings.ps1` 在母版不執行，所以母版 `AGENTS.md` 的 `<!-- CODELK:MANAGED:START/END -->` 區塊永遠是占位註解；規則索引（`**規則索引**` 底下的項目）在母版與 `templates/framework/AGENTS.md.example` 中**手動維護**。新播種的專案才會由 `apply-settings.ps1` 自動生成受控區塊。
- **母版的 agent 入口仍在**：根目錄 `AGENTS.md`、`CLAUDE.md`（`@AGENTS.md`）、`GEMINI.md` 都在版控內；代理規範在 `.codelk/rules/`（`powershell-standards.md`、`file-naming.md`、`git-tag-policy.md`）。維護母版時直接在此目錄開 agent 即可（需要端點／金鑰時見下方「可選：用全域設定…」）。
- `.codelk/rules/*.md` 是「每次任務必讀」的強制規範（`apply-settings` 自動掃描並列出）；`.codelk/docs/*.md` 是「按需查閱」的長文契約。新增規範時先判斷屬於哪一類。
- `.claude/`、`.codex/`、`.gemini/` 被 `.gitignore` 根錨定忽略、**不入庫**；你本機可以有這些目錄供 agent 使用，但不會被提交，也不會被派生帶走。母版因此沒有「三工具運行殼」——那是 `project` 角色的事。

## 一次性的環境準備

1. 取得母版：`git clone <URL> Codelk`（或下載 ZIP）。
2. 確認 PowerShell 5.1+ 或 PowerShell 7+；執行腳本統一用 `pwsh -NoProfile -File <path>` 或 `powershell.exe -NoProfile -File <path>`，**禁止** `-ExecutionPolicy Bypass`。
3. 確認 Git；建議設定好 `user.name` / `user.email`。
4. （可選）母版根目錄直接開 agent 即可，不需要 `secrets.env`、不需要啟動器。

### 可選：用全域設定讓「直接開的 CLI／VS Code」拿到端點

母版不能用 `start-*.ps1` 隔離啟動器（被母版防護拒絕），也沒有 `.codelk/local/secrets.env`。若希望在母版資料夾按右鍵 → **以 VS Code 開啟**、直接在整合終端打 `claude`／`codex`／`gemini` 時也能使用模型閘道，可把 framework 倉庫的 `scripts/optional/install-global.ps1` 跑一次，把端點與金鑰寫入目前 Windows 使用者的全域設定：

```powershell
# 1. 派生 framework 並放到母版之外（install-global.ps1 在 framework 倉庫內）
pwsh -NoProfile -File scripts/export-role.ps1 -Role framework -OutDir E:\Codelk-VS

# 2. 建立金鑰來源（export-role 不會自動生成這個檔）
Copy-Item E:\Codelk-VS\templates\.codelk\local\secrets.env.example E:\Codelk-VS\.codelk\local\secrets.env
#    編輯 E:\Codelk-VS\.codelk\local\secrets.env（KEY=VALUE；該檔被 framework .gitignore 忽略，不入庫）

# 3. 先預覽，確認會改哪些鍵；再正式寫入（會先備份到 %USERPROFILE%\.codelk-global\）
pwsh -NoProfile -File E:\Codelk-VS\scripts\optional\install-global.ps1 -Preview
pwsh -NoProfile -File E:\Codelk-VS\scripts\optional\install-global.ps1
```

- 寫入對象是**目前 Windows 使用者**的 `%USERPROFILE%\.claude\settings.json`、`.codex\config.toml`、`.gemini\settings.json`、`.gemini\.env` 與 User 環境變數 `CODELK_API_KEY`（細節見 [MANUAL.md 第 11 節](MANUAL.md#11-可選全域設定install-globalps1)）。它是合併寫入，但 `install-global.ps1` 管理的那些鍵（`ANTHROPIC_*`、`model`、`model_provider`、`[model_providers.codelk]`、`model.name`、Gemini `.env` 三鍵、`CODELK_API_KEY`）會被覆蓋成 `secrets.env` 的值。
- **先 `-Preview`**；若機器上已有手工維護的全域設定，對照差異再決定是否寫入。`-Uninstall` 會依 manifest 還原（包含 User 環境變數 `CODELK_API_KEY`，不是只刪檔）。
- 生效範圍是本機、本 Windows 使用者：換機器或換賬戶要重跑一次。
- **右鍵 → VS Code 開啟母版**只是一個普通 VS Code 工作區，沿用全域設定；它**不是** `start-vs-code.ps1`——沒有隔離環境變數、沒有 `activeSessions` 登記、不會擋既有的 VS Code 進程。`start-vs-code.ps1` 只屬於 `project` 角色。
- 母版仍然沒有 `apply-settings.ps1` 渲染：`AGENTS.md` 規則索引仍手動維護；驗證仍走下面的「步驟 5：自我驗證」。

## 日常維護循環

### 步驟 1：定位與閱讀

開始前先看：

- [AGENTS.md](../AGENTS.md)（母版規則索引）與 `.codelk/rules/` 的強制規範
- [docs/MAINTAINING.md](MAINTAINING.md)（本文件）
- [docs/DERIVATION.md](DERIVATION.md)（`role.json` 與派生契約）
- [STRUCTURE.md](../STRUCTURE.md)（目錄地圖與角色歸屬）

### 步驟 2：判斷改動屬於哪個角色

每個檔案屬哪個 profile 由 [role.json](../role.json) 的 `owns`／`excludes` 決定；改錯位置等於白改。常用對照：

| 你想改什麼 | 改哪裡 | 會怎麼被帶走 |
|---|---|---|
| 角色切分、 owns／excludes | 根目錄 `role.json` | 派生規則；改完重派生驗證 |
| 派生器本身 | `scripts/export-role.ps1` | 僅母版（三 profile 皆 excludes） |
| 母版自我驗證腳本 | `scripts/maintainer/verify-master.ps1` | 僅母版（三 profile 皆 excludes） |
| 播種器、同步器、遷移器、全域設定器 | `scripts/*.ps1`（`optional/` 除外） | framework profile → framework 倉庫 |
| 專案骨架範本（`AGENTS.md`、`start-*.ps1`、`.codelk/*`、`.claude/.codex/.gemini` 初始設定…） | `templates/framework/**` | framework profile 的 `templates/` → `seed-project.ps1` 落至新專案 |
| 共用規則與規範（每次任務必讀） | `.codelk/rules/**`（`file-naming.md`、`git-tag-policy.md`、`powershell-standards.md`）、`.codelk/roles/**`、`.codelk/skills/**`、`.codelk/agents/**`、`.codelk/commands/**`、`.codelk/settings/mcp.json` | shared profile 與 **framework** profile 都會帶走（`role.json` 的 framework owns 已含 `.codelk/rules/**` 與 `AGENTS.md`）；project 由 `sync-shared` 與模板取得 |
| 業務專案用的文件範本 | `templates/project/**` | project profile 的 `templates/` |
| 給代理按需查閱的長文契約 | `.codelk/docs/*.md`（小寫 kebab-case） | project profile 的 `.codelk/docs/`；framework／shared 不含；若也要給新專案，另放 `templates/framework/.codelk/docs/*.md.example` |
| 母版專屬文件（人讀） | `docs/MANUAL.md`、`docs/DERIVATION.md`、`docs/GETTING-STARTED.md`、`docs/MAINTAINING.md` | 不隨任何 profile 帶走 |
| framework／project 的衍生文件 | `docs/framework/USER-GUIDE.md`、`docs/project/USER-GUIDE.md` | 各自 hoist 為該倉庫的 `docs/USER-GUIDE.md` |
| 根目錄人讀文件 | `README.md`、`ARCHITECTURE.md`、`STRUCTURE.md`、`CHANGELOG.md`、`LICENSE` | project profile（framework／shared 另有自己的 rootMaps README） |

**需要特別留意的重複檔**（母版裡同時存在兩份、必須手動保持一致）：

| 檔案 | 另一份在哪 | 用途 |
|---|---|---|
| `start-*.ps1`（根目錄 4 支） | `templates/framework/start-*.ps1.example` | 根目錄給 project profile；`.example` 給 `seed-project` 落成新專案；改動時兩份同步（`start-vs-code.ps1` 與 `.example` 須逐位元一致） |
| `.codelk/rules/*.md`（`file-naming.md`、`git-tag-policy.md`、`powershell-standards.md`） | `templates/framework/.codelk/rules/*.md.example` | 母版／framework／shared 的規則；`.example` 隨播種落至新專案 |
| `.codelk/scripts/lint-ps.ps1` | `templates/framework/.codelk/scripts/lint-ps.ps1.example` | 母版的靜態檢查器；`.example` 隨播種落至新專案 |
| `docs/project/USER-GUIDE.md` | `templates/framework/docs/USER-GUIDE.md.example` | 派生 project 用的版本／播種時的版本（目前內容相同，改動時一起改） |
| `AGENTS.md` | `templates/framework/AGENTS.md.example` | 母版入口（受控區塊為占位）／新專案範本 |
| shared 的 `AGENTS.md` | `templates/framework/AGENTS-shared.md.example` | 僅 shared profile（rootMaps 落根）；播種與遷移時排除，不進業務專案 |

**不會被帶走的東西**：`docs/MANUAL.md`、`docs/DERIVATION.md`、`docs/GETTING-STARTED.md`、`docs/MAINTAINING.md`、`scripts/export-role.ps1`、`scripts/maintainer/`、`dist/`、`plans/`、`reports/`（project 除外）、母版自身的 `AGENTS.md` 等（只在 project profile 帶走）。

### 步驟 3：修改

- 依 `.codelk/rules/powershell-standards.md` 寫 `.ps1`／`.ps1.example`（UTF-8 with BOM + LF、`#Requires -Version 5.1`、禁用 `Get-Content`／`Set-Content`／`Out-File`、外部檔 UTF-8 無 BOM、`-LiteralPath`、CLI shim 規則）。
- 改了 `.codelk/scripts/lint-ps.ps1` 時，同步 `templates/framework/.codelk/scripts/lint-ps.ps1.example`（新專案內建的是這份）；若改了 `.codelk/rules/powershell-standards.md` 的 lint fallback 措辭，也同步 `templates/framework/.codelk/rules/powershell-standards.md.example`。
- 依 `.codelk/rules/file-naming.md` 命名新文件：入口文件全大寫＝人讀；全小寫 kebab-case＝代理讀；`AGENTS.md`／`CLAUDE.md`／`GEMINI.md`／`SKILL.md` 例外維持全大寫。
- 發版前依 `.codelk/rules/git-tag-policy.md`：只在發佈版本時打 annotated tag（`vX.Y.Z`），日常變更留在 `[Unreleased]`。
- **規範的 canonical 與落點**：`powershell-standards.md`、`file-naming.md`、`git-tag-policy.md` 等「每次任務必讀」的短規範放 `.codelk/rules/`（`apply-settings` 會自動索引），並同步 `templates/framework/.codelk/rules/*.example`；`seed-project` 會把模板建立的 `.codelk/settings/mcp.json`、`.codelk/rules/file-naming.md`、`.codelk/rules/git-tag-policy.md`、`.codelk/rules/powershell-standards.md` 記入 `manifest.shared.hashes`，首次 `sync-shared` 不會誤報 `Untracked Collision`。
- 新增母版專屬文件放 `docs/` 根層（不屬任何 profile 的 owns，自然不會被帶走）；要隨派生走的放 `docs/framework/` 或 `docs/project/` 並確認 `role.json` 的 owns。
- 改了母版 `AGENTS.md`／`templates/framework/AGENTS.md.example` 的規則索引時，兩份一起改（母版不會自動渲染）。
- 新增或移除 `templates/framework/**` 下的檔案時要留意：`seed-project.ps1` 會把 `templates/` 全部剝 `.example` 落至新專案（排除 `README*.example`、`AGENTS-shared.md.example`、`.gitignore`、`gitignore.project.example`）；不要把不該進新專案的檔案放進去。
- `.codelk/bin/new-launcher-shortcuts.ps1` 是 framework 管理（由 `seed-project` 複製、`sync-framework` 推送）；改它會影響既有專案的 `.codelk/bin/` 受管檔數（目前 8 個：4 支 `start-*.ps1` + 4 支 `.codelk/bin/*.ps1`）。改 `start-vs-code.ps1` 的參數或訊息時，同步 `docs/MANUAL.md`、`docs/GETTING-STARTED.md`、`docs/project/USER-GUIDE.md` 與 `templates/framework/docs/USER-GUIDE.md.example`。

### 步驟 4：靜態檢查（改了 `.ps1`／`.ps1.example` 必做）

```powershell
pwsh -NoProfile -File .codelk/scripts/lint-ps.ps1
powershell.exe -NoProfile -File .codelk/scripts/lint-ps.ps1
```

兩者都應回傳 `Scanned N file(s), 0 issue(s).`、退出碼 0。

### 步驟 5：自我驗證

母版不能直接跑業務腳本，驗證方式是「派生到暫存目錄再跑」。以下整段序列已封裝成一支母版專用腳本（`scripts/maintainer/verify-master.ps1`；不屬任何 profile 的 `owns`，派生時不會被帶走）：

```powershell
pwsh -NoProfile -File scripts/maintainer/verify-master.ps1
# 或 powershell.exe -NoProfile -File scripts/maintainer/verify-master.ps1
```

它會依序執行「靜態檢查 → 派生 framework／shared／project → 播種暫存專案（`-SharedDir` 接上 shared）→ `apply-settings` 重跑（須全 `UNCHANGED`）→ `sync-framework`／`sync-shared`」，成功時最後一行是 `RESULT    : PASS`、退出碼 0；失敗時列出各項 `FAIL:` 並保留工作目錄（`dist/_verify`）供檢查。常用參數：`-Keep`（保留工作目錄）、`-SkipLint`、`-SkipSync`、`-WorkDir <dir>`、`-Root <dir>`。

需要手動逐步跑時，下面是同一條序列：

> **在母版機器上驗證 ≠ 在母版根目錄啟動 CLI**：母版根目錄的 `start-*.ps1`、`apply-settings.ps1`、`sync-models.ps1` 會被母版防護（`role = template`）拒絕，這是刻意的；母版維護者要驗證新增的規則／技能，走的是下面「派生 → 播種暫存專案 → 同步 → 渲染檢查」這條路（回灌 shared 資產的驗證也一樣，見「回灌 shared 資產到母版」步驟 3）。母版目錄本身只直接開 agent 讀 `AGENTS.md`／`.codelk/rules/`，不使用隔離啟動器與渲染產物。

```powershell
# 1. 派生三個 profile（皆應 Audit : PASS）
pwsh -NoProfile -File scripts/export-role.ps1 -Role framework -Force
pwsh -NoProfile -File scripts/export-role.ps1 -Role shared -Force
pwsh -NoProfile -File scripts/export-role.ps1 -Role project -Force

# 2. 由 framework 播種到暫存目錄（應 Render : OK、Shortcuts : 5 file(s)）
#    可加 -SharedDir dist/shared 播種後立即接上 shared（等同再跑一次 sync-shared.ps1，輸出多一行 Shared : synced）
pwsh -NoProfile -File dist/framework/scripts/seed-project.ps1 -TargetDir dist/_verify -Force
ls dist/_verify/start-*.lnk

# 3. 驗證渲染可重跑且無變更（應全 UNCHANGED 且無黃色警告）
pwsh -NoProfile -File dist/_verify/.codelk/bin/apply-settings.ps1

# 4. （可選）驗證同步器
pwsh -NoProfile -File dist/framework/scripts/sync-framework.ps1 -ProjectDir dist/_verify
pwsh -NoProfile -File dist/framework/scripts/sync-shared.ps1 -ProjectDir dist/_verify -SharedDir dist/shared

# 5. 清理暫存產物（dist/ 已被 .gitignore 忽略）
Remove-Item -LiteralPath dist/_verify -Recurse -Force
```

驗收重點：

- 三個 profile 都印 `Audit     : PASS`；派生結果不含 `scripts/export-role.ps1`，`role.json` 無 `profiles`／`rootMaps`。
- 播種輸出 `Render     : OK`、`Shortcuts  : 5 file(s)`（五支 `start-*.lnk` 存在且被 `git check-ignore` 忽略；`-NoShortcuts` 時為 `Shortcuts  : skipped`）；指定 `-SharedDir` 時多一行 `Shared     : synced (<shared>)`；`.codelk/settings/mcp.json` 為 `{ "mcpServers": {} }`，第一次 `apply-settings` 不應有任何黃色警告；三工具目錄應有 `example-skill/SKILL.md` 指標 stub（`SKILL stubs : UPDATED (1 skill(s), 3 stub(s))`），第二次 `apply-settings` 後全為 `UNCHANGED`。
- 修改涉及文件連結時，檢查所有指向 `docs/MANUAL.md`、`docs/DERIVATION.md`、`docs/GETTING-STARTED.md` 的相對連結仍正確（Windows 不分大小寫，請以 git 的實際檔名為準）。
- 若你改了 `docs/framework/USER-GUIDE.md`／`docs/project/USER-GUIDE.md`，請一併確認 `dist/framework/docs/USER-GUIDE.md` 與 `dist/project/docs/USER-GUIDE.md` 的 hoist 結果。

### 步驟 6：更新版本與變更紀錄

- 更新 `VERSION`（母版／framework／shared 共用同一版號來源）。
- 在 `CHANGELOG.md` 的 `[Unreleased]` 補條目；發版時改成 `## [x.y.z] - YYYY-MM-DD` 並保留比較連結。**不要改寫舊版本的歷史條目**（例如舊檔名）。
- 發版時依 `.codelk/rules/git-tag-policy.md`：只在發佈版本時建立 annotated tag（`git tag -a vX.Y.Z -m "..."`），日常 commit 不打 tag。

### 步驟 7：commit、推送與發佈下游

```powershell
git add -A
git status --short
git commit -m "<type>: <summary>"
git push origin main
git push origin vX.Y.Z      # 若建立了 tag
```

下游更新流程（母版改了之後，既有專案怎麼拿到）：

1. 使用者 `git pull` 母版（或重新下載）。
2. 重新派生 `framework`（與 `shared`）；framework 若要長期保留成獨立倉庫，用 `-OutDir` 放到母版之外（`dist/` 不進版控）。`shared` 只是派發產物，放到固定目錄重新派生覆蓋即可、不需版控。
3. 由 framework 倉庫執行 `sync-framework.ps1` 與 `sync-shared.ps1` 推送到各專案。

**重要限制**：`templates/framework/**` 的改動**只影響之後新播種的專案**；既有專案不會經同步器收到範本變更。既有專案只會收到：

- `sync-framework.ps1` 推送的 `start-*.ps1` 與 `.codelk/bin/*.ps1`
- `sync-shared.ps1` 推送的 `.codelk/rules/**`、`.codelk/roles/**`、`.codelk/skills/**`、`.codelk/agents/**`、`.codelk/commands/**`、`.codelk/settings/mcp.json`

要讓既有專案也收到某個範本檔的變更，得另外改同步器受管範圍或請專案自行處理——目前沒有自動機制。

### 回灌 shared 資產到母版（專案 → 母版，手動移植）

shared 只有模式 A：**母版 `.codelk/` 是唯一真實來源**，shared 目錄只是每次重新派生的派發產物（不 `git init`、不長期手改）。專案若在 `.codelk/skills/<name>/` 或 `.codelk/rules/` 寫出可跨專案共享的技能或規則，由母版維護者**手動移植**回去：

1. **在來源專案驗證**：該技能／規則已在專案內跑過 `apply-settings.ps1`（三工具 stub 正常列出並可觸發），內容屬於「跨專案通用」而非領域或專案專屬。
2. **只複製受管內容到母版**：`.codelk/skills/<name>/`（整個目錄，含附帶檔案）、`.codelk/rules/*.md`、`.codelk/roles/**`（若有）、`.codelk/agents/*.md`、`.codelk/commands/*.md`、`.codelk/settings/mcp.json`（合併，不要覆蓋母版既有 server）。**不要**帶入專案的 `AGENTS.md`、`role.json`、`VERSION`、`CHANGELOG.md`、`.claude/.codex/.gemini`。
3. **母版驗證**：不是直接到母版根目錄啟動 CLI（會被母版防護拒絕）；而是跑「自我驗證」步驟（派生三個 profile → 播種暫存專案（可加 `-SharedDir dist/shared` 一步接上 shared，等同播種後立即跑 `sync-shared.ps1`）→ 確認 `Render : OK`、`SKILL stubs` 行、`Test-RenderFresh` 為 `Fresh=True`），確認移植後的技能在真實專案路徑（shared 派生 → 同步 → 渲染）下可用。
4. **commit 母版**：訊息可註明來源專案與 shared 倉庫的 commit；`CHANGELOG.md` 於 `[Unreleased]` 記一筆。
5. **散佈**：重新派生 shared（`export-role.ps1 -Role shared`）→ 由 framework 端對每個專案跑 `sync-shared.ps1`；其他專案即取得新能力。

注意事項：

- **同名衝突**：若專案自行建了與母版同名的技能／規則且內容不同，下次 `sync-shared` 會報 `Untracked Collision` 並中止（磁碟不動）；需在專案端合併或 `-Force <relPath>` 採用母版版。回灌時盡量沿用專案內的目錄名與路徑。
- **不要回灌領域專屬內容**：單一 shared 會把母版 `.codelk/` 的所有受管內容推給每個專案；保持 `.codelk/` 只有通用的規則與技能。
- **模板與母版 `.codelk/` 是兩條路**：`seed-project` 的預設技能／規則來自 `templates/framework/.codelk/`（例如 `example-skill`），回灌到母版 `.codelk/` 只影響「再派生 shared」，不會讓新播種專案自帶該技能；若希望新專案也有，得另外更新模板（目前沒有自動機制）。
- 沒有自動回灌腳本；移植是一次性的檔案複製＋ commit，`git diff` 即可審核。

## 常見疏失

| 狀況 | 原因 | 處理 |
|---|---|---|
| 在母版跑 `apply-settings`／`start-*` 被拒絕 | 母版防護（`role = template`） | 正常；到派生倉庫或暫存專案驗證 |
| 在母版右鍵開 VS Code 後，整合終端打 `claude`／`codex` 沒拿到端點或要求登入 | 沒有設定全域設定；母版本身沒有 `.codelk/local/secrets.env` 與隔離啟動器 | 照上面「可選：用全域設定…」派生 framework、建立 `.codelk/local/secrets.env` 後跑 `install-global.ps1 -Preview` → 正式寫入 |
| `install-global.ps1` 報 `找不到金鑰來源：...` | framework 倉庫沒有 `.codelk/local/secrets.env`（`export-role.ps1 -Role framework` 只帶 `templates/.codelk/local/secrets.env.example`，不會自動生成） | 複製 `E:\Codelk-VS\templates\.codelk\local\secrets.env.example` 為 `E:\Codelk-VS\.codelk\local\secrets.env` 並填值，或以 `-SecretsPath` 指向任一專案的 `secrets.env` |
| 跑完 `install-global.ps1` 後，原本手動維護的全域設定被改掉 | 合併寫入但會覆蓋它管理的鍵（`ANTHROPIC_*`、`model`／`model_provider`、`[model_providers.codelk]`、`model.name`、Gemini `.env`、`CODELK_API_KEY`） | 事前先跑 `-Preview` 對照；需要時用 `-SecretsPath` 指向等值的 `secrets.env` 讓重跑為 `UNCHANGED`，或用 `-Uninstall` 還原（含 User 環境變數） |
| 改了 `AGENTS.md` 規則索引但新專案沒變 | 忘了同步改 `templates/framework/AGENTS.md.example` | 兩份一起改 |
| 改了根目錄 `start-*.ps1` 但新專案還是舊版 | 忘了同步 `templates/framework/start-*.ps1.example` | 兩份一起改 |
| 播種後沒有 `start-*.lnk` 或捷徑指向舊目錄 | 捷徑是本機產物（`*.lnk` 被 `.gitignore` 忽略、不隨同步器走），或專案被搬移 | 在專案根執行 `pwsh -NoProfile -File .codelk/bin/new-launcher-shortcuts.ps1` 重建；若連生成器都沒有，先在 framework 跑 `sync-framework.ps1` 推送 `.codelk/bin/new-launcher-shortcuts.ps1` |
| 派生後 `Audit` 失敗 | 新檔案命中 excludes 或 `role.json` 規則互相衝突 | 看 `Audit` 錯誤；先修 `role.json` 或檔案位置 |
| 新專案第一次渲染出現 `${EXAMPLE_API_KEY}` 警告 | 把 `mcp.json.example` 改回了範例 server | `templates/framework/.codelk/settings/mcp.json.example` 應維持 `{ "mcpServers": {} }` |
| 提交出現 `.claude/`、`.codex/`、`.gemini/` 或 `.codelk/local/` | 被 `.gitignore` 根錨定忽略的本地執行期目錄不應入庫 | 從索引移除並確認 `.gitignore` 仍生效 |
| `git status` 有 `dist/` | `dist/` 被忽略，不應出現 | 確認沒有 `-f` 強制加入 |
| 文件改了名稱但舊連結失效 | Windows 不分大小寫掩蓋錯誤，GitHub 上會 404 | 用 `git grep` 搜舊檔名，全部改掉 |

## 已知缺口（待決）

- **`.codelk/scripts/lint-ps.ps1` 已放入模板**（`templates/framework/.codelk/scripts/lint-ps.ps1.example`）：新播種專案內建 `.codelk/scripts/lint-ps.ps1`，可直接在專案根執行 `pwsh -NoProfile -File .codelk/scripts/lint-ps.ps1`。`templates/framework/.codelk/` 仍非 framework owns（framework 自己不含 `lint-ps.ps1`），改 lint 時請以母版 `.codelk/scripts/lint-ps.ps1` 為 canonical 並同步模板 `.example`。framework 派生倉庫（或舊版播種專案）沒有該檔時，依 `.codelk/rules/powershell-standards.md` §5 的 fallback，用母版腳本加 `-Root <倉庫根>`。
- **既有專案（`24b029f` 之前播種）沒有 `.codelk/scripts/lint-ps.ps1`**：`sync-framework`／`sync-shared` 都不推送它；需要時從母版複製，或依 `powershell-standards.md` §5 用母版腳本加 `-Root`。目前決定不為 lint 擴張同步器受管清單。
- **`.codelk/rules/powershell-standards.md` 已放入模板**（`templates/framework/.codelk/rules/powershell-standards.md.example`），新播種專案會內建；`seed-project` 也把它記入 `manifest.shared.hashes`。
- **手動一致的兩份 project USER-GUIDE 已對齊**：`docs/project/USER-GUIDE.md` 與 `templates/framework/docs/USER-GUIDE.md.example` 目前內容完全相同（`diff` 無差異），兩處各自說明來源；改動時仍需一起改（見上面「重複檔」表）。
- **母版 `AGENTS.md` 的規則索引手動維護**：因 `apply-settings.ps1` 不在母版執行，受控區塊維持占位；這是設計取捨，不要嘗試繞過母版防護。
- **框架派生的 `AGENTS.md`／`.codelk/rules/**`**：已納入 framework owns（讓改 `.ps1` 的代理能看到規則）；`sync-framework` 受管檔仍只同步 `start-*.ps1` 與 `.codelk/bin/*.ps1`，所以既有專案的 `AGENTS.md` 由專案自行維護，不會被同步覆寫。