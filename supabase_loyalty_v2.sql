-- =====================================================================
--  تحديث v2: بدون حد للمسحات، سعر الشراء مع كل مسحة،
--  شرائح خاصة بزبون محدد، وشرائح فيها هدية مجانية.
--  شغّله مرة واحدة في Supabase > SQL Editor > Run (بعد supabase_loyalty.sql)
-- =====================================================================

-- 1) أعمدة وجداول جديدة
alter table public.loyalty_stamps add column if not exists amount numeric(12,2);   -- سعر الشراء
alter table public.loyalty_tiers  add column if not exists gift text;               -- هدية الشريحة (اختياري)

create table if not exists public.loyalty_card_tiers (                             -- شرائح خاصة بزبون واحد
  card_id          uuid not null references public.loyalty_cards(id) on delete cascade,
  stamp_no         int  not null check (stamp_no > 0),
  discount_percent int  not null default 0 check (discount_percent between 0 and 100),
  gift             text,
  primary key (card_id, stamp_no)
);
alter table public.loyalty_card_tiers enable row level security;
revoke all on public.loyalty_card_tiers from anon, authenticated;

-- 2) دوال داخلية: الشرائح الفعلية للكارت = الشرائح العامة + شرائح الزبون (شرائح الزبون تغلب نفس الرقم)
create or replace function public._loyalty_tiers(p_card uuid)
returns jsonb language sql stable set search_path = public as $$
  select coalesce(jsonb_agg(jsonb_build_object('stamp_no', stamp_no, 'discount', discount_percent, 'gift', gift)
                            order by stamp_no), '[]'::jsonb)
  from (
    select distinct on (stamp_no) stamp_no, discount_percent, gift
    from (
      select 0 as pr, stamp_no, discount_percent, gift from public.loyalty_card_tiers where card_id = p_card
      union all
      select 1,       stamp_no, discount_percent, gift from public.loyalty_tiers
    ) u
    order by stamp_no, pr
  ) m
$$;

-- عدد خانات الكارت: الإعداد العام، أو أعلى شريحة خاصة بالزبون لو أكبر (كده بتزوّده بخانات جديدة)
create or replace function public._loyalty_target(p_card uuid)
returns int language sql stable set search_path = public as $$
  select greatest((select target_stamps from public.loyalty_settings where id = 1),
                  coalesce((select max(stamp_no) from public.loyalty_card_tiers where card_id = p_card), 0))
$$;

create or replace function public._loyalty_disc(p_card uuid, p_stamps int)
returns int language sql stable set search_path = public as $$
  select coalesce(max((t->>'discount')::int), 0)
  from jsonb_array_elements(public._loyalty_tiers(p_card)) t
  where (t->>'stamp_no')::int <= p_stamps
$$;

create or replace function public._loyalty_card_json(c public.loyalty_cards)
returns jsonb language sql stable security definer set search_path = public as $$
  select jsonb_build_object(
    'token', c.token, 'name', c.name, 'stamps', c.stamps, 'cycles', c.cycles_completed,
    'discount', public._loyalty_disc(c.id, c.stamps),
    'target', public._loyalty_target(c.id),
    'tiers', public._loyalty_tiers(c.id))
$$;

revoke all on function public._loyalty_tiers(uuid), public._loyalty_target(uuid),
  public._loyalty_disc(uuid, int), public._loyalty_card_json(public.loyalty_cards)
  from public, anon, authenticated;

-- 3) إزالة الدوال القديمة (اتغيّرت مدخلاتها)
drop function if exists public.loyalty_scan(text, text, text);
drop function if exists public.loyalty_list_cards(text, text);
drop function if exists public.loyalty_get_settings(text);
drop function if exists public.loyalty_save_settings(text, int, int, jsonb, text);
drop function if exists public._loyalty_disc(int);

