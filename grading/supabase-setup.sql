-- Midas Studio 鑒定／修復系統 — Supabase 設定（跑一次就得，可重複跑）
-- 用法：Supabase Dashboard → SQL Editor → 貼上全份 → Run
-- 客人查詢頁：anon 只可以經 midas_grade_lookup(電話, 查詢碼) 查到自己啲卡，讀唔到成張表
-- 員工頁：只有 midas_grade_staff 名單入面嘅登入戶口讀寫到資料

create table if not exists public.midas_grade_data (
  id text primary key,
  data jsonb not null default '{}'::jsonb,
  updated_at timestamptz not null default now()
);

create table if not exists public.midas_grade_staff (
  email text primary key,
  role text not null default 'staff',
  added_at timestamptz not null default now()
);
alter table public.midas_grade_staff add column if not exists role text not null default 'staff';

insert into public.midas_grade_staff (email, role) values
  ('peterlau1221@gmail.com', 'owner'),
  ('peterlau1221+xiaobai@gmail.com', 'staff'),
  ('elizachim4598123@gmail.com', 'staff')
on conflict (email) do update set role = excluded.role;

alter table public.midas_grade_data enable row level security;
alter table public.midas_grade_staff enable row level security;

create or replace function public.midas_grade_is_staff()
returns boolean language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.midas_grade_staff
    where lower(email) = lower(coalesce(auth.jwt() ->> 'email', '')));
$$;
revoke all on function public.midas_grade_is_staff() from public;
grant execute on function public.midas_grade_is_staff() to authenticated;

create or replace function public.midas_grade_is_owner()
returns boolean language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.midas_grade_staff
    where lower(email) = lower(coalesce(auth.jwt() ->> 'email', '')) and role = 'owner');
$$;
revoke all on function public.midas_grade_is_owner() from public;
grant execute on function public.midas_grade_is_owner() to authenticated;

drop policy if exists "grade staff select" on public.midas_grade_data;
create policy "grade staff select" on public.midas_grade_data for select
  to authenticated using (public.midas_grade_is_staff());
drop policy if exists "grade staff insert" on public.midas_grade_data;
create policy "grade staff insert" on public.midas_grade_data for insert
  to authenticated with check (public.midas_grade_is_staff());
drop policy if exists "grade staff update" on public.midas_grade_data;
create policy "grade staff update" on public.midas_grade_data for update
  to authenticated using (public.midas_grade_is_staff()) with check (public.midas_grade_is_staff());

drop policy if exists "grade staff list select" on public.midas_grade_staff;
create policy "grade staff list select" on public.midas_grade_staff for select
  to authenticated using (public.midas_grade_is_staff());
drop policy if exists "grade staff list insert" on public.midas_grade_staff;
create policy "grade staff list insert" on public.midas_grade_staff for insert
  to authenticated with check (public.midas_grade_is_owner() and role = 'staff');
drop policy if exists "grade staff list delete" on public.midas_grade_staff;
create policy "grade staff list delete" on public.midas_grade_staff for delete
  to authenticated using (public.midas_grade_is_owner() and lower(email) <> 'peterlau1221@gmail.com');

grant select, insert, update on public.midas_grade_data to authenticated;
grant select, insert, delete on public.midas_grade_staff to authenticated;
revoke all on public.midas_grade_data from anon;
revoke all on public.midas_grade_staff from anon;

-- 客人查詢：電話＋查詢碼啱先回傳嗰張單嘅卡（唔回傳電話、稱呼、相片路徑）
create or replace function public.midas_grade_lookup(p_phone text, p_code text)
returns jsonb language sql stable security definer set search_path = public as $$
  select coalesce(jsonb_agg(jsonb_build_object(
    'code', o ->> 'code',
    'createdAt', o ->> 'createdAt',
    'cards', (
      select coalesce(jsonb_agg(jsonb_build_object(
        'name', c ->> 'name', 'service', c ->> 'service', 'status', c ->> 'status',
        'fee', c -> 'fee', 'paid', c -> 'paid', 'batchCode', c ->> 'batchCode',
        'grade', c ->> 'grade', 'cert', c ->> 'cert', 'note', c ->> 'note')), '[]'::jsonb)
      from jsonb_array_elements(o -> 'cards') c)
  )), '[]'::jsonb)
  from public.midas_grade_data d,
       jsonb_array_elements(d.data -> 'orders') o
  where d.id = 'main'
    and regexp_replace(coalesce(o ->> 'phone',''), '\D', '', 'g') = regexp_replace(coalesce(p_phone,''), '\D', '', 'g')
    and upper(coalesce(o ->> 'code','')) = upper(trim(coalesce(p_code,'')))
    and length(regexp_replace(coalesce(p_phone,''), '\D', '', 'g')) >= 8
    and length(trim(coalesce(p_code,''))) >= 4;
$$;
revoke all on function public.midas_grade_lookup(text, text) from public;
grant execute on function public.midas_grade_lookup(text, text) to anon, authenticated;

-- 相片：私人 bucket，只有員工讀寫（卡相＋收據相，客人頁唔顯示相）
insert into storage.buckets (id, name, public) values ('midas-grade-photos','midas-grade-photos',false)
  on conflict (id) do nothing;
drop policy if exists grade_photos_read on storage.objects;
drop policy if exists grade_photos_insert on storage.objects;
drop policy if exists grade_photos_delete on storage.objects;
create policy grade_photos_read on storage.objects for select to authenticated
  using (bucket_id = 'midas-grade-photos' and public.midas_grade_is_staff());
create policy grade_photos_insert on storage.objects for insert to authenticated
  with check (bucket_id = 'midas-grade-photos' and public.midas_grade_is_staff());
create policy grade_photos_delete on storage.objects for delete to authenticated
  using (bucket_id = 'midas-grade-photos' and public.midas_grade_is_staff());
