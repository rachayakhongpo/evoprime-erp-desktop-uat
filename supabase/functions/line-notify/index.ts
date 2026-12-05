/**
 * Edge Function: line-notify — ส่งแจ้งเตือนเข้ากลุ่ม LINE (เฟส 4 · Blueprint 5)
 * ทำอะไร (POST):
 *  - { action: 'dispatch' }      ส่งข้อความในคิว notifications ที่รอส่ง/ล้ม (ลองได้ 3 ครั้ง ภายใน 2 วัน)
 *                                เรียกโดย: หน้าเว็บหลังเกิดเหตุการณ์ (พนักงานที่ login) · cron ทุก 15 นาที (ลองใหม่)
 *  - { action: 'daily_summary' } สร้างสรุปงานค้างรายวันต่อกลุ่ม แล้วส่ง — cron 08:00 หรือผู้บริหารกด "ส่งสรุปตอนนี้"
 *  - { action: 'test', line_group_id }  ผู้บริหารทดสอบส่งเข้ากลุ่ม
 *  - { action: 'quota' }         ผู้บริหารดูโควตาข้อความ LINE ของเดือน (มิเตอร์ยอดใช้)
 *  - LINE webhook (มี header x-line-signature): บอทถูกเชิญเข้ากลุ่ม → บันทึก Group ID ให้ผู้บริหารเลือก
 * กติกาสำคัญ:
 *  - LINE_CHANNEL_ACCESS_TOKEN / LINE_CHANNEL_SECRET / CRON_SECRET / APP_URL อยู่ใน Supabase secrets เท่านั้น
 *    (ไม่อยู่ในโค้ด ไม่อยู่ในหน้าเว็บ) · SUPABASE_SERVICE_ROLE_KEY Supabase ใส่ให้อัตโนมัติ
 *  - ข้อความในคิวผ่านการปิดชื่อสารจริงที่ฐานข้อมูลแล้ว (enqueue_notification) · ที่นี่ไม่เติมข้อมูลลับใด ๆ
 *  - กันส่งซ้ำ 2 ชั้น: ฐานข้อมูล (dedupe_key) + X-Line-Retry-Key = id ของแถวการส่ง (LINE ไม่ส่งซ้ำเมื่อลองใหม่)
 *  - ไฟล์เดียว วางใน Supabase Dashboard ได้ตรง ๆ · ตรรกะแยกจากส่วนต่อ Supabase เพื่อเทสต์ (tests/unit/line-notify.test.js)
 * วิธีติดตั้ง: docs/DEPLOY-LINE-NOTIFY.md
 */

export const LINE_API = 'https://api.line.me/v2/bot';
export const MAX_ATTEMPTS = 3;
export const MAX_TEXT_LENGTH = 1000;

export const CORS_HEADERS = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers':
    'authorization, x-client-info, apikey, content-type, x-cron-secret',
  'Access-Control-Allow-Methods': 'POST, OPTIONS',
};

function jsonResponse(status: number, body: Record<string, unknown>) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...CORS_HEADERS, 'Content-Type': 'application/json' },
  });
}

/**
 * ข้อความ LINE: หัวข้อเหตุการณ์ · เลขเอกสาร + ข้อความสั้น · ลิงก์เปิดหน้านั้น
 * ตัวอย่าง: "🔔 QC ไม่ผ่าน → กักกัน\nM-0001-2611-001 · ถุงฉีก 2 ถุง\nhttps://erp.example.com/#/stock/lots/x"
 */
export function buildLineText(
  notification: { document_number?: string | null; message?: string | null; link?: string | null },
  description: string,
  appUrl: string
) {
  const detail = [notification.document_number, notification.message].filter(Boolean).join(' · ');
  const link =
    notification.link && appUrl ? `${appUrl.replace(/\/+$/, '')}/${notification.link}` : '';
  const text = [`🔔 ${description}`, detail, link].filter(Boolean).join('\n');
  return text.length > MAX_TEXT_LENGTH ? `${text.slice(0, MAX_TEXT_LENGTH - 1)}…` : text;
}

