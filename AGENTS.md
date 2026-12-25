# Codelk-Project

本檔案是專案唯一受控的代理規則入口。治理規則本文存放於 `.codelk/rules/` 與 `.codelk/docs/`；下方受控區塊由 `.codelk/bin/apply-settings.ps1` 依規則目錄掃描結果自動生成，請勿手動編輯。

`.codelk/` 沿用 `.claude/` 目錄慣例（`rules/`、`skills/`、`agents/`、`commands/`、`settings/mcp.json`），**不設**獨立的 `eco/` 或 `project/` 巢狀資料夾；共用資產（來自 shared 庫）與專案自有資產並存於同名目錄，來源與版本由 `.codelk/manifest.json` 追蹤。（`manifest.json` 由 `seed-project.ps1` 初始化時生成，母版階段不手寫。）

**規則索引**
- 修改任何 `.ps1` / `.ps1.example` 前，若專案內存在 [`.codelk/rules/powershell-standards.md`](.codelk/rules/powershell-standards.md)，必讀並遵守（含禁用 `-ExecutionPolicy Bypass`：統一 `pwsh -NoProfile -File` 與 `powershell.exe -NoProfile -File`）；若存在 `.codelk/scripts/lint-ps.ps1`，交付前必須執行並確認退出碼為 0。
- 新增或改名文件前，必讀 [`.codelk/rules/file-naming.md`](.codelk/rules/file-naming.md)：全大寫＝人讀（`README.md`、`MANUAL.md`、`USER-GUIDE.md`）；全小寫 kebab-case＝代理讀（`.codelk/rules/*.md`、`.codelk/docs/*.md`）；`AGENTS.md`／`CLAUDE.md`／`GEMINI.md`／`SKILL.md` 為工具例外，維持全大寫。
- 發版或建立 Git tag 前，必讀 [`.codelk/rules/git-tag-policy.md`](.codelk/rules/git-tag-policy.md)：只在發佈版本時打 annotated tag（`vX.Y.Z`，與 `VERSION`、`CHANGELOG` 三處一致）；日常變更只留 `[Unreleased]`、不打 tag。

<!-- CODELK:MANAGED:START -->
<!-- （此區塊由 .codelk/bin/apply-settings.ps1 生成；目前尚未執行，待首次渲染填入） -->
<!-- CODELK:MANAGED:END -->
