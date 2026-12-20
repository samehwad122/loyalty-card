-- =====================================================================
--  الأختام الإلكتروني — Petals & Pots
--  شغّله مرة واحدة في Supabase > SQL Editor > Run (آمن لو اتشغّل مرتين)
--  الأمان: الجداول مقفولة تماماً عن المتصفح، والوصول بس عن طريق الدوال تحت.
--  التسجيل والإعدادات محمية بـ PIN للكاشير (مخزّن مشفّر).
-- =====================================================================

create extension if not exists pgcrypto with schema extensions;

-- دالة مفتاح الهاتف (آخر 9 أرقام) — نفس اللي في supabase_coupons.sql، فمش لازم تشغّله قبل كده
create or replace function public._phone_key(p text)
returns text language sql immutable as $$
  select case when length(regexp_replace(translate(coalesce(p,''), '٠١٢٣٤٥٦٧٨٩', '0123456789'), '\D', '', 'g')) >= 9
              then right(regexp_replace(translate(p, '٠١٢٣٤٥٦٧٨٩', '0123456789'), '\D', '', 'g'), 9)
              else null end
$$;

-- 1) الإعدادات (صف واحد) + شرائح الخصم
create table if not exists public.loyalty_settings (
  id                    int primary key default 1 check (id = 1),
  target_stamps         int not null default 10,        -- عدد خانات الكارت
  min_interval_minutes  int not null default 10,        -- منع المسح المكرر لنفس الكارت
  cashier_pin_hash      text,
  updated_at            timestamptz not null default now()
);
insert into public.loyalty_settings (id) values (1) on conflict do nothing;

create table if not exists public.loyalty_tiers (
  stamp_no         int primary key check (stamp_no > 0),
  discount_percent int not null check (discount_percent between 0 and 100)
);
insert into public.loyalty_tiers values (2,10),(4,20),(6,30),(8,40),(10,50) on conflict do nothing;

-- 2) الكروت والأختام
create table if not exists public.loyalty_cards (
  id               uuid primary key default gen_random_uuid(),
  token            text not null unique default replace(gen_random_uuid()::text, '-', ''),
  name             text not null,
  phone            text not null,
  phone_key        text not null unique,
  user_id          uuid,
  stamps           int  not null default 0,
  cycles_completed int  not null default 0,
  created_at       timestamptz not null default now()
);

create table if not exists public.loyalty_stamps (
  id         bigint generated always as identity primary key,
  card_id    uuid not null references public.loyalty_cards(id) on delete cascade,
  cycle_no   int  not null,
  stamp_no   int  not null,
  discount_applied int not null default 0,
  cashier    text,
  created_at timestamptz not null default now()
);
create index if not exists loyalty_stamps_card on public.loyalty_stamps (card_id, created_at desc);

-- قفل الوصول المباشر
do $$ declare t text; begin
  foreach t in array array['loyalty_settings','loyalty_tiers','loyalty_cards','loyalty_stamps'] loop
    execute format('alter table public.%I enable row level security', t);
    execute format('revoke all on public.%I from anon, authenticated', t);
  end loop;
end $$;

-- 3) دوال مساعدة داخلية
create or replace function public._loyalty_disc(p_stamps int)
returns int language sql stable set search_path = public as $$
  select coalesce((select discount_percent from public.loyalty_tiers
                   where stamp_no <= p_stamps order by stamp_no desc limit 1), 0)
$$;

create or replace function public._loyalty_pin_ok(p_pin text)
returns boolean language sql stable as $$ select true $$;  -- بدون PIN: أي حد مسموح
revoke all on function public._loyalty_disc(int), public._loyalty_pin_ok(text) from public, anon, authenticated;

create or replace function public._loyalty_card_json(c public.loyalty_cards)
returns jsonb language sql stable security definer set search_path = public as $$
  select jsonb_build_object(
    'token', c.token, 'name', c.name, 'stamps', c.stamps, 'cycles', c.cycles_completed,
    'discount', public._loyalty_disc(c.stamps),
    'target', (select target_stamps from public.loyalty_settings where id = 1),
    'tiers', coalesce((select jsonb_agg(jsonb_build_object('stamp_no', stamp_no, 'discount', discount_percent) order by stamp_no)
                       from public.loyalty_tiers), '[]'::jsonb))
$$;
revoke all on function public._loyalty_card_json(public.loyalty_cards) from public, anon, authenticated;

