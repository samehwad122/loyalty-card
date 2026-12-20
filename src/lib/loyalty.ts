import { supabase } from './supabase';

export interface Tier { stamp_no: number; discount: number; gift?: string | null }
export interface StampCard {
  token: string; name: string; stamps: number; cycles: number;
  discount: number; target: number; tiers: Tier[];
}
type Res = { ok: true; card: StampCard } | { ok: false; error: string };

export const TOKEN_KEY = 'pp_loyalty_token';

export async function issueCard(name: string, phone: string): Promise<Res> {
  const { data, error } = await supabase.rpc('loyalty_issue_card', { p_name: name, p_phone: phone });
  if (error) throw error;
  return data as Res;
}

export async function getCard(token: string): Promise<Res> {
  const { data, error } = await supabase.rpc('loyalty_get_card', { p_token: token });
  if (error) throw error;
  return data as Res;
}
