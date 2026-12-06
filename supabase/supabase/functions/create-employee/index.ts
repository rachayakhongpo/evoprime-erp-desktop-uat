export const EMPLOYEE_POSITIONS = [
  'executive',
  'developer',
  'sales',
  'factory_manager',
  'planner',
  'purchasing',
  'warehouse',
  'qc',
  'production',
  'packing',
  'assistant',
  'rd',
  'finance',
  'chief_accountant',
];

const cors = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
  'Access-Control-Allow-Methods': 'POST, OPTIONS',
};

function json(status: number, body: Record<string, unknown>) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...cors, 'Content-Type': 'application/json', 'Cache-Control': 'no-store' },
  });
}

export async function handleCreateEmployee(request: Request, admin: any) {
  if (request.method === 'OPTIONS') return new Response(null, { status: 204, headers: cors });
  if (request.method !== 'POST') return json(405, { error: 'ใช้ได้เฉพาะ POST' });

  const token = request.headers.get('authorization')?.match(/^Bearer\s+(\S+)$/i)?.[1];
  if (!token) return json(401, { error: 'กรุณาเข้าสู่ระบบ' });
  const { data: identity, error: authError } = await admin.auth.getUser(token);
  if (authError || !identity?.user) return json(401, { error: 'กรุณาเข้าสู่ระบบใหม่' });

  const { data: actor, error: profileError } = await admin
    .from('profiles')
    .select('position_code, is_active, must_change_password')
    .eq('id', identity.user.id)
    .maybeSingle();
  if (profileError) return json(503, { error: 'ตรวจสอบการตั้งค่าฐานข้อมูล Sandbox' });
  if (!actor?.is_active || actor.must_change_password || actor.position_code !== 'developer')
    return json(403, { error: 'เฉพาะผู้พัฒนาระบบจึงจะสร้างบัญชีได้' });

  const body = await request.json().catch(() => null);
  const name = typeof body?.full_name === 'string' ? body.full_name.trim() : '';
  const email = typeof body?.email === 'string' ? body.email.trim().toLowerCase() : '';
  const password = typeof body?.password === 'string' ? body.password : '';
  const position = body?.position_code;
  if (
    !name ||
    name.length > 150 ||
    !/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email) ||
    password.length < 12 ||
    new TextEncoder().encode(password).length > 72 ||
    !EMPLOYEE_POSITIONS.includes(position)
  )
    return json(400, {
      error: 'กรุณาตรวจชื่อ อีเมล ตำแหน่ง และรหัสชั่วคราว (อย่างน้อย 12 ตัวอักษร ไม่เกิน 72 ไบต์)',
    });

  const { data, error } = await admin.auth.admin.createUser({
    email,
    password,
    email_confirm: true,
    user_metadata: { full_name: name },
    app_metadata: { erp_initial_position: position, erp_created_by: identity.user.id },
  });
  if (error || !data?.user) {
    if (['email_exists', 'user_already_exists'].includes(error?.code))
      return json(409, { error: 'อีเมลนี้มีบัญชีอยู่แล้ว' });
    if (error?.code === 'weak_password')
      return json(400, { error: 'รหัสชั่วคราวไม่ตรงตามเงื่อนไขของ Supabase' });
    return json(500, {
      error: 'สร้างบัญชีไม่สำเร็จ ตรวจ Migration และการตั้งค่า Supabase Sandbox',
    });
  }
  return json(201, { user_id: data.user.id, email: data.user.email });
}

declare const Deno: any;
if (typeof Deno !== 'undefined') {
  const { createClient } = await import('npm:@supabase/supabase-js@2');
  const admin = createClient(
    Deno.env.get('SUPABASE_URL'),
    Deno.env.get('SUPABASE_SERVICE_ROLE_KEY'),
    {
      auth: { autoRefreshToken: false, persistSession: false },
    }
  );
  Deno.serve((request: Request) => handleCreateEmployee(request, admin));
}
