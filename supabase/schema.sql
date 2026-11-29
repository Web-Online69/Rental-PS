-- Database Catatan Rental PS. Jalankan di SQL Editor pada proyek Supabase khusus aplikasi ini.
-- Tidak ada service_role key di aplikasi browser.
create extension if not exists pgcrypto;

create table if not exists public.ps_admins (
  email text primary key check (email = lower(email)),
  role text not null default 'admin' check (role in ('owner','admin')),
  created_at timestamptz not null default now()
);
create table if not exists public.ps_units (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  console_type text not null default 'Lainnya',
  hourly_rate integer not null default 0 check (hourly_rate >= 0),
  active boolean not null default true,
  created_at timestamptz not null default now()
);
create unique index if not exists ps_units_name_lower_uq on public.ps_units (lower(name)) where active;
create table if not exists public.ps_snacks (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  category text check (category is null or category in ('Teteh','Anto')),
  price integer not null default 0 check (price >= 0),
  active boolean not null default true,
  created_at timestamptz not null default now()
);
create unique index if not exists ps_snacks_name_lower_uq on public.ps_snacks (lower(name)) where active;
create table if not exists public.ps_settings (
  id integer primary key check (id = 1),
  outage_active boolean not null default false,
  outage_started_at timestamptz,
  outage_total_ms bigint not null default 0 check (outage_total_ms >= 0),
  updated_at timestamptz not null default now(),
  check ((outage_active and outage_started_at is not null) or (not outage_active and outage_started_at is null))
);
insert into public.ps_settings(id) values (1) on conflict (id) do nothing;
create table if not exists public.ps_sessions (
  id uuid primary key default gen_random_uuid(),
  customer text not null check (length(trim(customer)) > 0),
  unit_id uuid references public.ps_units(id) on delete set null,
  unit_name text not null,
  hourly_rate integer not null check (hourly_rate >= 0),
  package_hours integer not null check (package_hours between 1 and 3),
  extra_hours integer not null default 0 check (extra_hours >= 0),
  extra_minutes integer not null default 0 check (extra_minutes >= 0 and extra_minutes % 30 = 0),
  start_at timestamptz not null default now(),
  end_at timestamptz,
  outage_total_at_start bigint not null default 0 check (outage_total_at_start >= 0),
  created_by uuid references auth.users(id) on delete set null,
  created_at timestamptz not null default now()
);
create index if not exists ps_sessions_start_idx on public.ps_sessions(start_at desc);
create index if not exists ps_sessions_active_unit_idx on public.ps_sessions(unit_id) where end_at is null;
create table if not exists public.ps_sales (
  id uuid primary key default gen_random_uuid(),
  session_id uuid references public.ps_sessions(id) on delete set null,
  customer text,
  unit_name text,
  snack_id uuid references public.ps_snacks(id) on delete set null,
  snack_name text not null,
  snack_category text check (snack_category is null or snack_category in ('Teteh','Anto')),
  qty integer not null check (qty > 0),
  unit_price integer not null check (unit_price >= 0),
  created_at timestamptz not null default now(),
  created_by uuid references auth.users(id) on delete set null
);
create index if not exists ps_sales_created_idx on public.ps_sales(created_at desc);
create index if not exists ps_sales_session_idx on public.ps_sales(session_id);

create table if not exists public.ps_transaction_unlocks (
  transaction_type text not null check (transaction_type in ('rent','snack')),
  transaction_id uuid not null,
  unlocked_at timestamptz not null default now(),
  primary key (transaction_type, transaction_id)
);
alter table public.ps_transaction_unlocks enable row level security;
drop policy if exists ps_transaction_unlocks_public_read on public.ps_transaction_unlocks;
create policy ps_transaction_unlocks_public_read on public.ps_transaction_unlocks
  for select to anon using (true);
