/**
 * Edge Function: invite-employee — ผู้บริหารเพิ่มพนักงานใหม่ แล้วระบบส่งอีเมลให้ตั้งรหัสผ่านเอง
 * ทำอะไร:
 *  1) ตรวจว่าผู้เรียกเป็น "ผู้บริหาร" ที่ใช้งานได้ (จาก token ของคนที่ login อยู่)
 *  2) ตรวจข้อมูล (ชื่อ อีเมล ตำแหน่ง)
 *  3) เชิญทางอีเมล (Supabase Auth inviteUserByEmail) — พนักงานกดลิงก์แล้วตั้งรหัสผ่านเอง
 *  4) ตั้งชื่อ/ตำแหน่งใน profiles และบันทึก audit_log ว่าใครเชิญ เมื่อไร
 * กติกาสำคัญ:
 *  - ใช้ service role key ในฟังก์ชันนี้เท่านั้น (Supabase ใส่ให้อัตโนมัติเป็น SUPABASE_SERVICE_ROLE_KEY)
 *    ห้ามมี key นี้ในหน้าเว็บเด็ดขาด
 *  - ไฟล์เดียว ไม่ import ไฟล์อื่น → วางในหน้า Edge Functions ของ Supabase Dashboard ได้ตรง ๆ (ไม่ต้องใช้ CLI)
 *  - ส่วนตรรกะ (handleInviteRequest) แยกจากส่วนต่อ Supabase เพื่อเทสต์ได้ (tests/unit/invite-employee.test.js)
 * วิธี deploy: docs/DEPLOY-EDGE-FUNCTIONS.md
 */

export const POSITION_CODES = [
  'executive',
  'factory_manager',
  'sales',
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
  'developer',
];

const EMAIL_PATTERN = /^[^\s@]+@[^\s@]+\.[^\s@]+$/;

export const CORS_HEADERS = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
  'Access-Control-Allow-Methods': 'POST, OPTIONS',
};

function jsonResponse(status: number, body: Record<string, unknown>) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...CORS_HEADERS, 'Content-Type': 'application/json' },
  });
}

/** ตรวจข้อมูลที่ส่งมา · ตัวอย่างที่ถูก: { full_name: 'สมหญิง ใจดี', email: 'a@b.co', position_code: 'qc' } */
export function validateInvite(body: Record<string, unknown> | null) {
  const fullName = typeof body?.full_name === 'string' ? body.full_name.trim() : '';
  const nickname = typeof body?.nickname === 'string' ? body.nickname.trim() : '';
  const email = typeof body?.email === 'string' ? body.email.trim().toLowerCase() : '';
  const positionCode = typeof body?.position_code === 'string' ? body.position_code : '';
  if (!fullName) return { error: 'กรอกชื่อ-นามสกุล' };
  if (!EMAIL_PATTERN.test(email)) return { error: 'อีเมลไม่ถูกต้อง' };
  if (!POSITION_CODES.includes(positionCode)) return { error: 'เลือกตำแหน่ง' };
  return { value: { fullName, nickname: nickname || null, email, positionCode } };
}

/**
 * ตรรกะหลัก (ไม่ผูกกับ Deno) — admin = Supabase client ที่ใช้ service role key
 * @param {Request} request
 * @param {{ admin: any }} dependencies
 */
export async function handleInviteRequest(request: Request, { admin }: { admin: any }) {
  if (request.method === 'OPTIONS')
    return new Response(null, { status: 204, headers: CORS_HEADERS });
  if (request.method !== 'POST') return jsonResponse(405, { error: 'ใช้ได้เฉพาะ POST' });

  // 1) ผู้เรียกต้องเป็นผู้บริหารที่ใช้งานได้
  const token = (request.headers.get('Authorization') ?? '').replace(/^Bearer\s+/i, '');
  if (!token) return jsonResponse(401, { error: 'กรุณาเข้าสู่ระบบ' });
  const { data: callerData, error: callerError } = await admin.auth.getUser(token);
  const caller = callerData?.user;
  if (callerError || !caller) return jsonResponse(401, { error: 'กรุณาเข้าสู่ระบบใหม่' });
  const { data: callerProfile } = await admin
    .from('profiles')
    .select('position_code, is_active')
    .eq('id', caller.id)
    .maybeSingle();
  // ผู้พัฒนาระบบ (ชุด 28) = อ่านอย่างเดียว แม้สลับดูในฐานะผู้บริหาร (ตรวจตำแหน่งจริง position_code)
  if (callerProfile?.position_code === 'developer') {
    return jsonResponse(403, { error: 'บัญชีผู้พัฒนาระบบดูได้อย่างเดียว' });
  }
  if (!callerProfile?.is_active || callerProfile.position_code !== 'executive') {
    return jsonResponse(403, { error: 'เพิ่มพนักงานได้เฉพาะผู้บริหาร' });
  }

  // 2) ตรวจข้อมูล
  let body: Record<string, unknown> | null = null;
  try {
    body = await request.json();
  } catch {
    body = null;
  }
  const { value, error: validationError } = validateInvite(body);
  if (!value) return jsonResponse(400, { error: validationError });

  // 3) เชิญทางอีเมล — ลิงก์ในอีเมลกลับมาที่เว็บ (ตั้งแม่แบบอีเมลตาม docs/DEPLOY-EDGE-FUNCTIONS.md)
  const origin = request.headers.get('Origin') ?? '';
  const { data: invited, error: inviteError } = await admin.auth.admin.inviteUserByEmail(
    value.email,
    {
      data: { full_name: value.fullName, invited_by: caller.id },
      redirectTo: origin ? `${origin}/?flow=invite` : undefined,
    }
  );
  if (inviteError || !invited?.user) {
    const alreadyExists = /already|registered|exists/i.test(inviteError?.message ?? '');
    return jsonResponse(alreadyExists ? 409 : 500, {
      error: alreadyExists ? 'อีเมลนี้มีบัญชีอยู่แล้ว' : 'ส่งอีเมลเชิญไม่สำเร็จ กรุณาลองใหม่',
    });
  }

  // 4) ตั้งชื่อ/ตำแหน่ง (profile ถูกสร้างอัตโนมัติจาก trigger ตอนสร้าง login) + บันทึกว่าใครเชิญ
  const newUserId = invited.user.id;
  const profileValues = {
    full_name: value.fullName,
    nickname: value.nickname,
    position_code: value.positionCode,
    is_active: true,
  };
  const { error: profileError } = await admin
    .from('profiles')
    .update(profileValues)
    .eq('id', newUserId);
  await admin.from('audit_log').insert({
    table_name: 'profiles',
    record_id: newUserId,
    action: 'insert',
    new_data: {
      ...profileValues,
      email: value.email,
      invited_by: caller.id,
      via: 'invite-employee',
    },
    changed_by: caller.id,
  });
  if (profileError) {
    return jsonResponse(200, {
      user_id: newUserId,
      warning: 'ส่งอีเมลเชิญแล้ว แต่ตั้งตำแหน่งไม่สำเร็จ — กำหนดตำแหน่งในหน้า "ผู้ใช้และตำแหน่ง"',
    });
  }
  return jsonResponse(200, { user_id: newUserId, email: value.email });
}

// ---------- ส่วนที่ทำงานบน Supabase (Deno) เท่านั้น ----------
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
  Deno.serve((request: Request) => handleInviteRequest(request, { admin }));
}