/** ตรวจลายเซ็น webhook จาก LINE (HMAC-SHA256 ของ body ด้วย channel secret → base64) */
export async function verifyLineSignature(body: string, signature: string, channelSecret: string) {
  if (!signature || !channelSecret) return false;
  const encoder = new TextEncoder();
  const key = await crypto.subtle.importKey(
    'raw',
    encoder.encode(channelSecret),
    { name: 'HMAC', hash: 'SHA-256' },
    false,
    ['sign']
  );
  const digest = new Uint8Array(await crypto.subtle.sign('HMAC', key, encoder.encode(body)));
  let binary = '';
  for (const byte of digest) binary += String.fromCharCode(byte);
  const expected = btoa(binary);
  // เทียบแบบเวลาคงที่
  if (expected.length !== signature.length) return false;
  let difference = 0;
  for (let index = 0; index < expected.length; index += 1)
    difference |= expected.charCodeAt(index) ^ signature.charCodeAt(index);
  return difference === 0;
}

/** กลุ่มจาก webhook: join / message ในกลุ่ม → [{ groupId, eventType }] (ไม่เก็บข้อความแชต) */
export function extractGroupEvents(payload: any) {
  return (payload?.events ?? [])
    .filter(
      (event: any) =>
        event?.source?.type === 'group' && /^C[0-9a-f]{32}$/.test(event.source.groupId ?? '')
    )
    .map((event: any) => ({ groupId: event.source.groupId, eventType: String(event.type ?? '') }));
}

type Repository = {
  getUser(token: string): Promise<{ id: string } | null>;
  getProfile(userId: string): Promise<{ position_code: string | null; is_active: boolean } | null>;
  loadPending(sinceIso: string): Promise<any[]>;
  loadRouting(): Promise<{ rules: any[]; groups: any[]; ruleGroups: any[] }>;
  loadDeliveries(notificationId: string): Promise<any[]>;
  createDelivery(notificationId: string, groupId: string): Promise<any>;
  updateDelivery(id: string, values: Record<string, unknown>): Promise<void>;
  updateNotification(id: string, values: Record<string, unknown>): Promise<void>;
  enqueueDailySummary(): Promise<number>;
  findGroup(id: string): Promise<any | null>;
  upsertCandidate(row: Record<string, unknown>): Promise<void>;
};
type Environment = Record<string, string | undefined>;

/** ส่งข้อความ 1 กลุ่ม · คืน { ok, status, error } · 409 = LINE รับ retry key นี้ไปแล้ว (นับว่าส่งแล้ว) */
export async function pushLineMessage(
  fetchImpl: typeof fetch,
  token: string,
  groupRef: string,
  text: string,
  retryKey: string
) {
  try {
    const response = await fetchImpl(`${LINE_API}/message/push`, {
      method: 'POST',
      headers: {
        Authorization: `Bearer ${token}`,
        'Content-Type': 'application/json',
        'X-Line-Retry-Key': retryKey,
      },
      body: JSON.stringify({ to: groupRef, messages: [{ type: 'text', text }] }),
    });
    if (response.ok || response.status === 409)
      return { ok: true, status: response.status, error: null };
    let detail = '';
    try {
      detail = (await response.text()).slice(0, 300);
    } catch {
      detail = '';
    }
    return { ok: false, status: response.status, error: detail || `HTTP ${response.status}` };
  } catch (error) {
    return {
      ok: false,
      status: null,
      error: String((error as Error)?.message ?? error).slice(0, 300),
    };
  }
}