revoke all on public.ps_transaction_unlocks from anon;
grant select on public.ps_transaction_unlocks to anon;
create or replace function public.ps_unlock_transaction(p_type text,p_id uuid)
returns public.ps_transaction_unlocks language plpgsql security definer set search_path=public as $$
declare result public.ps_transaction_unlocks;
begin
  if p_type='rent' then
    if not exists(select 1 from public.ps_sessions where id=p_id and end_at is not null and end_at<=now()-interval '24 hours') then raise exception 'Transaksi sewa belum terkunci atau tidak ditemukan'; end if;
  elsif p_type='snack' then
    if not exists(select 1 from public.ps_sales where id=p_id and created_at<=now()-interval '24 hours') then raise exception 'Transaksi jajanan belum terkunci atau tidak ditemukan'; end if;
  else raise exception 'Jenis transaksi tidak valid'; end if;
  insert into public.ps_transaction_unlocks(transaction_type,transaction_id,unlocked_at) values(p_type,p_id,now())
  on conflict(transaction_type,transaction_id) do update set unlocked_at=excluded.unlocked_at returning * into result;
  return result;
end $$;
revoke all on function public.ps_unlock_transaction(text,uuid) from public;
grant execute on function public.ps_unlock_transaction(text,uuid) to anon;

create or replace function public.ps_is_admin() returns boolean
language sql stable security definer set search_path=public as $$
  select exists(select 1 from public.ps_admins a where a.email=lower(coalesce(auth.jwt()->>'email','')))
$$;
create or replace function public.ps_is_owner() returns boolean
language sql stable security definer set search_path=public as $$
  select exists(select 1 from public.ps_admins a where a.email=lower(coalesce(auth.jwt()->>'email','')) and a.role='owner')
$$;
revoke all on function public.ps_is_admin() from public;
revoke all on function public.ps_is_owner() from public;
grant execute on function public.ps_is_admin() to authenticated;
grant execute on function public.ps_is_owner() to authenticated;

alter table public.ps_admins enable row level security;
alter table public.ps_units enable row level security;
alter table public.ps_snacks enable row level security;
alter table public.ps_settings enable row level security;
alter table public.ps_sessions enable row level security;
alter table public.ps_sales enable row level security;

drop policy if exists ps_admins_read on public.ps_admins;
create policy ps_admins_read on public.ps_admins for select to authenticated using (public.ps_is_admin());
drop policy if exists ps_admins_manage on public.ps_admins;
create policy ps_admins_manage on public.ps_admins for all to authenticated using (public.ps_is_owner()) with check (public.ps_is_owner());

do $$ declare t text; begin
  foreach t in array array['ps_units','ps_snacks','ps_settings','ps_sessions','ps_sales'] loop
    execute format('drop policy if exists %I on public.%I', t||'_admin_access', t);
    execute format('create policy %I on public.%I for all to authenticated using (public.ps_is_admin()) with check (public.ps_is_admin())', t||'_admin_access', t);
  end loop;
end $$;

grant select,insert,update,delete on public.ps_admins,public.ps_units,public.ps_snacks,public.ps_settings,public.ps_sessions,public.ps_sales to authenticated;
revoke all on public.ps_admins,public.ps_units,public.ps_snacks,public.ps_settings,public.ps_sessions,public.ps_sales from anon;

create or replace function public.ps_start_session(p_customer text,p_unit_id uuid,p_package_hours integer)
returns public.ps_sessions language plpgsql security definer set search_path=public as $$
declare u public.ps_units; setting public.ps_settings; result public.ps_sessions;
begin
  if not public.ps_is_admin() then raise exception 'Akses admin diperlukan'; end if;
  if length(trim(coalesce(p_customer,'')))=0 then raise exception 'Nama pelanggan wajib diisi'; end if;
  if p_package_hours not between 1 and 3 then raise exception 'Paket main tidak valid'; end if;
  select * into setting from public.ps_settings where id=1 for update;
  if setting.outage_active then raise exception 'Listrik sedang padam'; end if;
  select * into u from public.ps_units where id=p_unit_id and active for update;
  if not found then raise exception 'Unit PS tidak tersedia'; end if;
  if exists(select 1 from public.ps_sessions where unit_id=p_unit_id and end_at is null) then raise exception 'Unit PS sedang dipakai'; end if;
  insert into public.ps_sessions(customer,unit_id,unit_name,hourly_rate,package_hours,outage_total_at_start,created_by)
  values(trim(p_customer),u.id,u.name,u.hourly_rate,p_package_hours,setting.outage_total_ms,auth.uid()) returning * into result;
  return result;
