# ARCHITECTURE.md — 架構決策與取捨（ADR）

> 建立日期：2026-12-24
> 本文件說明「為什麼這樣設計」。目錄地圖看 [STRUCTURE.md](STRUCTURE.md)；派生契約看 [docs/DERIVATION.md](docs/DERIVATION.md)；變更歷史看 [CHANGELOG.md](CHANGELOG.md)。

---

## 一、定位

本目錄是**母版（template）**：一棵目錄樹涵蓋 v9 三庫（對應 profile：`framework`、`shared`、`project`）所需的全部檔案位置。**母版與派生的業務專案以 Git 分開版控**：由 [scripts/export-role.ps1](scripts/export-role.ps1) 依 [role.json](role.json) 的 profile 裁切、hoist、坍縮身份，派生各庫；其中 `shared` 是母版 `.codelk/` 共用資產的**派發產物**（每次改母版後重新派生覆蓋、不需獨立版控），母版才是唯一真實來源。

規格依據：`E:\Codelk-Docs\ARCHITECTURE-v9.md`（以下稱 v9）。

---

## 二、v9 完整體系版圖（三庫全貌 · v9 原文命名）

```text
================================================================================
【Codelk-VS】純基礎設施初始化與雙通道同步器（Zero-Governance Initializer & Syncer）
   — 只管機制，不管策略；不含任何 AI 治理規則；可打包為可攜式 Zip 分發
   日常運行期不依賴此庫（僅初始化／同步時需要）
================================================================================
Codelk-VS/
├── templates/                           # Codelk-Project 基礎設施骨架、啟動器與設定範本
├── scripts/
│   ├── seed-project.ps1                 # 【初始化器】生成專案隔離骨架、空白 .codelk/ 三分結構與 manifest.json
│   ├── sync-framework.ps1               # 【通道 1】全量預檢、備份並原子更新 start-*.ps1 與內建腳本
│   ├── sync-ecosystem.ps1               # 【通道 2】全量預檢、備份並原子拉取 .codelk/eco/
│   ├── migrate-v02.ps1                  # 【遷移器】0.2.0 → 1.0.0 結構遷移並抽離舊金鑰
│   └── optional/install-global.ps1      # 【可選】層級 1 原生全域設定器（不屬核心主線）
├── docs/                                # 架構與操作指南
├── VERSION                              # 基礎設施框架版本號（1.0.0）
└── framework.json                       # 發行包來源標記（僅保留於發行 ZIP 根目錄）

================================================================================
【Codelk-Ecosystem】上游領域生態庫 — 所有通用與領域治理資產的唯一源頭
   — 獨立 Git 倉庫；可按業務線建立多個；專案以「訂閱」方式拉取（層級 3 才需要）
================================================================================
Codelk-Ecosystem/
├── .codelk/                             # 【納入 Git】領域標準治理與共用資產
│   ├── rules/
│   │   └── domain-rules.md              # 領域架構規範、安全紅線、介面契約
│   ├── roles/
│   │   └── audit-rules.md               # (Planned 1.1) 審查角色專用規範（預設不列入索引）
│   ├── mcp.json                         # 領域共用標準中性 MCP 定義（含 ${ENV_VAR} 佔位符）
│   └── skills/                          # 領域共用 Skills（api-tester/、db-inspector/ …）
├── CLAUDE.md                            # 【納入 Git】維護此生態庫的開發說明
├── VERSION                              # 【納入 Git】生態庫語意化版本號（如 1.2.0）
└── .claude/ .codex/ .gemini/            # 【.gitignore】維護生態庫時的本地運行殼

================================================================================
【Codelk-Project】自包含業務專案庫 — 站在此根目錄啟動 CLI / VS Code
   — 獨立 Git 倉庫；日常運行自包含；所有設定／狀態鎖在專案內部
================================================================================
<專案根>/
├── src/                                 # 【納入 Git】專案業務原始碼
├── .gitignore                           # 忽略 .codelk/local/、.claude/、.codex/、.gemini/
├── AGENTS.md                            # 【納入 Git】唯一受控規則入口（含 CODELK:MANAGED 標記區塊）
├── CLAUDE.md                            # 【納入 Git】薄包覆入口（@AGENTS.md）
├── GEMINI.md                            # 【納入 Git】薄包覆入口（@AGENTS.md）
├── start-claude.ps1                     # 【納入 Git / 嚴禁嵌金鑰】Claude Code 隔離啟動器（執行期讀 secrets.env）
├── start-codex.ps1                      # 【納入 Git / 嚴禁嵌金鑰】Codex CLI 隔離啟動器
├── start-gemini.ps1                     # 【納入 Git / 嚴禁嵌金鑰】Gemini CLI 隔離啟動器
├── start-vs-code.ps1                    # 【納入 Git / 嚴禁嵌金鑰】單實例檢查與環境注入後啟動 VS Code（既有 VS Code 時可互動改走隔離實例；-IsolatedProfile／-UserDataDir 直接開獨立實例）
├── start-*.lnk                          # 【.gitignore / 本機產物】五支啟動器捷徑（seed 生成；含絕對路徑，重跑 .codelk/bin/new-launcher-shortcuts.ps1 重建）
│
├── .codelk/                             # 專案本地單一真實來源（Project SSOT — 三分法）
│   ├── manifest.json                    # 【納入 Git】唯一版本、雙通道 Hash 清單與遷移來源紀錄
│   ├── bin/                             # 【納入 Git / 框架所有】由 sync-framework.ps1 維護
│   │   ├── apply-settings.ps1           # 原生設定合併寫入器 + AGENTS 索引寫入器 + /model 選單渲染
│   │   ├── sync-models.ps1              # 模型清單更新器（僅寫 local/models-cache.json）
│   │   └── new-launcher-shortcuts.ps1   # 啟動器捷徑生成器（start-*.lnk）
│   ├── eco/                             # 【納入 Git / 生態所有】由 sync-ecosystem.ps1 維護（唯讀消費）
│   │   ├── mcp.json                     # 從生態庫拉取的中性 MCP 定義
│   │   ├── rules/                       # 從生態庫拉取的預設領域規範
│   │   ├── roles/                       # (Planned 1.1) 特定角色規範（不列入預設索引）
│   │   └── skills/                      # 從生態庫拉取的共用技能（實體 Vendoring）
│   ├── project/                         # 【納入 Git / 專案所有】團隊手寫業務資產（同步永不覆蓋）
│   │   ├── rules/project-rules.md       # 本專案專屬業務架構規範
│   │   ├── models.override.json         # (選配) 模型選單覆寫：lists（手寫）／models（預設）／auto／replaceBuiltInOptions；apply-settings 消費
│   │   └── skills/                      # 本專案專屬技能
│   └── local/                           # 【.gitignore / 本機私密】本機私密與動態快取狀態
│       ├── secrets.env                  # 純 KEY=VALUE 本機金鑰與端點
│       ├── models-cache.json            # 本機遠端查詢快取的 /model 清單
│       ├── render-state.json            # 欄位分權狀態檔（渲染狀態、指紋、受管聯結、活躍會話）
│       ├── backup/                      # 同步前備份（依 <txId> 分目錄）
│       ├── legacy-backup/               # 0.2.0 遷移時的舊檔與金鑰備份
│       ├── migration-state.json         # 0.2.0 遷移進度追蹤與恢復狀態檔
│       └── .sync.lock                   # 專案級互斥鎖（同步器／渲染器／啟動器共用）
│
├── .claude/                             # 【.gitignore】Claude 隔離運行殼（CLAUDE_CONFIG_DIR）
│   ├── skills/<name>/SKILL.md           # 技能指標 stub（apply-settings.ps1 產生；指向 .codelk/skills/<name>/SKILL.md）
│   ├── settings.json                    # apply-settings.ps1 渲染合併寫入
│   ├── projects/                        # 本專案專屬 Session 對話歷史
│   └── .claude.json                     # 本專案專屬快取與狀態
│
├── .codex/                              # 【.gitignore】Codex 隔離運行殼（CODEX_HOME）
│   ├── skills/<name>/SKILL.md           # 技能指標 stub（apply-settings.ps1 產生）
│   ├── config.toml                      # apply-settings.ps1 轉譯合併寫入
│   └── sessions/
│
└── .gemini/                             # 【.gitignore】Gemini 隔離運行殼（GEMINI_CLI_HOME）
    ├── skills/<name>/SKILL.md           # 技能指標 stub（apply-settings.ps1 產生）
    ├── settings.json                    # apply-settings.ps1 轉譯寫入
    └── tmp/
```

