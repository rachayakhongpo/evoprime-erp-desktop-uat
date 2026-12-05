/**
 * Edge Function: audit-archive — เก็บถาวร audit log ที่เก่ากว่าอายุเก็บ (คำตอบ PR #24 ข้อ 5 · เริ่มต้น 5 ปี)
 * ทำอะไร (POST {}):
 *  1) ตรวจผู้เรียก: cron (header x-cron-secret = CRON_SECRET) หรือผู้บริหารที่ login อยู่
 *  2) audit_archive_candidates() → เดือนที่เก่ากว่าอายุเก็บ (ทำครั้งละไม่เกิน 3 เดือน)
 *  3) ต่อเดือน: อ่านทุกแถว → JSON Lines → gzip → อัปโหลด Storage audit-archives/audit/<ปี-เดือน>.jsonl.gz
 *     → บันทึก audit_log_archives (จำนวนแถว + sha256) → purge_audit_month() ลบเฉพาะเมื่อจำนวนแถวตรงกัน
 *  4) ส่งต่อ drive-sync (action archive) → สำเนาเข้า Google Drive › ERP Evoprime – เก็บถาวร › audit-log
 *     (คำตอบ PR #26 ข้อ 5 · Drive ล้มไม่ทำให้การเก็บถาวรล้ม — ไฟล์ยังอยู่ใน Storage และลองใหม่รอบถัดไป)
 * กติกาสำคัญ:
 *  - ไม่มีการลบโดยไม่มีไฟล์เก็บถาวร (ฐานข้อมูลตรวจซ้ำ) · ไฟล์ดาวน์โหลดได้เฉพาะผู้บริหาร (หน้า audit)
 *  - ใช้ CRON_SECRET ตัวเดียวกับ line-notify · ตั้ง cron เดือนละครั้ง (docs/DEPLOY-AUDIT-ARCHIVE.md)
 *  - ไฟล์เดียว วางใน Supabase Dashboard ได้ตรง ๆ · ตรรกะแยกเพื่อเทสต์ (tests/unit/audit-archive.test.js)
 */

export const MAX_MONTHS_PER_RUN = 3;
export const PAGE_SIZE = 1000;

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

/** ขอบเขตเดือนตามเวลาไทย · ตัวอย่าง: '2021-11-01' → ['2021-11-01T00:00:00+07:00', '2021-12-01T00:00:00+07:00'] */
export function monthBounds(archiveMonth: string) {
  const [year, month] = archiveMonth.slice(0, 7).split('-').map(Number);
  const next = month === 12 ? `${year + 1}-01` : `${year}-${String(month + 1).padStart(2, '0')}`;
  return [`${archiveMonth.slice(0, 7)}-01T00:00:00+07:00`, `${next}-01T00:00:00+07:00`];
}

/** แถว → JSON Lines (1 แถวต่อบรรทัด) */
export const toJsonLines = (rows: unknown[]) =>
  rows.map((row) => JSON.stringify(row)).join('\n') + (rows.length ? '\n' : '');

export async function gzip(text: string) {
  const stream = new Blob([text]).stream().pipeThrough(new CompressionStream('gzip'));
  return new Uint8Array(await new Response(stream).arrayBuffer());
}

export async function sha256Hex(bytes: Uint8Array) {
  const digest = new Uint8Array(await crypto.subtle.digest('SHA-256', bytes));
  return [...digest].map((byte) => byte.toString(16).padStart(2, '0')).join('');
}

type Repository = {
  getUser(token: string): Promise<{ id: string } | null>;
  getProfile(userId: string): Promise<{ position_code: string | null; is_active: boolean } | null>;
  candidates(): Promise<{ archive_month: string; row_count: number }[]>;
  loadRows(fromIso: string, toIso: string, offset: number, limit: number): Promise<any[]>;
  upload(path: string, bytes: Uint8Array): Promise<void>;
  saveArchive(row: Record<string, unknown>): Promise<void>;
  purge(archiveMonth: string): Promise<number>;
};

/** เก็บถาวร 1 เดือน → { month, rows, path, purged } */
export async function archiveMonth(repository: Repository, archiveMonthValue: string) {
  const [fromIso, toIso] = monthBounds(archiveMonthValue);
  const rows: any[] = [];
  for (let offset = 0; ; offset += PAGE_SIZE) {
    const page = await repository.loadRows(fromIso, toIso, offset, PAGE_SIZE);
    rows.push(...page);
    if (page.length < PAGE_SIZE) break;
  }
  const bytes = await gzip(toJsonLines(rows));
  const path = `audit/${archiveMonthValue.slice(0, 7)}.jsonl.gz`;
  await repository.upload(path, bytes);
  await repository.saveArchive({
    archive_month: archiveMonthValue.slice(0, 10),
    storage_path: path,
    row_count: rows.length,
    sha256: await sha256Hex(bytes),
    // ไฟล์ใหม่ → อัปโหลดเข้า Drive ใหม่ (ชื่อเดิม = อัปเดตไฟล์เดิมใน Drive)
    drive_file_id: null,
    drive_synced_at: null,
  });
  const purged = await repository.purge(archiveMonthValue.slice(0, 10));
  return { month: archiveMonthValue.slice(0, 7), rows: rows.length, path, purged };
}

