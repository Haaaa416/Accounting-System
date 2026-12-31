# 記帳本 Ledger

[![CI](https://github.com/Haaaa416/Accounting-System/actions/workflows/ci.yml/badge.svg)](https://github.com/Haaaa416/Accounting-System/actions/workflows/ci.yml)
[![Deploy](https://github.com/Haaaa416/Accounting-System/actions/workflows/deploy.yml/badge.svg)](https://github.com/Haaaa416/Accounting-System/actions/workflows/deploy.yml)

個人記帳 App，用 Flutter + drift（SQLite）開發。一份程式碼同時支援網頁、Android 和 iOS。可以只在本機使用，也可以用 Email 驗證碼登入，把資料同步到雲端（Supabase），換裝置也看得到。

**👉 線上版：<https://haaaa416.github.io/Accounting-System/>**（用 iPhone Safari 打開後「加入主畫面」，就能像 App 一樣使用，也支援離線）

<!-- 截圖：把圖片放在 docs/screenshots/ 再取消註解
<p>
  <img src="docs/screenshots/home.png" width="240">
  <img src="docs/screenshots/stats.png" width="240">
  <img src="docs/screenshots/accounts.png" width="240">
</p>
-->

## 功能

| | |
|---|---|
| **記帳** | 支出、收入、**轉帳**；金額可以直接輸入算式（`120+45`）；自動整理出「常用」項目，一鍵帶入 |
| **帳戶** | 現金、銀行、信用卡各自計算餘額；繳卡費、提款用轉帳，不會重複算成支出 |
| **欠款** | 別人欠我／我欠別人，依人名分組；可以指定錢從哪個帳戶出、還到哪個帳戶，帳戶餘額會跟著變 |
| **統計** | 單月、整年或自訂區間；分類圓餅圖、每月收支長條圖；可以只看某個帳戶 |
| **預算** | 每月總預算與分類預算，超支時首頁提醒 |
| **固定收支** | 房租、訂閱、薪水每月自動記帳；支援「每月 31 號」（短月份記在月底）；補記前會先確認 |
| **搜尋** | 用備註、分類、帳戶或金額搜尋所有紀錄，可依類型、分類、帳戶篩選 |
| **備份** | 加密完整備份（AES-256-GCM）、超過 7 天沒備份會提醒；CSV 匯出／匯入（重複的紀錄自動略過） |
| **帳號與同步** | Email 驗證碼登入（不用密碼）、多裝置自動同步、兩台同時修改時會提示選擇；邀請制，只有受邀的 Email 能註冊 |
| **管理員** | 使用者列表（Email、註冊與上線時間、紀錄筆數）、邀請名單管理；**看不到任何人的帳目內容** |
| **其他** | 深色／淺色主題、分類圖示顏色與拖曳排序、刪除可復原、離線可用 |

## 技術架構

```
lib/
  main.dart                啟動、主題、語系
  app_state.dart           共用的資料庫與主題設定
  theme.dart               深色／淺色主題
  data/
    database.dart          資料表、升級步驟、查詢（drift）
    backup.dart            CSV 與 JSON 備份、還原
    crypto.dart            備份加密（PBKDF2 + AES-GCM）
    ledger_item.dart       明細列表的資料型別
  cloud/
    supabase_cloud.dart    登入、個人資料、管理員功能
    sync_service.dart      雲端同步（版本號＋內容雜湊，偵測衝突）
  logic/                   不依賴畫面的商業邏輯（都有單元測試）
    budget.dart            預算計算
    expression.dart        金額算式
    recurring_dates.dart   固定收支的日期計算
    quick_templates.dart   常用項目
  pages/                   各個頁面
  widgets/                 共用元件、備份流程
  utils/                   格式化、圖示、下載與選檔
test/                      單元測試、資料庫測試（含舊版升級）、同步測試（模擬兩台裝置）
supabase/
  migrations/              雲端資料表、RLS 權限、函式
  tests/                   在真的 PostgreSQL 上驗證權限規則（CI 自動執行）
docs/
  cloud-setup.md           Supabase + Gmail 設定步驟
  privacy.md               給使用者看的隱私說明
web/                       網頁殼：CSP、Service Worker、PWA 設定
```

- **資料庫**：drift + SQLite（Web 版透過 WebAssembly 執行），目前 schema v4，每一版都有升級步驟和測試
- **金額**：一律以整數（元）儲存，避免浮點誤差

## 開發

```bash
flutter pub get
dart run build_runner build --delete-conflicting-outputs   # 產生 database.g.dart
flutter analyze
flutter test

# 網頁版（用平常的瀏覽器開 http://localhost:8080，資料才會保留）
flutter run -d web-server --web-port 8080
```

修改 `lib/data/database.dart` 之後要重新執行 `build_runner`。修改資料表結構時，要把 `currentSchemaVersion` 加 1，在 `onUpgrade` 寫升級步驟，並在 `test/database_test.dart` 補上升級測試。

Web 版需要 `web/sqlite3.wasm` 和 `web/drift_worker.js`，版本要對應 `pubspec.lock` 裡的 sqlite3 和 drift：
- <https://github.com/simolus3/sqlite3.dart/releases>
- <https://github.com/simolus3/drift/releases>

## 雲端（選用）

沒有設定也能用，只是沒有登入和同步。設定步驟見 [docs/cloud-setup.md](docs/cloud-setup.md)。

```
App（GitHub Pages）──HTTPS──▶ Supabase
                               ├─ Auth：Email 驗證碼登入（Gmail SMTP 寄信）
                               ├─ PostgreSQL：profiles、allowed_emails、ledger_snapshots（全部開啟 RLS）
                               └─ ping()：GitHub Actions 每 3 天呼叫，防止免費專案閒置暫停
```

## 部署

push 到 `main` 後，GitHub Actions 會依序執行分析、測試、建置，全部通過才部署到 GitHub Pages。

## 資安

請見 [SECURITY.md](SECURITY.md)。

## 授權

[MIT](LICENSE)