### 三庫之間的資料流

```text
Codelk-VS（機制）
   │  seed-project.ps1 ──初始化──▶ Codelk-Project（骨架 + manifest.json）
   │  sync-framework.ps1 ──通道1──▶ 更新 start-*.ps1、.codelk/bin/*
   ▼
Codelk-Ecosystem（策略）
   │  sync-ecosystem.ps1 ──通道2──▶ 拉取至 .codelk/eco/（實體 Vendoring）
   ▼
Codelk-Project 的 .codelk/（SSOT）
   │  apply-settings.ps1 ──渲染──▶ .claude/、.codex/、.gemini/ 三工具運行殼
   ▼
三個 CLI 工具（Claude Code / Codex CLI / Gemini CLI / VS Code）啟動並消費
```


### v9 術語對照（v9 原文 → 本母版 profile）

| v9 原文 | 本母版 profile | 說明 |
|---|---|---|
| `Codelk-VS` / `Codelk-Ecosystem` / `Codelk-Project` | `framework` / `shared` / `project` | 僅角色命名不同；目錄形狀對應關係見 [STRUCTURE.md](STRUCTURE.md)。其中 `shared` 在本母版是派發產物、不獨立版控（見第三節） |
| `scripts/sync-ecosystem.ps1` | `scripts/sync-shared.ps1` | 通道 2：共用資產同步 |
| `.codelk/eco/`、`_eco/` | 不設獨立資料夾 | 共用資產直接併入 `.codelk/` 同名目錄（見第三節） |
| `.codelk/mcp.json` | `.codelk/settings/mcp.json` | 統一為工具中立設定 |
| `.claude/.codex/.gemini/skills` 受管 Junction 投影 | 指標 stub `SKILL.md` | 三工具 `skills/<name>/SKILL.md` 為渲染器產生的 stub，指向 `.codelk/skills/<name>/SKILL.md`（跨平台、可驗校、不需特殊權限） |


