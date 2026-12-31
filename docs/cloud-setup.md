# 雲端設定步驟（Supabase + Gmail）

照順序做一次就好，大約 30 分鐘。做完之後，朋友就可以用 Email 驗證碼登入、同步自己的帳。

> 🔐 **整個過程中，只有兩樣東西要保密：Gmail 應用程式密碼、Supabase 的 service_role（secret）key。**
> 這兩樣絕對不要貼到 GitHub、程式碼或聊天裡。App 只需要 **anon（publishable）key**，它本來就是公開的。

---

## 1. 建立 Supabase 專案

1. 到 <https://supabase.com> 註冊並登入
2. **New project**
   - Name：`ledger`（隨意）
   - Database Password：按 **Generate a password**，存到密碼管理器（之後幾乎用不到，但不要弄丟）
   - Region：**Northeast Asia (Tokyo)**
3. 等專案建立完成（約 2 分鐘）

## 2. 建立資料表和權限

1. 左側選單 **SQL Editor** → **New query**
2. 打開這個 repo 的 `supabase/migrations/0001_accounts_and_sync.sql`，**整份複製貼上**，按 **Run**
3. 看到 `Success. No rows returned` 就完成了
4. 再開一個 New query，把**你自己的信箱**加進邀請名單（換成你的信箱）：
   ```sql
   insert into public.allowed_emails (email, note) values ('你的信箱@gmail.com', '管理員');
   ```

## 3. 準備寄信用的 Gmail

建議另外開一個專用的 Gmail（例如 `ledger.你的名字@gmail.com`），朋友收到的登入信會從這個地址寄出。

1. 用這個 Gmail 登入 <https://myaccount.google.com/security>
2. 開啟 **兩步驟驗證**
3. 到 <https://myaccount.google.com/apppasswords> 建立一組應用程式密碼（名稱填 `supabase`）
4. 會得到 16 個字母的密碼，**先複製起來，下一步用**

## 4. 設定登入信

### 4-1. 用 Gmail 寄信
Supabase 左側 **Authentication** → **Emails** → **SMTP Settings** → 開啟 **Enable custom SMTP**

| 欄位 | 填什麼 |
|---|---|
| Sender email | 你的專用 Gmail |
| Sender name | `記帳本` |
| Host | `smtp.gmail.com` |
| Port | `587` |
| Username | 你的專用 Gmail |
| Password | 剛剛的 16 字母應用程式密碼 |

按 **Save**。（沒設定這一步的話，Supabase 只會寄信給專案成員，朋友會收不到。）

### 4-2. 讓信裡出現驗證碼
App 用的是「輸入驗證碼」登入，所以信裡要有驗證碼。

**Authentication** → **Emails** → **Templates**，把 **Magic Link** 和 **Confirm signup** 兩個範本都改成：

- Subject：`記帳本登入驗證碼`
- Body：
  ```html
  <h2>記帳本登入驗證碼</h2>
  <p>你的驗證碼是：</p>
  <p style="font-size:28px;font-weight:bold;letter-spacing:4px">{{ .Token }}</p>
  <p>如果不是你本人要登入，請忽略這封信。</p>
  ```

### 4-3. 其他登入設定
- **Authentication** → **Sign In / Providers** → **Email**：確認 Email 是開啟的
- **Authentication** → **URL Configuration** → Site URL：填 `https://你的帳號.github.io/Accounting-System/`

## 5. 把 Supabase 的網址和 key 交給 GitHub

1. Supabase 左側 **Project Settings** → **API Keys**（或 **Data API**），找到：
   - **Project URL**：`https://xxxx.supabase.co`
   - **anon / publishable key**（不是 service_role / secret！）
2. 到 GitHub repo → **Settings** → **Secrets and variables** → **Actions** → **Variables** 分頁 → **New repository variable**，新增兩個：
   - `SUPABASE_URL` = Project URL
   - `SUPABASE_ANON_KEY` = anon key
3. 到 repo 的 **Actions** 分頁，手動執行一次 **Deploy web to GitHub Pages**（或 push 任何東西）
4. 再手動執行一次 **Keep Supabase awake**，確認是綠色勾勾（這個之後每 3 天會自動跑，防止專案被暫停）

## 6. 登入並把自己設成管理員

1. 打開部署好的網頁 → **設定** → **登入並同步到雲端**
2. 輸入你的信箱 → 收信 → 輸入驗證碼
3. 回到 Supabase **SQL Editor** 執行（換成你的信箱）：
   ```sql
   update public.profiles set role = 'admin' where email = '你的信箱@gmail.com';
   ```
4. 回到 App，重新整理頁面，**設定**裡會出現 **管理員後台**

## 7. 邀請朋友

**管理員後台** → **邀請名單** → **邀請朋友**，輸入朋友的 Email。
再請朋友打開網頁 → 設定 → 登入並同步到雲端，用那個 Email 登入。

建議把 [docs/privacy.md](privacy.md) 傳給朋友看。

---

## 本機開發時使用雲端

1. 複製 `supabase.example.json` 成 `supabase.json`（已經被 .gitignore 排除，不會被上傳），填入網址和 anon key
2. 執行：
   ```bash
   flutter run -d web-server --web-port 8080 --dart-define-from-file=supabase.json
   ```

## 常見問題

| 狀況 | 原因與處理 |
|---|---|
| 收不到驗證碼 | 看垃圾郵件匣；確認第 4-1 步 SMTP 設定已儲存；Supabase → Authentication → Logs 可以看錯誤 |
| 「這個 Email 還沒有被邀請」 | 到管理員後台把他加進邀請名單（Email 要完全一樣） |
| 「操作太頻繁」 | Supabase 預設限制寄信頻率，等一下再試；可以在 Authentication → Rate Limits 調整 |
| 專案被暫停了 | 到 Supabase Dashboard 按 **Resume project**，資料都還在；檢查 Keep Supabase awake 是不是被停用 |
| 要刪除某個朋友的帳號 | Supabase → Authentication → Users → 刪除；他的雲端資料會一起刪掉 |
