# 資安說明

## 回報漏洞

如果發現安全問題，請不要開公開的 issue，改用 GitHub 的 **Security → Report a vulnerability** 私下回報。

## 資料保護設計

| 項目 | 做法 |
|---|---|
| 資料存放 | 沒登入：只存在使用者裝置。登入後：另外同步一份到 Supabase（東京），傳輸使用 HTTPS |
| 帳號 | Email 驗證碼登入，不使用密碼；只有管理員邀請名單裡的 Email 能註冊（資料庫觸發器檢查） |
| 雲端權限 | 每張表都開啟 RLS；使用者只能讀自己的資料，寫入只能透過會檢查身分的函式；**管理員在 App 裡看不到任何人的帳目**，只看得到帳號資料。這些規則有 30 項自動化測試（`supabase/tests`），每次 push 都在 CI 執行 |
| 同步衝突 | 樂觀鎖（版本號）：兩台裝置同時修改時不會互相覆蓋，由使用者選擇保留哪一份 |
| 金鑰 | App 只使用公開的 anon key（安全性由 RLS 保證）；service_role key 與 Gmail 應用程式密碼只存在 Supabase，不在 repo 或 App 裡 |
| 備份加密 | PBKDF2-HMAC-SHA256（600,000 次，16 bytes 隨機 salt）推導金鑰，AES-256-GCM 加密；GCM 同時驗證完整性，被竄改的檔案無法還原 |
| 還原檢查 | 先解析、顯示內容摘要，使用者確認後才寫入；整段在資料庫交易中執行，失敗不會留下一半的資料；拒絕來自較新版本的備份與不合理的加密參數 |
| 網站安全 | `index.html` 設定內容安全政策（CSP）：只執行自己網站的程式、禁止 `<object>`、禁止表單送出、限制 `<base>`；`no-referrer` |
| 外部資源 | Flutter 引擎（CanvasKit）從自己的網站載入，不使用外部 CDN。外部連線只有：Flutter 向 `fonts.gstatic.com` 下載中文字型、登入後連到 `*.supabase.co` |
| 相依套件 | 移除未使用的套件；Dependabot 每週檢查 pub 套件與 GitHub Actions 的更新 |
| CI/CD | 所有 workflow 預設只有讀取權限，只有部署那一步有 Pages 寫入權限；checkout 不保留憑證；部署前必須通過分析與測試 |
| 程式碼掃描 | CodeQL 掃描 GitHub Actions 設定與 JavaScript。**CodeQL 不支援 Dart**，Dart 程式碼由 `flutter analyze` 與測試把關 |

## 已知限制

- **資料庫擁有者看得到資料**：管理員（Supabase 專案擁有者）可以從 Supabase 後台直接查詢資料庫，App 的權限設定無法阻止。雲端資料不是端對端加密。已在 [docs/privacy.md](docs/privacy.md) 告知使用者。
- **免費方案沒有自動備份**：Supabase 免費方案不保留資料庫備份。使用者可以自行用「完整備份」下載資料。

- **裝置上的資料沒有加密**：拿到解鎖手機或電腦的人，可以打開 App 看到帳目。
- **CSV 匯出是明文**：含有完整收支紀錄，請小心保管。
- **CSP 用 `<meta>` 設定**：GitHub Pages 不能設定 HTTP 標頭，所以 `frame-ancestors`（防止被嵌入其他網站）這類只能用標頭設定的項目無法套用。
- **`style-src 'unsafe-inline'`**：Flutter Web 會動態加入樣式，必須允許。

## 需要在 GitHub 網站上手動開啟的設定

到 repo 的 **Settings**：

1. **Code security** → 開啟 *Dependabot alerts*、*Dependabot security updates*、*Secret scanning*、*Push protection*、*Private vulnerability reporting*
2. **Actions → General** → *Workflow permissions* 選 **Read repository contents**
3. **Branches** → 新增 `main` 的保護規則：*Require a pull request before merging*、*Require status checks to pass*（選 `test`）
4. **Pages** → Source 選 **GitHub Actions**