end $$;
create or replace function public.ps_add_session_hour(p_session_id uuid)
returns public.ps_sessions language plpgsql security definer set search_path=public as $$
declare result public.ps_sessions;
begin
  if not public.ps_is_admin() then raise exception 'Akses admin diperlukan'; end if;
  update public.ps_sessions set extra_hours=extra_hours+1 where id=p_session_id and end_at is null returning * into result;
  if not found then raise exception 'Sesi aktif tidak ditemukan'; end if;
  return result;
end $$;
create or replace function public.ps_finish_session(p_session_id uuid)
returns public.ps_sessions language plpgsql security definer set search_path=public as $$
declare result public.ps_sessions;
begin
  if not public.ps_is_admin() then raise exception 'Akses admin diperlukan'; end if;
  update public.ps_sessions set end_at=now() where id=p_session_id and end_at is null returning * into result;
  if not found then raise exception 'Sesi aktif tidak ditemukan'; end if;
  return result;
end $$;
create or replace function public.ps_set_power_outage(p_active boolean)
returns public.ps_settings language plpgsql security definer set search_path=public as $$
declare setting public.ps_settings;
begin
  if not public.ps_is_admin() then raise exception 'Akses admin diperlukan'; end if;
  select * into setting from public.ps_settings where id=1 for update;
  if p_active and not setting.outage_active then
    update public.ps_settings set outage_active=true,outage_started_at=now(),updated_at=now() where id=1 returning * into setting;
  elsif not p_active and setting.outage_active then
    update public.ps_settings set outage_total_ms=outage_total_ms+greatest(0,(extract(epoch from (now()-outage_started_at))*1000)::bigint),outage_active=false,outage_started_at=null,updated_at=now() where id=1 returning * into setting;
  end if;
  return setting;
end $$;
create or replace function public.ps_record_sale(p_session_id uuid,p_buyer text,p_snack_id uuid,p_qty integer)
returns public.ps_sales language plpgsql security definer set search_path=public as $$
declare product public.ps_snacks; sess public.ps_sessions; result public.ps_sales;
begin
  if not public.ps_is_admin() then raise exception 'Akses admin diperlukan'; end if;
  if p_qty is null or p_qty<1 then raise exception 'Jumlah minimal satu'; end if;
  select * into product from public.ps_snacks where id=p_snack_id and active;
  if not found then raise exception 'Jajanan tidak tersedia'; end if;
  if p_session_id is not null then
    select * into sess from public.ps_sessions where id=p_session_id and end_at is null;
    if not found then raise exception 'Sesi tidak aktif'; end if;
  end if;
  insert into public.ps_sales(session_id,customer,unit_name,snack_id,snack_name,snack_category,qty,unit_price,created_by)
  values(p_session_id,case when p_session_id is null then null else sess.customer end,case when p_session_id is null then null else sess.unit_name end,product.id,product.name,product.category,p_qty,product.price,auth.uid()) returning * into result;
  if p_session_id is null and nullif(trim(coalesce(p_buyer,'')),'') is not null then
    update public.ps_sales set customer=trim(p_buyer) where id=result.id returning * into result;
  end if;
  return result;
end $$;
revoke all on function public.ps_start_session(text,uuid,integer) from public;
revoke all on function public.ps_add_session_hour(uuid) from public;
revoke all on function public.ps_finish_session(uuid) from public;
revoke all on function public.ps_set_power_outage(boolean) from public;
revoke all on function public.ps_record_sale(uuid,text,uuid,integer) from public;
grant execute on function public.ps_start_session(text,uuid,integer) to authenticated;
grant execute on function public.ps_add_session_hour(uuid) to authenticated;
grant execute on function public.ps_finish_session(uuid) to authenticated;
grant execute on function public.ps_set_power_outage(boolean) to authenticated;
grant execute on function public.ps_record_sale(uuid,text,uuid,integer) to authenticated;