/** ส่งทุกข้อความในคิว → { sent, failed, skipped } */
export async function dispatchPending(
  repository: Repository,
  fetchImpl: typeof fetch,
  environment: Environment,
  now = new Date()
) {
  const token = environment.LINE_CHANNEL_ACCESS_TOKEN;
  if (!token) throw new Error('ยังไม่ได้ตั้ง LINE_CHANNEL_ACCESS_TOKEN ใน Supabase secrets');
  const since = new Date(now.getTime() - 2 * 24 * 3600 * 1000).toISOString();
  const pending = await repository.loadPending(since);
  const result = { sent: 0, failed: 0, skipped: 0 };
  if (!pending.length) return result;
  const { rules, groups, ruleGroups } = await repository.loadRouting();
  const description = (eventType: string) =>
    eventType === 'daily_summary'
      ? 'สรุปงานค้างวันนี้'
      : (rules.find((rule) => rule.event_type === eventType)?.description ?? eventType);
  for (const notification of pending) {
    const targetIds = notification.target_group_id
      ? [notification.target_group_id]
      : ruleGroups
          .filter((row) => row.event_type === notification.event_type)
          .map((row) => row.line_group_id);
    const targets = groups.filter(
      (group) => targetIds.includes(group.id) && group.is_active && group.line_group_ref
    );
    if (!targets.length) {
      await repository.updateNotification(notification.id, {
        status: 'skipped',
        last_error: 'ยังไม่ได้ตั้ง Group ID ของกลุ่มปลายทาง (ตั้งค่า → การแจ้งเตือน)',
      });
      result.skipped += 1;
      continue;
    }
    const text = buildLineText(
      notification,
      description(notification.event_type),
      environment.APP_URL ?? ''
    );
    const deliveries = await repository.loadDeliveries(notification.id);
    const errors: string[] = [];
    for (const group of targets) {
      let delivery = deliveries.find((row) => row.line_group_id === group.id);
      if (delivery?.status === 'sent') continue;
      delivery ??= await repository.createDelivery(notification.id, group.id);
      const pushed = await pushLineMessage(
        fetchImpl,
        token,
        group.line_group_ref,
        text,
        delivery.id
      );
      await repository.updateDelivery(delivery.id, {
        status: pushed.ok ? 'sent' : 'failed',
        http_status: pushed.status,
        error: pushed.error,
        sent_at: pushed.ok ? now.toISOString() : null,
      });
      if (!pushed.ok) errors.push(`${group.name}: ${pushed.error}`);
    }
    if (errors.length) {
      await repository.updateNotification(notification.id, {
        status: 'failed',
        attempts: Number(notification.attempts ?? 0) + 1,
        last_error: errors.join(' | ').slice(0, 500),
      });
      result.failed += 1;
    } else {
      await repository.updateNotification(notification.id, {
        status: 'sent',
        sent_at: now.toISOString(),
        last_error: null,
      });
      result.sent += 1;
    }
  }
  return result;
}

/** ผู้เรียก: cron (CRON_SECRET) · ผู้บริหาร · พนักงาน · ไม่มีสิทธิ์ */
async function identifyCaller(request: Request, repository: Repository, environment: Environment) {
  const cronSecret = request.headers.get('x-cron-secret') ?? '';
  if (environment.CRON_SECRET && cronSecret && cronSecret === environment.CRON_SECRET)
    return 'cron';
  const token = (request.headers.get('Authorization') ?? '').replace(/^Bearer\s+/i, '');
  if (!token) return null;
  const user = await repository.getUser(token);
  if (!user) return null;
  const profile = await repository.getProfile(user.id);
  if (!profile?.is_active) return null;
  // ผู้พัฒนาระบบ (ชุด 28) = อ่านอย่างเดียว → สั่งส่ง LINE ไม่ได้ทุกแบบ (การส่ง = เปลี่ยนสถานะคิว)
  if (profile.position_code === 'developer') return 'read_only';
  return profile.position_code === 'executive' ? 'executive' : 'staff';
}

/**
 * ตรรกะหลัก (ไม่ผูกกับ Deno)
 * @param {{ repository: Repository, fetchImpl: typeof fetch, environment: Environment }} dependencies
 */
