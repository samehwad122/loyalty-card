import { createClient } from '@supabase/supabase-js';

// بيانات الاتصال بـ Supabase مكتوبة هنا مباشرة، فالمشروع يشتغل من غير ملف .env.
// المفتاح ده هو الـ anon العام (بيظهر في أي موقع بيتصل بـ Supabase). ما تحطش هنا مفتاح service_role أبداً.
const SUPABASE_URL = 'https://ixiorzfoejbpafjlyysu.supabase.co';
const SUPABASE_ANON_KEY = 'eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6Iml4aW9yemZvZWpicGFmamx5eXN1Iiwicm9sZSI6ImFub24iLCJpYXQiOjE3NjIyMzkyNjksImV4cCI6MjA3NzgxNTI2OX0.caXxhpFkx_ZAGc8_i9L4XBxUaYjMhgN0kibsqiAtWBc';

export const supabase = createClient(SUPABASE_URL, SUPABASE_ANON_KEY, {
  auth: { persistSession: false, autoRefreshToken: false, detectSessionInUrl: false },
});
