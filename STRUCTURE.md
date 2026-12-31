# STRUCTURE.md — 專案檔案結構

> 建立日期：2026-12-24
> 定位：**母版（template）** — 一棵目錄樹同時涵蓋三庫（profile：`framework`／`shared`／`project`）所需的全部檔案位置；母版與派生的業務專案以 Git 分開版控，由 `scripts/export-role.ps1` 依 [role.json](role.json) 派生各庫（其中 `shared` 是派發產物、不獨立版控）。
> 本文件＝**目錄地圖**。設計取捨見 [ARCHITECTURE.md](ARCHITECTURE.md)；派生契約見 [docs/DERIVATION.md](docs/DERIVATION.md)；變更歷史見 [CHANGELOG.md](CHANGELOG.md)。
> 佈局原則：根目錄採常規專案佈局；`.codelk/` 沿用 Claude Code `.claude/` 目錄慣例。**同名目錄：根目錄＝專案／業務的；`.codelk/`＝給代理（治理／消費）的**。

## 目錄樹

```text
Codelk/
├── role.json                            # ★ 角色身分證（根目錄；三 profile 皆 owns）
├── VERSION                              # 母版版本（framework／shared 派生時沿用並改寫）
├── framework.json                       # 僅 framework 角色（v9 發行來源標記）
├── .gitignore                           # 母版／shared／project 共用
├── .gitattributes                       # 換行符統一（跨平台 Hash 一致）
├── AGENTS.md                            # project：給 AI 的規則入口（含 CODELK:MANAGED 區塊）
├── CLAUDE.md                            # project：Claude Code 薄包覆 @AGENTS.md
├── GEMINI.md                            # project：Gemini CLI 薄包覆 @AGENTS.md
├── README.md                            # 母版／project 說明（已填）
├── ARCHITECTURE.md                      # 架構決策與取捨（ADR）
├── STRUCTURE.md                         # 本文件（母版／project）
├── CHANGELOG.md
├── LICENSE                              # MIT 授權（已填）
├── start-claude.ps1                     # 隔離啟動器（嚴禁嵌金鑰；範本：templates/framework/start-*.ps1.example）
├── start-codex.ps1
├── start-gemini.ps1
├── start-vs-code.ps1
│
├── src/                                 # project 業務原始碼（.gitkeep）
├── tests/                               # project 測試（.gitkeep）
├── scripts/                             # 可執行工具
│   ├── export-role.ps1                  # ★ 母版派生器（僅 template 擁有；三 profile 均 excludes）
│   ├── seed-project.ps1                 # framework 角色：以 framework 倉庫初始化業務專案
│   ├── sync-framework.ps1               # framework 角色：通道 1（框架腳本同步）
│   ├── sync-shared.ps1                  # framework 角色：通道 2（共用資產同步）
│   ├── migrate-v02.ps1                  # framework 角色：0.2.0 → 新結構三階段冪等遷移
│   ├── optional/install-global.ps1      # framework 角色：可選的全域設定寫入器（Claude／Codex／Gemini）
│   └── maintainer/verify-master.ps1     # ★ 母版維護用：一次跑完派生／播種／渲染／同步自我驗證（僅母版；不屬任何 profile）
├── config/                              # project（.gitkeep）
├── assets/                              # project（.gitkeep）
├── plans/                               # project：計畫（001-bootstrap-roadmap.md；.gitkeep）
├── data/                                # project：輸入（.gitignore 僅保留目錄結構）
│   ├── raw/                             #   .gitkeep
│   └── processed/                       #   .gitkeep
├── output/                              # project：產出物（.gitkeep）
├── reports/                             # project：報告（healthcheck-20261225.md；.gitkeep）
│
├── docs/                                # 文件（入口文件採全大寫＝人讀）
│   ├── GETTING-STARTED.md               # 起手路徑（母版專屬；派生不帶走）
│   ├── MAINTAINING.md                   # 母版維護者手冊（母版專屬；派生不帶走）
│   ├── MANUAL.md                        # 母版專屬：操作手冊（總手冊；派生不帶走）
│   ├── DERIVATION.md                    # 母版專屬：角色身分證與派生規則（派生不帶走）
│   ├── framework/                       # → framework 的 docs/（hoist）
│   │   └── USER-GUIDE.md                #   framework 倉庫使用者手冊（派生後為 docs/USER-GUIDE.md）
│   └── project/                         # → project 的 docs/（hoist）
│       └── USER-GUIDE.md                #   業務專案使用者手冊（派生後為 docs/USER-GUIDE.md）
│
├── templates/                           # 範本（依角色分層；派生時 hoist 至 templates/）
│   ├── framework/                       #   → framework 的 templates/（初始化與骨架範本）
│   │   ├── .gitignore                   #     framework 專用 .gitignore（rootMaps 落根，不進 templates/）
│   │   ├── gitignore.project.example    #     業務專案完整 .gitignore（seed 時落為專案根 .gitignore）
│   │   ├── AGENTS.md.example
│   │   ├── CLAUDE.md.example
│   │   ├── GEMINI.md.example
│   │   ├── README.md.example            #     framework 的 README（rootMaps 落根）
│   │   ├── README-shared.md.example     #     shared 的 README（rootMaps 落根）
│   │   ├── AGENTS-shared.md.example     #     shared 的 AGENTS.md 資產庫說明（rootMaps 落根；與 CLAUDE.md 薄包覆對齊）
│   │   ├── docs/USER-GUIDE.md.example   #     播種時落為專案 docs/USER-GUIDE.md（人讀起手流程）
│   │   ├── start-claude.ps1.example
│   │   ├── start-codex.ps1.example
│   │   ├── start-gemini.ps1.example
│   │   ├── start-vs-code.ps1.example
│   │   ├── .claude/settings.json.example
│   │   ├── .codex/config.toml.example
│   │   ├── .gemini/settings.json.example
│   │   └── .codelk/                     #     .codelk 骨架範本（12 個 .example）
│   │       ├── agents/example-agent.md.example
│   │       ├── commands/example-command.md.example
│   │       ├── rules/{domain-rules,project-rules,file-naming,git-tag-policy,powershell-standards}.md.example
│   │       ├── scripts/lint-ps.ps1.example   #   PowerShell 靜態檢查器（seed 後可直接執行）
│   │       ├── settings/{mcp.json,models.override.json}.example
│   │       └── skills/example-skill/SKILL.md.example
│   └── project/                         #   → project 的 templates/（業務文件範本）
│       ├── docs/doc.md.example
│       ├── plans/plan.md.example
│       ├── reports/report.md.example
│       └── tests/test-plan.md.example
│
├── .codelk/                             # 專案本地單一真實來源（SSOT，對應 .claude/ 慣例）
│   ├── agents/                          # 代理定義（<name>.md；渲染時投影至 .claude/.gemini agents 與 .codex/agents/*.toml）
│   ├── skills/                          # 技能（<name>/SKILL.md；唯一真實來源，渲染時以指標 stub 投影至三工具）
│   ├── commands/                        # 自訂指令（<name>.md；渲染時投影至 .claude/commands 與 .gemini/commands/*.toml）
│   ├── rules/                           # 治理規則（每次任務必讀：powershell-standards.md、file-naming.md、git-tag-policy.md）
│   ├── roles/                           # ★ 角色規範（shared；1.1 audit-rules；.gitkeep）
│   ├── docs/                            # 給代理按需查閱的長文契約（小寫 kebab-case）
│   ├── scripts/                         # 代理用腳本（lint-ps.ps1；.gitkeep）
│   ├── settings/                        # 工具中立設定（SSOT）
│   │   └── mcp.json                     #   MCP 定義（最小合法 JSON {}）
│   ├── bin/                             # 【框架所有】框架腳本（framework profile 直接 owns 實體）
│   │   ├── codelk-common.ps1            #   共用函式庫（鎖、狀態、Hash、原子寫入、會話）
│   │   ├── apply-settings.ps1           #   渲染 MCP 設定、AGENTS.md 受控區塊、技能 stub 與 /model 選單（含鎖與會話檢查）
│   │   ├── sync-models.ps1              #   更新 .codelk/local/models-cache.json（不寫其他檔）
│   │   └── new-launcher-shortcuts.ps1   #   生成五支啟動器捷徑（start-*.lnk；本機產物、不入庫）
│   └── local/                           # 【.gitignore / 本機私密】
│       └── backup/                      #   同步前備份
│
├── .claude/                             # 【.gitignore】Claude Code 隔離運行殼
│   ├── settings.json                    #   最小合法 JSON {}
│   └── skills/<name>/SKILL.md           #   技能指標 stub（由 apply-settings.ps1 產生）
├── .codex/                              # 【.gitignore】Codex CLI 隔離運行殼
│   ├── config.toml                      #   本機最小註解佔位（由 apply-settings.ps1 寫入受控區塊）
│   └── skills/<name>/SKILL.md           #   技能指標 stub（由 apply-settings.ps1 產生）
└── .gemini/                             # 【.gitignore】Gemini CLI 隔離運行殼
    ├── settings.json                    #   MCP 設定（最小合法 JSON {}）
    └── skills/<name>/SKILL.md           #   技能指標 stub（由 apply-settings.ps1 產生）
```

