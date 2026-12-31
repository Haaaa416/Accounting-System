#!/usr/bin/env bash
# 在一個空的 PostgreSQL 上測試 supabase/migrations 的權限設定。
# 用法：PGHOST=... PGUSER=... ./supabase/tests/run_tests.sh
# CI 會用 GitHub Actions 的 postgres 服務自動執行。
set -euo pipefail
cd "$(dirname "$0")/../.."

DB="ledger_test_$$"
psql -q -v ON_ERROR_STOP=1 -d postgres -c "create database $DB" >/dev/null
trap 'psql -q -d postgres -c "drop database if exists $DB" >/dev/null' EXIT

run() { psql -X -q -v ON_ERROR_STOP=1 -d "$DB" "$@"; }

run -f supabase/tests/supabase_stub.sql >/dev/null
for f in supabase/migrations/*.sql; do run -f "$f" >/dev/null 2>&1 || { run -f "$f"; exit 1; }; done
# 可以重複執行
for f in supabase/migrations/*.sql; do run -f "$f" >/dev/null 2>&1; done

ADMIN=00000000-0000-0000-0000-00000000000a
FRIEND=00000000-0000-0000-0000-00000000000f
OTHER=00000000-0000-0000-0000-00000000000b

run >/dev/null <<SQL
insert into public.allowed_emails (email) values ('admin@x.com'), ('friend@x.com'), ('other@x.com');
insert into auth.users (id, email) values ('$ADMIN','Admin@x.com'), ('$FRIEND','friend@x.com'), ('$OTHER','other@x.com');
update public.profiles set role = 'admin' where email = 'admin@x.com';
SQL

PASS=0; FAIL=0
# as <role> <uid> <sql>：用指定身分執行，輸出結果（去掉空白）
as() {
  local role=$1 uid=$2 sql=$3
  psql -X -q -t -A -v ON_ERROR_STOP=1 -d "$DB" \
    -c "set role $role" -c "set request.jwt.claim.sub = '$uid'" -c "$sql" 2>&1
}
expect() { # expect <說明> <預期輸出> <role> <uid> <sql>
  local got; got=$(as "$3" "$4" "$5" | tr -d '\n' || true)
  if [[ "$got" == "$2" ]]; then PASS=$((PASS+1)); echo "  ✓ $1"
  else FAIL=$((FAIL+1)); echo "  ✗ $1"; echo "      預期: $2"; echo "      實際: $got"; fi
}
expect_error() { # expect_error <說明> <錯誤訊息片段> <role> <uid> <sql>
  local got; got=$(as "$3" "$4" "$5" || true)
  if [[ "$got" == *"$2"* ]]; then PASS=$((PASS+1)); echo "  ✓ $1"
  else FAIL=$((FAIL+1)); echo "  ✗ $1"; echo "      預期錯誤包含: $2"; echo "      實際: $got"; fi
}

echo "註冊"
got=$(psql -X -q -t -A -d "$DB" -c "insert into auth.users (email) values ('stranger@x.com')" 2>&1 || true)
if [[ "$got" == *EMAIL_NOT_INVITED* ]]; then PASS=$((PASS+1)); echo "  ✓ 不在邀請名單的 Email 不能註冊"; else FAIL=$((FAIL+1)); echo "  ✗ 不在邀請名單的 Email 不能註冊: $got"; fi
expect "註冊時自動建立 profile，Email 轉小寫" "admin@x.com|admin" authenticated $ADMIN \
  "select email, role from public.profiles"

echo "同步（樂觀鎖）"
expect "第一次上傳" "t|1" authenticated $FRIEND \
  "select * from public.save_snapshot(0, '{\"app\":\"ledger\",\"n\":1}', 4, 1, 'web')"
expect "版本對得上就寫入" "t|2" authenticated $FRIEND \
  "select * from public.save_snapshot(1, '{\"app\":\"ledger\",\"n\":2}', 4, 2, 'web')"
expect "版本過期不覆蓋，回傳雲端版本" "f|2" authenticated $FRIEND \
  "select * from public.save_snapshot(1, '{\"app\":\"ledger\",\"n\":9}', 4, 1, 'phone')"
expect "雲端資料沒有被舊版本蓋掉" "2" authenticated $FRIEND \
  "select data->>'n' from public.ledger_snapshots"
expect "雲端沒資料時用非 0 版本寫入會被拒絕" "f|0" authenticated $OTHER \
  "select * from public.save_snapshot(3, '{\"app\":\"ledger\"}', 4, 0)"
expect_error "拒絕不是記帳本的資料" INVALID_SNAPSHOT authenticated $FRIEND \
  "select * from public.save_snapshot(2, '{\"hello\":1}', 4, 0)"
expect_error "拒絕超過 5 MB 的資料" SNAPSHOT_TOO_LARGE authenticated $FRIEND \
  "select * from public.save_snapshot(2, jsonb_build_object('app','ledger','x',repeat('a', 6000000)), 4, 0)"

echo "一般使用者的權限"
expect "看不到別人的資料" "0" authenticated $OTHER "select count(*) from public.ledger_snapshots"
expect "只看得到自己的 profile" "1" authenticated $FRIEND "select count(*) from public.profiles"
expect_error "不能直接改同步資料" "permission denied" authenticated $FRIEND \
  "update public.ledger_snapshots set data = '{}'"
expect_error "不能直接新增同步資料" "permission denied" authenticated $OTHER \
  "insert into public.ledger_snapshots (user_id, data, schema_version) values ('$OTHER', '{\"app\":\"ledger\"}', 4)"
expect_error "不能把自己升成管理員" "permission denied" authenticated $FRIEND \
  "update public.profiles set role = 'admin'"
expect "可以改自己的暱稱" "小明" authenticated $FRIEND \
  "update public.profiles set display_name = '小明' returning display_name"
expect "改暱稱只會改到自己" "" authenticated $FRIEND \
  "select display_name from public.profiles where id = '$OTHER'"
expect_error "不能看邀請名單" "permission denied" authenticated $FRIEND "select * from public.allowed_emails"
expect_error "不能用管理員功能" ADMIN_ONLY authenticated $FRIEND "select * from public.admin_list_users()"
expect_error "不能新增邀請" ADMIN_ONLY authenticated $FRIEND "select public.admin_add_allowed('x@x.com')"

echo "管理員"
expect "看得到所有帳號和筆數" "3" authenticated $ADMIN "select count(*) from public.admin_list_users()"
expect "看得到朋友的筆數（不是內容）" "2" authenticated $ADMIN \
  "select entry_count from public.admin_list_users() where email = 'friend@x.com'"
expect "看不到任何人的帳目內容" "0" authenticated $ADMIN "select count(*) from public.ledger_snapshots"
expect "管理員也只看得到自己的 profile 表" "1" authenticated $ADMIN "select count(*) from public.profiles"
expect "新增邀請（自動去空白、轉小寫）" "new@x.com|f" authenticated $ADMIN \
  "select public.admin_add_allowed('  New@X.com ', 'n'); select email, registered from public.admin_list_allowed() where email = 'new@x.com'"
expect "移除邀請" "0" authenticated $ADMIN \
  "select public.admin_remove_allowed('new@x.com'); select count(*) from public.admin_list_allowed() where email = 'new@x.com'"

echo "未登入"
expect "可以 ping（防止專案閒置暫停）" "ok" anon "" "select public.ping()"
expect_error "不能讀 profile" "permission denied" anon "" "select * from public.profiles"
expect_error "不能讀同步資料" "permission denied" anon "" "select * from public.ledger_snapshots"
expect_error "不能寫同步資料" "permission denied" anon "" \
  "select * from public.save_snapshot(0, '{\"app\":\"ledger\"}', 4, 0)"

echo "刪除帳號"
psql -X -q -d "$DB" -c "delete from auth.users where email = 'friend@x.com'" >/dev/null
expect "連帶刪除 profile 和同步資料" "0|0" authenticated $ADMIN \
  "select (select count(*) from public.admin_list_users() where email = 'friend@x.com'), (select count(*) from public.admin_list_users() where entry_count is not null)"

echo
echo "通過 $PASS 項，失敗 $FAIL 項"
[[ $FAIL -eq 0 ]]
