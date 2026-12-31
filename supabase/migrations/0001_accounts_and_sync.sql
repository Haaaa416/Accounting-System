-- ============================================================================
-- 記帳本 第一階段：帳號、邀請名單、雲端同步
--
-- 使用方式：Supabase Dashboard → SQL Editor → New query → 整份貼上 → Run
-- 這份檔案可以重複執行（已經存在的東西會被更新，不會重複建立）。
--
-- 安全設計重點：
--   * 每張表都開啟 RLS（資料列層級權限），預設什麼都看不到
--   * 使用者只能讀自己的資料；寫入只能透過下面的函式，函式裡會檢查身分
--   * 管理員「看不到」任何人的帳目，只能看帳號資料（Email、註冊時間、筆數）
--   * 只有邀請名單裡的 Email 能註冊
-- ============================================================================


-- ─────────────────────────────────────────────
-- 1. 邀請名單：只有名單裡的 Email 可以註冊
-- ─────────────────────────────────────────────
create table if not exists public.allowed_emails (
  email     text primary key check (email = lower(email) and position('@' in email) > 1),
  note      text check (char_length(note) <= 60),
  added_at  timestamptz not null default now()
);
alter table public.allowed_emails enable row level security;
-- 不建立任何 policy：一般使用者完全碰不到，只能透過下面的管理員函式存取
revoke all on public.allowed_emails from anon, authenticated;


-- ─────────────────────────────────────────────
-- 2. 使用者資料
-- ─────────────────────────────────────────────
create table if not exists public.profiles (
  id            uuid primary key references auth.users (id) on delete cascade,
  email         text not null,
  display_name  text check (char_length(display_name) <= 30),
  role          text not null default 'user' check (role in ('user', 'admin')),
  created_at    timestamptz not null default now(),
  last_seen_at  timestamptz
);
alter table public.profiles enable row level security;

revoke all on public.profiles from anon, authenticated;
grant select on public.profiles to authenticated;
-- 只能改自己的暱稱；role 欄位沒有開放，所以沒辦法把自己升成管理員
grant update (display_name) on public.profiles to authenticated;

drop policy if exists "profiles: read own" on public.profiles;
create policy "profiles: read own" on public.profiles
  for select to authenticated
  using (id = (select auth.uid()));

drop policy if exists "profiles: update own name" on public.profiles;
create policy "profiles: update own name" on public.profiles
  for update to authenticated
  using (id = (select auth.uid()))
  with check (id = (select auth.uid()));


-- 目前登入的人是不是管理員
create or replace function public.is_admin()
returns boolean
language sql stable security definer
set search_path = ''
as $$
  select exists (
    select 1 from public.profiles
    where id = (select auth.uid()) and role = 'admin'
  );
$$;
revoke all on function public.is_admin() from public, anon;
grant execute on function public.is_admin() to authenticated;


-- ─────────────────────────────────────────────
-- 3. 註冊時：檢查邀請名單，並自動建立 profile
-- ─────────────────────────────────────────────
create or replace function public.handle_new_user()
returns trigger
language plpgsql security definer
set search_path = ''
as $$
begin
  if not exists (
    select 1 from public.allowed_emails where email = lower(new.email)
  ) then
    -- 擋下註冊（整筆交易會取消，auth.users 不會留下這個帳號）
    raise exception 'EMAIL_NOT_INVITED' using errcode = 'P0001';
  end if;

  insert into public.profiles (id, email)
  values (new.id, lower(new.email))
  on conflict (id) do nothing;
  return new;
end;
$$;
revoke all on function public.handle_new_user() from public, anon, authenticated;

drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created
  after insert on auth.users
  for each row execute function public.handle_new_user();


-- 記錄最後上線時間（App 啟動和登入時呼叫）
create or replace function public.touch_last_seen()
returns void
language sql security definer
set search_path = ''
as $$
  update public.profiles set last_seen_at = now() where id = (select auth.uid());
$$;
revoke all on function public.touch_last_seen() from public, anon;
grant execute on function public.touch_last_seen() to authenticated;


-- ─────────────────────────────────────────────
-- 4. 雲端同步：每個人一筆「完整資料」
--    version 每次寫入加 1，用來偵測兩台裝置同時修改（樂觀鎖）
-- ─────────────────────────────────────────────
create table if not exists public.ledger_snapshots (
  user_id         uuid primary key references auth.users (id) on delete cascade,
  version         bigint not null default 1,
  data            jsonb not null,
  schema_version  int not null,
  entry_count     int not null default 0,
  size_bytes      int not null default 0,
  device          text,
  updated_at      timestamptz not null default now()
);
alter table public.ledger_snapshots enable row level security;

revoke all on public.ledger_snapshots from anon, authenticated;
grant select on public.ledger_snapshots to authenticated;
-- 沒有開放 insert / update / delete：寫入只能透過 save_snapshot()

drop policy if exists "snapshots: read own" on public.ledger_snapshots;
create policy "snapshots: read own" on public.ledger_snapshots
  for select to authenticated
  using (user_id = (select auth.uid()));


-- 儲存自己的資料。
-- p_expected_version：這台裝置上次同步時的版本（第一次上傳傳 0）。
-- 如果雲端已經被別的裝置改過（版本對不上），不會覆蓋，回傳 ok = false 和雲端目前的版本。
create or replace function public.save_snapshot(
  p_expected_version bigint,
  p_data             jsonb,
  p_schema_version   int,
  p_entry_count      int,
  p_device           text default null
)
returns table (ok boolean, new_version bigint)
language plpgsql security definer
set search_path = ''
as $$
#variable_conflict use_column
declare
  uid  uuid := (select auth.uid());
  cur  bigint;
  sz   int  := octet_length(p_data::text);