insert into public.ps_units(name,console_type,hourly_rate) values
 ('PS 1','PlayStation lainnya',10000),('PS 2','PlayStation lainnya',10000),('PS 3','PlayStation lainnya',10000),
 ('PS 4','PlayStation lainnya',10000),('PS 5','PlayStation lainnya',10000),('PS 6','PlayStation lainnya',10000)
on conflict do nothing;

do $$ declare t text; begin
  foreach t in array array['ps_admins','ps_units','ps_snacks','ps_settings','ps_sessions','ps_sales','ps_transaction_unlocks'] loop
    if not exists(select 1 from pg_publication_tables where pubname='supabase_realtime' and schemaname='public' and tablename=t) then
      execute format('alter publication supabase_realtime add table public.%I',t);
    end if;
  end loop;
end $$;

-- Setelah akun email dibuat di Authentication > Users, daftarkan admin melalui SQL:
-- insert into public.ps_admins(email,role) values
--   ('pemilik@email.com','owner'), ('admin-kedua@email.com','admin')
-- on conflict (email) do update set role=excluded.role;
-- Batasi daftar admin agar setiap akun hanya dapat membaca alamat emailnya sendiri.
drop policy if exists ps_admins_read on public.ps_admins;
drop policy if exists ps_admins_manage on public.ps_admins;
drop policy if exists ps_admins_self_read on public.ps_admins;
create policy ps_admins_self_read on public.ps_admins
  for select to authenticated
  using (email = lower(coalesce(auth.jwt()->>'email','')));

-- Akses data hanya bagi akun yang emailnya dimasukkan ke daftar admin.
do $$ declare t text; begin
  foreach t in array array['ps_units','ps_snacks','ps_settings','ps_sessions','ps_sales'] loop
    execute format('drop policy if exists %I on public.%I', t||'_admin_access', t);
    execute format(
      'create policy %I on public.%I for all to authenticated using (exists(select 1 from public.ps_admins a where a.email=lower(coalesce(auth.jwt()->>''email'','''')))) with check (exists(select 1 from public.ps_admins a where a.email=lower(coalesce(auth.jwt()->>''email'',''''))))',
      t||'_admin_access', t
    );
  end loop;
end $$;

revoke all on public.ps_admins from anon, authenticated;
grant select on public.ps_admins to authenticated;
grant select,insert,update,delete on public.ps_units,public.ps_snacks,public.ps_settings,public.ps_sessions,public.ps_sales to authenticated;
revoke all on public.ps_units,public.ps_snacks,public.ps_settings,public.ps_sessions,public.ps_sales from anon;

-- Transaction RPCs use invoker permissions, so RLS also applies inside the function.
create or replace function public.ps_start_session(p_customer text,p_unit_id uuid,p_package_hours integer)
returns public.ps_sessions language plpgsql security invoker set search_path=public as $$
declare u public.ps_units; setting public.ps_settings; result public.ps_sessions;
begin
  if length(trim(coalesce(p_customer,'')))=0 then raise exception 'Nama pelanggan wajib diisi'; end if;
  if p_package_hours not between 1 and 3 then raise exception 'Paket main tidak valid'; end if;
  select * into setting from public.ps_settings where id=1 for update;
  if setting.outage_active then raise exception 'Listrik sedang padam'; end if;
  select * into u from public.ps_units where id=p_unit_id and active for update;
  if not found then raise exception 'Unit PS tidak tersedia'; end if;
  if exists(select 1 from public.ps_sessions where unit_id=p_unit_id and end_at is null) then raise exception 'Unit PS sedang dipakai'; end if;
  insert into public.ps_sessions(customer,unit_id,unit_name,hourly_rate,package_hours,outage_total_at_start,created_by)
  values(trim(p_customer),u.id,u.name,u.hourly_rate,p_package_hours,setting.outage_total_ms,auth.uid()) returning * into result;
  return result;