> 派生時 hoist：`templates/framework/**`、`docs/framework/**`、`templates/project/**`、`docs/project/**` 各自剝離中間資料夾回到目標的 `templates/`／`docs/`；`rootMaps` 落根見 [docs/DERIVATION.md](docs/DERIVATION.md)。
> 排列原則：**入口文件以名稱大小寫區分讀者**——全大寫＝人（`README.md`、`GETTING-STARTED.md`、`MANUAL.md`、`DERIVATION.md`、`ARCHITECTURE.md`、`STRUCTURE.md`、`USER-GUIDE.md`）；全小寫 kebab-case＝代理（`.codelk/rules/*.md`、`.codelk/docs/*.md`）；工具強制的 `AGENTS.md`、`CLAUDE.md`、`GEMINI.md`、`SKILL.md` 維持全大寫。真正的區隔仍是目錄：`docs/`（人）對 `.codelk/`（代理）；`.codelk/rules/` 是每次任務必讀的強制規範，`.codelk/docs/` 是按需查閱的長文契約。詳見 `.codelk/rules/file-naming.md`。
> `data/raw/`、`data/processed/`、`output/` 的 `.gitkeep` 由 `.gitignore` 反向規則保留入庫。

## 角色歸屬速查

| 路徑 | 歸屬 profile |
|---|---|
| `role.json`、`LICENSE`、`CHANGELOG.md`、`.gitattributes` | 三 profile 共有 |
| `VERSION`、`framework.json`（僅 framework） | framework、shared |
| `scripts/{seed-project,sync-framework,sync-shared,migrate-v02}.ps1`、`scripts/optional/` | framework |
| `templates/framework/`、`docs/framework/`（含 `USER-GUIDE.md`） | framework |
| `.codelk/bin/**`（`codelk-common.ps1`、`apply-settings.ps1`、`sync-models.ps1`、`new-launcher-shortcuts.ps1`） | framework（實體檔；同步由 `sync-framework.ps1` 維護） |
| `.codelk/{rules,roles,skills,agents,commands}/**`、`.codelk/settings/mcp.json`、`AGENTS.md`、`CLAUDE.md` | shared（project 亦可用同名目錄）；`AGENTS.md`／`GEMINI.md`／`CLAUDE.md` 與 `.codelk/rules/**` 亦同時屬 framework（改 `.ps1` 時的規則入口） |
| `src/`、`tests/`、`scripts/`、`config/`、`assets/`、`docs/project/`（含 `USER-GUIDE.md`）、`plans/`、`data/`、`output/`、`reports/`、`templates/project/`、`.codelk/**`、`.claude/`、`.codex/`、`.gemini/`、`start-*.ps1`、`AGENTS.md`、`GEMINI.md` | project |
| `scripts/export-role.ps1` | 僅母版（三 profile 均 excludes） |
| `scripts/maintainer/verify-master.ps1` | 僅母版（三 profile 均 excludes；母版自我驗證腳本） |
| `docs/DERIVATION.md`、`docs/MANUAL.md`、`docs/GETTING-STARTED.md`、`docs/MAINTAINING.md` | 僅母版（不屬 docs/framework 或 docs/project，派生天然不帶走） |
| `STRUCTURE.md`、`ARCHITECTURE.md`、`README.md` | project（framework／shared 另有 rootMaps 落根版本） |

> 權威定義以 [role.json](role.json) 為準；上表為速查，衝突時以 role.json 為準。
