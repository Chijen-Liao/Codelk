# docs/derivation.md — 角色身分證與派生規則

> 母版專屬文件（位於 `docs/` 根層，不屬 `docs/framework/` 或 `docs/project/`，派生時不隨任何 profile 帶走）。
> 機器可讀的 profile 定義以 [role.json](../role.json) 為唯一真實來源；本文件只說明規則，不重複貼 JSON。

## role.json 要點

- 放**根目錄**：三 profile 皆 owns，不依賴 `.codelk/` 存在；不被任何 CLI 當設定檔讀取。
- `"role": "template"` 表示母版；派生時改寫為目標角色並**刪除 `profiles`**，同時把 `owns`／`excludes` 的路徑前綴同步 hoist（自描述一致）。
- 每個 profile 定義 `owns`、`excludes`、`rootMaps` 三個欄位。

## 派生規則（Extraction & Hoisting，硬性契約）

1. **優先序鐵律**：`excludes` 永遠優先於 `owns`（先套黑名單剔除，再套白名單納入）。
2. **路徑提升（Hoisting）**：派生某角色時，二級分層自動剝離並提升至目標根：
   - `templates/framework/**` → `templates/**`（派生 framework）
   - `docs/framework/**` → `docs/**`（派生 framework）
   - `templates/project/**` → `templates/**`（派生 project）
   - `docs/project/**` → `docs/**`（派生 project）
3. **身份坍縮（Role Collapse）**：派生時把 `role` 改寫為目標角色、刪除整個 `profiles` 鍵。
4. **自描述同步（路徑改寫）**：對坍縮後 `owns`／`excludes` 執行與 hoist 相同的前綴剝離，確保派生倉庫的身份證與實體一致。
5. **母版防護**：`role == "template"` 時 `seed-project.ps1`、`sync-framework.ps1`、`sync-shared.ps1` 拒絕執行（只允許 Export／派生）。
6. **根目錄落點（rootMaps）**：派生時依 profile 的 `rootMaps` 將來源檔案 direct-copy 至目標根（來源取自母版路徑，不受 `owns`／`excludes` 限制；不參與 hoist，也不在 `templates/` 留下副本）：
   - framework：`templates/framework/.gitignore` → `.gitignore`；`templates/framework/README.md.example` → `README.md`
   - shared：`templates/framework/.gitignore` → `.gitignore`；`templates/framework/README-shared.md.example` → `README.md`
   - project：無（已 owns `.gitignore`、`README.md`）
7. **派生後驗證**：遍歷 `owns` 範圍確認無 `excludes` 命中；確認 `role.json` 無 `profiles` 鍵；確認 `scripts/export-role.ps1` 不在派生庫中。

> `rootMaps` 即上述 `.gitignore`／README 落根的唯一機制；`templates/framework/.gitignore` 不進派生庫的 `templates/`，`README*.md.example` 亦然。
