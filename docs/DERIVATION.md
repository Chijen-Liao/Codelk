# docs/DERIVATION.md — 角色身分證與派生規則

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
3. **身份坍縮（Role Collapse）**：派生時把 `role` 改寫為目標角色、刪除整個 `profiles` 鍵，並一併移除 `rootMaps`（派生結果為終端倉庫，不再具派生能力；只保留 `schema`、`role`、`name`、`owns`、`excludes`）。
4. **自描述同步（路徑改寫）**：對坍縮後 `owns`／`excludes` 執行與 hoist 相同的前綴剝離（`templates/<role>/`、`docs/<role>/` → `templates/`、`docs/`），並把 `rootMaps` 的目標路徑（如 `.gitignore`、`README.md`）併入 `owns`，確保 `owns` 涵蓋目標倉庫內所有受管實體路徑。
5. **母版防護**：`role == "template"` 時 `seed-project.ps1`、`sync-framework.ps1`、`sync-shared.ps1` 拒絕執行（只允許 Export／派生）。
6. **根目錄落點（rootMaps）**：派生時依 profile 的 `rootMaps` 將來源檔案 direct-copy 至目標根（來源取自母版路徑，不受 `owns`／`excludes` 限制；不參與 hoist，也不在 `templates/` 留下副本）：
   - framework：`templates/framework/.gitignore` → `.gitignore`；`templates/framework/README.md.example` → `README.md`
   - shared：`templates/framework/.gitignore` → `.gitignore`；`templates/framework/README-shared.md.example` → `README.md`；`templates/framework/AGENTS-shared.md.example` → `AGENTS.md`（與 `CLAUDE.md` 的 `@AGENTS.md` 薄包覆對齊）
   - project：無（已 owns `.gitignore`、`README.md`）
7. **派生後驗證**：遍歷 `owns` 範圍確認無 `excludes` 命中；確認 `role.json` 無 `profiles` 與 `rootMaps` 鍵；確認 `scripts/export-role.ps1` 不在派生庫中。

## 派生 project 與播種的區別

`-Role project` 只供母版維護者驗證／測試派生邊界，**不是開新業務專案的方法**：母版根層的 `.claude/`、`.codex/`、`.gemini/` 不入版控，派生結果沒有三工具初始殼、`.codelk/manifest.json` 與 `.codelk/local/`，不能接收同步；開新專案請用 framework 的 `seed-project.ps1`。完整對照見 [docs/MANUAL.md](MANUAL.md) 第 4 節與 [docs/GETTING-STARTED.md](GETTING-STARTED.md)。

## 規格決策（export-role.ps1 實作契約）

1. **`.gitattributes` 與 `rootMaps` 正交**：`.gitattributes` 透過三 profile 的 `owns` 直接從母版根複製，不經 `rootMaps`；framework／shared 的根 `.gitignore` 僅來自 `rootMaps`（母版根 `.gitignore` 已被兩者 excludes）。兩者無路徑衝突。
2. **hoist 與自描述對齊**：派生後 `role.json` 的 `owns`／`excludes` 同步剝離 `templates/<role>/`、`docs/<role>/` 前綴，並把 `rootMaps` 目標路徑併入 `owns`（見規則 2、4）。
3. **目錄級匹配與 `.gitkeep`**：`dir/` 或 `dir/**` 規則匹配時一律包含該目錄下所有檔案（含 `.gitkeep`），除非被 `excludes` 命中；`excludes` 的目錄前綴（如 `.codelk/agents/`）排除該目錄及底下全部檔案與 `.gitkeep`。
4. **派生後 role.json 形態**：移除 `profiles` 與 `rootMaps`，只保留 `schema`、`role`、`name`、`owns`、`excludes`。`rootMaps` 的目標路徑併入 `owns` 時，若同時被 rewrite 後的 `excludes` 命中（如 framework／shared 的 excludes 含 `README.md`），須自 `excludes` 移除該項，以維持「owns 與 excludes 互斥」的自描述一致性（excludes 優先鐵律）。
5. **輸出落點與覆蓋保護**：預設輸出 `dist/<role>/`（對齊 `.gitignore` 的 `dist/`），可用 `-OutDir` 自訂。目標目錄已存在且非空時預設報錯中止；明確傳入 `-Force` 才清空重建。
6. **不執行 `git init`**：腳本只負責檔案派發與邊界驗證，不介入版本控制；版控初始化由人工或外部發布流程執行。

> `rootMaps` 即上述 `.gitignore`／README／AGENTS 落根的唯一機制；`templates/framework/.gitignore` 不進派生庫的 `templates/`，`README*.md.example` 與 `AGENTS-shared.md.example` 亦然。