-- 4) المسح: بدون حد للمسحات، ومعاه سعر الشراء، ولو وصل لشريحة فيها هدية بترجع في الرد
create or replace function public.loyalty_scan(p_token text, p_cashier text default null, p_amount numeric default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare c public.loyalty_cards; disc_now int; tgt int; gift_txt text;
begin
  select * into c from public.loyalty_cards where token = trim(p_token) for update;
  if not found then return jsonb_build_object('ok', false, 'error', 'not_found'); end if;

  tgt      := public._loyalty_target(c.id);
  disc_now := public._loyalty_disc(c.id, c.stamps);          -- الخصم المستحق على هذا الطلب
  if c.stamps >= tgt then                                     -- الكارت اكتمل → دورة جديدة
    c.stamps := 0; c.cycles_completed := c.cycles_completed + 1;
  end if;
  c.stamps := c.stamps + 1;

  update public.loyalty_cards set stamps = c.stamps, cycles_completed = c.cycles_completed where id = c.id;
  insert into public.loyalty_stamps (card_id, cycle_no, stamp_no, discount_applied, cashier, amount)
  values (c.id, c.cycles_completed + 1, c.stamps, disc_now, left(p_cashier, 40),
          case when p_amount is not null and p_amount >= 0 then p_amount end);

  select t->>'gift' into gift_txt
  from jsonb_array_elements(public._loyalty_tiers(c.id)) t
  where (t->>'stamp_no')::int = c.stamps and coalesce(t->>'gift', '') <> '';

  return jsonb_build_object('ok', true, 'apply_discount', disc_now, 'gift', gift_txt,
                            'amount', p_amount, 'card', public._loyalty_card_json(c));
end $$;

-- 5) قائمة الزبائن (مع إجمالي مشترياتهم وعدد شرائحهم الخاصة)
create or replace function public.loyalty_list_cards(p_search text default null)
returns jsonb language sql stable security definer set search_path = public as $$
  select jsonb_build_object('ok', true, 'cards', coalesce(jsonb_agg(x), '[]'::jsonb))
  from (
    select jsonb_build_object(
      'name', c.name, 'phone', c.phone, 'token', c.token, 'stamps', c.stamps,
      'cycles', c.cycles_completed, 'created_at', c.created_at,
      'spent', coalesce((select sum(s.amount) from public.loyalty_stamps s where s.card_id = c.id), 0),
      'custom_tiers', (select count(*) from public.loyalty_card_tiers t where t.card_id = c.id)) as x
    from public.loyalty_cards c
    where p_search is null or c.name ilike '%' || p_search || '%' or c.phone like '%' || p_search || '%'
    order by c.created_at desc limit 200
  ) q
$$;

-- 6) الإعدادات العامة
create or replace function public.loyalty_get_settings()
returns jsonb language sql stable security definer set search_path = public as $$
  select jsonb_build_object('ok', true,
    'target', (select target_stamps from public.loyalty_settings where id = 1),
    'tiers', coalesce((select jsonb_agg(jsonb_build_object('stamp_no', stamp_no, 'discount', discount_percent, 'gift', gift)
                       order by stamp_no) from public.loyalty_tiers), '[]'::jsonb))
$$;

create or replace function public.loyalty_save_settings(p_target int, p_tiers jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
begin
  if p_target < 1 then return jsonb_build_object('ok', false, 'error', 'invalid'); end if;
  update public.loyalty_settings set target_stamps = p_target, updated_at = now() where id = 1;
  delete from public.loyalty_tiers where true;
  insert into public.loyalty_tiers (stamp_no, discount_percent, gift)
    select distinct on ((t->>'stamp_no')::int)
           (t->>'stamp_no')::int, coalesce((t->>'discount')::int, 0), nullif(trim(coalesce(t->>'gift', '')), '')
    from jsonb_array_elements(p_tiers) t
    where (t->>'stamp_no')::int between 1 and p_target;
  return jsonb_build_object('ok', true);
end $$;

-- 7) شرائح زبون محدد
create or replace function public.loyalty_card_tiers_get(p_token text)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare cid uuid;
begin
  select id into cid from public.loyalty_cards where token = trim(p_token);
  if cid is null then return jsonb_build_object('ok', false, 'error', 'not_found'); end if;
  return jsonb_build_object('ok', true, 'tiers', coalesce((
    select jsonb_agg(jsonb_build_object('stamp_no', stamp_no, 'discount', discount_percent, 'gift', gift) order by stamp_no)
    from public.loyalty_card_tiers where card_id = cid), '[]'::jsonb));
end $$;

create or replace function public.loyalty_card_tiers_save(p_token text, p_tiers jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare cid uuid;
begin
  select id into cid from public.loyalty_cards where token = trim(p_token);
  if cid is null then return jsonb_build_object('ok', false, 'error', 'not_found'); end if;
  delete from public.loyalty_card_tiers where card_id = cid;
  insert into public.loyalty_card_tiers (card_id, stamp_no, discount_percent, gift)
    select distinct on ((t->>'stamp_no')::int)
           cid, (t->>'stamp_no')::int, coalesce((t->>'discount')::int, 0), nullif(trim(coalesce(t->>'gift', '')), '')
    from jsonb_array_elements(p_tiers) t
    where (t->>'stamp_no')::int > 0;
  return jsonb_build_object('ok', true);
end $$;

grant execute on function
  public.loyalty_scan(text, text, numeric), public.loyalty_list_cards(text),
  public.loyalty_get_settings(), public.loyalty_save_settings(int, jsonb),
  public.loyalty_card_tiers_get(text), public.loyalty_card_tiers_save(text, jsonb)
to anon, authenticated;

notify pgrst, 'reload schema';
