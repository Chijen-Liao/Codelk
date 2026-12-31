# Codelk

本倉庫為 **Codelk 體系母版（Template）**，可派生為 `framework` / `shared` / `project` 三個獨立倉庫。

> 本目錄只有一份目錄樹，但同時涵蓋 Codelk-VS（framework）、Codelk-Ecosystem（shared）、Codelk-Project（project）所需的全部檔案位置；母版與派生的業務專案以 **Git 分開版控**，由 `scripts/export-role.ps1` 依 [role.json](role.json) 的 profile 派生；其中 shared 只是派發產物（不需版控）。

## 你是誰？

| 你的身分 | 從這裡開始 |
|---|---|
| 第一次下載母版，想開一個業務專案 | [docs/GETTING-STARTED.md](docs/GETTING-STARTED.md) |
| 要維護母版（改角色定義、腳本、模板） | [docs/MAINTAINING.md](docs/MAINTAINING.md)（功能參考見 [docs/MANUAL.md](docs/MANUAL.md)） |
| 已取得 framework 倉庫，要播種或同步既有專案 | [docs/framework/USER-GUIDE.md](docs/framework/USER-GUIDE.md) |
| 已在業務專案內工作 | 專案根目錄的 `docs/USER-GUIDE.md` |

> 母版（`role.json` 的 `role` 為 `template`）是原料庫，**只允許執行 `scripts/export-role.ps1`**；
> `seed-project.ps1`、同步器、`apply-settings.ps1`、`sync-models.ps1` 與 `start-*.ps1` 在母版根目錄都會被拒絕。

## 快速導覽

| 文件 | 內容 |
|---|---|
| [docs/GETTING-STARTED.md](docs/GETTING-STARTED.md) | **起手路徑**：從母版到下一個可執行的專案（線性步驟） |
| [docs/MAINTAINING.md](docs/MAINTAINING.md) | **母版維護者手冊**：在母版改東西 → 驗證 → 發佈的循環 |
| [docs/MANUAL.md](docs/MANUAL.md) | **操作手冊（母版總手冊）**：概念模型、所有腳本用法、疑難排解、參數與檔案速查 |
| [docs/framework/USER-GUIDE.md](docs/framework/USER-GUIDE.md) | framework 倉庫使用者手冊（派生時 hoist 為 `docs/USER-GUIDE.md`） |
| [docs/project/USER-GUIDE.md](docs/project/USER-GUIDE.md) | project（業務專案）使用者手冊（派生時 hoist 為 `docs/USER-GUIDE.md`） |
| [STRUCTURE.md](STRUCTURE.md) | 目錄地圖、角色歸屬速查 |
| [ARCHITECTURE.md](ARCHITECTURE.md) | 架構決策與取捨（ADR）、v9 對照 |
| [docs/DERIVATION.md](docs/DERIVATION.md) | 角色身分證（role.json）與派生規則 |
| [CHANGELOG.md](CHANGELOG.md) | 變更歷史（倒序，最新置頂） |
| [AGENTS.md](AGENTS.md) | 給 AI 代理的規則入口（`CODELK:MANAGED` 受控區塊） |
| [role.json](role.json) | 機器可讀的 profile 定義（單一真實來源） |

### 快速開始

第一次使用者請依 [docs/GETTING-STARTED.md](docs/GETTING-STARTED.md) 逐步操作。摘要：

```powershell
# 1. 派生 framework（必要）與 shared（可選）；輸出至 dist/<role>/
pwsh -NoProfile -File scripts/export-role.ps1 -Role framework
pwsh -NoProfile -File scripts/export-role.ps1 -Role shared

# 2. 由 framework 播種業務專案（已派生 shared 時可加 -SharedDir dist/shared 一步接上）
pwsh -NoProfile -File dist/framework/scripts/seed-project.ps1 -TargetDir E:\MyProject

# 3. 在 E:\MyProject\.codelk\local\secrets.env 填入金鑰後，於專案根啟動
pwsh -NoProfile -File .codelk/bin/apply-settings.ps1
pwsh -NoProfile -File start-claude.ps1
```

## 三個 profile

