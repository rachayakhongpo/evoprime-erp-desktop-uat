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
  'customer_service',
  'technician',
  'driver',
  'graphic_design',
];

const cors = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type, x-region',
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
  if (profileError) {
    console.error('create-employee profile lookup failed', { code: profileError.code });
    return json(503, {
      error: 'อ่านสิทธิ์พนักงานไม่ได้ กรุณาตรวจ Migration ชุด 31 ใน Supabase Sandbox',
    });
  }
  if (!actor?.is_active || actor.must_change_password || actor.position_code !== 'developer')
    return json(403, { error: 'เฉพาะผู้พัฒนาระบบจึงจะสร้างบัญชีได้' });

  const body = await request.json().catch(() => null);
  if (body?.onboarding_version !== 3)
    return json(409, { error: 'กรุณาเปิดเว็บเวอร์ชันล่าสุดก่อนสร้างบัญชี' });
  const { data: ready, error: readinessError } = await admin.rpc('employee_onboarding_v3_ready');
  if (readinessError || ready !== true)
    return json(503, { error: 'กรุณารัน SQL ชุด 46 ใน Supabase Sandbox ก่อนสร้างบัญชี' });
  if (body.action === 'check') return json(200, { onboarding_version: 3 });

  const recover = body.action === 'recover';
  const name = typeof body?.full_name === 'string' ? body.full_name.trim() : '';
  const email = typeof body?.email === 'string' ? body.email.trim().toLowerCase() : '';
  const password = typeof body?.password === 'string' ? body.password : '';
  const position = body?.position_code;
  const nickname = typeof body?.nickname === 'string' ? body.nickname.trim() : '';
  const phone = typeof body?.phone === 'string' ? body.phone.trim() : '';
  if (phone.length > 40) return json(400, { error: 'เบอร์โทรต้องไม่เกิน 40 ตัวอักษร' });
  if (nickname.length > 80) return json(400, { error: 'ชื่อเล่นต้องไม่เกิน 80 ตัวอักษร' });
  if (
    !name ||
    name.length > 150 ||
    !/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email) ||
    (!recover && (password.length < 12 || new TextEncoder().encode(password).length > 72)) ||
    !EMPLOYEE_POSITIONS.includes(position)
  )
    return json(400, {
      error: 'กรุณาตรวจชื่อ อีเมล ตำแหน่ง และรหัสชั่วคราว (อย่างน้อย 12 ตัวอักษร ไม่เกิน 72 ไบต์)',
    });

  const completePendingProfile = () =>
    admin.rpc('recover_pending_employee_profile', {
      actor_id: identity.user.id,
      employee_email: email,
      employee_name: name,
      employee_nickname: nickname || null,
      employee_phone: phone || null,
      employee_position: position,
    });

  if (recover) {
    const { data: userId, error } = await completePendingProfile();
    if (error) {
      return json(409, {
        error:
          error.code === '22023'
            ? 'กู้โปรไฟล์ไม่ได้ บัญชีต้องยืนยันอีเมลแล้ว ยังไม่เคยเข้าระบบ ไม่มีตำแหน่ง และใช้ตำแหน่งพนักงานทั่วไป'
            : 'บันทึกโปรไฟล์ไม่สำเร็จ กรุณาตรวจ Logs ของ create-employee',
      });
    }
    return json(200, { onboarding_version: 3, recovered: true, user_id: userId, email });
  }

  const { data, error } = await admin.auth.admin.createUser({
    email,
    password,
    email_confirm: true,
    user_metadata: { full_name: name, nickname: nickname || null, erp_phone: phone || null },
    app_metadata: {
      erp_initial_position: position,
      erp_created_by: identity.user.id,
      erp_onboarding_version: 3,
    },
  });
  if (error || !data?.user) {
    if (['email_exists', 'user_already_exists', 'identity_already_exists'].includes(error?.code))
      return json(409, { error: 'อีเมลนี้มีบัญชีอยู่แล้ว' });
    if (error?.code === 'weak_password')
      return json(400, { error: 'รหัสชั่วคราวไม่ตรงตามเงื่อนไขของ Supabase' });
    console.error('create-employee Auth creation failed', {
      code: error?.code,
      status: error?.status,
    });
    return json(500, {
      error:
        'Supabase Auth สร้างบัญชีไม่สำเร็จ กรุณาตรวจ Auth Logs และ Migration ชุด 31 / 34 ใน Sandbox',
    });
  }
  const { data: newProfile, error: newProfileError } = await admin
    .from('profiles')
    .select('full_name, position_code, must_change_password, nickname, phone')
    .eq('id', data.user.id)
    .maybeSingle();
  const verified =
    !newProfileError &&
    newProfile?.full_name === name &&
    (newProfile.phone ?? null) === (phone || null) &&
    newProfile.position_code === position &&
    newProfile.must_change_password === true &&
    (newProfile.nickname ?? null) === (nickname || null);

  const completed = verified ? null : await completePendingProfile();
  if (!verified && (completed?.error || completed?.data !== data.user.id)) {
    console.error('create-employee onboarding verification failed', {
      code: newProfileError?.code,
      completionCode: completed?.error?.code,
    });
    return json(500, {
      error:
        'สร้างบัญชีใน Auth แล้ว แต่ยังยืนยันตำแหน่งและการตั้งรหัสครั้งแรกไม่ได้ กรุณาตรวจ Auth และ profiles ของอีเมลนี้ใน Sandbox ก่อนลองสร้างอีกครั้ง',
    });
  }
  return json(201, {
    onboarding_version: 3,
    user_id: data.user.id,
    email: data.user.email,
    position_code: position,
    must_change_password: true,
  });
}

declare const Deno: any;
if (typeof Deno !== 'undefined') {
  const { createClient } = await import('npm:@supabase/supabase-js@2');
  const url = Deno.env.get('SUPABASE_URL');
  const secretKeys = Deno.env.get('SUPABASE_SECRET_KEYS');
  const secretKey = secretKeys ? JSON.parse(secretKeys).default : null;
  const key = secretKey || Deno.env.get('SUPABASE_SERVICE_ROLE_KEY');
  const admin =
    url && key
      ? createClient(url, key, { auth: { autoRefreshToken: false, persistSession: false } })
      : null;

  Deno.serve(async (request: Request) => {
    if (request.method === 'OPTIONS') return new Response(null, { status: 204, headers: cors });
    if (!admin) return json(503, { error: 'Edge Function ไม่มีค่าการเชื่อมต่อ Supabase Sandbox' });
    try {
      return await handleCreateEmployee(request, admin);
    } catch {
      console.error('create-employee request failed unexpectedly');
      return json(500, {
        error: 'บริการสร้างบัญชีทำงานผิดพลาด กรุณาตรวจ Logs ของ create-employee',
      });
    }
  });
}
