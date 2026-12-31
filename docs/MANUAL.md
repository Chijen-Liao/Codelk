# Codelk 操作手冊（母版總手冊）

> 定位：**母版維護者與首次接觸 Codelk 體系的人的完整操作手冊**。位於 `docs/` 根層，比照 [docs/DERIVATION.md](DERIVATION.md) 屬於母版專屬文件，執行 `scripts/export-role.ps1` 派生時**不會**隨任何 profile 帶走。
> 第一次使用請先看 [docs/GETTING-STARTED.md](GETTING-STARTED.md) 的線性起手路徑；本手冊是查詢用的完整參考。要在母版裡改檔案、驗證與發佈，見 [docs/MAINTAINING.md](MAINTAINING.md)。
> 派生倉庫各自的使用手冊：framework 倉庫的 `docs/USER-GUIDE.md`（來源：[docs/framework/USER-GUIDE.md](framework/USER-GUIDE.md)）、project 倉庫的 `docs/USER-GUIDE.md`（來源：[docs/project/USER-GUIDE.md](project/USER-GUIDE.md)）。
> 設計取捨見 [ARCHITECTURE.md](../ARCHITECTURE.md)、目錄地圖見 [STRUCTURE.md](../STRUCTURE.md)、派生契約見 [docs/DERIVATION.md](DERIVATION.md)。

---

## 目錄

