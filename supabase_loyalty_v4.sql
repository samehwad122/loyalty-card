-- =====================================================================
--  تحديث v4: أي شريحة تضيفها بتزوّد خانة جديدة في الكارت تلقائياً
--  (عدد الخانات = الأكبر بين العدد المكتوب وأكبر رقم ختم في الشرائح)
--  شغّله مرة واحدة في Supabase > SQL Editor > Run (بعد v1 و v2 و v3)
-- =====================================================================

create or replace function public.loyalty_card_save(p_token text, p_target int, p_tiers jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare cid uuid; tgt int;
begin
  select id into cid from public.loyalty_cards where token = trim(p_token);
  if cid is null then return jsonb_build_object('ok', false, 'error', 'not_found'); end if;
  if p_target is null or p_target < 1 then return jsonb_build_object('ok', false, 'error', 'invalid'); end if;

  tgt := greatest(p_target, coalesce((select max((t->>'stamp_no')::int) from jsonb_array_elements(p_tiers) t), 0));
  update public.loyalty_cards set target_stamps = tgt where id = cid;

  delete from public.loyalty_card_tiers where card_id = cid;
  insert into public.loyalty_card_tiers (card_id, stamp_no, discount_percent, gift)
    select distinct on ((t->>'stamp_no')::int)
           cid, (t->>'stamp_no')::int, coalesce((t->>'discount')::int, 0), nullif(trim(coalesce(t->>'gift', '')), '')
    from jsonb_array_elements(p_tiers) t
    where (t->>'stamp_no')::int >= 1;
  return jsonb_build_object('ok', true, 'target', tgt);
end $$;

create or replace function public.loyalty_save_settings(p_target int, p_tiers jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare tgt int;
begin
  if p_target < 1 then return jsonb_build_object('ok', false, 'error', 'invalid'); end if;
  tgt := greatest(p_target, coalesce((select max((t->>'stamp_no')::int) from jsonb_array_elements(p_tiers) t), 0));
  update public.loyalty_settings set target_stamps = tgt, updated_at = now() where id = 1;
  delete from public.loyalty_tiers where true;
  insert into public.loyalty_tiers (stamp_no, discount_percent, gift)
    select distinct on ((t->>'stamp_no')::int)
           (t->>'stamp_no')::int, coalesce((t->>'discount')::int, 0), nullif(trim(coalesce(t->>'gift', '')), '')
    from jsonb_array_elements(p_tiers) t
    where (t->>'stamp_no')::int >= 1;
  return jsonb_build_object('ok', true, 'target', tgt);
end $$;

-- إصلاح الكروت الحالية: لو عندها شرائح أكبر من عدد خاناتها، الخانات تزيد
update public.loyalty_cards c
   set target_stamps = greatest(coalesce(c.target_stamps, 0),
         coalesce((select max(t.stamp_no) from public.loyalty_card_tiers t where t.card_id = c.id), 0))
 where exists (select 1 from public.loyalty_card_tiers t
               where t.card_id = c.id and t.stamp_no > coalesce(c.target_stamps, 0));

grant execute on function
  public.loyalty_card_save(text, int, jsonb), public.loyalty_save_settings(int, jsonb)
to anon, authenticated;

notify pgrst, 'reload schema';
