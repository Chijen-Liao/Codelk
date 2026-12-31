# Codelk 起手路徑：從母版到下一個可執行的專案

> 對象：第一次從 GitHub 取得 Codelk 母版、想建立自己的業務專案的人。
> 這份文件只走一條主線：完成後你會有一個可以執行 `start-*.ps1` 的業務專案。
> 完整參考手冊見 [docs/MANUAL.md](MANUAL.md)；framework 端的操作見 [docs/framework/USER-GUIDE.md](framework/USER-GUIDE.md)。

## 命名約定（快速辨識讀者）

| 命名 | 主要讀者 | 例子 |
|---|---|---|
| 全大寫 | 人 | `README.md`、`GETTING-STARTED.md`、`MANUAL.md`、`DERIVATION.md`、`ARCHITECTURE.md`、`STRUCTURE.md`、`USER-GUIDE.md` |
| 全小寫 kebab-case | 代理 | `.codelk/rules/powershell-standards.md`、`.codelk/rules/file-naming.md` |
| 工具強制（例外，維持大寫） | 代理入口 | `AGENTS.md`、`CLAUDE.md`、`GEMINI.md`、`SKILL.md` |
| 不在此限 | 工作產物／模板／設定 | `plans/`、`reports/`、`templates/**`、`.json`／`.ps1` |

大小寫只是輔助訊號；真正的區隔是目錄：`docs/`（人）對 `.codelk/`（代理）；`.codelk/rules/` 是每次任務必讀的強制規範，`.codelk/docs/` 是按需查閱的長文契約。

## 先講清楚：你手上的母版不是執行環境

你下載到的目錄是**母版**，`role.json` 內的 `"role"` 是 `template`。母版是原料庫，只允許執行
`scripts/export-role.ps1` 來派生角色倉庫；在母版根目錄執行 `seed-project.ps1`、`sync-framework.ps1`、
`sync-shared.ps1`、`.codelk/bin/apply-settings.ps1`、`.codelk/bin/sync-models.ps1` 或任一
`start-*.ps1`，都會被「母版防護」拒絕。

起手順序是：**派生 framework（必要）與 shared（可選）→ 用 framework 播種業務專案 → 填入金鑰 →
渲染並啟動**。請不要在母版根目錄直接跑業務工具。（母版維護者要驗證新增的規則／技能，也不是在母版根目錄啟動 CLI，而是派生＋播種暫存專案後驗證；見 [docs/MAINTAINING.md](MAINTAINING.md) 步驟 5 與「回灌 shared 資產到母版」。）

## 前置需求

- PowerShell 5.1+ 或 PowerShell 7+。所有指令統一用 `pwsh -NoProfile -File <path>` 或
  `powershell.exe -NoProfile -File <path>`，**不要**加 `-ExecutionPolicy Bypass`。
- Git。
- 要在 PATH 中的工具 CLI：`claude`、`codex`、`gemini`、`code`（或 `Code.exe`）。

## 步驟 1：取得母版

建議使用 git clone（日後可用 `git pull` 更新母版）：

```powershell
git clone <母版倉庫 URL> Codelk
```

用 ZIP 解壓也可以（`export-role.ps1` 對非 Git 工作樹有檔案系統 fallback），但日後更新要重新下載。

**驗收**：母版根目錄有 `role.json`（`"role": "template"`）與 `scripts/export-role.ps1`。

## 步驟 2：派生 framework

在母版根目錄執行：

```powershell
pwsh -NoProfile -File scripts/export-role.ps1 -Role framework
```

預期輸出（數字依版本而異）：

```text
Role      : framework
Output    : E:\Codelk\dist\framework
Copied    : 49 file(s) (+ role.json)
Skipped   : 37 source file(s)
RootMaps  : 2 file(s)
Audit     : PASS
```

**驗收**：`dist/framework/scripts/seed-project.ps1` 存在，且最後一行是 `Audit     : PASS`。

**常見卡點**：目標目錄已存在且非空時會中止；確定重建請加 `-Force`（會先清空目標目錄）。

## 步驟 3（可選，但建議）：派生 shared

shared 是母版的**共用資產派發產物**（對應 v9 的 Codelk-Ecosystem）：把跨專案共用的規則、角色、技能與 MCP 定義集中由母版維護，再派生成的 shared 供 `sync-shared.ps1` 當上游。它不是可執行的業務專案（沒有啟動器、三工具運行殼與 `.codelk/local/`），也**不需要獨立版控**——內容只在母版改，改完重新派生覆蓋即可。

