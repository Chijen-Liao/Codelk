# Codelk-Project

本檔案是專案唯一受控的代理規則入口。治理規則本文存放於 `.codelk/rules/` 與 `.codelk/docs/`；下方受控區塊由 `.codelk/bin/apply-settings.ps1` 依規則目錄掃描結果自動生成，請勿手動編輯。

`.codelk/` 沿用 `.claude/` 目錄慣例（`rules/`、`skills/`、`agents/`、`commands/`、`settings/mcp.json`），**不設**獨立的 `eco/` 或 `project/` 巢狀資料夾；共用資產（來自 shared 庫）與專案自有資產並存於同名目錄，來源與版本由 `.codelk/manifest.json` 追蹤。（`manifest.json` 由 `seed-project.ps1` 初始化時生成，母版階段不手寫。）

<!-- CODELK:MANAGED:START -->
<!-- （此區塊由 .codelk/bin/apply-settings.ps1 生成；目前尚未執行，待首次渲染填入） -->
<!-- CODELK:MANAGED:END -->
