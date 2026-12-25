# 001 — Bootstrap 接續路線圖

- 目標：鎖定 Codelk 母版（template）黃金基線，並確立搬移後可無縫接續的實作順序。
- 範圍：母版倉庫（本目錄）；派生後各 profile 倉庫不在本計畫內。
- 說明：本檔為 `ARCHITECTURE.md`「待處置」區塊的完整留存版；兩處內容應保持一致。

## 接續事項（移位後）

### 1. 初始化與作者設定
- [x] 執行 `git init`。
- [x] repo 層設定 `user.name "Chi-Jen.Liao"`、`user.email "cjen.liao@gmail.com"`。
- [x] 確認追蹤檔案數後完成首次提交：`chore: initialize Codelk universal template baseline`。

### 2. 遠端與日誌連結
- [ ] 建立遠端倉庫（如 `https://github.com`；`origin` 已設為 `https://github.com/Chijen-Liao/Codelk.git`，待建立並首次推送）。
- [x] 補齊 `CHANGELOG.md` 底部比較連結 URL（`[Unreleased]`／`[0.1.0]` → `https://github.com/Chijen-Liao/Codelk/compare/...`）。

### 3. 核心腳本實作順序
- [x] `scripts/export-role.ps1` — 依 [docs/DERIVATION.md](../docs/DERIVATION.md) 的 7 條契約（excludes 優先、hoist、role 坍縮、自描述同步、母版防護、rootMaps、派生後驗證）。
- [x] `start-*.ps1` 與 `.codelk/bin/apply-settings.ps1` — 本地三工具（Claude Code／Codex CLI／Gemini CLI＋VS Code）隔離運行。
- [x] `scripts/seed-project.ps1`、`scripts/sync-framework.ps1`、`scripts/sync-shared.ps1`、`scripts/migrate-v02.ps1`、`.codelk/bin/sync-models.ps1`。
- [x] `scripts/optional/install-global.ps1` — 可選全域設定寫入器。

### 4. 發布前整理（可選）
- [x] 切出第一個正式版 `v0.1.0`（2026-12-25）：將 `CHANGELOG.md` 中 `[Unreleased]` 的反覆過程條目合併為最終淨變化，並建立 annotated tag `v0.1.0`。

## 驗收標準
- `git log` 有首次提交，作者為 `Chi-Jen.Liao <cjen.liao@gmail.com>`。
- `git status` 乾淨；`.claude/`、`.codex/`、`.gemini/`、`.codelk/local/` 不入庫，`.gitkeep` 與 `.example` 均入庫。
- 各腳本實作後可依 `role.json` 派生三個 profile，且派生結果通過 `docs/DERIVATION.md` 第 7 條驗證。