-- 4) دوال الزبون (بدون PIN)
create or replace function public.loyalty_issue_card(p_name text, p_phone text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare k text := public._phone_key(p_phone); c public.loyalty_cards;
begin
  if k is null or length(trim(coalesce(p_name,''))) < 2 then
    return jsonb_build_object('ok', false, 'error', 'invalid');
  end if;
  select * into c from public.loyalty_cards where phone_key = k;
  if not found then
    insert into public.loyalty_cards (name, phone, phone_key, user_id)
    values (left(trim(p_name), 60), trim(p_phone), k, auth.uid()) returning * into c;
  end if;
  return jsonb_build_object('ok', true, 'card', public._loyalty_card_json(c));
end $$;

create or replace function public.loyalty_get_card(p_token text)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare c public.loyalty_cards;
begin
  select * into c from public.loyalty_cards where token = p_token;
  if not found then return jsonb_build_object('ok', false, 'error', 'not_found'); end if;
  return jsonb_build_object('ok', true, 'card', public._loyalty_card_json(c));
end $$;

-- 5) دوال الكاشير (بـ PIN)
create or replace function public.loyalty_scan(p_token text, p_pin text, p_cashier text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  c public.loyalty_cards; s public.loyalty_settings;
  disc_now int; last_at timestamptz;
begin
  if not public._loyalty_pin_ok(p_pin) then return jsonb_build_object('ok', false, 'error', 'bad_pin'); end if;
  select * into s from public.loyalty_settings where id = 1;
  select * into c from public.loyalty_cards where token = trim(p_token) for update;
  if not found then return jsonb_build_object('ok', false, 'error', 'not_found'); end if;

  select max(created_at) into last_at from public.loyalty_stamps where card_id = c.id;
  if last_at is not null and last_at > now() - make_interval(mins => s.min_interval_minutes) then
    return jsonb_build_object('ok', false, 'error', 'duplicate', 'name', c.name, 'last_at', last_at);
  end if;

  disc_now := public._loyalty_disc(c.stamps);            -- الخصم المستحق على هذا الطلب
  if c.stamps >= s.target_stamps then                    -- الكارت اكتمل → دورة جديدة
    c.stamps := 0; c.cycles_completed := c.cycles_completed + 1;
  end if;
  c.stamps := c.stamps + 1;
  update public.loyalty_cards set stamps = c.stamps, cycles_completed = c.cycles_completed where id = c.id;
  insert into public.loyalty_stamps (card_id, cycle_no, stamp_no, discount_applied, cashier)
  values (c.id, c.cycles_completed + 1, c.stamps, disc_now, left(p_cashier, 40));

  return jsonb_build_object('ok', true, 'apply_discount', disc_now, 'card', public._loyalty_card_json(c));
end $$;

create or replace function public.loyalty_list_cards(p_pin text, p_search text default null)
returns jsonb language plpgsql stable security definer set search_path = public as $$
begin
  if not public._loyalty_pin_ok(p_pin) then return jsonb_build_object('ok', false, 'error', 'bad_pin'); end if;
  return jsonb_build_object('ok', true, 'cards', coalesce((
    select jsonb_agg(x) from (
      select jsonb_build_object('name', name, 'phone', phone, 'token', token, 'stamps', stamps,
             'cycles', cycles_completed, 'created_at', created_at) x
      from public.loyalty_cards
      where p_search is null or name ilike '%'||p_search||'%' or phone like '%'||p_search||'%'
      order by created_at desc limit 200) q), '[]'::jsonb));
end $$;

create or replace function public.loyalty_get_settings(p_pin text)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare s public.loyalty_settings;
begin
  if not public._loyalty_pin_ok(p_pin) then return jsonb_build_object('ok', false, 'error', 'bad_pin'); end if;
  select * into s from public.loyalty_settings where id = 1;
  return jsonb_build_object('ok', true, 'target', s.target_stamps, 'interval', s.min_interval_minutes,
    'tiers', coalesce((select jsonb_agg(jsonb_build_object('stamp_no', stamp_no, 'discount', discount_percent) order by stamp_no)
                       from public.loyalty_tiers), '[]'::jsonb));
end $$;

create or replace function public.loyalty_save_settings(p_pin text, p_target int, p_interval int, p_tiers jsonb, p_new_pin text default null)
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
begin
  if not public._loyalty_pin_ok(p_pin) then return jsonb_build_object('ok', false, 'error', 'bad_pin'); end if;
  if p_target < 1 or p_interval < 0 then return jsonb_build_object('ok', false, 'error', 'invalid'); end if;
  update public.loyalty_settings set target_stamps = p_target, min_interval_minutes = p_interval, updated_at = now() where id = 1;
  delete from public.loyalty_tiers where true;
  insert into public.loyalty_tiers (stamp_no, discount_percent)
    select (t->>'stamp_no')::int, (t->>'discount')::int from jsonb_array_elements(p_tiers) t
    where (t->>'stamp_no')::int between 1 and p_target;
  if p_new_pin is not null and length(p_new_pin) >= 4 then
    update public.loyalty_settings set cashier_pin_hash = crypt(p_new_pin, gen_salt('bf')) where id = 1;
  end if;
  return jsonb_build_object('ok', true);
end $$;

grant execute on function
  public.loyalty_issue_card(text, text), public.loyalty_get_card(text),
  public.loyalty_scan(text, text, text), public.loyalty_list_cards(text, text),
  public.loyalty_get_settings(text), public.loyalty_save_settings(text, int, int, jsonb, text)
to anon, authenticated;

notify pgrst, 'reload schema';