---

## 三、與 v9 的取捨：業務專案庫如何納入領域生態庫

v9 以 `.codelk/eco/` 與 `.codelk/project/` 兩個獨立子資料夾區分「生態所有」與「專案所有」。本專案**不採用**獨立資料夾分法：

- 本專案（業務專案庫）直接以 `.codelk/` 頂層目錄（`rules/`、`skills/`、`agents/`、`commands/`、`settings/mcp.json`）承載治理資產。
- 未來若納入某個**領域生態庫**的資產，直接放進同名目錄（例：生態規則 → `.codelk/rules/`、技能 → `.codelk/skills/`、MCP → `.codelk/settings/mcp.json`），**不另開 `eco/` 之類的獨立資料夾**。
- 來源區分改由 `.codelk/manifest.json` 追蹤（記錄每個檔案來自哪個生態庫與版本／Hash），同步器據此判斷哪些檔案受管、哪些是專案自有、衝突時如何處理。
- 此做法與「`.codelk/` 對應 `.claude/` 慣例」一致，也相容 v9 的雙通道同步與 Hash 校驗機制；差別只在檔案落點，不在機制。
- **模型選單（`/model`）由 `apply-settings.ps1` 渲染**：對應 v9 的「模型路由」規格，三個 CLI 的 `/model` 可選清單寫入 `.claude/settings.json` 的 `modelPicker`、`.gemini/settings.json` 的 `modelConfigs` + `experimental.dynamicModelConfiguration`、`.codex/models.codelk.json` 與 `.codex/config.toml` 的 `model_catalog_json`。來源優先序：`models.override.json` 的 `lists` > `models-cache.json`（`auto=true`，由 `sync-models.ps1` 查詢 Anthropic／OpenAI／Gemini／Ollama 端點，依家族過濾） > `models`／`secrets.env` 預設模型。`Test-RenderFresh` 以 `managed` 內的雜湊驗校（與 MCP 設定同一套機制）；所有渲染保留工具設定的其他欄位。
- **技能投影採指標 stub 而非 Junction**：`.codelk/skills/<name>/SKILL.md` 是唯一真實來源，`apply-settings.ps1` 在三工具 `skills/` 目錄各產生一個帶 `CODELK:SKILL-STUB:auto` 標記的 stub `SKILL.md`（frontmatter + 指向真實檔的指示），並記入 `render-state.json` 的 `skills` 雜湊。相較於 Windows Junction：跨平台、不需特殊權限、內容單一且可被 `Test-RenderFresh` 驗校；代價是兩段式載入（工具先讀 stub，代理再讀 `.codelk/skills/<name>/SKILL.md`，需要 Read 權限）。實測 Gemini CLI 不跟隨巢狀 Junction，只認直接位於 `skills/<name>` 的目錄，因此以 stub 統一三工具。
- **代理與指令投影採內容投影而非 stub（與 skills 不同）**：`.codelk/agents/<name>.md`（YAML frontmatter + 正文）投影為 `.claude/agents/<name>.md`、`.gemini/agents/<name>.md` 與 `.codex/agents/<name>.toml`（`name`／`description`／`developer_instructions`）；`.codelk/commands/<name>.md` 投影為 `.claude/commands/<name>.md` 與 `.gemini/commands/<name>.toml`（`$ARGUMENTS` 轉 `{{args}}`）。Codex CLI 0.178 沒有專案自訂指令檔，commands 不投影到 `.codex/`。投影檔帶 `CODELK:AGENT:auto`／`CODELK:COMMAND:auto` 標記並記入 `render-state.json` 的 `agents`／`commands` 雜湊，`Test-RenderFresh` 與啟動器可驗校。
  - **為何不沿用 skills 的指標 stub**：skills 是「先由 stub 的 frontmatter 被工具列出、再由代理按需讀 `.codelk/skills/<name>/SKILL.md`」的兩段式載入，且有 `scripts/`／`examples/` 附帶檔案需以來源目錄為 base；agents 在子代理一啟動就要完整系統提示詞（stub 會讓每次 spawn 多一次 Read，且 stub 需要 Read 權限，對只給 `Bash` 等工具的 agent 會失效），commands 的 `$ARGUMENTS`／`{{args}}` 是工具端執行時替換（只放 stub 工具端看不到模板、參數無法展開），Codex 的 agent TOML 也沒有 file include 或變數機制。兩者都是單一檔案、內容小、工具不會在執行期改寫它們（不像 `.codex/config.toml` 會被 Codex 寫 `[tui]`），複製成本低且 `Test-RenderFresh` 可驗校，因此採內容投影。受管邊界仍比照 stub：同名且無標記者不覆寫、只警告；來源刪除時只移除含對應標記的投影。
