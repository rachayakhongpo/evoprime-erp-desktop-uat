import { createClient } from 'npm:@supabase/supabase-js@2';

const appOrigin = Deno.env.get('ERP_UAT_ORIGIN');
const url = Deno.env.get('SUPABASE_URL');
const jsonKeys = Deno.env.get('SUPABASE_SECRET_KEYS');
const serviceKey =
  (jsonKeys ? JSON.parse(jsonKeys).default : null) || Deno.env.get('SUPABASE_SERVICE_ROLE_KEY');

Deno.serve(async (request: Request) => {
  const origin = request.headers.get('Origin');
  const headers = {
    'Access-Control-Allow-Origin': appOrigin ?? '',
    'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type, x-region',
    'Access-Control-Allow-Methods': 'POST, OPTIONS',
    'Cache-Control': 'no-store',
    'Content-Type': 'application/json',
    Vary: 'Origin',
  };
  const json = (body: object, status = 200) =>
    new Response(JSON.stringify(body), { headers, status });
  if (!appOrigin || origin !== appOrigin) return json({ error: 'ไม่อนุญาตต้นทางนี้' }, 403);
  if (request.method === 'OPTIONS') return new Response(null, { status: 204, headers });
  if (request.method !== 'POST') return json({ error: 'รองรับเฉพาะ POST' }, 405);
  if (!url || !serviceKey) return json({ error: 'ยังไม่ได้ตั้งค่าบริการตรวจสอบอีเมล' }, 503);

  try {
    const body = await request.json();
    const { email } = body ?? {};
    if (
      typeof email !== 'string' ||
      email.length > 254 ||
      !/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email)
    ) {
      return json({ error: 'กรุณากรอกอีเมลให้ถูกต้อง' }, 400);
    }
    const admin = createClient(url, serviceKey, { auth: { persistSession: false } });
    const { data, error } = await admin.rpc('recovery_account_exists', { candidate_email: email });
    if (error || typeof data !== 'boolean')
      return json({ error: 'ตรวจสอบอีเมลไม่ได้ กรุณาตรวจการตั้งค่า Sandbox' }, 503);
    return json({ exists: data });
  } catch {
    return json({ error: 'ตรวจสอบอีเมลไม่สำเร็จ กรุณาลองใหม่' }, 503);
  }
});