begin
  if uid is null then
    raise exception 'NOT_SIGNED_IN' using errcode = '28000';
  end if;
  if sz > 5 * 1024 * 1024 then
    raise exception 'SNAPSHOT_TOO_LARGE' using errcode = '22023';
  end if;
  if jsonb_typeof(p_data) <> 'object' or coalesce(p_data ->> 'app', '') <> 'ledger' then
    raise exception 'INVALID_SNAPSHOT' using errcode = '22023';
  end if;

  select s.version into cur
  from public.ledger_snapshots s
  where s.user_id = uid
  for update;

  if not found then
    if p_expected_version <> 0 then
      return query select false, 0::bigint;
      return;
    end if;
    insert into public.ledger_snapshots
      (user_id, version, data, schema_version, entry_count, size_bytes, device)
    values
      (uid, 1, p_data, p_schema_version, greatest(p_entry_count, 0), sz, left(p_device, 60));
    return query select true, 1::bigint;
    return;
  end if;

  if cur <> p_expected_version then
    return query select false, cur;
    return;
  end if;

  update public.ledger_snapshots s
  set version        = cur + 1,
      data           = p_data,
      schema_version = p_schema_version,
      entry_count    = greatest(p_entry_count, 0),
      size_bytes     = sz,
      device         = left(p_device, 60),
      updated_at     = now()
  where s.user_id = uid;

  return query select true, cur + 1;
end;
$$;
revoke all on function public.save_snapshot(bigint, jsonb, int, int, text) from public, anon;
grant execute on function public.save_snapshot(bigint, jsonb, int, int, text) to authenticated;


-- ─────────────────────────────────────────────
-- 5. 管理員功能：只有帳號資料，沒有任何帳目內容
-- ─────────────────────────────────────────────
create or replace function public.admin_list_users()
returns table (
  id            uuid,
  email         text,
  display_name  text,
  role          text,
  created_at    timestamptz,
  last_seen_at  timestamptz,
  entry_count   int,
  size_bytes    int,
  synced_at     timestamptz
)
language plpgsql stable security definer
set search_path = ''
as $$
#variable_conflict use_column
begin
  if not public.is_admin() then
    raise exception 'ADMIN_ONLY' using errcode = '42501';
  end if;
  return query
    select p.id, p.email, p.display_name, p.role, p.created_at, p.last_seen_at,
           s.entry_count, s.size_bytes, s.updated_at
    from public.profiles p
    left join public.ledger_snapshots s on s.user_id = p.id
    order by p.created_at;
end;
$$;
revoke all on function public.admin_list_users() from public, anon;
grant execute on function public.admin_list_users() to authenticated;


create or replace function public.admin_list_allowed()
returns table (email text, note text, added_at timestamptz, registered boolean)
language plpgsql stable security definer
set search_path = ''
as $$
#variable_conflict use_column
begin
  if not public.is_admin() then
    raise exception 'ADMIN_ONLY' using errcode = '42501';
  end if;
  return query
    select a.email, a.note, a.added_at,
           exists (select 1 from public.profiles p where p.email = a.email)
    from public.allowed_emails a
    order by a.added_at;
end;
$$;
revoke all on function public.admin_list_allowed() from public, anon;
grant execute on function public.admin_list_allowed() to authenticated;


create or replace function public.admin_add_allowed(p_email text, p_note text default null)
returns void
language plpgsql security definer
set search_path = ''
as $$
begin
  if not public.is_admin() then
    raise exception 'ADMIN_ONLY' using errcode = '42501';
  end if;
  insert into public.allowed_emails (email, note)
  values (lower(trim(p_email)), nullif(trim(coalesce(p_note, '')), ''))
  on conflict (email) do update set note = excluded.note;
end;
$$;
revoke all on function public.admin_add_allowed(text, text) from public, anon;
grant execute on function public.admin_add_allowed(text, text) to authenticated;


-- 從名單移除：已經註冊的帳號不會被刪除，只是之後不能再用這個 Email 註冊新帳號
create or replace function public.admin_remove_allowed(p_email text)
returns void
language plpgsql security definer
set search_path = ''
as $$
begin
  if not public.is_admin() then
    raise exception 'ADMIN_ONLY' using errcode = '42501';
  end if;
  delete from public.allowed_emails where email = lower(trim(p_email));
end;
$$;
revoke all on function public.admin_remove_allowed(text) from public, anon;
grant execute on function public.admin_remove_allowed(text) to authenticated;


-- ─────────────────────────────────────────────
-- 6. 防止免費專案因閒置被暫停：GitHub Actions 每 3 天呼叫一次
-- ─────────────────────────────────────────────
create or replace function public.ping()
returns text
language sql stable
set search_path = ''
as $$
  select 'ok'::text;
$$;
revoke all on function public.ping() from public;
grant execute on function public.ping() to anon, authenticated;


-- ============================================================================
-- 第一次設定（把下面的信箱換成你自己的，取消註解後執行）
-- ============================================================================
-- 步驟 A：先把自己加進邀請名單，才能在 App 裡註冊
--   insert into public.allowed_emails (email, note) values ('你的信箱@gmail.com', '管理員');
--
-- 步驟 B：在 App 裡用這個信箱登入一次之後，把自己設成管理員
--   update public.profiles set role = 'admin' where email = '你的信箱@gmail.com';