- **shared 不獨立版控（只有模式 A）**：v9 把 Codelk-Ecosystem 視為可獨立演進的倉庫（模式 B：shared 倉庫 `git init` 後直接維護 `.codelk/rules/**` 等）。本母版不採用：shared 只是母版 `.codelk/` 共用資產的派發產物，改動永遠先進母版（模式 A）、重新派生 shared、再由 framework 端 `sync-shared.ps1` 推給各專案。專案寫出可共享的技能／規則時，由母版維護者手動移植回母版、驗證、commit（見 [docs/MAINTAINING.md](docs/MAINTAINING.md)「回灌 shared 資產到母版」）。好處：SSOT 唯一、shared 版號與母版一致、不需回灌腳本；代價：回灌靠人工、單一 shared 會推給所有專案（領域專屬技能不要放進母版）。

---

---

## 四、設計原則速覽

- **同名目錄分類**：根目錄 ＝ 專案／業務的；`.codelk/` ＝ 給代理（治理／消費）的。
- **`.codelk/` 沿用 `.claude/` 目錄慣例**（`agents/`、`skills/`、`commands/`、`rules/` 等）作為專案 SSOT。
- **三 profile 為功能語意命名**：`framework`（基礎設施）／`shared`（跨專案共用資產）／`project`（完整業務專案）；不沿用 v9 的專有名詞（對照見第二節「v9 術語對照」）。
- **`docs/DERIVATION.md` 放 `docs/` 根層**：不屬 `docs/framework/` 或 `docs/project/`，故派生時天然不隨任何 profile 帶走（僅母版可見），無須在 excludes 另寫黑名單。

---