end $$;
create or replace function public.ps_add_session_hour(p_session_id uuid)
returns public.ps_sessions language plpgsql security invoker set search_path=public as $$
declare result public.ps_sessions;
begin
  update public.ps_sessions set extra_hours=extra_hours+1 where id=p_session_id and end_at is null returning * into result;
  if not found then raise exception 'Sesi aktif tidak ditemukan'; end if;
  return result;
end $$;
create or replace function public.ps_finish_session(p_session_id uuid)
returns public.ps_sessions language plpgsql security invoker set search_path=public as $$
declare result public.ps_sessions;
begin
  update public.ps_sessions set end_at=now() where id=p_session_id and end_at is null returning * into result;
  if not found then raise exception 'Sesi aktif tidak ditemukan'; end if;
  return result;
end $$;
create or replace function public.ps_set_power_outage(p_active boolean)
returns public.ps_settings language plpgsql security invoker set search_path=public as $$
declare setting public.ps_settings;
begin
  select * into setting from public.ps_settings where id=1 for update;
  if p_active and not setting.outage_active then
    update public.ps_settings set outage_active=true,outage_started_at=now(),updated_at=now() where id=1 returning * into setting;
  elsif not p_active and setting.outage_active then
    update public.ps_settings set outage_total_ms=outage_total_ms+greatest(0,(extract(epoch from (now()-outage_started_at))*1000)::bigint),outage_active=false,outage_started_at=null,updated_at=now() where id=1 returning * into setting;
  end if;
  return setting;
end $$;
create or replace function public.ps_record_sale(p_session_id uuid,p_buyer text,p_snack_id uuid,p_qty integer)
returns public.ps_sales language plpgsql security invoker set search_path=public as $$
declare product public.ps_snacks; sess public.ps_sessions; result public.ps_sales;
begin
  if p_qty is null or p_qty<1 then raise exception 'Jumlah minimal satu'; end if;
  select * into product from public.ps_snacks where id=p_snack_id and active;
  if not found then raise exception 'Jajanan tidak tersedia'; end if;
  if p_session_id is not null then
    select * into sess from public.ps_sessions where id=p_session_id and end_at is null;
    if not found then raise exception 'Sesi tidak aktif'; end if;
  end if;
  insert into public.ps_sales(session_id,customer,unit_name,snack_id,snack_name,snack_category,qty,unit_price,created_by)
  values(p_session_id,case when p_session_id is null then null else sess.customer end,case when p_session_id is null then null else sess.unit_name end,product.id,product.name,product.category,p_qty,product.price,auth.uid()) returning * into result;
  if p_session_id is null and nullif(trim(coalesce(p_buyer,'')),'') is not null then
    update public.ps_sales set customer=trim(p_buyer) where id=result.id returning * into result;
  end if;
  return result;
end $$;

revoke all on function public.ps_is_admin() from public,anon,authenticated;
revoke all on function public.ps_is_owner() from public,anon,authenticated;
drop function if exists public.ps_is_admin();
drop function if exists public.ps_is_owner();
revoke all on function public.ps_start_session(text,uuid,integer) from public,anon,authenticated;
revoke all on function public.ps_add_session_hour(uuid) from public,anon,authenticated;
revoke all on function public.ps_finish_session(uuid) from public,anon,authenticated;
revoke all on function public.ps_set_power_outage(boolean) from public,anon,authenticated;
revoke all on function public.ps_record_sale(uuid,text,uuid,integer) from public,anon,authenticated;
grant execute on function public.ps_start_session(text,uuid,integer) to authenticated;
grant execute on function public.ps_add_session_hour(uuid) to authenticated;
grant execute on function public.ps_finish_session(uuid) to authenticated;
grant execute on function public.ps_set_power_outage(boolean) to authenticated;
grant execute on function public.ps_record_sale(uuid,text,uuid,integer) to authenticated;
-- Public-link mode selected by the owner for personal use without login.
-- Anyone who obtains the URL can read and change rental PS records in this project.
do $$ declare t text; begin
  foreach t in array array['ps_units','ps_snacks','ps_settings','ps_sessions','ps_sales'] loop
    execute format('drop policy if exists %I on public.%I',t||'_public_link_access',t);
    execute format('create policy %I on public.%I for all to anon using (true) with check (true)',t||'_public_link_access',t);
  end loop;