```powershell
pwsh -NoProfile -File scripts/export-role.ps1 -Role shared
```

**專案如何「使用」shared（複製，不是連線）**：`sync-shared.ps1` 把 shared 的受管資產（`.codelk/rules/**`、`.codelk/roles/**`、`.codelk/skills/**`、`.codelk/agents/**`、`.codelk/commands/**`、`.codelk/settings/mcp.json`）**複製**到專案自己的 `.codelk/`，並把來源名稱／版本／Hash 寫入專案的 `.codelk/manifest.json` 的 `shared` 區塊。同步完成後專案自給自足，shared 目錄移走或離線都不影響專案啟動。

不派生 shared 也能起步：播種出的專案會自帶三份共用規則與空的 `mcp.json`；之後要接上 shared 見步驟 7「接 shared／接收 shared 更新」。

## 步驟 4：播種業務專案

```powershell
pwsh -NoProfile -File dist/framework/scripts/seed-project.ps1 -TargetDir E:\MyProject
```

`-FrameworkDir` 不必填，預設就是 `dist/framework`。若已派生 shared（步驟 3），可加 `-SharedDir E:\Codelk\dist\shared`（或你自己的 shared 路徑），播種後立即接上 shared（等同再跑一次 `sync-shared.ps1`，輸出多一行 `Shared     : synced (<shared>)`）。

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

（加 `-SharedDir` 時在 `Render` 與 `Shortcuts` 之間多一行 `Shared     : synced (...)`。）

**驗收**：`E:\MyProject` 有 `start-*.ps1`、`.codelk/bin/`、`.codelk/manifest.json`、`role.json`
（`"role": "project"`）、`.codelk/local/secrets.env`、`docs/USER-GUIDE.md` 與五支啟動器捷徑
（`start-claude.lnk`、`start-codex.lnk`、`start-gemini.lnk`、`start-vs-code.lnk`、
`start-vs-code-isolated.lnk`）；倒數第二行是 `Render     : OK`、最後一行是 `Shortcuts  : 5 file(s)`。
捷徑是本機產物（含絕對路徑，已被 `.gitignore` 忽略），不想生成可加 `-NoShortcuts`（最後一行變
`Shortcuts  : skipped`）；搬移目錄或換機器後重跑
`pwsh -NoProfile -File .codelk/bin/new-launcher-shortcuts.ps1` 重建。

> **不要**改用 `export-role.ps1 -Role project` 當新專案起點。它的產出雖然也是 `role = project`，
> 但沒有 `.codelk/manifest.json` 與 `.codelk/local/`，不能直接使用，也不能接收同步。
> 兩者差別見本文末「派生 vs 播種」。
>
> 目標目錄非空時需加 `-Force`；目標不可指向母版。`-Force` 清空目錄前會先清除唯讀屬性（Codex CLI 的 `.codex/.tmp/plugins` 會留下唯讀的 git pack 檔）；若目標內有檔案正被程式（VS Code／Codex／終端機）開著，仍會清不掉並中止，請先關閉該程式。

## 步驟 5：填入金鑰

編輯 `E:\MyProject\.codelk\local\secrets.env`（該檔不入庫）。格式 `KEY=VALUE`、UTF-8 無 BOM、
一行一組、值不加引號、`#` 開頭為註解。只填你會用到的工具那一組即可：

| 工具 | 鍵 |
|---|---|
| Claude Code | `ANTHROPIC_BASE_URL`、`ANTHROPIC_AUTH_TOKEN`、`ANTHROPIC_MODEL` |
| Codex CLI | `OPENAI_BASE_URL`、`CODELK_API_KEY`（或 `OPENAI_API_KEY`）、`CODEX_MODEL`（或 `OPENAI_MODEL`） |
| Gemini CLI | `GOOGLE_GEMINI_BASE_URL`、`GEMINI_API_KEY`、`GEMINI_MODEL` |
| 其他 | `OLLAMA_BASE_URL`（只給 `sync-models`）、`ANTHROPIC_API_KEY`（備援） |

