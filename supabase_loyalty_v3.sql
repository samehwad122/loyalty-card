-- =====================================================================
--  تحديث v3: كل زبون عنده نسخته الكاملة من الشرائح (يزوّد وينقص ويعدّل براحته)
--  وعدد خانات خاص بيه. الشرائح العامة بقت "افتراضية" بتتنسخ للزبون الجديد بس.
--  شغّله مرة واحدة في Supabase > SQL Editor > Run (بعد v1 و v2)
-- =====================================================================

-- 1) عدد خانات خاص بكل زبون
alter table public.loyalty_cards add column if not exists target_stamps int;
update public.loyalty_cards c
   set target_stamps = greatest(
         (select s.target_stamps from public.loyalty_settings s where s.id = 1),
         coalesce((select max(t.stamp_no) from public.loyalty_card_tiers t where t.card_id = c.id), 0))
 where c.target_stamps is null;

-- 2) نسخ الشرائح الافتراضية لكل زبون موجود (اللي عدّلته له قبل كده بيفضل زي ما هو)
insert into public.loyalty_card_tiers (card_id, stamp_no, discount_percent, gift)
select c.id, t.stamp_no, t.discount_percent, t.gift
from public.loyalty_cards c cross join public.loyalty_tiers t
on conflict (card_id, stamp_no) do nothing;

-- 3) الشرائح وعدد الخانات = بتوع الزبون نفسه بس
create or replace function public._loyalty_target(p_card uuid)
returns int language sql stable set search_path = public as $$
  select coalesce((select c.target_stamps from public.loyalty_cards c where c.id = p_card),
                  (select s.target_stamps from public.loyalty_settings s where s.id = 1))
$$;

create or replace function public._loyalty_tiers(p_card uuid)
returns jsonb language sql stable set search_path = public as $$
  select coalesce(jsonb_agg(jsonb_build_object('stamp_no', stamp_no, 'discount', discount_percent, 'gift', gift)
                            order by stamp_no), '[]'::jsonb)
  from public.loyalty_card_tiers
  where card_id = p_card and stamp_no <= public._loyalty_target(p_card)
$$;

-- 4) الزبون الجديد: ياخد نسخة من الشرائح الافتراضية وعدد الخانات الافتراضي
create or replace function public.loyalty_issue_card(p_name text, p_phone text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare k text := public._phone_key(p_phone); c public.loyalty_cards;
begin
  if k is null or length(trim(coalesce(p_name,''))) < 2 then
    return jsonb_build_object('ok', false, 'error', 'invalid');
  end if;
  select * into c from public.loyalty_cards where phone_key = k;
  if not found then
    insert into public.loyalty_cards (name, phone, phone_key, user_id, target_stamps)
    values (left(trim(p_name), 60), trim(p_phone), k, auth.uid(),
            (select s.target_stamps from public.loyalty_settings s where s.id = 1))
    returning * into c;
    insert into public.loyalty_card_tiers (card_id, stamp_no, discount_percent, gift)
      select c.id, t.stamp_no, t.discount_percent, t.gift from public.loyalty_tiers t;
  end if;
  return jsonb_build_object('ok', true, 'card', public._loyalty_card_json(c));
end $$;

-- 5) قراءة وحفظ خطة زبون محدد (عدد الخانات + الشرائح)
drop function if exists public.loyalty_card_tiers_get(text);
drop function if exists public.loyalty_card_tiers_save(text, jsonb);

create or replace function public.loyalty_card_get(p_token text)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare c public.loyalty_cards;
begin
  select * into c from public.loyalty_cards where token = trim(p_token);
  if not found then return jsonb_build_object('ok', false, 'error', 'not_found'); end if;
  return jsonb_build_object('ok', true, 'target', public._loyalty_target(c.id), 'tiers', public._loyalty_tiers(c.id));
end $$;

create or replace function public.loyalty_card_save(p_token text, p_target int, p_tiers jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare cid uuid;
begin
  select id into cid from public.loyalty_cards where token = trim(p_token);
  if cid is null then return jsonb_build_object('ok', false, 'error', 'not_found'); end if;
  if p_target is null or p_target < 1 then return jsonb_build_object('ok', false, 'error', 'invalid'); end if;
  update public.loyalty_cards set target_stamps = p_target where id = cid;
  delete from public.loyalty_card_tiers where card_id = cid;
  insert into public.loyalty_card_tiers (card_id, stamp_no, discount_percent, gift)
    select distinct on ((t->>'stamp_no')::int)
           cid, (t->>'stamp_no')::int, coalesce((t->>'discount')::int, 0), nullif(trim(coalesce(t->>'gift', '')), '')
    from jsonb_array_elements(p_tiers) t
    where (t->>'stamp_no')::int between 1 and p_target;
  return jsonb_build_object('ok', true);
end $$;

-- 6) قائمة الزبائن (بعدد خانات كل زبون)
create or replace function public.loyalty_list_cards(p_search text default null)
returns jsonb language sql stable security definer set search_path = public as $$
  select jsonb_build_object('ok', true, 'cards', coalesce(jsonb_agg(x), '[]'::jsonb))
  from (
    select jsonb_build_object(
      'name', c.name, 'phone', c.phone, 'token', c.token, 'stamps', c.stamps,
      'cycles', c.cycles_completed, 'created_at', c.created_at,
      'target', public._loyalty_target(c.id),
      'spent', coalesce((select sum(s.amount) from public.loyalty_stamps s where s.card_id = c.id), 0)) as x
    from public.loyalty_cards c
    where p_search is null or c.name ilike '%' || p_search || '%' or c.phone like '%' || p_search || '%'
    order by c.created_at desc limit 200
  ) q
$$;

grant execute on function
  public.loyalty_issue_card(text, text), public.loyalty_list_cards(text),
  public.loyalty_card_get(text), public.loyalty_card_save(text, int, jsonb)
to anon, authenticated;

notify pgrst, 'reload schema';