export async function handleLineNotifyRequest(
  request: Request,
  {
    repository,
    fetchImpl,
    environment,
  }: { repository: Repository; fetchImpl: typeof fetch; environment: Environment }
) {
  if (request.method === 'OPTIONS')
    return new Response(null, { status: 204, headers: CORS_HEADERS });
  if (request.method !== 'POST') return jsonResponse(405, { error: 'ใช้ได้เฉพาะ POST' });
  const rawBody = await request.text();

  // LINE webhook: บอทถูกเชิญเข้ากลุ่ม → จด Group ID (ตรวจลายเซ็นก่อนเสมอ)
  const signature = request.headers.get('x-line-signature');
  if (signature !== null) {
    const valid = await verifyLineSignature(
      rawBody,
      signature,
      environment.LINE_CHANNEL_SECRET ?? ''
    );
    if (!valid) return jsonResponse(401, { error: 'ลายเซ็น LINE ไม่ถูกต้อง' });
    let payload = null;
    try {
      payload = JSON.parse(rawBody);
    } catch {
      payload = null;
    }
    for (const event of extractGroupEvents(payload)) {
      let groupName = null;
      if (environment.LINE_CHANNEL_ACCESS_TOKEN) {
        try {
          const summary = await fetchImpl(`${LINE_API}/group/${event.groupId}/summary`, {
            headers: { Authorization: `Bearer ${environment.LINE_CHANNEL_ACCESS_TOKEN}` },
          });
          if (summary.ok) groupName = (await summary.json())?.groupName ?? null;
        } catch {
          groupName = null;
        }
      }
      await repository.upsertCandidate({
        line_group_ref: event.groupId,
        group_name: groupName,
        last_event: event.eventType,
        last_seen_at: new Date().toISOString(),
      });
    }
    return jsonResponse(200, { ok: true });
  }

  const caller = await identifyCaller(request, repository, environment);
  if (!caller) return jsonResponse(401, { error: 'กรุณาเข้าสู่ระบบ' });
  if (caller === 'read_only')
    return jsonResponse(403, { error: 'บัญชีผู้พัฒนาระบบดูได้อย่างเดียว' });
  let body: Record<string, any> = {};
  try {
    body = rawBody ? JSON.parse(rawBody) : {};
  } catch {
    body = {};
  }
  const action = String(body.action ?? 'dispatch');
  try {
    if (action === 'dispatch') {
      return jsonResponse(200, await dispatchPending(repository, fetchImpl, environment));
    }
    if (action === 'daily_summary') {
      if (caller !== 'cron' && caller !== 'executive')
        return jsonResponse(403, { error: 'สั่งสรุปรายวันได้เฉพาะผู้บริหาร' });
      const queued = await repository.enqueueDailySummary();
      return jsonResponse(200, {
        queued,
        ...(await dispatchPending(repository, fetchImpl, environment)),
      });
    }
    if (caller !== 'executive') return jsonResponse(403, { error: 'เฉพาะผู้บริหาร' });
    if (action === 'test') {
      const group = await repository.findGroup(String(body.line_group_id ?? ''));
      if (!group?.line_group_ref)
        return jsonResponse(400, { error: 'กลุ่มนี้ยังไม่ได้ตั้ง Group ID' });
      if (!environment.LINE_CHANNEL_ACCESS_TOKEN)
        return jsonResponse(500, {
          error: 'ยังไม่ได้ตั้ง LINE_CHANNEL_ACCESS_TOKEN ใน Supabase secrets',
        });
      const pushed = await pushLineMessage(
        fetchImpl,
        environment.LINE_CHANNEL_ACCESS_TOKEN,
        group.line_group_ref,
        `🔔 ทดสอบแจ้งเตือนจาก ERP 2.0 → ${group.name}`,
        crypto.randomUUID()
      );
      return pushed.ok
        ? jsonResponse(200, { ok: true })
        : jsonResponse(502, { error: `LINE ตอบกลับ ${pushed.status ?? '-'}: ${pushed.error}` });
    }
    if (action === 'quota') {
      if (!environment.LINE_CHANNEL_ACCESS_TOKEN)
        return jsonResponse(500, {
          error: 'ยังไม่ได้ตั้ง LINE_CHANNEL_ACCESS_TOKEN ใน Supabase secrets',
        });
      const headers = { Authorization: `Bearer ${environment.LINE_CHANNEL_ACCESS_TOKEN}` };
      const [quota, consumption] = await Promise.all([
        fetchImpl(`${LINE_API}/message/quota`, { headers }),
        fetchImpl(`${LINE_API}/message/quota/consumption`, { headers }),
      ]);
      if (!quota.ok || !consumption.ok)
        return jsonResponse(502, { error: `LINE ตอบกลับ ${quota.status}/${consumption.status}` });
      const quotaBody = await quota.json();
      const consumptionBody = await consumption.json();
      return jsonResponse(200, {
        quota_type: quotaBody.type ?? null,
        quota: quotaBody.value ?? null,
        used: consumptionBody.totalUsage ?? 0,
      });
    }
    return jsonResponse(400, { error: `ไม่รู้จักคำสั่ง ${action}` });
  } catch (error) {
    return jsonResponse(500, { error: String((error as Error)?.message ?? error) });
  }
}