| profile | 對應 v9 倉庫 | 用途 |
|---|---|---|
| `framework` | Codelk-VS | 純基礎設施：初始化與雙通道同步器（僅機制，不含治理內容；`.codelk/rules/**` 與 `AGENTS.md` 為公用規則入口） |
| `shared` | Codelk-Ecosystem | 共用資產：跨專案共享的規則、角色規範、技能與 MCP 定義（母版派發產物，不獨立版控） |
| `project` | Codelk-Project | 完整業務專案：原始碼、啟動器、SSOT 與三工具運行殼 |

> 開新業務專案請用 framework 的 `seed-project.ps1`，**不要**用 `export-role.ps1 -Role project`：
> 直接派生出的 project 沒有 `manifest.json` 與 `.codelk/local/`，不能同步也不能直接啟動。
> 該 profile 僅供母版維護者驗證／測試；兩者對照見 [docs/GETTING-STARTED.md](docs/GETTING-STARTED.md) 末節。

**shared 生態怎麼用**：shared 不是獨立版控的倉庫，而是母版 `.codelk/` 共用資產（規則、角色、技能、`mcp.json`）的**派發產物**——每次改母版後 `export-role.ps1 -Role shared` 重新派生（輸出到 `dist/shared` 或固定目錄覆蓋即可，不需 `git init`）。專案不是「連線」到 shared，而是由 framework 端執行 `sync-shared.ps1 -ProjectDir <專案> -SharedDir <shared>` 把受管資產（`.codelk/rules/**`、`.codelk/roles/**`、`.codelk/skills/**`、`.codelk/agents/**`、`.codelk/commands/**`、`.codelk/settings/mcp.json`）**複製**進專案 `.codelk/`，並在專案 `.codelk/manifest.json` 的 `shared` 區塊記下來源／版本／Hash（第一次同步＝接上；之後重新派生 shared 再跑同一條命令即可，其他專案各自跑一次即取得新能力）。專案若有可共享的技能或規則，由母版維護者**手動移植**回母版、驗證、commit，再重新派生 shared（沒有自動回灌腳本）。詳細生命週期見 [docs/MANUAL.md](docs/MANUAL.md) 第 8 節與 [docs/GETTING-STARTED.md](docs/GETTING-STARTED.md) 步驟 3、7。

派生規則與限制見 [docs/DERIVATION.md](docs/DERIVATION.md)；`role == "template"` 時 `seed-project.ps1`／`sync-*.ps1` 拒絕執行，只允許派生。

## 命名約定

入口文件以名稱大小寫區分讀者：全大寫給人（`README.md`、`GETTING-STARTED.md`、`MANUAL.md`、
`DERIVATION.md`、`USER-GUIDE.md`），全小寫 kebab-case 給代理（`.codelk/rules/*.md`、`.codelk/docs/*.md`）。
工具鏈規定的入口名（`AGENTS.md`、`CLAUDE.md`、`GEMINI.md`、`SKILL.md`）維持全大寫。
真正的區隔仍是目錄：`docs/`（人）對 `.codelk/`（代理）；`.codelk/rules/` 是每次任務必讀的強制規範，`.codelk/docs/` 是按需查閱的長文契約。詳見 [`.codelk/rules/file-naming.md`](.codelk/rules/file-naming.md)。

## 目前狀態

- 骨架已建立；全倉庫 `.ps1` 腳本（`scripts/*.ps1`、`start-*.ps1`、`.codelk/bin/*.ps1`）已 100% 實作完畢，零 `# TODO` 佔位，並通過雙版本 lint；首個正式版 `v0.1.0`（2026-12-25）已整理進 [CHANGELOG.md](CHANGELOG.md)。
- 本倉庫已設定遠端 `origin` 為 `https://github.com/Chijen-Liao/Codelk.git`；遠端已有 `main`（`792614e`，含 `v0.1.0` 之後的 13 個 `[Unreleased]` 提交）與 tag `v0.1.0`（`b8f4e8d`）。本機 `main` 與遠端同步。

## 規範依據

`E:\Codelk-Docs\ARCHITECTURE-v9.md`