end $$;
grant select,insert,update,delete on public.ps_units,public.ps_snacks,public.ps_settings,public.ps_sessions,public.ps_sales to anon;
grant execute on function public.ps_start_session(text,uuid,integer) to anon;
grant execute on function public.ps_add_session_hour(uuid) to anon;
grant execute on function public.ps_finish_session(uuid) to anon;
grant execute on function public.ps_set_power_outage(boolean) to anon;
grant execute on function public.ps_record_sale(uuid,text,uuid,integer) to anon;
alter table public.ps_sessions add column if not exists extra_minutes integer not null default 0 check (extra_minutes >= 0 and extra_minutes % 30 = 0);
create or replace function public.ps_add_session_time(p_session_id uuid, p_minutes integer)
returns public.ps_sessions language plpgsql security invoker set search_path=public as $$
declare result public.ps_sessions;
begin
  if p_minutes < 30 or p_minutes > 300 or p_minutes % 30 <> 0 then
    raise exception 'Tambahan main harus kelipatan 30 menit, maksimal 5 jam';
  end if;
  update public.ps_sessions set extra_minutes=extra_minutes+p_minutes
    where id=p_session_id and end_at is null returning * into result;
  if not found then raise exception 'Sesi aktif tidak ditemukan'; end if;
  return result;
end $$;
revoke all on function public.ps_add_session_time(uuid,integer) from public,anon,authenticated;
grant execute on function public.ps_add_session_time(uuid,integer) to anon;
create table if not exists public.ps_session_extensions (
  id uuid primary key default gen_random_uuid(),
  session_id uuid not null references public.ps_sessions(id) on delete cascade,
  duration_minutes integer not null check (duration_minutes between 30 and 300 and duration_minutes % 30 = 0),
  amount integer not null check (amount >= 0),
  created_by uuid references auth.users(id) on delete set null,
  created_at timestamptz not null default clock_timestamp()
);
alter table public.ps_session_extensions enable row level security;
drop policy if exists ps_session_extensions_public_select on public.ps_session_extensions;
drop policy if exists ps_session_extensions_public_insert on public.ps_session_extensions;
create policy ps_session_extensions_public_select on public.ps_session_extensions for select to anon using (true);
create policy ps_session_extensions_public_insert on public.ps_session_extensions for insert to anon with check (true);
revoke all on public.ps_session_extensions from public,anon,authenticated;
grant select,insert on public.ps_session_extensions to anon;
do $$ begin
  if not exists (select 1 from pg_publication_tables where pubname='supabase_realtime' and schemaname='public' and tablename='ps_session_extensions') then
    alter publication supabase_realtime add table public.ps_session_extensions;
  end if;
end $$;
create or replace function public.ps_add_session_time(p_session_id uuid, p_minutes integer)
returns public.ps_sessions language plpgsql security invoker set search_path=public as $$
declare result public.ps_sessions;
begin
  if p_minutes < 30 or p_minutes > 300 or p_minutes % 30 <> 0 then
    raise exception 'Tambahan main harus kelipatan 30 menit, maksimal 5 jam';
  end if;
  update public.ps_sessions set extra_minutes=extra_minutes+p_minutes
    where id=p_session_id and end_at is null returning * into result;
  if not found then raise exception 'Sesi aktif tidak ditemukan'; end if;
  insert into public.ps_session_extensions(session_id,duration_minutes,amount,created_by)
  values(result.id,p_minutes,(p_minutes / 60) * result.hourly_rate + case when p_minutes % 60 = 30 then 3000 else 0 end,auth.uid());
  return result;