### 刻意未建立
1. **`.codelk/eco/`、`.codelk/project/`（v9 三分法的巢狀分層）**：**不設**。治理資產以 `.codelk/` 頂層目錄表達；未來共用資產直接納入同名目錄（詳見第三節）。
2. **`.codelk/manifest.json`**：由 `seed-project.ps1` 初始化時生成（`role` 須為 `framework` 或派生後的 project）；母版階段手寫會破壞受管 Hash。
3. **`start-*.ps1`、`.codelk/bin/*.ps1`、`scripts/*.ps1` 的內容**：均已完成實作（取代早期 `# TODO` 佔位），且全數通過 `.codelk/scripts/lint-ps.ps1` 靜態檢查。
4. **`.claude/`、`.codex/`、`.gemini/` 運行殼子目錄**：僅最小合法佔位，不入庫；其餘由啟動器／`apply-settings.ps1` 寫入。
5. **`.codelk/local/` 狀態檔**：`secrets.env`、`models-cache.json`、`render-state.json`、`.sync.lock`、`migration-state.json` 由執行期腳本建立。
6. **`.codelk/rules/`、`.codelk/skills/`、`.codelk/roles/` 內容**：`.codelk/rules/` 已建立 `powershell-standards.md`、`file-naming.md`、`git-tag-policy.md`（每次任務必讀的強制規範；framework／shared／project 都會帶走並由 `AGENTS.md` 索引）；`.codelk/docs/` 保留給按需查閱的長文契約；其餘技能、角色仍為空目錄佔位。`.codelk/scripts/lint-ps.ps1` 為 PowerShell 靜態檢查器（母版與 project 可用；framework 不含）。
7. **三庫另兩庫的實體倉庫**：v9 的 `Codelk-VS 1.0.0` 與 `Codelk-Ecosystem` 不在本目錄；對應本母版的 `framework`／`shared` profile，由 `export-role.ps1` 派生（本機 `Codelk-VS` 仍 0.2.0）。`shared` 只是派發產物（不獨立版控），內容以母版 `.codelk/` 為準。

### 待處置

**接續路線圖（搬移後接續事項；完整版見 [plans/001-bootstrap-roadmap.md](plans/001-bootstrap-roadmap.md)）**

1. **初始化與作者設定**：執行 `git init`，於 repo 層設定 `user.name "Chi-Jen.Liao"` 與 `user.email "cjen.liao@gmail.com"` 並完成首次提交。（已完成）
2. **遠端與日誌連結**：遠端 `origin` 已設為 `https://github.com/Chijen-Liao/Codelk.git`，`CHANGELOG.md` 底部已補 `[Unreleased]`／`[0.1.0]` 比較連結；GitHub 遠端倉庫已建立，`main`（含 `v0.1.0` 與後續 `[Unreleased]` 提交）與 tag `v0.1.0` 已推送。（已完成）
3. **核心腳本實作順序**：已全數實作完成（`export-role.ps1` → `start-*.ps1`／`apply-settings.ps1` → `seed-project.ps1`、`sync-framework.ps1`、`sync-shared.ps1`、`sync-models.ps1`、`migrate-v02.ps1` → `optional/install-global.ps1`），並於沙盒雙版本驗證。
4. **發布前整理（可選）**：`CHANGELOG.md` 的 `[Unreleased]` 開發過程已合併為 `[0.1.0] - 2026-12-25` 淨變化清單（已完成）。

> 現況備註：全倉庫 `.ps1` 腳本 100% 實作完畢，零 `# TODO` 佔位；發布前整理已完成並建立 `v0.1.0`（`b8f4e8d`）；GitHub 遠端倉庫已建立，`main`（`792614e`）與 `v0.1.0` 已推送，本機與遠端同步。

---

## 五、相關文件

| 文件 | 職責 |
|---|---|
| [STRUCTURE.md](STRUCTURE.md) | 目錄地圖、角色歸屬速查 |
| [docs/DERIVATION.md](docs/DERIVATION.md) | 角色身分證與派生規則（Extraction & Hoisting） |
| [role.json](role.json) | 機器可讀的 profile 定義（單一真實來源） |
| [CHANGELOG.md](CHANGELOG.md) | 變更歷史（倒序，最新置頂） |
| [AGENTS.md](AGENTS.md) | 給 AI 的規則入口（受控區塊由 `apply-settings.ps1` 生成） |
| `E:\Codelk-Docs\ARCHITECTURE-v9.md` | 上游規格書（外部） |
