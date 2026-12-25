# Git Tag 規範

本規範說明 Codelk 倉庫（母版、framework、shared、業務專案）何時與如何建立 Git tag，避免把日常開發 commit 當成版本。

## 1. 何時打 tag

- **只在「發佈一個版本」時打 tag**；日常變更（功能、修正、文件、重構）只留在 `CHANGELOG.md` 的 `[Unreleased]` 段，**不打 tag**。
- 發佈前必須滿足全部條件：
  1. 版本號已更新（有 `VERSION` 的倉庫以其為準；沒有 `VERSION` 的業務專案依專案自己的版本宣告）。
  2. `CHANGELOG.md` 已有對應版本段（`## [x.y.z] - YYYY-MM-DD`）並補上比較連結。
  3. 機制變更已通過派生／播種驗證；修改 `.ps1` 時雙版本 lint 退出碼為 0。
- 沒有版本宣告的 repo 不打 tag；不要為了「標記某個 commit」而打 tag（用 commit SHA 或 branch 即可）。

## 2. 命名與形式

- 格式 `v<MAJOR>.<MINOR>.<PATCH>`（語意化版本），例如 `v0.1.0`。
- 使用 **annotated tag**：`git tag -a vX.Y.Z -m "<說明>"`；不要用 lightweight tag。
- 三處必須一致：tag（去 `v` 後）＝ `VERSION` 內容 ＝ `CHANGELOG.md` 的版本標題。
- 補丁、次版本、主版本依變更性質遞增；不要跳號或重用已發佈的版本號。

## 3. 發佈順序

```powershell
# 1. 更新 VERSION、整理 CHANGELOG（[Unreleased] → ## [x.y.z] - YYYY-MM-DD）
# 2. 驗證：lint（若改了 .ps1）＋派生三 profile Audit : PASS＋播種 Render : OK
# 3. Commit
git add -A
git commit -m "release: vX.Y.Z"
# 4. 建立 annotated tag
git tag -a vX.Y.Z -m "Codelk ... vX.Y.Z"
# 5. 先推主線，再明確推 tag
git push origin main
git push origin vX.Y.Z
```

## 4. 禁止事項

- 不要對每個 commit 都打 tag；不要用 tag 取代 `CHANGELOG.md`。
- 不要移動、刪除或重指已推送的 tag；要修正就發新版本。
- 不要在母版未經派生／播種驗證時打 tag。
- 不要在 commit message 或 tag 訊息加入 AI 工具署名（見全域規範）。