/** ต่อฐานข้อมูลผ่าน Supabase client (service role) */
export function createSupabaseRepository(admin: any): Repository {
  const check = ({ data, error }: { data: any; error: any }) => {
    if (error) throw new Error(error.message);
    return data;
  };
  return {
    async getUser(token) {
      const { data, error } = await admin.auth.getUser(token);
      return error ? null : (data?.user ?? null);
    },
    async getProfile(userId) {
      return check(
        await admin
          .from('profiles')
          .select('position_code, is_active')
          .eq('id', userId)
          .maybeSingle()
      );
    },
    async loadPending(sinceIso) {
      return check(
        await admin
          .from('notifications')
          .select('*')
          .in('status', ['pending', 'failed'])
          .lt('attempts', MAX_ATTEMPTS)
          .gte('created_at', sinceIso)
          .order('created_at')
          .limit(30)
      );
    },
    async loadRouting() {
      const [rules, groups, ruleGroups] = await Promise.all([
        admin.from('notification_rules').select('event_type, description'),
        admin.from('line_groups').select('*'),
        admin.from('notification_rule_groups').select('event_type, line_group_id'),
      ]);
      return { rules: check(rules), groups: check(groups), ruleGroups: check(ruleGroups) };
    },
    async loadDeliveries(notificationId) {
      return check(
        await admin
          .from('notification_deliveries')
          .select('*')
          .eq('notification_id', notificationId)
      );
    },
    async createDelivery(notificationId, groupId) {
      return check(
        await admin
          .from('notification_deliveries')
          .upsert(
            { notification_id: notificationId, line_group_id: groupId },
            { onConflict: 'notification_id,line_group_id' }
          )
          .select()
          .single()
      );
    },
    async updateDelivery(id, values) {
      check(await admin.from('notification_deliveries').update(values).eq('id', id));
    },
    async updateNotification(id, values) {
      check(await admin.from('notifications').update(values).eq('id', id));
    },
    async enqueueDailySummary() {
      return check(await admin.rpc('enqueue_daily_summary')) ?? 0;
    },
    async findGroup(id) {
      if (!/^[0-9a-f-]{36}$/.test(id)) return null;
      return check(await admin.from('line_groups').select('*').eq('id', id).maybeSingle());
    },
    async upsertCandidate(row) {
      check(
        await admin.from('line_group_candidates').upsert(row, { onConflict: 'line_group_ref' })
      );
    },
  };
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
  const repository = createSupabaseRepository(admin);
  Deno.serve((request: Request) =>
    handleLineNotifyRequest(request, {
      repository,
      fetchImpl: fetch,
      environment: Deno.env.toObject(),
    })
  );
}
