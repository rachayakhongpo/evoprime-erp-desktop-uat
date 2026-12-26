/**
 * ตัวเชื่อมต่อ Supabase (ใช้ร่วมทุกโมดูล)
 * ทำอะไร: สร้าง client ครั้งเดียวจากค่า VITE_SUPABASE_URL / VITE_SUPABASE_PUBLISHABLE_KEY
 * กติกาสำคัญ:
 *  - ใช้ได้เฉพาะ publishable key (เปิดเผยได้) — สิทธิ์จริงบังคับด้วย RLS ที่ฐานข้อมูล
 *  - ค่า VITE_* ถูกฝังตอน build: เปลี่ยนค่าใน Cloudflare แล้วต้อง build ใหม่จึงมีผล
 */
import { createClient } from '@supabase/supabase-js';
import { createAuthSessionStorage } from './auth-session-storage.js';

const sessionStorage = createAuthSessionStorage();
export const chooseSessionPersistence = sessionStorage.choosePersistence;

const SUPABASE_URL = import.meta.env.VITE_SUPABASE_URL;
const SUPABASE_PUBLISHABLE_KEY = import.meta.env.VITE_SUPABASE_PUBLISHABLE_KEY;

const SANDBOX_REF = import.meta.env.VITE_UAT_SUPABASE_PROJECT_REF;
const ORIGINAL_PROJECT_REF = 'bpzosysetgbwpuxaepts';

let supabaseClient = null;

export function isSupabaseConfigured() {
  return (
    /^[a-z0-9]{20}$/.test(SANDBOX_REF ?? '') &&
    SANDBOX_REF !== ORIGINAL_PROJECT_REF &&
    SUPABASE_URL === `https://${SANDBOX_REF}.supabase.co` &&
    /^sb_publishable_[A-Za-z0-9_-]+$/.test(SUPABASE_PUBLISHABLE_KEY ?? '')
  );
}

/** คืน client ตัวเดียวกันทุกครั้ง · ถ้ายังไม่ตั้งค่าจะแจ้ง error ภาษาไทย */
export function getSupabaseClient() {
  if (!isSupabaseConfigured()) {
    throw new Error('ตั้งค่า Supabase Sandbox ให้ครบและให้ Project Reference ตรงกับ URL');
  }
  if (!supabaseClient) {
    supabaseClient = createClient(SUPABASE_URL, SUPABASE_PUBLISHABLE_KEY, {
      auth: {
        // PKCE: ลิงก์ในอีเมล (ลืมรหัสผ่าน) ส่ง ?code= กลับมาทาง query ไม่ชนกับ hash router
        flowType: 'pkce',
        persistSession: true,
        storage: sessionStorage.storage,
        autoRefreshToken: true,
        // Recovery/Invite links are verified explicitly before choosing a reset route.
        detectSessionInUrl: !/[?&]flow=(recovery|invite)(?:&|$)/.test(
          globalThis.location?.search ?? ''
        ),
      },
    });
  }
  return supabaseClient;
}