end $$;
revoke all on function public.ps_add_session_time(uuid,integer) from public,anon,authenticated;
grant execute on function public.ps_add_session_time(uuid,integer) to anon;

-- Keep the latest outage and restoration times for active-session display.
alter table public.ps_settings
  add column if not exists outage_last_started_at timestamptz,
  add column if not exists outage_last_resumed_at timestamptz;

update public.ps_settings
set outage_last_resumed_at=updated_at
where id=1 and outage_active=false and outage_total_ms>0 and outage_last_resumed_at is null;

create or replace function public.ps_set_power_outage(p_active boolean)
returns public.ps_settings
language plpgsql
security invoker
set search_path=public
as $$
declare
  setting public.ps_settings;
  event_at timestamptz := clock_timestamp();
begin
  select * into setting from public.ps_settings where id=1 for update;
  if p_active and not setting.outage_active then
    update public.ps_settings
      set outage_active=true,
          outage_started_at=event_at,
          outage_last_started_at=event_at,
          updated_at=event_at
      where id=1 returning * into setting;
  elsif not p_active and setting.outage_active then
    update public.ps_settings
      set outage_total_ms=outage_total_ms+greatest(0,(extract(epoch from (event_at-outage_started_at))*1000)::bigint),
          outage_active=false,
          outage_started_at=null,
          outage_last_resumed_at=event_at,
          updated_at=event_at
      where id=1 returning * into setting;
  end if;
  return setting;
end $$;

revoke all on function public.ps_set_power_outage(boolean) from public;
grant execute on function public.ps_set_power_outage(boolean) to anon;


-- Optional manual rental payment for sessions ended early.
alter table public.ps_sessions
  add column if not exists paid_rent_amount integer check (paid_rent_amount is null or paid_rent_amount >= 0);

create or replace function public.ps_finish_session_paid(
  p_session_id uuid,
  p_paid_rent_amount integer
)
returns public.ps_sessions
language plpgsql
security invoker
set search_path=public
as $$
declare result public.ps_sessions;
begin
  if p_paid_rent_amount is null or p_paid_rent_amount < 0 then
    raise exception 'Nominal sewa PS harus berupa angka nol atau lebih';
  end if;
  update public.ps_sessions
    set end_at=clock_timestamp(), paid_rent_amount=p_paid_rent_amount
    where id=p_session_id and end_at is null
    returning * into result;
  if not found then raise exception 'Sesi aktif tidak ditemukan'; end if;
  return result;
end $$;

revoke all on function public.ps_finish_session_paid(uuid,integer) from public;
grant execute on function public.ps_finish_session_paid(uuid,integer) to anon;


-- Early session close: store active play duration and the editable rental amount.
alter table public.ps_sessions
  add column if not exists paid_play_minutes integer check (paid_play_minutes is null or paid_play_minutes >= 0);

create or replace function public.ps_finish_session_early(
  p_session_id uuid,
  p_played_minutes integer,
  p_paid_rent_amount integer
)
returns public.ps_sessions
language plpgsql
security invoker
set search_path=public
as $$
declare result public.ps_sessions;
begin
  if p_played_minutes is null or p_played_minutes < 0 then
    raise exception 'Durasi main tidak valid';
  end if;
  if p_paid_rent_amount is null or p_paid_rent_amount < 0 then
    raise exception 'Nominal sewa PS harus berupa angka nol atau lebih';
  end if;
  update public.ps_sessions
    set end_at=clock_timestamp(),
        paid_play_minutes=p_played_minutes,
        paid_rent_amount=p_paid_rent_amount
    where id=p_session_id and end_at is null
    returning * into result;
  if not found then raise exception 'Sesi aktif tidak ditemukan'; end if;
  return result;
end $$;

revoke all on function public.ps_finish_session_early(uuid,integer,integer) from public;
grant execute on function public.ps_finish_session_early(uuid,integer,integer) to anon;
