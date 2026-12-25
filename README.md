# Codelk

本倉庫為 **Codelk 體系母版（Template）**，可派生為 `framework` / `shared` / `project` 三個獨立倉庫。

> 本目錄只有一份目錄樹，但同時涵蓋 Codelk-VS（framework）、Codelk-Ecosystem（shared）、Codelk-Project（project）所需的全部檔案位置；**Git 分開版控**，由 `scripts/export-role.ps1` 依 [role.json](role.json) 的 profile 派生各庫。

## 快速導覽

| 文件 | 內容 |
|---|---|
| [docs/manual.md](docs/manual.md) | **操作手冊（母版總手冊）**：快速開始、概念模型、所有腳本用法、疑難排解、參數與檔案速查 |
| [docs/framework/USER-GUIDE.md](docs/framework/USER-GUIDE.md) | framework 倉庫使用者手冊（派生時 hoist 為 `docs/USER-GUIDE.md`） |
| [docs/project/USER-GUIDE.md](docs/project/USER-GUIDE.md) | project（業務專案）使用者手冊（派生時 hoist 為 `docs/USER-GUIDE.md`） |
| [STRUCTURE.md](STRUCTURE.md) | 目錄地圖、角色歸屬速查 |
| [ARCHITECTURE.md](ARCHITECTURE.md) | 架構決策與取捨（ADR）、v9 對照 |
| [docs/derivation.md](docs/derivation.md) | 角色身分證（role.json）與派生規則 |
| [CHANGELOG.md](CHANGELOG.md) | 變更歷史（倒序，最新置頂） |
| [AGENTS.md](AGENTS.md) | 給 AI 代理的規則入口（`CODELK:MANAGED` 受控區塊） |
| [role.json](role.json) | 機器可讀的 profile 定義（單一真實來源） |

### 快速開始

```powershell
# 1. 派生三個 profile（輸出至 dist/<role>/）
pwsh -NoProfile -File scripts/export-role.ps1 -Role framework
pwsh -NoProfile -File scripts/export-role.ps1 -Role shared
pwsh -NoProfile -File scripts/export-role.ps1 -Role project

# 2. 由 framework 播種業務專案
pwsh -NoProfile -File dist/framework/scripts/seed-project.ps1 -TargetDir E:\MyProject

# 3. 在 E:\MyProject\.codelk\local\secrets.env 填入金鑰後，於專案根啟動
pwsh -NoProfile -File start-claude.ps1
```

完整步驟、參數與疑難排解見 [docs/manual.md](docs/manual.md)。

## 三個 profile

| profile | 對應 v9 倉庫 | 用途 |
|---|---|---|
| `framework` | Codelk-VS | 純基礎設施：初始化與雙通道同步器（僅機制，不含治理內容） |
| `shared` | Codelk-Ecosystem | 共用資產：跨專案共享的規則、角色規範、技能與 MCP 定義 |
| `project` | Codelk-Project | 完整業務專案：原始碼、啟動器、SSOT 與三工具運行殼 |

派生規則與限制見 [docs/derivation.md](docs/derivation.md)；`role == "template"` 時 `seed-project.ps1`／`sync-*.ps1` 拒絕執行，只允許派生。

## 目前狀態

- 骨架已建立；全倉庫 `.ps1` 腳本（`scripts/*.ps1`、`start-*.ps1`、`.codelk/bin/*.ps1`）已 100% 實作完畢，零 `# TODO` 佔位，並通過雙版本 lint；首個正式版 `v0.1.0`（2026-12-25）已整理進 [CHANGELOG.md](CHANGELOG.md)。
- 本倉庫已設定遠端 `origin` 為 `https://github.com/Chijen-Liao/Codelk.git`（本機）；GitHub 遠端倉庫建立後首次 push `main` 與 tag `v0.1.0`。

## 規範依據

`E:\Codelk-Docs\ARCHITECTURE-v9.md`