export async function handleAuditArchiveRequest(
  request: Request,
  {
    repository,
    environment,
    syncToDrive = async () => null,
  }: {
    repository: Repository;
    environment: Record<string, string | undefined>;
    syncToDrive?: () => Promise<Record<string, unknown> | null>;
  }
) {
  if (request.method === 'OPTIONS')
    return new Response(null, { status: 204, headers: CORS_HEADERS });
  if (request.method !== 'POST') return jsonResponse(405, { error: 'ใช้ได้เฉพาะ POST' });
  const cronSecret = request.headers.get('x-cron-secret') ?? '';
  const isCron = Boolean(environment.CRON_SECRET) && cronSecret === environment.CRON_SECRET;
  if (!isCron) {
    const token = (request.headers.get('Authorization') ?? '').replace(/^Bearer\s+/i, '');
    const user = token ? await repository.getUser(token) : null;
    if (!user) return jsonResponse(401, { error: 'กรุณาเข้าสู่ระบบ' });
    const profile = await repository.getProfile(user.id);
    // ผู้พัฒนาระบบ (ชุด 28) = อ่านอย่างเดียว (ตรวจตำแหน่งจริง ไม่ใช่มุมมองที่สลับ)
    if (profile?.position_code === 'developer')
      return jsonResponse(403, { error: 'บัญชีผู้พัฒนาระบบดูได้อย่างเดียว' });
    if (!profile?.is_active || profile.position_code !== 'executive')
      return jsonResponse(403, { error: 'เก็บถาวร audit ได้เฉพาะผู้บริหาร' });
  }
  try {
    const months = (await repository.candidates()).slice(0, MAX_MONTHS_PER_RUN);
    const archived = [];
    for (const month of months)
      archived.push(await archiveMonth(repository, String(month.archive_month)));
    // สำเนาเข้า Google Drive (รวมไฟล์เก่าที่ยังไม่เคยขึ้น) — ล้ม = แจ้งในผลลัพธ์ แต่การเก็บถาวรสำเร็จแล้ว
    let drive: Record<string, unknown> | null = null;
    try {
      drive = await syncToDrive();
    } catch (error) {
      drive = { error: String((error as Error)?.message ?? error).slice(0, 300) };
    }
    return jsonResponse(200, {
      archived,
      remaining: Math.max(0, (await repository.candidates()).length),
      drive,
    });
  } catch (error) {
    return jsonResponse(500, { error: String((error as Error)?.message ?? error).slice(0, 500) });
  }
}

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
    async candidates() {
      return check(await admin.rpc('audit_archive_candidates')) ?? [];
    },
    async loadRows(fromIso, toIso, offset, limit) {
      return check(
        await admin
          .from('audit_log')
          .select('*')
          .gte('changed_at', fromIso)
          .lt('changed_at', toIso)
          .order('changed_at')
          .order('id')
          .range(offset, offset + limit - 1)
      );
    },
    async upload(path, bytes) {
      const { error } = await admin.storage
        .from('audit-archives')
        .upload(path, bytes, { contentType: 'application/gzip', upsert: true });
      if (error) throw new Error(`อัปโหลดไฟล์เก็บถาวรไม่สำเร็จ: ${error.message}`);
    },
    async saveArchive(row) {
      check(await admin.from('audit_log_archives').upsert(row, { onConflict: 'archive_month' }));
    },
    async purge(archiveMonthValue) {
      return check(await admin.rpc('purge_audit_month', { target_month: archiveMonthValue }));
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
  const environment = Deno.env.toObject();
  // เรียก drive-sync ด้วย CRON_SECRET (ฟังก์ชันต่อฟังก์ชัน · ไม่ใช้สิทธิ์ผู้ใช้)
  const syncToDrive = async () => {
    if (!environment.CRON_SECRET) return { skipped: 'ยังไม่ได้ตั้ง CRON_SECRET' };
    const response = await fetch(`${environment.SUPABASE_URL}/functions/v1/drive-sync`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json', 'x-cron-secret': environment.CRON_SECRET },
      body: JSON.stringify({ action: 'archive' }),
    });
    return await response.json();
  };
  Deno.serve((request: Request) =>
    handleAuditArchiveRequest(request, { repository, environment, syncToDrive })
  );
}