金鑰只能放在這個檔；不要寫進 `mcp.json`、腳本或任何 `.md`。完整鍵名與消費端見
[MANUAL.md 第 5 節](MANUAL.md#5-準備金鑰secretsenv)。

## 步驟 6：第一次渲染與啟動

在專案根目錄執行：

```powershell
pwsh -NoProfile -File .codelk/bin/apply-settings.ps1
```

確認 `AGENTS.md`、三工具 `MCP`、`SKILL stubs`、`AGENTS/CMDS`、`MODELS`、`rulesIndex`、`render` 都是 `UNCHANGED`（剛播種完應如此）且最後一行是 `Mode        : full` 後，再啟動工具。**日常啟動**是不帶參數的互動式工作階段（或直接雙擊專案根目錄的 `start-*.lnk` 捷徑，不必開 PowerShell）：

```powershell
pwsh -NoProfile -File start-claude.ps1
pwsh -NoProfile -File start-codex.ps1
pwsh -NoProfile -File start-gemini.ps1
pwsh -NoProfile -File start-vs-code.ps1
```

**一次性驗證（冒煙測試）** 是另一回事：送一句 prompt、等 CLI 回覆、立即結束。各 CLI 的非互動旗標不同，不能照抄：

| 工具 | 一次性驗證指令 | 說明 |
|---|---|---|
| Claude Code | `pwsh -NoProfile -File start-claude.ps1 -p "Reply with exactly OK"` | `-p` 即 `--print`（非互動） |
| Codex CLI | `pwsh -NoProfile -File start-codex.ps1 exec "Reply with exactly OK"` | 非互動是子命令 `exec`；**`-p` 在 Codex 是 `--profile`**（載入設定檔層），不是 prompt。專案尚未 `git init` 時，`start-codex.ps1` 會自動在 `exec` 後補 `--skip-git-repo-check`（Codex CLI 只把 Git 倉庫視為受信任目錄） |
| Gemini CLI | `pwsh -NoProfile -File start-gemini.ps1 -p "Reply with exactly OK"` | `-p` 即 `--prompt`（headless） |
| VS Code | 無一次性模式 | 驗收看視窗是否開啟、環境變數是否為專案隔離值 |

啟動器把 `-File` 之後的參數原樣轉發給 CLI，旗標語意以各 CLI 為準。

`start-vs-code.ps1` 預設模式要求目前沒有既存 `Code` 進程；若已開著其他 VS Code，互動式環境會詢問
`要改用隔離實例（-IsolatedProfile）開啟嗎？[Y/n]`，答 `Y` 即改以 `--user-data-dir` 開獨立實例
（設定檔放在 `.codelk/local/vscode-user-data`）。也可直接指定
`pwsh -NoProfile -File start-vs-code.ps1 -IsolatedProfile`（或 `-UserDataDir <dir>` 自訂目錄），
或雙擊 `start-vs-code-isolated.lnk`。

**預期**：`apply-settings.ps1` 印出 `AGENTS.md`、三工具 `MCP`、`SKILL stubs`、`AGENTS/CMDS`、`MODELS`、`rulesIndex`、`render` 的
`UPDATED`／`UNCHANGED` 行與 `Mode        : full`（剛播種完應全為 `UNCHANGED`）；一次性驗證指令回覆 `OK`
且退出碼 0。結束後 `.codelk/local/render-state.json` 的 `activeSessions` 應為 `[]`。

## 步驟 7：收尾與接下來

- 建議在專案根目錄 `git init`；專案的 `.gitignore` 已根錨定忽略 `/.codelk/local/`、`/.claude/`、
  `/.codex/`、`/.gemini/`，並忽略本機產物 `*.lnk`。`git init` 之後 Codex CLI 才會把專案根視為受信任目錄；未 `git init` 時 `start-codex.ps1 exec ...` 會自動補 `--skip-git-repo-check`，但 VS Code 整合終端直接打 `codex` 仍建議先 `git init`（或在該終端用 `codex --skip-git-repo-check`）。
- 若要把 framework 長期保留成獨立倉庫，重新派生時請用
  `pwsh -NoProfile -File scripts/export-role.ps1 -Role framework -OutDir E:\Codelk-VS`，
  把輸出放到母版之外；預設的 `dist/` 被 `.gitignore` 忽略，且 `-Force` 會清空重建。（shared 不需長期保留：它只是派發用產物，放到固定目錄重新派生覆蓋即可。）
- 日常操作看專案內的 `docs/USER-GUIDE.md`（規則／MCP 變更要跑 `apply-settings.ps1`；
  模型清單用 `.codelk/bin/sync-models.ps1`）。
- **接 shared／接收 shared 更新**（由 framework 倉庫執行；`<shared>` 是母版最新派生的 shared 路徑，例如 `E:\Codelk-Shared` 或 `dist\shared`；它只是派發產物、不需版控，每次改母版後重新派生覆蓋即可）：

  ```powershell
  pwsh -NoProfile -File scripts/sync-shared.ps1 -ProjectDir E:\MyProject -SharedDir <shared>
  ```

  - **第一次同步＝接上 shared**：把 shared 的共用規則／角色／技能／`mcp.json` 複製進專案的 `.codelk/`，並在 `.codelk/manifest.json` 的 `shared` 區塊記下 `name`、`source`、`version`、`hashes`（這是目前唯一的「訂閱紀錄」）。內容與專案既有檔相同時 `Written : 0`，仍會顯示 `SYNCED` 並填上 manifest。
  - **之後 shared 更新**：在**母版**改 `.codelk/rules/**` 等並 commit → 重新派生 shared（`pwsh -NoProfile -File scripts/export-role.ps1 -Role shared`；固定路徑可加 `-OutDir E:\Codelk-Shared -Force`）→ 對每個已接上 shared 的專案再跑一次同一條 `sync-shared.ps1`。有變更會 `SYNCED` 並自動重建 `AGENTS.md` 與三工具設定（`Render : OK`）；沒變會 `UP-TO-DATE`。多個專案各自跑一次即可。**不要**把 shared 目錄 `git init` 後手改，否則母版與 shared 會兩邊漂移。
  - **專案技能／規則回灌母版（手動）**：專案在 `.codelk/skills/<name>/` 或 `.codelk/rules/` 寫出可跨專案共享的內容後，由母版維護者手動移植回母版 `.codelk/`、驗證、commit，再重新派生 shared 供其他專案 `sync-shared`。沒有自動回灌腳本；步驟見 `docs/MAINTAINING.md`「回灌 shared 資產到母版」。若專案先建了與母版同名但內容不同的檔，下一次 `sync-shared` 會報 `Untracked Collision`（需自行合併或 `-Force <relPath>`）。
  - **專案自有檔不受影響**：`.codelk/rules/domain-rules.md`、`.codelk/rules/project-rules.md` 等不在 shared 受管清單，不會被覆蓋或刪除；專案手改過 shared 受管檔則會以 `CONFLICT ... [Local Modified]` 中止（磁碟不動），確認要採用 shared 版時加 `-Force <relPath>`。
  - `seed-project` 已把模板建立的共享檔（`mcp.json`、`file-naming.md`、`git-tag-policy.md`、`powershell-standards.md`）記入 `manifest.shared.hashes`，首次同步不會誤報 `Untracked Collision`。
- 母版更新後：重新派生 framework，再在 framework 倉庫執行
  `pwsh -NoProfile -File scripts/sync-framework.ps1 -ProjectDir E:\MyProject`。
- 其他工具：`scripts/optional/install-global.ps1 -Preview`（可選全域設定）、
  `scripts/migrate-v02.ps1 -ProjectDir <舊專案>`（0.2.0 遷移）。
- 母版文件採用全大寫命名（`MANUAL.md`、`DERIVATION.md`）；代理規範在 `.codelk/` 內使用小寫
  （例如 `.codelk/rules/powershell-standards.md`、`.codelk/rules/file-naming.md`），不要混淆。

## 派生 vs 播種：為什麼新專案只能用 seed-project

| 項目 | 派生 `export-role.ps1 -Role project` | 播種 `seed-project.ps1 -TargetDir <path>` |
|---|---|---|
| 做什麼 | 從母版裁切一份 project 角色的倉庫 | 用 framework 的模板組裝一個新的可執行專案 |
| 上游 | 母版 | framework 倉庫（`role = framework`） |
| 產出 `role.json` | `role = project`、`name = Codelk` | `role = project`、`name = Codelk-Project` |
| `.codelk/manifest.json` | 沒有 | 有（framework 區塊 8 個受管檔的 SHA-256） |
| `.codelk/local/` 與 `secrets.env` 範本 | 沒有 | 有（含 `secrets.env`、`models-cache.json`、`render-state.json`） |
| `.claude/`、`.codex/`、`.gemini/` 初始殼 | 沒有（母版這三個目錄不入版控，派生不會帶走） | 有 |
| `AGENTS.md` 受控區塊 | 仍是未渲染的占位註解 | 已由 `seed-project` 首次渲染 |
| 能否 `sync-framework` / `sync-shared` | 不能（同步器先找 manifest 就中止） | 能 |
| 帶出的母版維護文件 | 有 `ARCHITECTURE.md`、`STRUCTURE.md`、`CHANGELOG.md`、`plans/`、`reports/` 等 | 沒有 |
| 定位 | 母版維護者驗證／測試用的布局；**不是開新專案的方法** | **唯一**開新專案的方式 |

兩個產出的 `role` 都叫 `project`，但只有播種的那一份是乾淨、可執行、可持續同步的業務專案。