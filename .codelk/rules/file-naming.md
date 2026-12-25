# 檔案命名與讀者區隔

本規範說明 Codelk 專案內「給人讀的文件」與「給代理讀的規範」如何命名與放置。

## 1. 以名稱大小寫區分讀者

| 命名 | 主要讀者 | 例子 |
|---|---|---|
| 全大寫 | 人 | `README.md`、`GETTING-STARTED.md`、`MANUAL.md`、`DERIVATION.md`、`ARCHITECTURE.md`、`STRUCTURE.md`、`USER-GUIDE.md` |
| 全小寫 kebab-case | 代理 | `.codelk/rules/powershell-standards.md`、`.codelk/rules/file-naming.md`、`.codelk/roles/audit-rules.md` |
| 工具強制（例外，維持全大寫） | 代理入口 | `AGENTS.md`、`CLAUDE.md`、`GEMINI.md`、`SKILL.md` |
| 不在此限 | 工作產物／模板／設定 | `plans/`、`reports/`、`templates/**`、`.json`／`.ps1`／`.toml` |

- 大小寫只是輔助訊號；真正的區隔是目錄：`docs/`（人）對 `.codelk/`（代理）；`.codelk/rules/` 是每次任務必讀的強制規範，`.codelk/docs/` 是按需查閱的長文契約。
- 只有「入口文件」需要套用此約定；工作產物、模板與設定檔不在此限。
- `AGENTS.md`、`CLAUDE.md`、`GEMINI.md`、`SKILL.md` 是工具鏈規定的名稱，不得改為小寫。

## 2. 放置位置與讀者

| 位置 | 讀者 | 內容 |
|---|---|---|
| `docs/` | 人（使用者、維護者） | 起手路徑、操作步驟、架構與取捨、目錄地圖 |
| `.codelk/rules/*.md` | 代理（每次任務） | 精簡、強制的規範；由 `AGENTS.md` 受控區塊索引 |
| `.codelk/docs/*.md` | 代理（按需查閱） | 規範性契約：格式、欄位、決策樹、範例；由規則相對連結帶入 |
| `.codelk/roles/*.md` | 代理 | 角色專用規範 |

## 3. 撰寫與維護規則

- 撰寫新文件前先判斷讀者：需要每次載入代理 context 的精簡規範放 `.codelk/rules/`；按需查閱的契約放 `.codelk/docs/`；給人照著操作的流程放 `docs/`。
- 同一事實只保留一份 canonical：契約與精確格式以 `.codelk/docs/`（或母版專屬契約文件）為準；流程與操作路徑以 `docs/` 為準；另一邊用連結或一句摘要，不重貼整張表。
- 新增或改名文件時，同步更新引用它的文件與規則索引；`CHANGELOG.md` 的歷史條目不改寫。
- 改契約時同步改引用它的 rule；改使用流程時改對應 `USER-GUIDE.md`；改母版結構時改 `MANUAL.md`、`STRUCTURE.md`；最後進 `CHANGELOG.md`。