1. [快速開始（5 分鐘）](#1-快速開始5-分鐘)
2. [概念模型](#2-概念模型)
3. [從母版出貨：export-role.ps1](#3-從母版出貨export-roleps1)
4. [建立專案：seed-project.ps1](#4-建立專案seed-projectps1)
5. [準備金鑰：secrets.env](#5-準備金鑰secretsenv)
6. [四個隔離啟動器](#6-四個隔離啟動器)
7. [設定渲染：apply-settings.ps1](#7-設定渲染apply-settingsps1)
8. [同步與升級](#8-同步與升級)
9. [模型清單：sync-models.ps1](#9-模型清單sync-modelsps1)
10. [從 0.2.0 遷移：migrate-v02.ps1](#10-從-020-遷移migrate-v02ps1)
11. [可選全域設定：install-global.ps1](#11-可選全域設定install-globalps1)
12. [疑難排解](#12-疑難排解)
13. [附錄：參數與檔案速查](#13-附錄參數與檔案速查)

---

## 1. 快速開始（5 分鐘）

> 這一節是主線摘要；逐步的預期輸出、驗收與常見卡點見 [docs/GETTING-STARTED.md](GETTING-STARTED.md)。

### 前置需求

| 項目 | 需求 | 說明 |
|---|---|---|
| PowerShell | Windows PowerShell 5.1+ 或 PowerShell 7+ | 全倉腳本皆相容 5.1；執行統一用 `pwsh -NoProfile -File <path>` 或 `powershell.exe -NoProfile -File <path>`，**禁止** `-ExecutionPolicy Bypass` |
| Git | 任意近期版本 | 母版與派生的業務專案以 Git 分開版控；`export-role.ps1` 本身不執行 `git init`。shared 是派發產物、不需版控 |
| Claude Code | CLI 在 PATH 中 | 隔離啟動器 `start-claude.ps1` |
| Codex CLI | CLI 在 PATH 中 | 隔離啟動器 `start-codex.ps1` |
| Gemini CLI | CLI 在 PATH 中 | 隔離啟動器 `start-gemini.ps1` |
| VS Code | `code` 指令或 `Code.exe` 在 PATH 中 | 隔離啟動器 `start-vs-code.ps1` |

### 步驟 1：派生 framework（必要）與 shared（可選）

母版只允許執行 `export-role.ps1`；結果預設輸出到 `dist/<role>/`（`dist/` 已被 `.gitignore` 忽略）：

```powershell
pwsh -NoProfile -File scripts/export-role.ps1 -Role framework
pwsh -NoProfile -File scripts/export-role.ps1 -Role shared
```

每個角色成功時結尾會印出 `Audit     : PASS`。重建既有輸出需加 `-Force`（會先清空目標目錄）。

> **`-Role project` 不是開新專案的方法**：它從母版裁切快照，沒有 `.codelk/manifest.json` 與
> `.codelk/local/`（母版 `.claude/.codex/.gemini` 不入版控，派生結果也不含三工具殼），不能同步。
> 該 profile 僅供母版維護者驗證／測試；開新業務專案請用步驟 2 的 `seed-project.ps1`。
> 完整對照見第 4 節「派生 project vs 播種」。

### 步驟 2：由 framework 播種一個業務專案

```powershell
pwsh -NoProfile -File dist/framework/scripts/seed-project.ps1 -TargetDir E:\MyProject
```

`-FrameworkDir` 預設為腳本所在 `scripts/` 的上一層（即 `dist/framework`），不必手填。目標目錄非空時需加 `-Force`。

### 步驟 3：填入金鑰

在播種出來的專案裡編輯 `.codelk/local/secrets.env`（該檔不入庫，由 `.gitignore` 的 `/.codelk/local/` 忽略；格式為 `KEY=VALUE`、UTF-8 無 BOM、值不加引號）：

```text
ANTHROPIC_BASE_URL=https://<你的閘道>
ANTHROPIC_AUTH_TOKEN=<你的金鑰>
ANTHROPIC_MODEL=<模型名稱>
OPENAI_BASE_URL=https://<你的閘道>/v1
CODELK_API_KEY=<你的金鑰>
CODEX_MODEL=<模型名稱>
GOOGLE_GEMINI_BASE_URL=https://<你的閘道>
GEMINI_API_KEY=<你的金鑰>
GEMINI_MODEL=<模型名稱>
```

完整鍵名與用途見 [第 5 節](#5-準備金鑰secretsenv)。

### 步驟 4：啟動工具（隔離模式）

在專案根目錄執行：

```powershell
pwsh -NoProfile -File .codelk/bin/apply-settings.ps1
pwsh -NoProfile -File start-claude.ps1
pwsh -NoProfile -File start-codex.ps1
pwsh -NoProfile -File start-gemini.ps1
pwsh -NoProfile -File start-vs-code.ps1
# 若已開著其他 VS Code，改用隔離實例（可與其他 VS Code 同時開）：
pwsh -NoProfile -File start-vs-code.ps1 -IsolatedProfile
```

啟動器會自動驗校渲染產物、載入 `secrets.env` 並設定隔離環境變數；額外傳給腳本的參數會原樣轉發給 CLI（例如 `pwsh -NoProfile -File start-claude.ps1 -p "hello"` 是一次性驗證）。旗標語意以各 CLI 為準：Claude 的 `-p` 是 `--print`、Gemini 的 `-p` 是 `--prompt`，Codex 的非互動模式是子命令 `exec`（`-p` 在 Codex 是 `--profile`）。

`seed-project.ps1` 也會在專案根目錄生成五支 Windows 捷徑（`start-claude.lnk`、`start-codex.lnk`、`start-gemini.lnk`、`start-vs-code.lnk`、`start-vs-code-isolated.lnk`），雙擊即可啟動，不必手動開 PowerShell；見第 6 節「啟動器捷徑」。

### 步驟 5：日常維護三件事

```powershell
# 改了 .codelk/rules/*.md 或 .codelk/settings/mcp.json 後重建渲染（啟動器也會自動偵測）
pwsh -NoProfile -File .codelk/bin/apply-settings.ps1

# 更新模型清單快取（只寫 .codelk/local/models-cache.json）
pwsh -NoProfile -File .codelk/bin/sync-models.ps1

# 上游有新版本時同步框架檔與共用資產（由 framework 倉庫執行，見第 8 節）
pwsh -NoProfile -File <framework>\scripts\sync-framework.ps1 -ProjectDir <project>
pwsh -NoProfile -File <framework>\scripts\sync-shared.ps1 -ProjectDir <project> -SharedDir <shared>
```

---

## 2. 概念模型

### 名詞對照

本文件與腳本輸出的四個核心動詞，分別對應一支腳本；它們是專案自訂用語（源自英文動詞與腳本名），不是業界通用中文術語：

| 中文 | 英文／腳本 | 意思（產物） |
|---|---|---|
| 派生 | derive／`scripts/export-role.ps1` | 依 `role.json` 的 profile 從母版裁切出 framework／shared／project 角色倉庫 |
| 播種 | seed／`scripts/seed-project.ps1` | 用 framework 的 `templates/` 與 `.codelk/bin/` 組裝新的業務專案（骨架、`manifest.json`、首次渲染、捷徑） |
| 渲染 | render／`.codelk/bin/apply-settings.ps1` | 把 `.codelk/` SSOT 寫成 `.claude/.codex/.gemini` 工具設定、`AGENTS.md` 受控區塊、技能 stub、`/model` 選單，並記錄到 `render-state.json` |
| 同步 | sync／`scripts/sync-framework.ps1`、`scripts/sync-shared.ps1` | 比較上游與專案的受管檔，衝突預檢、備份後原子替換並更新 `manifest.json`（成功後可順帶重新渲染） |

> 「派生」產生的 `role = project` 只是快照，不是可執行專案；開新專案一律用「播種」（見第 4 節「派生 project vs 播種」）。

### 三個 profile 與一個母版

```text
                         ┌──────────────────────────────┐
                         │  母版 Codelk（role=template）  │
                         │  role.json + 單一目錄樹        │
                         └──────────────┬───────────────┘
                                        │ scripts/export-role.ps1
              ┌─────────────────────────┼─────────────────────────┐
              ▼                         ▼                         ▼
   ┌──────────────────┐     ┌──────────────────┐     ┌──────────────────┐
   │ framework        │     │ shared           │     │ project          │
   │ (Codelk-VS)      │     │ (Codelk-Ecosystem)│    │ (Codelk-Project) │
   │ 機制：初始化／同步 │     │ 共用治理資產      │     │ 業務專案         │
   └────────┬─────────┘     └────────┬─────────┘     └────────▲─────────┘
            │ seed-project.ps1       │ sync-shared.ps1        │
            └────────────────────────┴────────────────────────┘
                     sync-framework.ps1（通道 1）
```

| profile | 職責 | 主要內容 |
|---|---|---|
| `framework` | 純基礎設施、不含治理內容 | `scripts/*.ps1`、`.codelk/bin/*.ps1`、`templates/**`、`docs/USER-GUIDE.md`、`AGENTS.md`、`.codelk/rules/**`（共用代理規範，改 `.ps1` 時的入口） |
| `shared` | 跨專案共用治理資產（母版派發產物、不獨立版控） | `.codelk/rules/**`、`.codelk/roles/**`、`.codelk/skills/**`、`.codelk/agents/**`、`.codelk/commands/**`、`.codelk/settings/mcp.json`、`AGENTS.md`／`CLAUDE.md`（資產庫說明，`AGENTS.md` 由 `AGENTS-shared.md.example` 落根，非專案規則索引） |
| `project` | 完整業務專案（母版快照裁切；僅維護者測試用） | 業務目錄骨架、`start-*.ps1`、`.codelk/**` SSOT、`docs/USER-GUIDE.md`；**沒有** `.codelk/manifest.json`、`.codelk/local/` 與 `.claude/.codex/.gemini` 初始殼（見第 4 節） |

> 開新業務專案請用 framework 的 `seed-project.ps1`（第 4 節），不要用 `export-role.ps1 -Role project`。

### `.codelk/`：專案單一真實來源（SSOT）

`.codelk/` 沿用 `.claude/` 目錄慣例，**不設** `eco/` 或 `project/` 巢狀資料夾；共用資產與專案自有資產並存於同名目錄，來源與版本由 `.codelk/manifest.json` 追蹤。

```text
.codelk/
├── manifest.json        # 受管檔來源、版本、Hash（seed / sync 維護）
├── bin/                 # 【framework 管理】codelk-common.ps1、apply-settings.ps1、sync-models.ps1、new-launcher-shortcuts.ps1
├── rules/               # 每次任務必讀的強制規範（*.md；apply-settings 掃描根層級）
├── roles/               # 角色規範
├── skills/              # 技能（<name>/SKILL.md；唯一真實來源，渲染時以 stub 投影至三工具）
├── agents/              # 代理定義
├── commands/            # 自訂指令
├── docs/                # 給代理按需查閱的長文契約
├── scripts/             # 代理用腳本
├── settings/
│   ├── mcp.json         # 工具中立 MCP 定義（含 ${ENV_VAR} 佔位符）
│   └── models.override.json  # 模型選單覆寫（lists/models/auto；apply-settings 消費）
└── local/               # 【不入庫】本機私密與執行期狀態
    ├── secrets.env      # 金鑰來源（唯一允許放明文金鑰的地方）
    ├── vscode-user-data/  # start-vs-code.ps1 -IsolatedProfile 的獨立 VS Code 設定檔（執行期產生）
    ├── models-cache.json
    ├── render-state.json
    ├── .sync.lock
    ├── backup/<txId>/   # 同步前備份（保留最近 5 次）
    ├── legacy-backup/   # migrate-v02 的舊版備份
    └── migration-state.json
```

### 執行期狀態檔

| 檔案 | 擁有者（寫入者） | 用途 |
|---|---|---|
| `.codelk/local/secrets.env` | 使用者 | `KEY=VALUE` 金鑰來源；啟動器載入為行程環境變數；`sync-models`／`install-global` 讀取 |
| `.codelk/local/.sync.lock` | 所有變更型腳本（經 `Enter-CodelkLock`） | 專案級互斥鎖；200ms×2s 輪詢；陳舊鎖（持有 PID 已不存在）自動回收 |
| `.codelk/local/render-state.json` | `apply-settings.ps1`（`rulesIndex`／`render`）＋啟動器（`activeSessions`） | 規則指紋、MCP 與技能 stub 渲染雜湊、活躍會話清單 |
| `.codelk/local/models-cache.json` | `sync-models.ps1` | 模型清單快取（`codelk-models-cache.v1`；apply-settings 讀取） |
| `.codelk/manifest.json` | `seed-project.ps1`、`sync-framework.ps1`、`sync-shared.ps1`、`migrate-v02.ps1` | `framework`／`shared` 受管檔 Hash 與版本（`codelk-manifest.v1`）；**入庫** |
| `.codelk/local/migration-state.json` | `migrate-v02.ps1` | 遷移狀態機（`backed_up` → `pending_merge` → `verified`） |

### 三個不變量

1. **零明文落盤**：金鑰只存在於 `.codelk/local/secrets.env`；`mcp.json` 與渲染後的三工具設定只保留 `${VAR}` 佔位符（Codex 改寫為 `env_vars = ["VAR"]`），不展開明文。
2. **鎖與活躍會話**：任何會改寫專案狀態的腳本都先取 `.sync.lock`；渲染／同步／遷移在存在存活 `activeSessions` 時拒絕執行（啟動器會把實際 PID 與行程啟動時間登錄到 `render-state.json`，結束後自行清除）。
3. **渲染可驗證**：`render-state.json` 記錄 `inputs`（`mcp.json`、`secrets.env`、`.codelk/skills`、`.codelk/agents`、`.codelk/commands`）與 `managed` 的受控內容雜湊（JSON 工具的 `mcpServers` 以 canonical JSON 計算、Codex 為 `# CODELK:MANAGED` 區塊）以及 `skills`／`agents`／`commands`（技能 stub 與代理、指令投影檔雜湊）；啟動器每次啟動都比對受控內容，不符就自動重建或拒絕。工具執行期改寫同檔其他欄位（例如 Claude Code 寫入 `firstStartTime`）**不會**被當成過期。

---

## 3. 從母版出貨：export-role.ps1

**位置**：`scripts/export-role.ps1`（僅母版擁有；三 profile 皆 excludes）。**母版防護**：來源 `role.json` 的 `role` 必須為 `template`。

### 用法

```powershell
pwsh -NoProfile -File scripts/export-role.ps1 -Role <framework|shared|project> [-OutDir <path>] [-Force]
```

| 參數 | 必填 | 說明 |
|---|---|---|
| `-Role` | 是 | `framework`、`shared` 或 `project` |
| `-OutDir` | 否 | 輸出目錄；預設 `<母版>\dist\<role>`；相對路徑以母版根為基準 |
| `-Force` | 否 | 目標目錄存在且非空時，先清空再重建；未指定則報錯中止 |

### 派生規則（完整契約見 [docs/DERIVATION.md](DERIVATION.md)）

1. **excludes 優先於 owns**：先剔除黑名單再套白名單；目錄級規則包含底下全部檔案（含 `.gitkeep`）。
2. **Hoist**：`templates/<role>/**` → `templates/**`、`docs/<role>/**` → `docs/**`。
3. **Role 坍縮**：目標 `role.json` 的 `role` 改寫為目標角色，刪除 `profiles` 與 `rootMaps`，只留 `schema`／`role`／`name`／`owns`／`excludes`；`owns`／`excludes` 同步剝離 hoist 前綴。
4. **rootMaps 落根**：framework／shared 的 `.gitignore`（來源 `templates/framework/.gitignore`）與 `README.md`（各自來源）直接寫到目標根，不留在 `templates/`；其目標路徑併入派生 `owns`。
5. **不執行 `git init`**：版控初始化由人工或外部流程負責。
6. **Self-Audit（派生後驗證）**：確認無 `export-role.ps1`、`role.json` 無 `profiles`／`rootMaps`、無派生檔案命中 excludes；通過才印 `Audit     : PASS`。

### `-Role project` 的定位

`-Role project` 只供母版維護者驗證／測試派生邊界，**不是開新業務專案的方法**：

- 母版根層的 `.claude/`、`.codex/`、`.gemini/` 被 `.gitignore` 根錨定忽略，不在版本控制的檔案清單中，派生時不會被帶走，因此結果**沒有三工具初始殼**。
- 產出沒有 `.codelk/manifest.json` 與 `.codelk/local/`（含 `secrets.env` 範本），`apply-settings.ps1` 尚未渲染過（`AGENTS.md` 受控區塊仍是占位註解）。
- 沒有 manifest，`sync-framework.ps1`／`sync-shared.ps1` 會報 `找不到目標 .codelk/manifest.json` 並中止。
- 反而會帶出母版自身的維護文件（`ARCHITECTURE.md`、`STRUCTURE.md`、`CHANGELOG.md`、`plans/`、`reports/`）與 `.codelk/scripts/lint-ps.ps1`。

開新業務專案請用第 4 節的 `seed-project.ps1`；兩者對照表見第 4 節「派生 project vs 播種」。

### 哪些東西不會被帶走

- `docs/DERIVATION.md`、`docs/MANUAL.md`、`docs/GETTING-STARTED.md`、`docs/MAINTAINING.md`（位於 `docs/` 根層，不屬任何角色 owns）。
- `scripts/export-role.ps1`、`dist/`、`plans/`、`reports/`（project 除外：`plans/`、`reports/` 屬 project）。
- 母版自身 `STRUCTURE.md`／`ARCHITECTURE.md`／`README.md` 只在 project profile 帶走（framework／shared 有自己的 rootMaps README）；`AGENTS.md`／`CLAUDE.md`／`GEMINI.md` 現在 framework 與 project 都會帶走（framework 的 `.ps1` 修改者也需要規則入口），shared 則由 `templates/framework/AGENTS-shared.md.example` 落根自己的 `AGENTS.md`（資產庫說明），讓 shared 的 `CLAUDE.md`（`@AGENTS.md` 薄包覆）有對應入口。

### 輸出範例

```text
Role      : framework
Output    : E:\Codelk\dist\framework
Copied    : 49 file(s) (+ role.json)
Skipped   : 37 source file(s)
RootMaps  : 2 file(s)
Audit     : PASS
```

---

## 4. 建立專案：seed-project.ps1

**位置**：framework 倉庫的 `scripts/seed-project.ps1`（由 `dist/framework` 或實際 framework 倉庫執行）。**母版防護**：上游 `role.json` 必須為 `framework`；目標不得是母版。

### 用法

```powershell
pwsh -NoProfile -File <framework>\scripts\seed-project.ps1 -TargetDir <path> [-FrameworkDir <path>] [-SharedDir <shared>] [-Force]
```

| 參數 | 必填 | 說明 |
|---|---|---|
| `-TargetDir` | 是 | 目標專案目錄 |
| `-FrameworkDir` | 否 | framework 倉庫根；預設為本腳本 `scripts/` 的上一層 |
| `-SharedDir` | 否 | 指定 shared 目錄；播種完成後立即以同一 framework 的 `scripts/sync-shared.ps1` 同步共用資產（寫入 `manifest.shared`、備份、重新渲染）。未指定則略過，之後可再手動執行 `sync-shared.ps1` |
| `-Force` | 否 | 目標目錄已存在且非空時清空重建（清空前先清除唯讀屬性；仍有檔案被程式占用時中止並提示關閉該程式） |
| `-NoShortcuts` | 否 | 略過啟動器捷徑（`start-*.lnk`）生成 |

### 做了什麼

1. 驗證上游 `role = framework`、讀取 `VERSION` 作為基準版本。
2. 建立標準骨架目錄（`src`、`tests`、`scripts`、`config`、`assets`、`docs`、`plans`、`data/raw`、`data/processed`、`output`、`reports`、`templates` 與 `.codelk/*`）並在各目錄放 `.gitkeep`。
3. 鏡像 framework `templates/`：剝除 `.example` 後落至專案（`.claude/settings.json`、`.codex/config.toml`、`.gemini/settings.json`、`AGENTS.md`、`CLAUDE.md`、`GEMINI.md`、`docs/USER-GUIDE.md`、`.codelk/rules/file-naming.md`、`.codelk/rules/git-tag-policy.md`、`.codelk/rules/powershell-standards.md`、`.codelk/rules/domain-rules.md`、`.codelk/rules/project-rules.md`、`.codelk/settings/mcp.json`、`.codelk/local/secrets.env`、`.codelk/local/models-cache.json`、`.codelk/scripts/lint-ps.ps1`、`.codelk/skills/...`、`.codelk/agents/...`、`.codelk/commands/...`）；排除 framework 專屬的 `README.md.example`、`README-shared.md.example`、`AGENTS-shared.md.example`、`.gitignore`、`gitignore.project.example`。
4. 以 `templates/gitignore.project.example` 生成專案根 `.gitignore`（根錨定忽略 `/.codelk/local/`、`/.claude/`、`/.codex/`、`/.gemini/`、`dist/`），並複製 framework 根 `.gitattributes`。
5. 複製實體機制檔：`templates/start-*.ps1.example` → 專案根 `start-*.ps1`；framework `.codelk/bin/*.ps1` → 專案 `.codelk/bin/`（含 `new-launcher-shortcuts.ps1`）。
6. 生成單一角色的 `role.json`（`"role": "project"`）。
7. 生成 `.codelk/manifest.json`：`framework` 區塊記錄 8 個受管檔 SHA-256（4 支 `start-*.ps1` + 4 支 `.codelk/bin/*.ps1`）；`shared` 區塊記錄模板建立的共享檔（`.codelk/settings/mcp.json`、`.codelk/rules/file-naming.md`、`.codelk/rules/git-tag-policy.md`、`.codelk/rules/powershell-standards.md`）的 SHA-256，避免首次 `sync-shared` 誤報 `Untracked Collision`。
8. 取鎖並以 `-LockHeld` 呼叫 `.codelk/bin/apply-settings.ps1` 完成首次渲染（寫入 `AGENTS.md` 受控區塊、三工具 MCP 設定、`render-state.json`）。
8b. 若指定 `-SharedDir`：先驗證其 `role = shared`（不合格則在清目標前中止），再以同一 framework 的 `scripts/sync-shared.ps1 -ProjectDir <目標> -SharedDir <shared>` 同步（寫入 `manifest.shared`、備份、重新渲染）；成功時輸出多一行 `Shared     : synced (<shared>)`，失敗則中止（exit 1）。
9. 呼叫 `.codelk/bin/new-launcher-shortcuts.ps1 -Quiet` 生成五支啟動器捷徑（`start-claude.lnk`、`start-codex.lnk`、`start-gemini.lnk`、`start-vs-code.lnk`、`start-vs-code-isolated.lnk`）；`-NoShortcuts` 可略過（輸出 `Shortcuts  : skipped`）。捷徑生成失敗只印黃色警告、不影響播種結果。

### 輸出範例

```text
Target     : E:\MyProject
Framework  : E:\Codelk\dist\framework (v0.1.0)
Templates  : 24
Managed    : 8 file(s)
Manifest   : .codelk/manifest.json (tx-20261225-ab12)
Render     : OK
Shortcuts  : 5 file(s)
```

指定 `-SharedDir` 時在 `Render` 與 `Shortcuts` 之間多一行 `Shared     : synced (<shared>)`；未指定時不印該行。

> 播種後的專案是**獨立目錄**，可自行 `git init`。之後 framework／shared 更新時，由 framework 倉庫的同步器推送（見第 8 節）。

### 派生 project vs 播種

兩個產出的 `role.json` 都是 `role = project`，但只有播種的那一份是可直接執行、可持續同步的業務專案：

| 項目 | 派生 `export-role.ps1 -Role project` | 播種 `seed-project.ps1 -TargetDir <path>` |
|---|---|---|
| 上游 | 母版（快照裁切） | framework 倉庫（`role = framework`） |
| `role.json` 的 `name` | `Codelk` | `Codelk-Project` |
| `.codelk/manifest.json` | 沒有 | 有（framework 區塊 8 個受管檔 SHA-256） |
| `.codelk/local/`（含 `secrets.env` 範本） | 沒有 | 有 |
| `.claude/`／`.codex/`／`.gemini/` 初始殼 | 沒有 | 有 |
| `AGENTS.md` 受控區塊 | 未渲染的占位註解 | 已首次渲染 |
| 能否 `sync-framework`／`sync-shared` | 不能（無 manifest 即中止） | 能 |
| 帶出的母版維護文件 | `ARCHITECTURE.md`、`STRUCTURE.md`、`CHANGELOG.md`、`plans/`、`reports/` 等 | 沒有 |
| 定位 | 母版維護者驗證／測試用布局 | **唯一**開新專案的方式 |

---

## 5. 準備金鑰：secrets.env

**位置**：`<專案>/.codelk/local/secrets.env`（不在版本控制中）。範本在 `templates/framework/.codelk/local/secrets.env.example`，播種時會複製為 `.codelk/local/secrets.env`（可再編輯）。

### 格式

- 純文字 `KEY=VALUE`，一行一組；`#` 開頭為註解；空行略過。
- 編碼 **UTF-8 無 BOM**、換行 **LF**。
- 值兩側的單／雙引號會被剝除；值留空會被略過。
- 啟動器以 `secrets.env` **覆蓋**當前 process 環境變數（同鍵以檔案為準；檔案沒有的鍵沿用 process env）。

### 鍵名與用途

| 鍵名 | 消費端 | 說明 |
|---|---|---|
| `ANTHROPIC_BASE_URL` | 啟動器（Claude）、`sync-models`、`install-global` | Anthropic／Relay 端點 |
| `ANTHROPIC_AUTH_TOKEN` | 啟動器（Claude）、`sync-models`、`install-global` | Anthropic 金鑰（`sync-models` 亦接受 `ANTHROPIC_API_KEY`） |
| `ANTHROPIC_API_KEY` | `sync-models`（備援） | `ANTHROPIC_AUTH_TOKEN` 未設時使用 |
| `ANTHROPIC_MODEL` | 啟動器（Claude）、`install-global` | 預設模型 |
| `OPENAI_BASE_URL` | 啟動器（Codex）、`sync-models`、`install-global` | OpenAI／Relay 端點（`/v1` 風格） |
| `OPENAI_API_KEY` | `sync-models`、`install-global`（Codex 備援） | OpenAI 金鑰 |
| `CODELK_API_KEY` | `sync-models`、`install-global`（Codex `env_key`） | Codex 使用的金鑰；未設時 `install-global` 會退回 `OPENAI_API_KEY` |
| `CODEX_MODEL` / `OPENAI_MODEL` | `install-global`（Codex） | Codex 模型名稱；`CODEX_MODEL` 優先 |
| `GOOGLE_GEMINI_BASE_URL` | 啟動器（Gemini）、`install-global` | Gemini 端點 |
| `GEMINI_API_KEY` | 啟動器（Gemini）、`install-global` | Gemini 金鑰 |
| `GEMINI_MODEL` | 啟動器（Gemini）、`install-global` | Gemini 模型名稱 |
| `OLLAMA_BASE_URL` | `sync-models` | 本機 Ollama 端點（預設 `http://localhost:11434`） |
| 其他任意鍵 | `.codelk/settings/mcp.json` 的 `${VAR}` 佔位符檢查 | `apply-settings` 只用來判斷缺口並警告，**不展開**、不寫入設定檔 |

### 紅線

- 金鑰**只**放 `.codelk/local/secrets.env`；不得寫進 `.codelk/settings/mcp.json`、`start-*.ps1`、任何 `.md` 或提交進 Git。
- 所有腳本輸出只顯示鍵名、前 4 碼 + `****` 或完全遮蔽；不得在日誌、終端、報告中出現完整金鑰。
- `.codelk/local/` 已被專案 `.gitignore` 根錨定忽略；若專案尚未 `git init` 或歷史中曾提交過金鑰，請依第 10 節的安全掃描與 `migrate-v02.ps1` 處理。

---

## 6. 四個隔離啟動器

**位置**：專案根目錄 `start-claude.ps1`、`start-codex.ps1`、`start-gemini.ps1`、`start-vs-code.ps1`。內容與 framework `templates/start-*.ps1.example` 一致，由 `seed-project` 或 `sync-framework` 維護；**不要手動修改**（會被同步覆蓋或偵測為衝突）。

### 共同流程

```text
1. 母版防護（role = template 拒絕）
2. 找 CLI（PATH 中必須存在）
3. 取 .codelk/local/.sync.lock（陳舊回收；200ms×2s 輪詢；逾時即報錯）
4. 清陳舊 activeSessions；Test-RenderFresh 驗校 AGENTS.md 受控區塊、三工具 MCP 受控內容（`managed` 雜湊）、skill stubs（`skills` 雜湊）、render-state.json
   ├─ 相符 → 繼續
   ├─ 不符且無活躍會話 → 自動以 -LockHeld 呼叫 apply-settings.ps1 重建 → 再驗校
   └─ 不符且有活躍會話 → 中止，提示先結束既有會話
5. 載入 secrets.env（覆蓋 process env）＋設定隔離環境變數
6. 啟動 CLI；登錄實際 PID 與 StartTime 到 activeSessions；釋放鎖
7. 等待結束（或背景守望）；結束後移除自己的 activeSessions 記錄
```

### 各工具差異

| 工具 | CLI | 隔離環境變數 | 額外參數 | 備註 |
|---|---|---|---|---|
| Claude Code | `claude` | `CLAUDE_CONFIG_DIR=<專案>/.claude` | — | 隔離設定落 `/.claude/`（`.claude/.claude.json`、`.claude/settings.json`） |
| Codex CLI | `codex` | `CODEX_HOME=<專案>/.codex` | `--no-daemon`；另由 `secrets.env` 產生非機密 `-c` 參數：`model`、`model_provider="codelk"`、`[model_providers.codelk]`（`base_url`、`env_key="CODELK_API_KEY"`、`wire_api="responses"`）與 `projects."<專案根>".trust_level="trusted"`；專案不在任何 Git 倉庫內時，`exec`／`e` 子命令會自動補 `--skip-git-repo-check`（使用者已自帶則不重複） | 設定落 `/.codex/config.toml`。金鑰只由行程環境變數提供（`CODELK_API_KEY`）；`CODEX_MODEL`（或 `OPENAI_MODEL`）、`OPENAI_BASE_URL` 未設時不注入對應參數 |
| Gemini CLI | `gemini` | `GEMINI_CLI_HOME=<專案根>`；另設 `GEMINI_CLI_TRUST_WORKSPACE=true`，且 `GEMINI_API_KEY` 有值時設 `GEMINI_CLI_AUTH_OVERRIDE=gemini-api-key` | — | 設定落 `/.gemini/`（`settings.json`、`.env`）；輪詢 `Win32_Process` 追蹤實際子 `node.exe` PID。`GOOGLE_GEMINI_BASE_URL`、`GEMINI_API_KEY`、`GEMINI_MODEL` 全部由 process env 注入 |
| VS Code | `code`／`Code.exe` | `CLAUDE_CONFIG_DIR`、`CODEX_HOME`、`GEMINI_CLI_HOME`、`GEMINI_CLI_TRUST_WORKSPACE` 設定，且 `GEMINI_API_KEY` 有值時設 `GEMINI_CLI_AUTH_OVERRIDE`；另設 `ELECTRON_NO_ATTACH_CONSOLE=1` | `-IsolatedProfile`、`-UserDataDir <dir>`、`-NoPrompt`（皆選用） | 預設：既有 `Code` 進程時互動式詢問是否改用隔離實例（Y 即切換；非互動或 `-NoPrompt` 直接拒絕），以 `CreateProcessW + DETACHED_PROCESS` 開啟專案根；隔離實例：以 `--user-data-dir` 開啟獨立實例，可與其他 VS Code 同時開；背景守望程序在 Code 結束後清理會話 |

- 參數轉發：啟動器把 `-File` 之後的所有參數原樣傳給 CLI（例：`pwsh -NoProfile -File start-claude.ps1 -p "hello"`）。一次性驗證的非互動旗標各 CLI 不同：Claude `-p "..."`（`--print`）、Gemini `-p "..."`（`--prompt`）、Codex `exec "..."`（`-p` 在 Codex 是 `--profile`，不可當 prompt 用）。
- `start-vs-code.ps1` 的 `-CleanupPid`／`-CleanupStart` 是背景守望程序專用，使用者不需傳入。
- **VS Code 啟動輸出**：以 `CreateProcessW + DETACHED_PROCESS` 啟動並設 `ELECTRON_NO_ATTACH_CONSOLE=1`（避免 Electron 主行程把 `[main …]` log 印回啟動者終端）；成功時終端只會印出 `VS Code 已啟動（isolated, pid N）。` 一行。**勿在啟動前呼叫 `FreeConsole()`**：會使主控台 stdout 控制代碼失效，導致成功訊息被吞掉。
- **為什麼預設模式要單一主進程**：新視窗會繼承第一個 Code 主進程的環境，若已有 Code 在跑，隔離環境變數不會生效，所以預設模式會擋下並列出既存 PID。
- **既有 VS Code 進程時的互動詢問（預設模式）**：偵測到既存 `Code` 進程且本專案沒有活躍 `vs-code` 會話時，若為互動式主控台（`[Console]::IsInputRedirected` 為 false）且未指定 `-NoPrompt`，會印出 `偵測到既有 VS Code 進程（PIDs: ...）。` 並詢問 `要改用隔離實例（-IsolatedProfile）開啟嗎？[Y/n]`。答 `Y`／`yes`／直接 Enter → 改用 `-IsolatedProfile` 的路徑啟動（與其他 VS Code 並存）；答其他 → 照舊拒絕（exit 1）。非互動環境（被腳本／代理呼叫、管線輸入）或指定 `-NoPrompt` 時不詢問、直接拒絕。本專案已有活躍 `vs-code` 會話時不詢問（直接拒絕，因為同一專案的隔離實例也只能開一個）。
- **隔離實例模式（`-IsolatedProfile`／`-UserDataDir`）**：以 `--user-data-dir` 啟動獨立的 VS Code 主進程，環境變數（`secrets.env` 與隔離變數）只屬於該實例，因此可與其他 VS Code（例如共用 `%APPDATA%\Code` 的日常實例、其他專案的實例）同時開，互不影響。
  - `-IsolatedProfile`：固定使用 `<專案根>/.codelk/local/vscode-user-data`（位於不入庫的 `.codelk/local/`）。
  - `-UserDataDir <dir>`：自訂目錄；相對路徑以專案根為基準。與 `-IsolatedProfile` 不可同時指定。
  - 此模式**跳過**全域 `Code` 進程檢查，改為只擋兩件事：(1) 本專案已有存活的 `vs-code` 會話（`activeSessions` 的 PID 仍存在）；(2) 同一個 `user-data-dir` 已被其他 `Code.exe` 主進程使用（掃描 `Win32_Process` 的 CommandLine；查詢失敗時保守拒絕）。
  - 啟動命令列為 `Code.exe --user-data-dir "<profileDir>" "<專案根>"`。每個目錄各自擁有獨立的設定、擴充功能狀態與視窗狀態；首次啟動是全新設定檔，需自行登入／選擇主題（若想沿用日常設定，可自行複製 `%APPDATA%\Code\User`）。
  - 獨立實例的擴充功能目錄仍為共用預設（`~/.vscode/extensions`）；需要完全隔離擴充功能時可自行在 `start-vs-code.ps1` 外以 `code --user-data-dir ... --extensions-dir ...` 啟動（本腳本未提供該參數）。
  - 適合場景：在專案資料夾下由啟動器開啟，讓該工作區的 VS Code 與整合終端拿到啟動器才有的金鑰與隔離環境，而不受其他已開啟 VS Code 影響。
- **VS Code 整合終端的工具環境**：`start-vs-code.ps1` 把 `secrets.env` 與隔離變數注入 VS Code 主進程，整合終端裡的 `claude`／`codex`／`gemini` 都拿得到同一組環境變數。Claude Code 與 Gemini CLI 只靠環境變數即可運作；Codex CLI 另需 provider 設定，而啟動器的 `-c` 引導參數只存在於 `start-codex.ps1`，因此在 VS Code 整合終端直接打 `codex` 時靠的是 `apply-settings.ps1` 渲染到 `.codex/config.toml` 的 `model`／`model_provider`／`[model_providers.codelk]`／`[projects."<專案根>"]`（`trust_level = "trusted"`）設定，不再跳出登入。
- 隔離設定目錄（`.claude/`、`.codex/`、`.gemini/`）由 `apply-settings.ps1` 與工具執行期寫入，**不入庫**（`.gitignore` 根錨定忽略）。
- **CLI 解析（Windows Shim 防呆）**：啟動器以 `Get-Command -Name @("$Name.exe", "$Name.cmd") -CommandType Application` 依序解析實體執行檔與批次檔（npm 全域工具如 `gemini` 會同時產生 `.cmd` 與 `.ps1`，裸名稱查詢會優先回傳 `.ps1`，直接交給 `Start-Process` 會觸發 `Win32 錯誤 193`）。若只有 `.ps1` 墊片，則改以目前 PowerShell 執行檔 `-NoProfile -File <shim>` 啟動。`start-vs-code.ps1` 的 `Find-CodeExe` 同樣顯式查詢 `code.cmd`／`code.exe` 後再推導 `Code.exe`。

### 啟動器捷徑（start-*.lnk）

**位置**：專案根目錄。由 `.codelk/bin/new-launcher-shortcuts.ps1` 生成（`seed-project.ps1` 播種時預設呼叫；`-NoShortcuts` 可略過），雙擊即可啟動，不必手動開 PowerShell 執行 `.ps1`：

| 捷徑 | 執行 | 說明 |
|---|---|---|
| `start-claude.lnk` | `start-claude.ps1` | 開新終端分頁啟動 Claude Code |
| `start-codex.lnk` | `start-codex.ps1` | 開新終端分頁啟動 Codex CLI |
| `start-gemini.lnk` | `start-gemini.ps1` | 開新終端分頁啟動 Gemini CLI |
| `start-vs-code.lnk` | `start-vs-code.ps1` | 既有 VS Code 時詢問是否改用隔離實例 |
| `start-vs-code-isolated.lnk` | `start-vs-code.ps1 -IsolatedProfile` | 直接以隔離實例開啟，不詢問 |

- 執行方式：優先 `wt.exe -w 0 new-tab -d "<專案根>" cmd /c "set POWERSHELL_UPDATECHECK=Off&& pwsh -NoProfile -File \"<專案根>\start-*.ps1\" [參數] || pause"`（與 Codelk-Lattice 相同寫法；`|| pause` 讓失敗訊息留在分頁上）。找不到 `wt.exe` 時退回以 `pwsh.exe`／`powershell.exe` 開新主控台視窗（`TargetPath` = PowerShell 執行檔，`Arguments` = `-NoProfile -File "<腳本>" [參數]`）。
- **本機產物、不入庫**：`.lnk` 內含絕對路徑，專案 `.gitignore` 已忽略 `*.lnk`。搬移專案目錄或更換機器後重跑 `pwsh -NoProfile -File .codelk/bin/new-launcher-shortcuts.ps1` 重建；既有捷徑會安全覆寫（`-Force` 安靜覆寫、`-Quiet` 不輸出）。
- 生成器只接受 `role = project` 的專案根（母版／framework／shared 會拒絕）；找不到某支 `start-*.ps1` 時略過該捷徑並印警告。
- 捷徑不進版控，因此不會由 `sync-framework.ps1` 推送；既有專案拿到生成器後自行執行一次即可（`sync-framework.ps1` 會推送 `.codelk/bin/new-launcher-shortcuts.ps1`）。

---

## 7. 設定渲染：apply-settings.ps1

**位置**：`.codelk/bin/apply-settings.ps1`（framework 擁有，同步至專案）。直接執行時會自行取鎖；由父腳本（啟動器／同步器）呼叫時傳 `-LockHeld`。

### 用法

```powershell
pwsh -NoProfile -File .codelk/bin/apply-settings.ps1 [-RefreshRulesOnly]
```

| 參數 | 說明 |
|---|---|
| `-LockHeld` | 呼叫方已持有 `.sync.lock`；驗證鎖檔存在後沿用、不釋放，並略過活躍會話檢查 |
| `-RefreshRulesOnly` | 只更新 `AGENTS.md` 受控區塊與 `render-state.json` 的 `rulesIndex`，不碰 `render` 與三工具設定 |

### 階段一：規則索引

- 掃描 `.codelk/rules/*.md`（**根層級**，不遞迴子目錄；依檔名排序）。
- 重寫 `AGENTS.md` 的受控區塊；實際內容：

  ```markdown
  <!-- CODELK:MANAGED:START -->
  ## Active Governance & Rules

  Before starting any task, you MUST read the following rule files in priority order (later rules override earlier ones on conflict):

  1. `.codelk/rules/domain-rules.md`
  2. `.codelk/rules/project-rules.md`
  <!-- CODELK:MANAGED:END -->
  ```

  沒有規則檔時，清單位置改印 ``(No rule files found under `.codelk/rules/`.)``。
- 更新 `render-state.json` 的 `rulesIndex`（`files`、`fingerprint`、`blockHash`）。
- `AGENTS.md` 缺少 `CODELK:MANAGED` 標記時：把受控區塊附加到檔尾（不報錯）；找到 START 卻找不到 END（或反之）才報錯拒絕覆寫；`AGENTS.md` 不存在時直接建立並寫入受控區塊。
- 規則檔內容／檔名變動後，下次啟動器會偵測 `rules fingerprint changed` 並自動重建。

### 階段二：三工具 MCP 合併渲染

來源：`.codelk/settings/mcp.json`（工具中立格式，`mcpServers` 物件；`{ "mcpServers": {} }` 表示無 MCP）。

| 目標檔 | 寫入位置 | `${VAR}` 處理 |
|---|---|---|
| `.claude/.claude.json` | 頂層 `mcpServers`（保留其他欄位） | 原樣保留佔位符；Claude Code 執行期自行展開（由啟動器注入的 process env） |
| `.claude/settings.json` | `modelPicker`（`replaceBuiltInOptions`、`options`；保留其他欄位） | 模型選單見下方「模型選單（/model）」 |
| `.gemini/settings.json` | 頂層 `mcpServers`（保留其他欄位）；`experimental.dynamicModelConfiguration` + `modelConfigs.modelDefinitions` | 原樣保留佔位符；Gemini CLI 執行期自行展開 |
| `.codex/config.toml` | 頂層 `# CODELK:MANAGED:TOP:START/END` 區塊的 `model`、`model_provider`（來自 `secrets.env` 的 `CODEX_MODEL`／`OPENAI_MODEL`、`OPENAI_BASE_URL`）與 `model_catalog_json = "models.codelk.json"`；`# CODELK:MANAGED:START/END` 區塊內 `[model_providers.codelk]`、`[projects."<專案根>"]`（`trust_level = "trusted"`）與 `[mcp_servers.<name>]` | 佔位符轉為 `env_vars = ["VAR"]`（Codex 不展開 `${VAR}`，改由 process env 透傳）；字面值才寫入 `[mcp_servers.<name>.env]` |
| `.codex/models.codelk.json` | 過濾後的 Codex 內建 model catalog（動態模型清單；由 `codex debug models` 取得模板） | — |

**模型選單（/model）**：

- 清單來源優先序（每工具各自解析）：`models.override.json` 的 `lists.<tool>`（手寫）→ `auto` 為 true 且 `models-cache.json` 有該 provider 清單時，依家族過濾（Claude→`claude|opus|sonnet|haiku|fable`、Codex→`^gpt-|^o[0-9]|codex`、Gemini→`gemini|gemma|learnlm`，無匹配則全收）→ `models.override.json` 的 `models.<tool>` → `secrets.env` 的預設模型（`ANTHROPIC_MODEL`／`CODEX_MODEL`／`GEMINI_MODEL`）。
- `models.override.json`（`.codelk/settings/models.override.json`，選配）欄位：`auto`（預設 true）、`replaceBuiltInOptions`（Claude `modelPicker.replaceBuiltInOptions`，預設 true）、`models.{claude,codex,gemini}`（預設模型 fallback）、`lists.{claude,codex,gemini}`（元素可為 `"id"`、`"id=Label"` 或 `{"model":"id","label":"Label"}`）。檔案無法解析時印黃色警告並忽略（改用 cache／預設模型）。
- 寫入：Claude `.claude/settings.json` 的 `modelPicker`；Gemini `.gemini/settings.json` 的 `experimental.dynamicModelConfiguration = true` + `modelConfigs.modelDefinitions.<id>`（`displayName`、`tier`、`family`、`isPreview:false`、`isVisible:true`）；Codex 產生 `.codex/models.codelk.json` 並在 `.codex/config.toml` 頂層受控區塊寫 `model_catalog_json = "models.codelk.json"`（項目以 `codex debug models` 內建 catalog 為模板：同 slug 直接沿用，否則同前綴或第一個模型複製後改 `slug`／`display_name`；探測不到 `codex` 時只寫最小 `{slug, display_name}` 條目）。
- 某工具無任何清單來源時：不建立／不寫入該工具的模型設定（Claude 保留既有 `modelPicker` 以外欄位；若先前由本渲染器寫過且清單已空，會移除受控的 `modelPicker`／Gemini 模型鍵）；`.codex/models.codelk.json` 不存在且清單為空時略過。`Test-RenderFresh` 以 `managed` 內的 `.claude/settings.json`、`.codex/models.codelk.json` 與 `.gemini/settings.json` 雜湊驗校（竄改時報 `managed content changed: <rel>`）。

**Server 欄位對應（以實跑結果為準）**：

- `command` 形式的 server：Claude 與 Gemini 的 JSON 都寫成 `"type": "stdio"`（原 `type` 有值則沿用）、`command`、`args`、`env`。Codex 寫 `[mcp_servers.<name>]` 的 `command`、`args`，`env` 中值**恰好是** `${VAR}` 的鍵收進 `env_vars = ["VAR"]`（同名去重），其餘字面值寫進 `[mcp_servers.<name>.env]`。
  - 注意：`env` 值若只是「包含」佔位符（例如 `Bearer ${TOKEN}`）而非整串 `${VAR}`，會被當成字面值寫入 Codex 的 `.env` 表，**不會**變成 `env_vars`；請讓該值單獨佔一個鍵。
- `url` 形式的 server：Claude 與 Gemini 的 JSON 都寫成 `"type": "http"`（原 `type` 有值則沿用）、`url`、`headers`。Codex 只寫 `url`，以及 server 層級的 `bearer_token_env_var`（若有）；**`headers` 不會寫入 Codex 的受控區塊**。
- 缺少 `command` 與 `url` 的 server 會被略過並印警告（`claude: MCP server <name> 缺少 command 或 url，已略過。` 等）。
- 區塊外若已有同名 `[mcp_servers.<name>]` 表（使用者手寫），會印 `.codex/config.toml 受控區塊外已存在手寫 [mcp_servers.<name>]，已略過此 server。` 並略過該 Server（不覆蓋手寫設定）。
- 佔位符檢查只掃描 server 的 `env` 與 `headers` 欄位；在 `secrets.env` 與 process env 都找不到值時，**只印黃色警告並保留佔位符**，不中止、不寫入明文。警告在所有結果行之後以 `WARNING: 未定義的變數 $VAR（secrets.env 與行程環境皆無值）；保留佔位符不展開。` 印出（黃字、非 stdout 結果行）。
- `mcp.json` 無法解析時報錯中止，不覆寫任何工具設定；工具設定 JSON 無法解析時拒絕覆寫該檔。
- **容錯 JSON 解析（ConvertFrom-CodelkJson）**：工具執行期可能寫出僅大小寫不同的重複鍵（例如 Claude Code 的 `.claude/.claude.json` 的 `projects` 同時出現 `"E:/MyProject"` 與 `"e:/MyProject"`），PowerShell 內建 `ConvertFrom-Json` 在 5.1 與 7 都會以重複鍵例外中止。渲染器與 `Test-RenderFresh` 改用 `codelk-common.ps1` 的 `ConvertFrom-CodelkJson`（自製遞迴下墜解析器，回傳大小寫敏感 `OrderedDictionary`；需 PS 5.1+，不依賴 `-AsHashtable`），可解析並原樣保留這類重複鍵。
- **Codex 受控區塊內的外來表**：Codex CLI 啟動後會把自己的 `[tui]` 表寫進 `.codex/config.toml`，而 toml_edit 會把它插在 `# CODELK:MANAGED:END` 之前（即受控區塊內）。驗校（`Test-RenderFresh`）改用 `codelk-common.ps1` 的 `Split-CodexManagedBlock` 只取渲染器擁有的區段（`[model_providers.codelk]`、`[projects."<root>"]`、`[mcp_servers.*]`）計算雜湊，外來表不算受控內容變更；重寫時把外來表搬出受控區塊之外保留（若區塊外已有同名表頭則不重複附加）。
- 更新 `render-state.json` 的 `render`：`rendererVersion`（目前 `1.1.6`）、`root`、`inputHash`、`inputs`、`outputs`、`managed`、`skills`、`agents`、`commands`；`managed` 為受控內容雜湊（JSON 的 `mcpServers` 以與 PowerShell 版本無關的 canonical JSON 計算；`.gemini/settings.json` 與 `.claude/settings.json` 以 `mcpServers`＋模型定義／`modelPicker` 計；Codex 為 `# CODELK:MANAGED:TOP:START/END` 區塊 + `# CODELK:MANAGED:START/END` 區塊；`.codex/models.codelk.json` 為整檔 SHA-256）。`inputs` 記 `.codelk/settings/mcp.json`、`.codelk/local/secrets.env`（存在時）、`.codelk/skills`、`.codelk/agents`、`.codelk/commands`（各自清單與內容雜湊）、`.codelk/settings/models.override.json`（存在時）與 `.codelk/local/models-cache.json`（存在時）；任一變動都會讓 `inputHash` 改變而觸發重建。`skills`、`agents`、`commands` 分別記錄本渲染器產生的技能 stub、代理與指令投影檔相對路徑 → 內容雜湊（`Test-RenderFresh` 依此驗校是否被改動或遺失）。
- **技能投影（stub SKILL.md）**：`.codelk/skills/<name>/SKILL.md` 是技能唯一真實來源；`apply-settings.ps1` 在 `.claude/skills/<name>/SKILL.md`、`.codex/skills/<name>/SKILL.md`、`.gemini/skills/<name>/SKILL.md` 產生**指標 stub**（只帶 `name`／`description` frontmatter、`<!-- CODELK:SKILL-STUB:auto -->` 標記與「執行前先讀 `.codelk/skills/<name>/SKILL.md`」指示），讓三工具都能列出技能，但不複製正文與附帶檔案（兩段式載入：工具先讀 stub 的 frontmatter 觸發，代理再讀 `.codelk/skills/<name>/SKILL.md`，因此需要 Read 權限）。輸出多一行 `SKILL stubs : <UPDATED|UNCHANGED> (<N> skill(s), <M> stub(s))`。
  - 工具目錄中**非 Codelk 產生**（無 `<!-- CODELK:SKILL-STUB:auto -->` 標記）的同名 `SKILL.md` 不覆寫、不記錄、不刪除，只印黃色警告。
  - 技能更名／刪除後，舊 stub（須含標記）與其空技能目錄會被移除；工具自帶的目錄（例如 `.codex/skills/.system`）不受影響。
  - `Test-RenderFresh` 偵測 stub 被改（`skill stub changed: <rel>`）、被刪（`skill stub missing: <rel>`）或輸入變動（`render input changed (mcp.json / secrets.env / skills / agents / commands / models)`）後觸發重建。
- **代理與指令投影**：`.codelk/agents/<name>.md`（YAML frontmatter：`name`、`description`、選用 `tools`／`model` 等與正文）投影為 `.claude/agents/<name>.md`、`.gemini/agents/<name>.md`（frontmatter ＋ body）與 `.codex/agents/<name>.toml`（`name`／`description`／`developer_instructions`；Codex 0.178 的 custom agent 格式）；`.codelk/commands/<name>.md`（`description` 與正文，正文以 `$ARGUMENTS` 取參）投影為 `.claude/commands/<name>.md`（`$ARGUMENTS` 原樣）與 `.gemini/commands/<name>.toml`（`description`／`prompt`，`$ARGUMENTS` 轉 `{{args}}`；無佔位符時自動在結尾附加 `{{args}}`）。Codex 0.178 沒有專案自訂指令檔，故不投影 commands。子目錄以 `:` 為命名空間（`commands/git/commit.md` → `git:commit`）。輸出多一行 `AGENTS/CMDS : <UPDATED|UNCHANGED> (<N> agent(s), <M> command(s); <K> file(s))`；每份投影頂端帶 `<!-- CODELK:AGENT:auto -->`／`<!-- CODELK:COMMAND:auto -->`（Codex 為 `# CODELK:AGENT:auto`／`# CODELK:COMMAND:auto`）標記，非 Codelk 產生的同名檔不覆寫只警告，來源移除後含標記者會刪除並清空目錄。`Test-RenderFresh` 會回報 `agent|command projection missing: <rel>`／`changed: <rel>`。
  - **與 skills 的 stub 不同，agents／commands 採「內容投影」（複製完整內容）**：skills 維持指標 stub（frontmatter 讓工具列出、代理再按需讀 `.codelk/skills/<name>/SKILL.md`，並保留 `scripts/`／`examples/` 等以來源目錄為 base 的附帶檔案）；agents 在子代理啟動時就需要完整系統提示詞（stub 會多一次 Read，且需要 Read 權限，對只給 `Bash` 等工具的 agent 會失效），commands 的 `$ARGUMENTS`／`{{args}}` 必須由工具端解析（stub 看不到模板就無法展開參數），Codex 的 agent TOML 也沒有 file include 或變數機制。兩者都是單一檔案、內容小、工具不會在執行期改寫，因此複製成本低且可由 `Test-RenderFresh` 驗校。
- **只比較受控內容**：工具設定檔的 `mcpServers`／Codex 受控區塊與上次相同時回報 `UNCHANGED`，不重寫整個檔案（保留工具執行期寫入的其他欄位與排版）。即使 `mcp.json` 為 `{ "mcpServers": {} }`，也會建立含 `"mcpServers": {}` 的設定檔（`CREATED`），讓後續驗校有檔可查。

### 輸出範例

實際格式（MCP 行目標欄寬 22、後接 ` : `；狀態為 `CREATED`／`UPDATED`／`UNCHANGED`）：

```text
AGENTS.md   : UPDATED (3 rule file(s))
MCP .claude/.claude.json   : UPDATED
MCP .gemini/settings.json  : CREATED
MCP .codex/config.toml     : UPDATED
SKILL stubs : UPDATED (1 skill(s), 3 stub(s))
AGENTS/CMDS : UPDATED (1 agent(s), 1 command(s); 5 file(s))
MODELS      : UPDATED (claude=2/manual, codex=2/cache, gemini=3/default)
rulesIndex  : UPDATED (sha256:ae6a7acf...)
render      : UPDATED (sha256:3da06162...)
Mode        : full
```

- `MODELS` 摘要每工具為 `項目數/來源`（`manual`＝`models.override.json` 的 `lists`、`cache`＝`models-cache.json` 過濾後、`default`＝`models`／`secrets.env` 預設模型、`none`＝無清單）；`MODELS : UPDATED` 表示 Claude `modelPicker`、Gemini 模型定義或 Codex catalog 有任一副檔更新。

- 剛播種或沒有任何變更時，所有狀態為 `UNCHANGED`，摘要行（`rulesIndex`、`render`）的狀態是**整份 state 是否變更**的聯集：`render` 變了（例如改了 `mcp.json`），`rulesIndex` 那行也會印 `UPDATED`。
- `-RefreshRulesOnly` 時只印兩行摘要，結尾為：

  ```text
  AGENTS.md   : UNCHANGED (2 rule file(s))
  rulesIndex  : UNCHANGED (sha256:...)
  Mode        : RefreshRulesOnly (render untouched)
  ```

> 母版倉庫（`role = template`）拒絕執行；請在派生倉庫或 project 中執行。

---

## 8. 同步與升級

兩條通道都由 **framework 倉庫**的 `scripts/` 執行（framework 擁有兩支同步器），把上游內容推到 project。**shared 不是同步者**，只是被 `sync-shared.ps1 -SharedDir` 指向的上游。

### shared 生態：專案如何「使用」shared（實體複製模型）

- **母版是唯一真實來源**：shared 的內容（`.codelk/rules/**`、`.codelk/roles/**`、`.codelk/skills/**`、`.codelk/agents/**`、`.codelk/commands/**`、`.codelk/settings/mcp.json`）只在母版維護；**不要**把派生出的 shared 目錄當成長期獨立倉庫 `git init` 後直接改（避免母版與 shared 兩邊各自漂移）。
- **shared 是派發產物，不是獨立版控的角色**：每次用 `export-role.ps1 -Role shared` 從母版重新派生即可（輸出到 `dist/shared` 或固定目錄如 `E:\Codelk-Shared` 都行；內容變了直接重新派生覆蓋）。shared 的版號／變更紀錄與母版共用，不另外維護。
- **複製，不是連線**：`sync-shared.ps1` 把 shared 的受管資產**複製**進專案自己的 `.codelk/`，並把來源寫入專案 `.codelk/manifest.json` 的 `shared` 區塊（`name`／`source`／`version`／`hashes`）；之後專案自給自足，shared 目錄移走或離線都不影響專案啟動（v9 的「實體 Vendoring／自包含運行」）。
- **shared 目錄本身不是可執行專案**：沒有 `start-*.ps1`、`.claude/.codex/.gemini` 運行殼、`.codelk/local/` 與 `manifest.json`；它只當 `sync-shared.ps1 -SharedDir` 的上游，且有自己一份 `AGENTS.md`／`README.md` 說明用途（`templates/framework/AGENTS-shared.md.example`／`README-shared.md.example` 落根）。
- **第一次 `sync-shared`＝訂閱**：目前沒有獨立的「訂閱設定檔」；成功的第一次同步後，`.codelk/manifest.json` 的 `shared` 區塊就是訂閱紀錄（專案端可用 `name`、`version`、`hashes` 判斷來源與版本）。即使內容與既有檔相同（`Written : 0`），仍會 `SYNCED` 並填入該區塊。
- **更新生命週期（母版 → 專案）**：
  1. 母版新增／修改共用資產（`.codelk/rules/**`、`.codelk/skills/**`、`.codelk/agents/**`、`.codelk/commands/**`、`.codelk/roles/**`、`.codelk/settings/mcp.json`），commit 到母版。
  2. 重新派生 shared：`pwsh -NoProfile -File scripts/export-role.ps1 -Role shared`（如需固定路徑可加 `-OutDir E:\Codelk-Shared -Force`；它只是最新派生物，不需版控）。
  3. 由 framework 端對每個已接上 shared 的專案執行 `sync-shared.ps1 -ProjectDir <專案> -SharedDir <shared>`；有變更 → `SYNCED` 並自動重建渲染（`Render : OK`）；無變更 → `UP-TO-DATE`。
  4. 專案自身持續開發（`git commit`）不影響 shared 同步；同步只碰 shared 受管檔，專案自有的 `domain-rules.md`、`project-rules.md`、`src/` 等不受影響。
- **回灌（專案 → 母版，手動移植）**：專案在 `.codelk/skills/<name>/` 寫出可跨專案共享的技能或規則後，由**母版維護者手動移植**回母版 `.codelk/`，再驗證、commit、重新派生 shared，其他專案下次 `sync-shared` 即取得新能力。沒有自動回灌腳本；步驟見 [docs/MAINTAINING.md](MAINTAINING.md)「回灌 shared 資產到母版」。
  - 只移植受管內容（`.codelk/rules/**`、`.codelk/roles/**`、`.codelk/skills/**`（整個技能目錄含附帶檔案）、`.codelk/agents/**`、`.codelk/commands/**`、`.codelk/settings/mcp.json`），**不要**帶入專案的 `AGENTS.md`、`role.json`、`VERSION`、`CHANGELOG.md`。
  - 同名衝突：若專案自行建了與母版同名的技能／規則但內容不同，下一次 `sync-shared` 會報 `Untracked Collision`（需 `-Force <relPath>` 或先合併）；回灌時盡量沿用專案內的目錄名與路徑，且只回灌「跨專案通用」者，領域專屬技能留在專案。
- **多專案**：一份 shared 上游、每個專案各自複製一份；每個專案各跑一次 `sync-shared.ps1`。目前 `manifest.json` 只有單一 `shared` 區塊，不支援多個 shared 來源（要合併成一個 shared 倉庫）。
- **版本號**：shared 的 `VERSION`／`CHANGELOG.md` 與母版共用（`role.json` 的 shared owns 含兩者）；內容變了但版號相同時，`sync-shared` 仍會因 Hash 不同而 `SYNCED`。發版時依 `.codelk/rules/git-tag-policy.md` 更新 `VERSION` 與 `CHANGELOG.md`。
- **shared 裡的技能**：把技能放進 `.codelk/skills/<name>/SKILL.md`；`sync-shared` 複製到專案 `.codelk/` 後會自動呼叫 `apply-settings.ps1`，三工具的 stub 隨之建立。技能更名／刪除時，舊 stub 會由渲染器移除（僅限帶 `CODELK:SKILL-STUB:auto` 標記者）。

### 共同契約（兩通道相同）

1. 驗證上游 `role`（framework 或 shared）與目標 `role = project`（`sync-framework` 亦接受 `shared`）。
2. 取目標 `.codelk/local/.sync.lock`；有存活 `activeSessions` 即拒絕。
3. **無變更短路**：版本與全部受管檔 Hash 一致 → `Mode      : UP-TO-DATE`，不備份、不改 manifest。
4. **全量衝突預檢**：先收集所有衝突再決定是否中止；有未被覆寫的衝突時列出全部並中止，**磁碟不動**。
   - `Local Modified`：磁碟現況 Hash ≠ manifest 紀錄
   - `Untracked Collision`：上游新增檔案，但本地已存在未被 manifest 追蹤且內容不同的同名檔
   - `Local Deleted`：受管檔在本地已刪除，但上游仍有
   - `Upstream Removed + Local Modified`：上游已移除，但本地檔案曾被修改
5. 通過後備份將被改寫／刪除的既有檔至 `.codelk/local/backup/<txId>/`（滾動保留最近 5 次交易）。
6. 逐檔寫 `.codelk.tmp` → 驗 SHA-256 → 原子替換（或刪除）；最後原子更新 `.codelk/manifest.json`。
7. 啟動時與上游版本不同但磁碟無差異，也會更新 manifest 的 `version` 並回報 `SYNCED`。

### 通道 1：sync-framework.ps1（framework → project）

```powershell
pwsh -NoProfile -File <framework>\scripts\sync-framework.ps1 -ProjectDir <project> [-FrameworkDir <framework>] [-Force <relPath[]>] [-ForceAll]
```

- 上游 `-FrameworkDir` 預設為腳本 `scripts/` 的上一層（即 framework 根）。
- **受管檔**：`start-*.ps1`（來源 `templates/start-*.ps1.example`）＋ `.codelk/bin/*.ps1`（來源 framework 根 `.codelk/bin/`）。`templates/` 其他範本不經此通道推送。
- 更新 manifest 的 `framework` 區塊：`source`、`version`（來自 framework `VERSION`）、`lastTxId`、`hashes`。
- 精準覆寫：`-Force start-codex.ps1,.codelk/bin/apply-settings.ps1`；全部覆寫：`-ForceAll`。被覆寫的衝突在清單中標為 `OVERRIDE`。

### 通道 2：sync-shared.ps1（shared → project）

```powershell
pwsh -NoProfile -File <framework>\scripts\sync-shared.ps1 -ProjectDir <project> -SharedDir <shared> [-SourceName <name>] [-Force <relPath[]>] [-ForceAll]
```

- **受管範圍（檔案級白名單）**：`.codelk/rules/**`、`.codelk/roles/**`、`.codelk/skills/**`、`.codelk/agents/**`、`.codelk/commands/**`、`.codelk/settings/mcp.json`（自動排除 `.gitkeep`）。
- 由 framework 模板建立、且屬 shared 白名單的檔案（`.codelk/settings/mcp.json`、`.codelk/rules/file-naming.md`、`.codelk/rules/git-tag-policy.md`、`.codelk/rules/powershell-standards.md`）在 `seed-project` 時已記入 `manifest.shared.hashes`；`sync-shared` 首次執行時若內容相同會直接 adopt 更新，不會誤報 `Untracked Collision`。
- **不干擾專案自有資產**：只比對「上游清單 ∪ `manifest.shared.hashes`」，**不掃描**白名單外的檔案；專案自有的 `.codelk/rules/*.md`、`.codelk/skills/*` 不會被刪或覆蓋。
- 不觸碰 shared 自身的 `CLAUDE.md`、`AGENTS.md`、`VERSION`、`role.json`、`LICENSE`、`CHANGELOG.md`、`.gitattributes`。
- `-SourceName`：寫入 `manifest.shared.name`；未指定時取 shared `role.json` 的 `name`（非通用名稱時），否則取來源資料夾名。
- 更新 manifest 的 `shared` 區塊（保留 `framework` 與其他欄位）。
- **SYNCED 後自動聯動**：於釋放鎖前以 `-LockHeld` 呼叫 `.codelk/bin/apply-settings.ps1` 刷新 `AGENTS.md` 索引與三工具設定；輸出多一行 `Render    : OK`（失敗為 `WARNING` 並回傳 exit 1，但資產已提交）。

### 回退

同步器沒有內建 `--rollback`。回退方式：

1. 從 `.codelk/local/backup/<txId>/` 找出交易前的檔案（保留目錄結構），手動複製回原位。
2. 若需要重新採用上游版本，修正本地衝突後重跑同步器（或 `-Force` 指定路徑）。
3. 備份只滾動保留最近 5 次；重要變更前請自行 commit。

### 典型升級流程

```powershell
# 在母版更新並重新派生 framework／shared 後
pwsh -NoProfile -File <framework>\scripts\sync-framework.ps1 -ProjectDir <project>
pwsh -NoProfile -File <framework>\scripts\sync-shared.ps1 -ProjectDir <project> -SharedDir <shared>
# 兩者最後都會確認渲染產物最新；若有衝突依上面清單處理
```

---

## 9. 模型清單：sync-models.ps1

**位置**：`.codelk/bin/sync-models.ps1`。查詢各端點模型清單並**只寫** `.codelk/local/models-cache.json`。

```powershell
pwsh -NoProfile -File .codelk/bin/sync-models.ps1 [-TimeoutSec 5] [-OllamaTimeoutSec 2] [-SkipOllama] [-IncludeOllama] [-LockHeld]
```

| Provider | 端點來源 | 金鑰 | 請求 |
|---|---|---|---|
| `anthropic` | `ANTHROPIC_BASE_URL`（預設 `https://anthropic.com`） | `ANTHROPIC_AUTH_TOKEN`，否則 `ANTHROPIC_API_KEY` | `<base>/v1/models`（base 已以 `/v1` 結尾則 `<base>/models`） |
| `openai` | `OPENAI_BASE_URL`（預設 `https://openai.com`） | `OPENAI_API_KEY`，否則 `CODELK_API_KEY` | `<base>/models` |
| `gemini` | `GOOGLE_GEMINI_BASE_URL`（預設 `https://generativelanguage.googleapis.com`） | `GEMINI_API_KEY` | `<base>/v1beta/models`（`x-goog-api-key`；回應名稱去除 `models/` 前綴） |
| `ollama` | `OLLAMA_BASE_URL`（預設 `http://localhost:11434`） | 不需金鑰 | `<base>/api/tags`（短逾時） |

- 讀取 `.codelk/local/secrets.env`（優先）與行程環境變數；無設定／無金鑰 → `SKIPPED : no credentials`。
- 逾時：`-TimeoutSec` 預設 5 秒；Ollama 取 `min(TimeoutSec, OllamaTimeoutSec)`，預設 2 秒。`-SkipOllama` 略過 Ollama；`-IncludeOllama` 為明示用（預設即會探測）。
- **全數端點失敗**：若已有舊快取 → 保留並印黃色警告（`Cache : PRESERVED`）；無舊檔 → 建立空結構（`Cache : CREATED (empty)`）；**退出碼維持 0**。
- 部分成功：成功者更新，其餘保留舊快取對應 provider 的內容。
- 快取格式（`codelk-models-cache.v1`）：

  ```json
  {
    "schema": "codelk-models-cache.v1",
    "updatedAt": "2026-12-25T00:00:00.000Z",
    "providers": {
      "anthropic": { "endpoint": "https://.../v1/models", "models": ["..."] },
      "openai":    { "endpoint": "https://.../models",    "models": ["..."] },
      "gemini":    { "endpoint": "https://.../v1beta/models", "models": ["..."] },
      "ollama":    { "endpoint": "http://localhost:11434/api/tags", "models": ["..."] }
    }
  }
  ```

- 輸出範例：

  ```text
  anthropic  : OK       12 model(s) @ https://.../v1/models
  openai     : OK       8 model(s) @ https://.../models
  gemini     : OK       5 model(s) @ https://.../v1beta/models
  ollama     : SKIPPED  unreachable @ http://localhost:11434/api/tags
  Cache      : UPDATED (E:\MyProject\.codelk\local\models-cache.json)
  ```

- **絕不輸出任何金鑰值**；只回報端點 URL 與模型數量。
- 母版（`role = template`）拒絕執行；存在存活 `activeSessions` 時拒絕執行。

---

## 10. 從 0.2.0 遷移：migrate-v02.ps1

**位置**：framework 倉庫的 `scripts/migrate-v02.ps1`。把舊版 0.2.0 專案（根目錄散置 `start-*.ps1`、`apply-settings.ps1`、`privacy-settings.conf`、`.env`、`framework.json` 等）遷移為新結構。三階段**冪等**，可中斷續跑。

```powershell
pwsh -NoProfile -File <framework>\scripts\migrate-v02.ps1 -ProjectDir <project> [-FrameworkDir <framework>]
```

- `-FrameworkDir` 預設為本腳本 `scripts/` 的上一層。
- 狀態存於 `.codelk/local/migration-state.json`（`codelk-migration.v1`）：`status`、`sourceFramework`、`backedUpFiles`、`conflictResolved`、`blockedByScan`、`historyKeyWarning`、`updatedAt`、`completedAt`。
- 目標為母版或 framework 時拒絕；存在存活 `activeSessions` 時拒絕。

### 狀態機

| 狀態 | 動作 |
|---|---|
| `backed_up`（狀態一） | 備份舊根目錄框架檔至 `.codelk/local/legacy-backup/`（暫留 `framework.json`）；從舊設定檔／舊啟動器抽離明文金鑰寫入 `.codelk/local/secrets.env`（UTF-8 無 BOM + LF）。同鍵不同值 → 寫出 `.codelk/local/secrets.env.conflict.tmp`（只記鍵名與遮蔽值），狀態轉 `pending_merge` 並停止。 |
| `pending_merge`（狀態二） | 檢查 `secrets.env.conflict.tmp` 是否已移除；未移除即中止並提示。人工合併並刪除 tmp 後重跑，記錄 `conflictResolved=true` 並繼續狀態三。 |
| `verified`（狀態三） | 安裝新版骨架（`start-*.ps1`、`.codelk/bin/*`、`role.json`、乾淨運行殼設定）、`apply-settings.ps1 -LockHeld` 首次渲染、**全庫明文機密掃描**（Git index／working tree／未追蹤檔，排除 `.codelk/local/`；命中則遮蔽前 4 碼並中止，狀態停在 `pending_merge`、不提交 manifest）、原子提交 `manifest.json`、移除 `framework.json`、寫入 `verified`。 |

### 特殊分支

- **已完成再跑**：`Status     : verified (already migrated)`，exit 0。
- **中斷收尾**：manifest 已存在且有效（或已提交）但狀態不是 `verified` → 補刪 `framework.json`、寫入 `verified`，輸出 `Status     : verified (manifest already committed; cleanup completed)`。
- **歷史提交中的金鑰**：以 `git log -p` 掃到的話只警告並記 `historyKeyWarning=true`（不改寫歷史；需自行處理）。
- **安全掃描命中**：訊息為 `安全掃描發現 N 處明文憑證或殘留舊檔（值已遮蔽）；已中止且未提交 manifest...`；依訊息列出的檔案位置清理後重跑。

---

## 11. 可選全域設定：install-global.ps1

**位置**：framework 倉庫的 `scripts/optional/install-global.ps1`（層級 1，不屬核心主線；在 framework 倉庫內）。單檔自包含，不 dot-source `codelk-common.ps1`，不依賴專案 `.codelk/` SSOT、不寫入版本控制。

**用途**：把 `secrets.env` 的模型閘道設定寫入**目前 Windows 使用者**的全域工具設定，讓不經 `start-*.ps1` 啟動的工具也能使用同一組端點。

### 用法

```powershell
# 先預覽（不寫入任何檔案或環境變數）
pwsh -NoProfile -File <framework>\scripts\optional\install-global.ps1 -Preview

# 正式安裝（會先備份）
pwsh -NoProfile -File <framework>\scripts\optional\install-global.ps1

# 還原安裝前狀態（安裝後被修改者預設保留；-Force 強制還原）
pwsh -NoProfile -File <framework>\scripts\optional\install-global.ps1 -Uninstall [-Force] [-Preview]

# 其他：不設定 User 環境變數／指定金鑰來源／指定測試家目錄
... -SkipEnvVar
... -SecretsPath <path>
... -TargetHome <path>
```

| 參數 | 說明 |
|---|---|
| `-TargetHome` | 目標使用者家目錄；預設 `$env:USERPROFILE`（測試可指向暫存目錄） |
| `-SecretsPath` | 金鑰來源；預設為本腳本往上兩層 repo 根的 `.codelk/local/secrets.env` |
| `-Preview` | 只顯示將變更項目，不寫入 |
| `-Uninstall` | 依 manifest 還原；刪除新建檔／還原或移除環境變數；完成後移除 `.codelk-global` |
| `-Force` | 搭配 `-Uninstall`：安裝後被修改的項目也強制還原 |
| `-SkipEnvVar` | 不設定 User 環境變數 `CODELK_API_KEY` |

### 寫入對象（全部合併寫入、保留使用者自訂欄位）

| 目標 | 內容 |
|---|---|
| `%USERPROFILE%\.claude\settings.json` | `env`：`ANTHROPIC_BASE_URL`、`ANTHROPIC_AUTH_TOKEN`、`ANTHROPIC_MODEL` |
| `%USERPROFILE%\.codex\config.toml` | 頂層 `model`、`model_provider = "codelk"`；受控區塊 `# CODELK:MANAGED:START/END` 內 `[model_providers.codelk]`（`name`、`base_url`、`env_key = "CODELK_API_KEY"`、`wire_api = "responses"`） |
| `%USERPROFILE%\.gemini\settings.json` | `model.name`（`GEMINI_MODEL`） |
| `%USERPROFILE%\.gemini\.env` | `GOOGLE_GEMINI_BASE_URL`、`GEMINI_API_KEY`、`GEMINI_MODEL` |
| User 環境變數 `CODELK_API_KEY` | 值取 `CODELK_API_KEY` 或 `OPENAI_API_KEY`（`-SkipEnvVar` 略過） |

- 變更前備份到 `%USERPROFILE%\.codelk-global\backup\`，狀態記於 `%USERPROFILE%\.codelk-global\manifest.json`（`codelk-global.v1`：`installedAt`、`targetHome`、`files[]` 的 `rel`／`existed`／`backup`／`installedHash`、`env[]`）。
- 重跑時無變更回報 `UNCHANGED`（冪等）。
- `-Uninstall` 時安裝後被修改的檔案／環境變數回報 `SKIP` 並保留 manifest；需 `-Force` 才強制還原。
- 輸出只顯示鍵名與遮蔽值（前 4 碼 + `****`），不輸出完整金鑰。
- **注意**：本工具會寫真實使用者家目錄。若不確定先跑 `-Preview`；正式寫入前會自動備份，可用 `-Uninstall` 還原（`-Uninstall` 也會還原或移除 User 環境變數 `CODELK_API_KEY`，不是只刪檔）。
- **覆寫範圍**：合併寫入保留其他欄位，但它管理的鍵（`ANTHROPIC_BASE_URL`／`ANTHROPIC_AUTH_TOKEN`／`ANTHROPIC_MODEL`、`model`、`model_provider`、`[model_providers.codelk]`、`model.name`、Gemini `.env` 三鍵、`CODELK_API_KEY`）會以 `secrets.env` 的值覆蓋；若既有全域設定是手工維護的，先 `-Preview` 對照。
- 生效範圍是**本機、本 Windows 使用者**；換機器或換賬戶要重跑一次。用於母版維護時（在母版資料夾按右鍵 → 以 VS Code 開啟後於整合終端直接打 CLI）見 [docs/MAINTAINING.md](MAINTAINING.md) 的「可選：用全域設定…」。
- 與 `start-*.ps1` 的關係：`start-*.ps1` 是專案隔離模式（優先）；`install-global.ps1` 只是給直接開全域 CLI 時用的可選便利工具，兩者可同時存在。右鍵開啟的 VS Code 是一般工作區（沿用全域設定），不是 `start-vs-code.ps1`（無隔離環境、無 `activeSessions` 登記、不擋既有進程）。

---

## 12. 疑難排解

| 訊息／現象 | 原因 | 處理 |
|---|---|---|
| `母版倉庫（role = template）不執行...` | 在母版根目錄執行了啟動器／`apply-settings`／`sync-models`／`seed-project` | 改在派生倉庫（`dist/<role>`）或 project 中執行；母版只跑 `export-role.ps1`（見 [GETTING-STARTED.md](GETTING-STARTED.md)） |
| `CONFLICT <relPath> [Untracked Collision]` | 本地已有同名的未追蹤檔且內容與上游不同（`seed-project` 寫入的 `mcp.json` 與共用規則已記入 `manifest.shared.hashes`，正常不會觸發） | 確認要採用 shared 版本時加 `-Force <relPath>` 再跑一次（磁碟未被改動） |
| 直接派生 project 後執行 `apply-settings`／`start-*` 失敗或無 `secrets.env` | 用了 `export-role.ps1 -Role project` 而不是 `seed-project.ps1` | 改用 framework 的 `seed-project.ps1` 建立專案（見第 4 節「派生 project vs 播種」） |
| `取得鎖逾時：目前由 <op>（pid N）持有` | 另一支腳本仍在執行，或鎖檔持有 PID 存活 | 等它結束；若確定卡住，確認該 PID 後結束它（陳舊鎖會自動回收） |
| `專案仍有活躍會話：<tool> (pid N)；請先結束後再執行。` | 某個工具仍在執行（`render-state.json` 的 `activeSessions` 有存活 PID） | 關閉該工具；若行程已不存在，重跑任何腳本會自動清除陳舊會話 |
| `skill stub changed: <rel>`／`skill stub missing: <rel>`／`render input changed (mcp.json / secrets.env / skills)` | `.claude/skills`、`.codex/skills`、`.gemini/skills` 的指標 stub 被改／刪，或 `.codelk/skills` 變動 | 重跑 `apply-settings.ps1`（或直接啟動器，會自動重建）；不要在工具目錄手改 stub |
| `WARNING: <rel> 已存在且非 Codelk 產生（無 <!-- CODELK:SKILL-STUB:auto --> 標記），已保留、不覆寫。` | 工具目錄已有同名但非 Codelk 產生的 `SKILL.md` | 該檔被保留；若希望由 Codelk 接管，先自行移除或改名該檔後重跑 `apply-settings.ps1` |
| Codex CLI 工具呼叫失敗：`host executable was not found`（`codex-code-mode-host.exe`）或 `codex-windows-sandbox-setup.exe` `program not found` | 只複製了 `codex.exe` 而缺少同包附屬執行檔（npm `@openai/codex` 的 `vendor/x86_64-pc-windows-msvc/bin/` 與 `codex-resources/`） | 把 `codex-code-mode-host.exe`、`codex-windows-sandbox-setup.exe`（及 `codex-command-runner.exe`、`rg.exe`）複製到 `codex.exe` 所在目錄，或改建 `codex.cmd` 指向 npm vendor 的完整目錄 |
| Codex CLI 工具呼叫失敗：`CreateProcessWithLogonW failed: 1385`（Windows 沙箱帳號被政策禁止登入） | 全域設定 `[windows] sandbox = "elevated"` 在受管理的 Windows 上被「Deny log on locally」擋下 | 在 `.codex/config.toml` 設 `[windows] sandbox = "unelevated"`（或 `codex exec -c 'windows.sandbox="unelevated"'`）；不需關閉沙箱 |
| `渲染產物已變更（...），但尚有活躍會話` | 改了規則或 `mcp.json`，但舊會話還在 | 先結束既有會話，再啟動；或關閉後手動跑 `apply-settings.ps1` |
| `渲染重建後驗校仍失敗：...` | 自動重建後 `render-state.json` 仍不符（例如檔案被鎖、`mcp.json` 無效） | 手動跑 `apply-settings.ps1` 看錯誤訊息，修正後重試 |
| `找不到 CLI 指令：<tool>` | CLI 不在 PATH | 安裝並確認 `claude`／`codex`／`gemini`／`code` 可在終端直接執行 |
| `Win32 錯誤 193（%1 不是有效的 Win32 應用程式）` | 把 PowerShell 墊片（`.ps1`）當成可執行檔直接交給 `Start-Process` | 啟動器已以 `.exe`／`.cmd` 優先解析並對 `.ps1` 改走 `PowerShell -NoProfile -File`；自訂腳本請遵守 `.codelk/rules/powershell-standards.md` §6 |
| `Not inside a trusted directory and --skip-git-repo-check was not specified.`（Codex CLI） | 專案目錄不在任何 Git 倉庫內（`seed-project` 不會執行 `git init`；Codex CLI 0.178+ 只把 Git 倉庫視為受信任目錄，`config.toml` 的 `[projects."<根>"]` 無法取代） | 在專案根目錄 `git init`（建議）；或由 `start-codex.ps1` 啟動（非 Git 倉庫時會自動在 `exec`／`e` 後補 `--skip-git-repo-check`）；或手動帶 `codex exec --skip-git-repo-check "..."` |
| `找不到 VS Code（code 指令或 Code.exe）` | `code` 不在 PATH | 在 VS Code 執行「Shell Command: Install 'code' command in PATH」 |
| `偵測到既存 VS Code 進程（PIDs: ...）` | 已開著 VS Code；預設模式下隔離環境變數會被既有主進程繼承（互動式環境會詢問是否改用隔離實例） | 答 `Y` 改用隔離實例；或完全結束所有 VS Code 視窗後重跑；或直接改用 `start-vs-code.ps1 -IsolatedProfile`（或 `-UserDataDir <dir>`）開啟獨立實例 |
| `要改用隔離實例（-IsolatedProfile）開啟嗎？[Y/n]` | 偵測到既有 VS Code 進程的互動式詢問 | 答 `Y`／Enter 以隔離實例開啟；答 `n` 拒絕（exit 1）；非互動環境不會出現此提示（自動拒絕） |
| `本專案已有活躍 VS Code 會話（PIDs: ...）` | 本專案先前由啟動器開啟的視窗仍在執行（隔離實例模式，或預設模式遇到既有 Code 進程時） | 先關閉該視窗（背景守望程序會清除會話記錄）再重跑；不要同時開兩個同一專案的隔離實例 |
| `指定的 user-data-dir 已被其他 VS Code 實例使用（<dir>）` | 該 `--user-data-dir` 已被其他 `Code.exe` 主進程占用 | 關閉使用該目錄的實例，或改用 `-UserDataDir` 指定不同目錄 |
| 跑完 `start-vs-code.ps1` 後終端出現大量 `[main …]`／`update#setState` log | 舊版啟動器未設 `ELECTRON_NO_ATTACH_CONSOLE=1`，Electron 主行程 `AttachConsole(-1)` 附著到啟動者主控台 | 同步最新 `start-vs-code.ps1`（`sync-framework.ps1 -Force start-vs-code.ps1`）；新版會設 `ELECTRON_NO_ATTACH_CONSOLE=1` |
| 跑完 `start-vs-code.ps1` 未看到「VS Code 已啟動（isolated, pid N）」 | 舊版啟動器在啟動前呼叫 `FreeConsole()`，使 stdout 控制代碼失效 | 同步最新 `start-vs-code.ps1`；新版已移除 `FreeConsole()` |
| `找不到 .codelk/local/secrets.env，將只使用行程環境變數。`（黃色警告） | 專案沒有 `secrets.env` | 複製範本並填入金鑰（見第 5 節）；若確實要用 process env 可忽略 |
| `未定義的變數 ${VAR}（secrets.env 與行程環境皆無值）；保留佔位符不展開。`（黃色警告） | `mcp.json` 引用的環境變數沒有來源 | 在 `secrets.env` 加上 `VAR=...`（或確認該 MCP 不需要此鍵）；渲染不中止 |
| `.codelk/settings/mcp.json 無法解析：...` | `mcp.json` 不是合法 JSON | 修正 JSON 後重跑 `apply-settings.ps1`（不會覆寫工具設定） |
| `<工具設定> 無法解析為 JSON，拒絕覆寫：...` | `.claude/.claude.json`／`.gemini/settings.json` 被手動改壞 | 修正或還原該 JSON 後重跑；僅大小寫不同的重複鍵（如 Claude Code 寫出的 `projects` 鍵）已由 `ConvertFrom-CodelkJson` 容錯，不應再報此錯 |
| `.codex/config.toml 受控區塊格式錯誤：找到 START 但找不到 END` | 受控區塊標記被刪掉一半 | 補回配對的 `# CODELK:MANAGED:START`／`END` 後重跑；不要手動編輯區塊內容 |
| `AGENTS.md 受控區塊格式錯誤：找到 START 但找不到 END` | 受控區塊標記被刪掉一半 | 補回配對的 `<!-- CODELK:MANAGED:START -->`／`<!-- CODELK:MANAGED:END -->` 後重跑；不要手動編輯區塊內容 |
| `同步中止：N 項衝突未覆寫（可用 -Force <relPath> 或 -ForceAll）。磁碟未變更。` | 本地改了受管檔、刪了受管檔或出現未追蹤同名檔 | 看輸出的 `CONFLICT <relPath> [Kind]`；想保留本地修改就自行合併後再同步；要採用上游就 `-Force <relPath>` 或 `-ForceAll` |
| `找不到目標 .codelk/manifest.json；請先執行 seed-project.ps1 初始化專案。` | 目標不是 seed 出來的專案 | 先 `seed-project.ps1`，或確認 `-ProjectDir` 指對 |
| `上游必須是 framework 倉庫（role = framework）；目前為 'template'` | 把母版路徑傳給同步器／`seed-project` | 先 `export-role.ps1 -Role framework`，改用 `dist/framework` |
| `暫存檔雜湊驗證失敗：<path>` | 寫入過程磁碟被干擾或檔案被鎖 | 重跑；若持續，檢查磁碟／防毒軟體 |
| `secrets.env 存在 N 項金鑰衝突；已寫出 secrets.env.conflict.tmp`（migrate） | 舊設定檔與既有 `secrets.env` 同鍵不同值 | 打開 `.codelk/local/secrets.env.conflict.tmp`（值已遮蔽）人工合併到 `secrets.env`，刪除 tmp 後重跑 `migrate-v02.ps1` |
| `安全掃描發現 N 處明文憑證或殘留舊檔（值已遮蔽）`（migrate） | 專案 index／working tree／未追蹤檔仍有明文金鑰或舊檔 | 依訊息列出的位置移除或改為佔位符，重跑 `migrate-v02.ps1` |
| `已指定 -LockHeld，但找不到 .sync.lock` | 手動直接帶 `-LockHeld` 呼叫，但沒有父腳本持鎖 | 由啟動器／同步器呼叫，或拿掉 `-LockHeld` |
| `install-global.ps1` 的 `SKIP`／`Uninstall incomplete` | 安裝後對應檔案／環境變數被改過，預設不覆寫 | 想強制還原則加 `-Force`；否則先手動確認差異 |
| `PATH` 中有多個 `pwsh` / 執行政策問題 | 各機器環境不同 | 統一用 `pwsh -NoProfile -File <path>` 或 `powershell.exe -NoProfile -File <path>`；交付前跑 lint（見附錄） |

---

## 13. 附錄：參數與檔案速查

### 參數速查

| 腳本 | 必要參數 | 常用參數 |
|---|---|---|
| `scripts/export-role.ps1` | `-Role <framework\|shared\|project>` | `-OutDir`、`-Force` |
| `scripts/maintainer/verify-master.ps1` | — | `-Root`、`-WorkDir`、`-Keep`、`-SkipLint`、`-SkipSync` |
| `scripts/seed-project.ps1` | `-TargetDir` | `-FrameworkDir`、`-SharedDir`、`-Force`、`-NoShortcuts` |
| `scripts/sync-framework.ps1` | `-ProjectDir` | `-FrameworkDir`、`-Force`、`-ForceAll` |
| `scripts/sync-shared.ps1` | `-ProjectDir -SharedDir` | `-SourceName`、`-Force`、`-ForceAll` |
| `scripts/migrate-v02.ps1` | `-ProjectDir` | `-FrameworkDir` |
| `scripts/optional/install-global.ps1` | — | `-Preview`、`-Uninstall`、`-Force`、`-SkipEnvVar`、`-TargetHome`、`-SecretsPath` |
| `.codelk/bin/apply-settings.ps1` | — | `-RefreshRulesOnly`、`-LockHeld`（父腳本用） |
| `.codelk/bin/sync-models.ps1` | — | `-TimeoutSec`、`-OllamaTimeoutSec`、`-SkipOllama`、`-IncludeOllama`、`-LockHeld`（父腳本用） |
| `.codelk/bin/new-launcher-shortcuts.ps1` | — | `-Force`（安靜覆寫）、`-Quiet`（不輸出） |
| `start-claude.ps1`／`start-codex.ps1`／`start-gemini.ps1` | — | 其餘參數原樣轉發給 CLI |
| `start-vs-code.ps1` | — | `-IsolatedProfile`、`-UserDataDir <dir>`、`-NoPrompt`；`-CleanupPid`、`-CleanupStart`（背景守望專用） |
| `.codelk/scripts/lint-ps.ps1`（母版；project 亦隨 `.codelk/**` 帶走；framework 模板 `templates/framework/.codelk/scripts/lint-ps.ps1.example` 讓新播種專案內建） | — | `-Root` |

### 檔案位置速查

| 想知道什麼 | 看哪裡 |
|---|---|
| 受管檔來源與版本 | `<專案>/.codelk/manifest.json` |
| 渲染是否最新 | `<專案>/.codelk/local/render-state.json` |
| 現在誰持鎖 | `<專案>/.codelk/local/.sync.lock` |
| 哪些工具在跑 | `render-state.json` 的 `activeSessions` |
| 同步前備份 | `<專案>/.codelk/local/backup/<txId>/`（最多 5 份） |
| 遷移進度 | `<專案>/.codelk/local/migration-state.json` |
| 模型清單 | `<專案>/.codelk/local/models-cache.json` |
| 金鑰 | `<專案>/.codelk/local/secrets.env` |
| 全域設定備份／manifest | `%USERPROFILE%\.codelk-global\` |
| 規則檔（會被索引） | `<專案>/.codelk/rules/*.md`（僅根層級） |
| MCP 定義 | `<專案>/.codelk/settings/mcp.json` |
| 技能定義（唯一真實來源） | `<專案>/.codelk/skills/<name>/SKILL.md`（三工具端 `.claude/skills`／`.codex/skills`／`.gemini/skills` 為渲染器產生的指標 stub） |
| 啟動器捷徑 | `<專案>/start-*.lnk`（本機產物、不入庫；由 `.codelk/bin/new-launcher-shortcuts.ps1` 重建） |
| 專案 `.gitignore` 範本 | `templates/framework/gitignore.project.example` |

### 版本與相容性

- 腳本語法：`#Requires -Version 5.1`，禁用 PS 7+ 專屬語法（`??`、`??=`、三元運算子）、`Get-Content`／`Set-Content`／`Out-File`、`ConvertFrom-Json -AsHashtable`；外部檔讀寫用 `.NET` UTF-8 無 BOM API（腳本本身 UTF-8 with BOM + LF）。
- 修改任何 `.ps1` / `.ps1.example` 後，於倉庫根執行：

  ```powershell
  pwsh -NoProfile -File .codelk/scripts/lint-ps.ps1
  powershell.exe -NoProfile -File .codelk/scripts/lint-ps.ps1
  ```

  兩者都應回傳 `Scanned N file(s), 0 issue(s).`、退出碼 0。規範見 `.codelk/rules/powershell-standards.md`。
- 派生契約與決策：`docs/DERIVATION.md`；版本號定義：`VERSION`（母版／framework／shared 共用）。
- 目前母版版本：`0.1.0`；三個 profile 的 `role.json` 經 `export-role.ps1` 坍縮為單一角色。
