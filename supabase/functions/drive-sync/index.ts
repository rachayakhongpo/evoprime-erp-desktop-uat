/**
 * Edge Function: drive-sync — อัปโหลดไฟล์ชุดปิดเดือน (FlowAccount/<ปี-เดือน>/) เข้า Google Drive ที่แชร์กับสำนักงานบัญชี (เฟส 4)
 * ทำอะไร (POST { period_month: '2026-11-01' }):
 *  1) ตรวจผู้เรียก: ผู้บริหาร/การเงิน ที่ login อยู่
 *  2) อ่านเดือนที่ปิดแล้ว + ไฟล์รอบล่าสุด (accounting_periods / accounting_period_files)
 *  3) ขอ token Google → หา/สร้างโฟลเดอร์ "2026-11" (รอบ 2 = "2026-11 รอบ 2") ใต้โฟลเดอร์หลัก
 *     → อัปโหลดทุกไฟล์ (ชื่อซ้ำ = อัปเดตไฟล์เดิม ไม่สร้างซ้ำ)
 *  4) บันทึกลิงก์โฟลเดอร์/ไฟล์ + เวลา หรือข้อผิดพลาด ลงฐานข้อมูล
 * วิธีขอ token 2 แบบ (เลือกจาก secrets ที่ตั้งไว้):
 *  ก) Gmail ธรรมดา (ค่าเริ่มต้นของบริษัท — ไม่มี Workspace · คำตอบ PR #24 ข้อ 1):
 *     GOOGLE_OAUTH_CLIENT_ID / GOOGLE_OAUTH_CLIENT_SECRET / GOOGLE_OAUTH_REFRESH_TOKEN (ขอครั้งเดียวผ่าน OAuth Playground)
 *     สิทธิ์ drive.file = เห็นเฉพาะไฟล์/โฟลเดอร์ที่ระบบสร้าง → ระบบสร้างโฟลเดอร์หลัก "ERP Evoprime – FlowAccount"
 *     เองแล้วจำไว้ (accounting_settings) · ผู้บริหารแชร์โฟลเดอร์นี้ให้สำนักงานบัญชีครั้งเดียว
 *  ข) Google Workspace: GOOGLE_SERVICE_ACCOUNT_JSON + GOOGLE_DRIVE_FOLDER_ID (โฟลเดอร์ในไดรฟ์ที่แชร์)
 * โฟลเดอร์เก็บถาวร (คำตอบ PR #26 ข้อ 5 · POST { action: 'archive' }):
 *  - Gmail บริษัทเดียวกัน → โฟลเดอร์ "ERP Evoprime – เก็บถาวร" (ระบบสร้างเองแล้วจำไว้ที่ system_settings)
 *    └ audit-log/ ไฟล์เก็บถาวรประวัติการแก้ไข (.jsonl.gz) ที่ยังไม่เคยอัปโหลด
 *  - **ไม่แชร์ให้สำนักงานบัญชี** (มีค่าก่อน/หลังที่อาจมีชื่อสารจริง/สูตร) · แยกจากโฟลเดอร์ FlowAccount
 *  - ผู้เรียก: ผู้บริหาร หรือ audit-archive/cron (header x-cron-secret = CRON_SECRET)
 *  - แบบ Workspace: ต้องตั้ง GOOGLE_DRIVE_ARCHIVE_FOLDER_ID แยก (ห้ามใช้โฟลเดอร์ที่แชร์ให้สำนักงานบัญชี)
 * เก็บถาวรรายเดือน (คำตอบ PR #27: "เก็บทั้งหมด" "ไม่แชร์" · POST { action: 'monthly' } — cron ทุกวัน 03:15 / ผู้บริหารกดเอง):
 *  - เดือนที่แล้ว (หรือ period_month ที่ระบุ) ทำครั้งเดียวต่อชนิด (ทำแล้ว = ข้าม · ล้ม = วันถัดไปลองใหม่):
 *      reports/      reports-2026-11.xlsx      รายงานผลิต ของเสีย ส่งตรงเวลา สต็อกเคลื่อนไหว ใช้สารจริง QC + ตัวเลข Dashboard
 *      bom-formulas/ bom-formulas-2026-11.xlsx สูตร/BOM ทุกเวอร์ชัน (ชื่อสารจริง + % สูตร — ความลับ 11.2)
 *      backup/       backup-2026-11.xlsx       สำรองข้อมูลทั้งระบบ 1 ชีตต่อตาราง (ภาพ ณ วันที่สร้าง)
 *  - audit-log/ ไฟล์ที่ยังไม่ขึ้น · attachments/<เดือน>/<bucket>/ ไฟล์แนบใหม่ครั้งละไม่เกิน 25 ไฟล์ (ที่เหลือวันถัดไป)
 * กติกาสำคัญ:
 *  - กุญแจทุกตัวอยู่ใน Supabase secrets เท่านั้น (ไม่อยู่ในโค้ด/หน้าเว็บ) — docs/DEPLOY-GOOGLE-DRIVE.md
 *  - ไฟล์ชุดปิดเดือนไม่มีต้นทุน/กำไร/มูลค่าสต็อก (DECISIONS 90) จึงส่งให้สำนักงานบัญชีได้
 *  - ไฟล์เดียว วางใน Supabase Dashboard ได้ตรง ๆ · ตรรกะแยกเพื่อเทสต์ (tests/unit/drive-sync.test.js)
 */

export const GOOGLE_TOKEN_URL = 'https://oauth2.googleapis.com/token';
export const DRIVE_API = 'https://www.googleapis.com/drive/v3';
export const DRIVE_UPLOAD_API = 'https://www.googleapis.com/upload/drive/v3';
export const DRIVE_SCOPE = 'https://www.googleapis.com/auth/drive';
export const ROOT_FOLDER_NAME = 'ERP Evoprime – FlowAccount';
export const ARCHIVE_ROOT_FOLDER_NAME = 'ERP Evoprime – เก็บถาวร';
export const AUDIT_ARCHIVE_FOLDER_NAME = 'audit-log';
// อัปโหลดไฟล์เก็บถาวรต่อครั้งไม่เกินนี้ (กันฟังก์ชันหมดเวลา · ที่เหลือรอบถัดไป)
export const MAX_ARCHIVES_PER_RUN = 12;
export const MAX_ATTACHMENTS_PER_RUN = 25;
export const BACKUP_PAGE_SIZE = 1000;
export const MONTHLY_FOLDERS = Object.freeze({
  reports: 'reports',
  bom_formulas: 'bom-formulas',
  backup: 'backup',
  attachments: 'attachments',
});
const FOLDER_MIME = 'application/vnd.google-apps.folder';
const XLSX_MIME = 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet';
const GZIP_MIME = 'application/gzip';
// Workspace (ไดรฟ์ที่แชร์) ต้องค้นทุกไดรฟ์ · Gmail ค้นในไดรฟ์ของตัวเอง
const LIST_SCOPES = {
  service_account: 'supportsAllDrives=true&includeItemsFromAllDrives=true&corpora=allDrives',
  oauth: 'supportsAllDrives=true',
};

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

/** ชื่อโฟลเดอร์ต่อเดือน · ตัวอย่าง: ('2026-11-01', 1) → '2026-11' · รอบ 2 → '2026-11 รอบ 2' */
export function driveFolderName(periodMonth: string, round: number) {
  const month = String(periodMonth).slice(0, 7);
  return round > 1 ? `${month} รอบ ${round}` : month;
}

const base64Url = (bytes: Uint8Array) => {
  let binary = '';
  for (const byte of bytes) binary += String.fromCharCode(byte);
  return btoa(binary).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
};
const textBytes = (text: string) => new TextEncoder().encode(text);

/** PEM (BEGIN PRIVATE KEY) → bytes */
export function pemToBytes(pem: string) {
  const body = pem.replace(/-----[^-]+-----/g, '').replace(/\s+/g, '');
  const binary = atob(body);
  return Uint8Array.from(binary, (character) => character.charCodeAt(0));
}

/** JWT สำหรับขอ token (RS256) · now = วินาที */
export async function buildServiceAccountJwt(
  serviceAccount: { client_email: string; private_key: string },
  now: number
) {
  const header = base64Url(textBytes(JSON.stringify({ alg: 'RS256', typ: 'JWT' })));
  const claims = base64Url(
    textBytes(
      JSON.stringify({
        iss: serviceAccount.client_email,
        scope: DRIVE_SCOPE,
        aud: GOOGLE_TOKEN_URL,
        iat: now,
        exp: now + 3600,
      })
    )
  );
  const key = await crypto.subtle.importKey(
    'pkcs8',
    pemToBytes(serviceAccount.private_key),
    { name: 'RSASSA-PKCS1-v1_5', hash: 'SHA-256' },
    false,
    ['sign']
  );
  const signature = new Uint8Array(
    await crypto.subtle.sign('RSASSA-PKCS1-v1_5', key, textBytes(`${header}.${claims}`))
  );
  return `${header}.${claims}.${base64Url(signature)}`;
}

/** อ่าน JSON ของ service account จาก secret · ผิดรูปแบบ → error ภาษาไทย */
export function parseServiceAccount(raw: string | undefined) {
  if (!raw) throw new Error('ยังไม่ได้ตั้ง GOOGLE_SERVICE_ACCOUNT_JSON ใน Supabase secrets');
  let value;
  try {
    value = JSON.parse(raw);
  } catch {
    throw new Error(
      'GOOGLE_SERVICE_ACCOUNT_JSON ไม่ใช่ JSON (วางทั้งไฟล์ .json ที่ดาวน์โหลดจาก Google Cloud)'
    );
  }
  if (!value?.client_email || !value?.private_key)
    throw new Error('GOOGLE_SERVICE_ACCOUNT_JSON ไม่มี client_email / private_key');
  return value;
}

async function googleJson(fetchImpl: typeof fetch, url: string, init: RequestInit, label: string) {
  const response = await fetchImpl(url, init);
  if (!response.ok) {
    let detail = '';
    try {
      detail = (await response.text()).slice(0, 300);
    } catch {
      detail = '';
    }
    throw new Error(`${label} ไม่สำเร็จ (Google ตอบ ${response.status}) ${detail}`.trim());
  }
  return response.json();
}

export async function getAccessToken(
  fetchImpl: typeof fetch,
  serviceAccount: any,
  now = Math.floor(Date.now() / 1000)
) {
  const assertion = await buildServiceAccountJwt(serviceAccount, now);
  const body = new URLSearchParams({
    grant_type: 'urn:ietf:params:oauth:grant-type:jwt-bearer',
    assertion,
  });
  const result = await googleJson(
    fetchImpl,
    GOOGLE_TOKEN_URL,
    { method: 'POST', headers: { 'Content-Type': 'application/x-www-form-urlencoded' }, body },
    'ขอสิทธิ์ Google'
  );
  return result.access_token as string;
}

const escapeQuery = (value: string) => value.replace(/\\/g, '\\\\').replace(/'/g, "\\'");

/** หาไฟล์/โฟลเดอร์ชื่อนี้ใต้ parent (ไม่รวมถังขยะ) */
export async function findInFolder(
  fetchImpl: typeof fetch,
  token: string,
  parentId: string,
  name: string,
  folder = false,
  mode: 'service_account' | 'oauth' = 'service_account'
) {
  const query = [
    `name = '${escapeQuery(name)}'`,
    `'${escapeQuery(parentId)}' in parents`,
    'trashed = false',
  ];
  if (folder) query.push(`mimeType = '${FOLDER_MIME}'`);
  const url = `${DRIVE_API}/files?q=${encodeURIComponent(query.join(' and '))}&fields=files(id,name,webViewLink)&${LIST_SCOPES[mode]}`;
  const result = await googleJson(
    fetchImpl,
    url,
    { headers: { Authorization: `Bearer ${token}` } },
    'ค้นหาใน Google Drive'
  );
  return result.files?.[0] ?? null;
}

/** สร้างโฟลเดอร์ (parentId ว่าง = ราก "ไดรฟ์ของฉัน") */
export async function createFolder(
  fetchImpl: typeof fetch,
  token: string,
  name: string,
  parentId?: string
) {
  return googleJson(
    fetchImpl,
    `${DRIVE_API}/files?supportsAllDrives=true&fields=id,name,webViewLink`,
    {
      method: 'POST',
      headers: { Authorization: `Bearer ${token}`, 'Content-Type': 'application/json' },
      body: JSON.stringify({
        name,
        mimeType: FOLDER_MIME,
        ...(parentId ? { parents: [parentId] } : {}),
      }),
    },
    'สร้างโฟลเดอร์ใน Google Drive'
  );
}

export async function ensureFolder(
  fetchImpl: typeof fetch,
  token: string,
  parentId: string,
  name: string,
  mode: 'service_account' | 'oauth' = 'service_account'
) {
  const existing = await findInFolder(fetchImpl, token, parentId, name, true, mode);
  return existing ?? createFolder(fetchImpl, token, name, parentId);
}

/** token จาก refresh token (Gmail ธรรมดา) */
export async function getOAuthAccessToken(
  fetchImpl: typeof fetch,
  clientId: string,
  clientSecret: string,
  refreshToken: string
) {
  const body = new URLSearchParams({
    grant_type: 'refresh_token',
    client_id: clientId,
    client_secret: clientSecret,
    refresh_token: refreshToken,
  });
  const result = await googleJson(
    fetchImpl,
    GOOGLE_TOKEN_URL,
    { method: 'POST', headers: { 'Content-Type': 'application/x-www-form-urlencoded' }, body },
    'ขอสิทธิ์ Google (refresh token หมดอายุ/ถูกยกเลิก → ขอใหม่ตาม docs)'
  );
  return result.access_token as string;
}

/** เลือกวิธีขอ token จาก secrets · OAuth (Gmail) มาก่อน · ไม่มีทั้งสองแบบ = แจ้งให้ตั้ง */
export async function resolveAccess(
  fetchImpl: typeof fetch,
  environment: Record<string, string | undefined>
) {
  if (environment.GOOGLE_OAUTH_REFRESH_TOKEN) {
    if (!environment.GOOGLE_OAUTH_CLIENT_ID || !environment.GOOGLE_OAUTH_CLIENT_SECRET)
      throw new Error(
        'ตั้ง GOOGLE_OAUTH_CLIENT_ID และ GOOGLE_OAUTH_CLIENT_SECRET ใน Supabase secrets ให้ครบ'
      );
    const token = await getOAuthAccessToken(
      fetchImpl,
      environment.GOOGLE_OAUTH_CLIENT_ID,
      environment.GOOGLE_OAUTH_CLIENT_SECRET,
      environment.GOOGLE_OAUTH_REFRESH_TOKEN
    );
    return { token, mode: 'oauth' as const };
  }
  if (environment.GOOGLE_SERVICE_ACCOUNT_JSON) {
    if (!environment.GOOGLE_DRIVE_FOLDER_ID)
      throw new Error(
        'แบบ Workspace: ตั้ง GOOGLE_DRIVE_FOLDER_ID (โฟลเดอร์ในไดรฟ์ที่แชร์) ใน Supabase secrets'
      );
    const token = await getAccessToken(
      fetchImpl,
      parseServiceAccount(environment.GOOGLE_SERVICE_ACCOUNT_JSON)
    );
    return { token, mode: 'service_account' as const };
  }
  throw new Error(
    'ยังไม่ได้ตั้งค่า Google Drive ใน Supabase secrets (แบบ Gmail: GOOGLE_OAUTH_… — ดู docs/DEPLOY-GOOGLE-DRIVE.md)'
  );
}

/**
 * โฟลเดอร์หลัก: ตั้งใน secrets (Workspace) หรือโฟลเดอร์ที่ระบบสร้างและจำไว้ (Gmail)
 * โฟลเดอร์ที่จำไว้ถูกลบ/ย้ายลงถังขยะ → สร้างใหม่แล้วจำใหม่
 */
export async function ensureRootFolder(
  fetchImpl: typeof fetch,
  token: string,
  repository: Pick<Repository, 'loadDriveRoot' | 'saveDriveRoot'>,
  environment: Record<string, string | undefined>
) {
  if (environment.GOOGLE_DRIVE_FOLDER_ID)
    return { id: environment.GOOGLE_DRIVE_FOLDER_ID, webViewLink: null };
  return ensureRememberedFolder(
    fetchImpl,
    token,
    {
      load: () => repository.loadDriveRoot(),
      save: (id, url) => repository.saveDriveRoot(id, url),
    },
    ROOT_FOLDER_NAME
  );
}

/**
 * โฟลเดอร์เก็บถาวร: Workspace = GOOGLE_DRIVE_ARCHIVE_FOLDER_ID · Gmail = ระบบสร้าง "ERP Evoprime – เก็บถาวร" แล้วจำไว้
 * Workspace ไม่ได้ตั้งแยก → หยุด (ไม่วางไฟล์ audit ในโฟลเดอร์ที่แชร์ให้สำนักงานบัญชี)
 */
export async function ensureArchiveRootFolder(
  fetchImpl: typeof fetch,
  token: string,
  repository: Pick<Repository, 'loadArchiveRoot' | 'saveArchiveRoot'>,
  environment: Record<string, string | undefined>,
  mode: 'service_account' | 'oauth'
) {
  if (environment.GOOGLE_DRIVE_ARCHIVE_FOLDER_ID)
    return { id: environment.GOOGLE_DRIVE_ARCHIVE_FOLDER_ID, webViewLink: null };
  if (mode === 'service_account')
    throw new Error(
      'แบบ Workspace: ตั้ง GOOGLE_DRIVE_ARCHIVE_FOLDER_ID (โฟลเดอร์เก็บถาวรที่ไม่แชร์ให้สำนักงานบัญชี) ใน Supabase secrets'
    );
  return ensureRememberedFolder(
    fetchImpl,
    token,
    {
      load: () => repository.loadArchiveRoot(),
      save: (id, url) => repository.saveArchiveRoot(id, url),
    },
    ARCHIVE_ROOT_FOLDER_NAME
  );
}

/** โฟลเดอร์ที่ระบบสร้างแล้วจำ id ไว้ · ถูกลบ/ลงถังขยะ = สร้างใหม่แล้วจำใหม่ */
async function ensureRememberedFolder(
  fetchImpl: typeof fetch,
  token: string,
  store: {
    load: () => Promise<{ id: string | null } | null>;
    save: (id: string, url: string) => Promise<void>;
  },
  folderName: string
) {
  const saved = await store.load();
  if (saved?.id) {
    const response = await fetchImpl(
      `${DRIVE_API}/files/${encodeURIComponent(saved.id)}?fields=id,trashed,webViewLink&supportsAllDrives=true`,
      { headers: { Authorization: `Bearer ${token}` } }
    );
    if (response.ok) {
      const folder = await response.json();
      if (!folder.trashed) return folder;
    } else if (response.status !== 404) {
      throw new Error(`ตรวจโฟลเดอร์ "${folderName}" ไม่สำเร็จ (Google ตอบ ${response.status})`);
    }
  }
  const created = await createFolder(fetchImpl, token, folderName);
  const url = created.webViewLink ?? `https://drive.google.com/drive/folders/${created.id}`;
  await store.save(created.id, url);
  return { ...created, webViewLink: url };
}

/** body แบบ multipart/related (metadata JSON + ไฟล์) */
export function buildMultipartBody(
  metadata: Record<string, unknown>,
  bytes: Uint8Array,
  mimeType: string,
  boundary: string
) {
  const head = textBytes(
    `--${boundary}\r\nContent-Type: application/json; charset=UTF-8\r\n\r\n${JSON.stringify(metadata)}\r\n` +
      `--${boundary}\r\nContent-Type: ${mimeType}\r\n\r\n`
  );
  const tail = textBytes(`\r\n--${boundary}--`);
  const body = new Uint8Array(head.length + bytes.length + tail.length);
  body.set(head, 0);
  body.set(bytes, head.length);
  body.set(tail, head.length + bytes.length);
  return body;
}

/** อัปโหลด 1 ไฟล์ · มีชื่อนี้แล้วในโฟลเดอร์ = อัปเดตเนื้อหาไฟล์เดิม (กดซ้ำไม่เกิดไฟล์ซ้ำ) */
export async function uploadFile(
  fetchImpl: typeof fetch,
  token: string,
  folderId: string,
  name: string,
  bytes: Uint8Array,
  mode: 'service_account' | 'oauth' = 'service_account',
  mimeType = XLSX_MIME
) {
  const existing = await findInFolder(fetchImpl, token, folderId, name, false, mode);
  if (existing)
    return googleJson(
      fetchImpl,
      `${DRIVE_UPLOAD_API}/files/${existing.id}?uploadType=media&supportsAllDrives=true&fields=id,name,webViewLink`,
      {
        method: 'PATCH',
        headers: { Authorization: `Bearer ${token}`, 'Content-Type': mimeType },
        body: bytes,
      },
      `อัปเดต ${name}`
    );
  const boundary = `erp${crypto.randomUUID().replace(/-/g, '')}`;
  return googleJson(
    fetchImpl,
    `${DRIVE_UPLOAD_API}/files?uploadType=multipart&supportsAllDrives=true&fields=id,name,webViewLink`,
    {
      method: 'POST',
      headers: {
        Authorization: `Bearer ${token}`,
        'Content-Type': `multipart/related; boundary=${boundary}`,
      },
      body: buildMultipartBody({ name, parents: [folderId] }, bytes, mimeType, boundary),
    },
    `อัปโหลด ${name}`
  );
}

type Repository = {
  getUser(token: string): Promise<{ id: string } | null>;
  getProfile(userId: string): Promise<{ position_code: string | null; is_active: boolean } | null>;
  loadPeriod(periodMonth: string): Promise<any | null>;
  loadFiles(periodId: string, round: number): Promise<any[]>;
  downloadFile(path: string): Promise<Uint8Array>;
  updatePeriod(id: string, values: Record<string, unknown>): Promise<void>;
  updateFile(id: string, values: Record<string, unknown>): Promise<void>;
  loadDriveRoot(): Promise<{ id: string | null } | null>;
  saveDriveRoot(id: string, url: string): Promise<void>;
  loadArchiveRoot(): Promise<{ id: string | null } | null>;
  saveArchiveRoot(id: string, url: string): Promise<void>;
  loadPendingArchives(limit: number): Promise<any[]>;
  downloadArchive(path: string): Promise<Uint8Array>;
  updateArchive(id: string, values: Record<string, unknown>): Promise<void>;
  // เก็บถาวรรายเดือน (ชุด 22)
  loadArchiveFile(periodMonth: string, kind: string): Promise<any | null>;
  saveArchiveFile(row: Record<string, unknown>): Promise<void>;
  callFunction(name: string, args: Record<string, unknown>): Promise<any>;
  loadStockMovements(start: string, end: string): Promise<any[]>;
  loadBoms(): Promise<any[]>;
  loadBomItems(): Promise<any[]>;
  listBackupTables(): Promise<string[]>;
  backupRows(table: string, offset: number, limit: number): Promise<any[]>;
  attachmentCandidates(limit: number): Promise<any[]>;
  downloadObject(bucket: string, path: string): Promise<Uint8Array>;
  saveAttachment(row: Record<string, unknown>): Promise<void>;
  saveAttachmentFailure(candidate: any, message: string): Promise<void>;
};

/** ชื่อไฟล์ใน Drive · ตัวอย่าง: '2021-11-01' → 'audit-2021-11.jsonl.gz' */
export const auditArchiveFileName = (archiveMonth: string) =>
  `audit-${String(archiveMonth).slice(0, 7)}.jsonl.gz`;

/** อัปโหลดไฟล์เก็บถาวร audit ที่ยังไม่อยู่ใน Drive → เก็บถาวร › audit-log (ไฟล์ล้ม = บันทึกข้อผิดพลาด แล้วทำไฟล์ถัดไป) */
/** อัปโหลดไฟล์ audit ที่ค้าง (ใช้ทั้ง action archive และ monthly) */
async function uploadPendingAuditArchives(
  repository: Repository,
  fetchImpl: typeof fetch,
  access: { token: string; mode: 'service_account' | 'oauth' },
  rootId: string
) {
  const pending = await repository.loadPendingArchives(MAX_ARCHIVES_PER_RUN);
  let uploaded = 0;
  const failed: string[] = [];
  if (!pending.length) return { uploaded, failed };
  const folder = await ensureFolder(
    fetchImpl,
    access.token,
    rootId,
    AUDIT_ARCHIVE_FOLDER_NAME,
    access.mode
  );
  for (const archive of pending) {
    try {
      const bytes = await repository.downloadArchive(archive.storage_path);
      const file = await uploadFile(
        fetchImpl,
        access.token,
        folder.id,
        auditArchiveFileName(archive.archive_month),
        bytes,
        access.mode,
        GZIP_MIME
      );
      await repository.updateArchive(archive.id, {
        drive_file_id: file.id,
        drive_file_url: file.webViewLink ?? `https://drive.google.com/file/d/${file.id}`,
        drive_synced_at: new Date().toISOString(),
        drive_error: null,
      });
      uploaded += 1;
    } catch (error) {
      const message = String((error as Error)?.message ?? error).slice(0, 500);
      failed.push(message);
      await repository.updateArchive(archive.id, { drive_error: message });
    }
  }
  return { uploaded, failed };
}

/** อัปโหลดไฟล์เก็บถาวร audit ที่ยังไม่อยู่ใน Drive → เก็บถาวร › audit-log (ไฟล์ล้ม = บันทึกข้อผิดพลาด แล้วทำไฟล์ถัดไป) */
async function syncAuditArchives(
  repository: Repository,
  fetchImpl: typeof fetch,
  environment: Record<string, string | undefined>
) {
  const pending = await repository.loadPendingArchives(MAX_ARCHIVES_PER_RUN);
  if (!pending.length) return jsonResponse(200, { uploaded: 0, failed: 0, folder_url: null });
  const access = await resolveAccess(fetchImpl, environment);
  const root = await ensureArchiveRootFolder(
    fetchImpl,
    access.token,
    repository,
    environment,
    access.mode
  );
  const { uploaded, failed } = await uploadPendingAuditArchives(
    repository,
    fetchImpl,
    access,
    root.id
  );
  return jsonResponse(failed.length && !uploaded ? 502 : 200, {
    uploaded,
    failed: failed.length,
    error: failed[0] ?? null,
    folder_url: root.webViewLink ?? `https://drive.google.com/drive/folders/${root.id}`,
  });
}

// =====================================================================
// เก็บถาวรรายเดือน (คำตอบ PR #27) — ตัวช่วยล้วน (เทสต์ได้) + ขั้นตอน
// =====================================================================

/** วันที่ไทยวันนี้ · ตัวอย่าง: 2026-12-01T18:30Z → '2026-12-02' */
export const thaiTodayKey = (now = new Date()) =>
  new Date(now.getTime() + 7 * 36e5).toISOString().slice(0, 10);

/** เดือนที่แล้ว · ตัวอย่าง: '2026-12-02' → '2026-11-01' · '2027-01-05' → '2026-12-01' */
export function previousMonthStart(todayKey: string) {
  const [year, month] = todayKey.split('-').map(Number);
  const date = new Date(Date.UTC(year, month - 2, 1));
  return date.toISOString().slice(0, 10);
}

/** วันสุดท้ายของเดือน · ตัวอย่าง: '2026-11-01' → '2026-11-30' */
export function monthEnd(monthStart: string) {
  const [year, month] = monthStart.split('-').map(Number);
  return new Date(Date.UTC(year, month, 0)).toISOString().slice(0, 10);
}

/** ชื่อชีต Excel: ≤31 ตัว · ไม่มี []:*?/\ · ไม่ซ้ำ · ตัวอย่าง: ยาวเกิน → ตัด + "~2" */
export function uniqueSheetName(name: string, used: Set<string>) {
  const clean =
    String(name)
      .replace(/[[\]:*?/\\]/g, ' ')
      .trim()
      .slice(0, 31) || 'Sheet';
  let candidate = clean;
  for (let index = 2; used.has(candidate.toLowerCase()); index += 1) {
    const suffix = `~${index}`;
    candidate = `${clean.slice(0, 31 - suffix.length)}${suffix}`;
  }
  used.add(candidate.toLowerCase());
  return candidate;
}

/** ค่าในเซลล์: ตัวเลข = ตัวเลข · object/array = JSON · ยาวเกิน = ตัด (Excel รับ 32,767 ตัวต่อเซลล์) */
export function cellValue(value: unknown): string | number | null {
  if (value === null || value === undefined) return null;
  if (typeof value === 'number') return Number.isFinite(value) ? value : String(value);
  if (typeof value === 'boolean') return value ? 'TRUE' : 'FALSE';
  const text = typeof value === 'object' ? JSON.stringify(value) : String(value);
  return text.length > 32000 ? `${text.slice(0, 32000)}…(ตัด)` : text;
}

/** แถว object → [หัวตาราง, ...แถว] (หัว = คีย์ทั้งหมดตามลำดับที่พบ) */
export function objectsToRows(objects: Record<string, unknown>[]) {
  const headers: string[] = [];
  for (const object of objects)
    for (const key of Object.keys(object)) if (!headers.includes(key)) headers.push(key);
  return [headers, ...objects.map((object) => headers.map((key) => cellValue(object[key])))];
}

const xmlEscape = (text: string) =>
  text
    .replace(/&/g, '&amp;')
    .replace(/</g, '&lt;')
    .replace(/>/g, '&gt;')
    .replace(/"/g, '&quot;')
    // อักขระควบคุมที่ XML ไม่รับ
    // eslint-disable-next-line no-control-regex
    .replace(/[\u0000-\u0008\u000B\u000C\u000E-\u001F]/g, '');

const columnName = (index: number) => {
  let name = '';
  for (let value = index + 1; value > 0; value = Math.floor((value - 1) / 26))
    name = String.fromCharCode(65 + ((value - 1) % 26)) + name;
  return name;
};

/**
 * สร้างไฟล์ .xlsx (แถวแรกตัวหนา · ข้อความแบบ inline) · zipSync = fflate (Deno: npm:fflate · เทสต์: แพ็กเกจ fflate)
 * @param sheets [{ name, rows: (string|number|null)[][] }]
 */
export function buildXlsxBytes(
  sheets: { name: string; rows: (string | number | null)[][] }[],
  zipSync: (files: Record<string, Uint8Array>) => Uint8Array
) {
  const used = new Set<string>();
  const named = sheets.map((sheet) => ({ ...sheet, name: uniqueSheetName(sheet.name, used) }));
  const header = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>';
  const sheetXml = (rows: (string | number | null)[][]) =>
    `${header}<worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><sheetData>${rows
      .map(
        (row, rowIndex) =>
          `<row r="${rowIndex + 1}">${row
            .map((value, columnIndex) => {
              if (value === null || value === undefined || value === '') return '';
              const ref = `${columnName(columnIndex)}${rowIndex + 1}`;
              const style = rowIndex === 0 ? ' s="1"' : '';
              return typeof value === 'number'
                ? `<c r="${ref}"${style}><v>${value}</v></c>`
                : `<c r="${ref}" t="inlineStr"${style}><is><t xml:space="preserve">${xmlEscape(String(value))}</t></is></c>`;
            })
            .join('')}</row>`
      )
      .join('')}</sheetData></worksheet>`;
  const files: Record<string, string> = {
    '[Content_Types].xml': `${header}<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/><Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/><Override PartName="/xl/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml"/>${named
      .map(
        (_, index) =>
          `<Override PartName="/xl/worksheets/sheet${index + 1}.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>`
      )
      .join('')}</Types>`,
    '_rels/.rels': `${header}<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/></Relationships>`,
    'xl/workbook.xml': `${header}<workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"><sheets>${named
      .map(
        (sheet, index) =>
          `<sheet name="${xmlEscape(sheet.name)}" sheetId="${index + 1}" r:id="rId${index + 1}"/>`
      )
      .join('')}</sheets></workbook>`,
    'xl/_rels/workbook.xml.rels': `${header}<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">${named
      .map(
        (_, index) =>
          `<Relationship Id="rId${index + 1}" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet${index + 1}.xml"/>`
      )
      .join(
        ''
      )}<Relationship Id="rId${named.length + 1}" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" Target="styles.xml"/></Relationships>`,
    'xl/styles.xml': `${header}<styleSheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><fonts count="2"><font><sz val="11"/><name val="Tahoma"/></font><font><b/><sz val="11"/><name val="Tahoma"/></font></fonts><fills count="2"><fill><patternFill patternType="none"/></fill><fill><patternFill patternType="gray125"/></fill></fills><borders count="1"><border/></borders><cellStyleXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0"/></cellStyleXfs><cellXfs count="2"><xf numFmtId="0" fontId="0" fillId="0" borderId="0" xfId="0"/><xf numFmtId="0" fontId="1" fillId="0" borderId="0" xfId="0" applyFont="1"/></cellXfs></styleSheet>`,
  };
  named.forEach((sheet, index) => {
    files[`xl/worksheets/sheet${index + 1}.xml`] = sheetXml(sheet.rows);
  });
  return zipSync(
    Object.fromEntries(Object.entries(files).map(([path, text]) => [path, textBytes(text)]))
  );
}

/** ชื่อไฟล์แนบใน Drive · ตัวอย่าง: 'general/receipt/2026-11/a.jpg' → 'general__receipt__2026-11__a.jpg' */
export const attachmentDriveName = (objectName: string) =>
  String(objectName).replace(/\//g, '__').slice(-200);

/** MIME จากนามสกุล (รูป/PDF/อื่น ๆ) */
export function mimeTypeFor(name: string) {
  const extension = String(name).split('.').pop()?.toLowerCase() ?? '';
  return (
    {
      jpg: 'image/jpeg',
      jpeg: 'image/jpeg',
      png: 'image/png',
      webp: 'image/webp',
      heic: 'image/heic',
      pdf: 'application/pdf',
      xlsx: XLSX_MIME,
      gz: GZIP_MIME,
    }[extension] ?? 'application/octet-stream'
  );
}

const DASHBOARD_DEPARTMENTS = [
  'overview',
  'planning',
  'purchasing',
  'warehouse',
  'qc',
  'production',
  'packing',
  'finance',
  'rd',
];

/** ไฟล์รายงานรายเดือน: 1 ชีตต่อรายงาน + ตัวเลข Dashboard ทุกฝ่าย */
async function buildReportsSheets(repository: Repository, monthStart: string) {
  const range = { period_start: monthStart, period_end: monthEnd(monthStart) };
  const reports: [string, string][] = [
    ['ผลิต (Batch ที่ปิด)', 'report_production_batches'],
    ['ของเสีย', 'report_waste'],
    ['ส่งตรงเวลา (วันออกรถ)', 'report_deliveries'],
    ['ใช้สารจริง vs สูตร', 'report_material_usage'],
    ['QC ไม่ผ่าน', 'report_qc_failures'],
  ];
  const sheets = [];
  let rowCount = 0;
  for (const [name, functionName] of reports) {
    const rows = (await repository.callFunction(functionName, range)) ?? [];
    rowCount += rows.length;
    sheets.push({ name, rows: rows.length ? objectsToRows(rows) : [['ไม่มีข้อมูลในเดือนนี้']] });
  }
  const movements = await repository.loadStockMovements(range.period_start, range.period_end);
  rowCount += movements.length;
  sheets.push({
    name: 'สต็อกเคลื่อนไหว',
    rows: movements.length ? objectsToRows(movements) : [['ไม่มีข้อมูลในเดือนนี้']],
  });
  const dashboardRows: (string | number | null)[][] = [['ฝ่าย', 'ตัวชี้วัด', 'ค่า']];
  for (const department of DASHBOARD_DEPARTMENTS) {
    const data = (await repository.callFunction(`dashboard_${department}`, range)) ?? {};
    for (const [key, value] of Object.entries(data.kpis ?? {}))
      dashboardRows.push([department, key, cellValue(value)]);
  }
  sheets.push({ name: 'ตัวเลข Dashboard', rows: dashboardRows });
  return {
    sheets: [
      {
        name: 'สารบัญ',
        rows: [
          [`รายงานเดือน ${monthStart.slice(0, 7)}`],
          ['ช่วง', `${range.period_start} ถึง ${range.period_end}`],
          ['สร้างเมื่อ', new Date().toISOString()],
          ...sheets.map((sheet) => ['ชีต', sheet.name]),
        ],
      },
      ...sheets,
    ],
    rowCount,
  };
}

/** สูตร/BOM ทุกเวอร์ชัน: ชื่อสารจริง + % สูตร (โฟลเดอร์ไม่แชร์เท่านั้น) */
async function buildBomSheets(repository: Repository) {
  const boms = await repository.loadBoms();
  const items = await repository.loadBomItems();
  const bomById = new Map(boms.map((bom: any) => [bom.id, bom]));
  const itemRows = items
    .map((item: any) => ({ item, bom: bomById.get(item.bom_id) as any }))
    .sort(
      (first: any, second: any) =>
        String(first.bom?.sku_code).localeCompare(String(second.bom?.sku_code)) ||
        (first.bom?.version ?? 0) - (second.bom?.version ?? 0) ||
        (first.item.sort_order ?? 0) - (second.item.sort_order ?? 0)
    )
    .map(({ item, bom }: any) => [
      bom?.sku_code ?? '',
      bom?.sku_name ?? '',
      bom?.version ?? null,
      bom?.status ?? '',
      item.material_code,
      item.material_name ?? '',
      item.usage_basis,
      item.packaging_level ?? '',
      cellValue(item.quantity === null ? null : Number(item.quantity)),
      item.stock_unit ?? '',
      cellValue(item.formula_percentage === null ? null : Number(item.formula_percentage)),
      item.notes ?? '',
    ]);
  return {
    sheets: [
      {
        name: 'BOM ทุกเวอร์ชัน',
        rows: objectsToRows(
          boms.map((bom: any) => ({
            sku_code: bom.sku_code,
            sku_name: bom.sku_name,
            version: bom.version,
            status: bom.status,
            batch_size: bom.batch_size,
            batch_unit: bom.batch_unit,
            output_base_units_per_batch: bom.output_base_units_per_batch,
            loss_allowance_percent: bom.loss_allowance_percent,
            activated_at: bom.activated_at,
            notes: bom.notes,
          }))
        ),
      },
      {
        name: 'สูตร (ชื่อจริง + %)',
        rows: [
          [
            'SKU',
            'ชื่อสินค้า',
            'เวอร์ชัน',
            'สถานะ',
            'Code สาร',
            'ชื่อสารจริง',
            'ฐานการใช้',
            'ระดับบรรจุ',
            'ปริมาณ',
            'หน่วย',
            '% สูตร',
            'หมายเหตุ',
          ],
          ...itemRows,
        ],
      },
    ],
    rowCount: itemRows.length,
  };
}

/** สำรองข้อมูลทั้งระบบ: สารบัญ + 1 ชีตต่อตาราง (อ่านทีละ 1,000 แถว) */
async function buildBackupSheets(repository: Repository) {
  const tables = await repository.listBackupTables();
  const sheets = [];
  const index: (string | number | null)[][] = [['ตาราง', 'จำนวนแถว']];
  let rowCount = 0;
  for (const table of tables) {
    const rows: Record<string, unknown>[] = [];
    for (let offset = 0; ; offset += BACKUP_PAGE_SIZE) {
      const page = (await repository.backupRows(table, offset, BACKUP_PAGE_SIZE)) ?? [];
      rows.push(...page);
      if (page.length < BACKUP_PAGE_SIZE) break;
    }
    rowCount += rows.length;
    index.push([table, rows.length]);
    sheets.push({ name: table, rows: rows.length ? objectsToRows(rows) : [['(ว่าง)']] });
  }
  return {
    sheets: [
      {
        name: 'สารบัญ',
        rows: [
          ['สำรองข้อมูล ERP Evoprime ทั้งระบบ (ไม่รวม audit_log — อยู่ในโฟลเดอร์ audit-log)'],
          ['สร้างเมื่อ', new Date().toISOString()],
          [],
          ...index,
        ],
      },
      ...sheets,
    ],
    rowCount,
  };
}

const MONTHLY_BUILDERS = {
  reports: (repository: Repository, monthStart: string) =>
    buildReportsSheets(repository, monthStart),
  bom_formulas: (repository: Repository) => buildBomSheets(repository),
  backup: (repository: Repository) => buildBackupSheets(repository),
};
const MONTHLY_FILE_PREFIX = { reports: 'reports', bom_formulas: 'bom-formulas', backup: 'backup' };

/**
 * เก็บถาวรรายเดือน: รายงาน → สูตร → สำรองข้อมูล (เดือนละครั้งต่อชนิด) → audit ค้าง → ไฟล์แนบทีละชุด
 * ชนิดใดล้ม = บันทึกสาเหตุแล้วทำชนิดถัดไป (วันถัดไปลองใหม่)
 */
async function runMonthlyArchive(
  repository: Repository,
  fetchImpl: typeof fetch,
  environment: Record<string, string | undefined>,
  zipSync: (files: Record<string, Uint8Array>) => Uint8Array,
  monthStart: string
) {
  const access = await resolveAccess(fetchImpl, environment);
  const root = await ensureArchiveRootFolder(
    fetchImpl,
    access.token,
    repository,
    environment,
    access.mode
  );
  const folderCache = new Map<string, string>();
  const folderPath = async (names: string[]) => {
    let parentId = root.id;
    let key = '';
    for (const name of names) {
      key += `/${name}`;
      if (!folderCache.has(key))
        folderCache.set(
          key,
          (await ensureFolder(fetchImpl, access.token, parentId, name, access.mode)).id
        );
      parentId = folderCache.get(key) as string;
    }
    return parentId;
  };
  const summary: Record<string, unknown> = { month: monthStart.slice(0, 7) };
  for (const kind of ['reports', 'bom_formulas', 'backup'] as const) {
    const existing = await repository.loadArchiveFile(monthStart, kind);
    if (existing?.drive_file_id) {
      summary[kind] = 'มีแล้ว';
      continue;
    }
    const fileName = `${MONTHLY_FILE_PREFIX[kind]}-${monthStart.slice(0, 7)}.xlsx`;
    try {
      const built = await MONTHLY_BUILDERS[kind](repository, monthStart);
      const bytes = buildXlsxBytes(built.sheets, zipSync);
      const folderId = await folderPath([MONTHLY_FOLDERS[kind]]);
      const file = await uploadFile(
        fetchImpl,
        access.token,
        folderId,
        fileName,
        bytes,
        access.mode
      );
      await repository.saveArchiveFile({
        period_month: monthStart,
        kind,
        file_name: fileName,
        row_count: built.rowCount,
        drive_file_id: file.id,
        drive_file_url: file.webViewLink ?? `https://drive.google.com/file/d/${file.id}`,
        uploaded_at: new Date().toISOString(),
        error: null,
      });
      summary[kind] = `อัปโหลด ${fileName}`;
    } catch (error) {
      const message = String((error as Error)?.message ?? error).slice(0, 500);
      await repository.saveArchiveFile({
        period_month: monthStart,
        kind,
        file_name: fileName,
        error: message,
      });
      summary[kind] = `ไม่สำเร็จ: ${message}`;
    }
  }
  const audit = await uploadPendingAuditArchives(repository, fetchImpl, access, root.id);
  summary.audit_uploaded = audit.uploaded;
  summary.audit_failed = audit.failed.length;
  const candidates = await repository.attachmentCandidates(MAX_ATTACHMENTS_PER_RUN);
  let attachmentsUploaded = 0;
  let attachmentsFailed = 0;
  for (const candidate of candidates) {
    const month = String(candidate.object_created_at ?? '').slice(0, 7) || 'ไม่ทราบเดือน';
    try {
      const bytes = await repository.downloadObject(candidate.bucket_id, candidate.object_name);
      const folderId = await folderPath([MONTHLY_FOLDERS.attachments, month, candidate.bucket_id]);
      const file = await uploadFile(
        fetchImpl,
        access.token,
        folderId,
        attachmentDriveName(candidate.object_name),
        bytes,
        access.mode,
        mimeTypeFor(candidate.object_name)
      );
      await repository.saveAttachment({
        bucket_id: candidate.bucket_id,
        object_name: candidate.object_name,
        object_created_at: candidate.object_created_at ?? null,
        drive_file_id: file.id,
        drive_file_url: file.webViewLink ?? `https://drive.google.com/file/d/${file.id}`,
        uploaded_at: new Date().toISOString(),
        error: null,
      });
      attachmentsUploaded += 1;
    } catch (error) {
      attachmentsFailed += 1;
      await repository.saveAttachmentFailure(
        candidate,
        String((error as Error)?.message ?? error).slice(0, 500)
      );
    }
  }
  summary.attachments_uploaded = attachmentsUploaded;
  summary.attachments_failed = attachmentsFailed;
  summary.attachments_more = candidates.length === MAX_ATTACHMENTS_PER_RUN;
  summary.folder_url = root.webViewLink ?? `https://drive.google.com/drive/folders/${root.id}`;
  return jsonResponse(200, summary);
}

/** ตรรกะหลัก (ไม่ผูกกับ Deno) */
export async function handleDriveSyncRequest(
  request: Request,
  {
    repository,
    fetchImpl,
    environment,
    zipSync,
    now = () => new Date(),
  }: {
    repository: Repository;
    fetchImpl: typeof fetch;
    environment: Record<string, string | undefined>;
    zipSync?: (files: Record<string, Uint8Array>) => Uint8Array;
    now?: () => Date;
  }
) {
  if (request.method === 'OPTIONS')
    return new Response(null, { status: 204, headers: CORS_HEADERS });
  if (request.method !== 'POST') return jsonResponse(405, { error: 'ใช้ได้เฉพาะ POST' });
  let body: Record<string, any> = {};
  try {
    body = await request.json();
  } catch {
    body = {};
  }
  const cronSecret = request.headers.get('x-cron-secret') ?? '';
  const isCron = Boolean(environment.CRON_SECRET) && cronSecret === environment.CRON_SECRET;
  // เก็บถาวร: ผู้บริหาร หรือระบบ (audit-archive/cron)
  if (body.action === 'archive' || body.action === 'monthly') {
    if (!isCron) {
      const userToken = (request.headers.get('Authorization') ?? '').replace(/^Bearer\s+/i, '');
      const archiveUser = userToken ? await repository.getUser(userToken) : null;
      if (!archiveUser) return jsonResponse(401, { error: 'กรุณาเข้าสู่ระบบ' });
      const archiveProfile = await repository.getProfile(archiveUser.id);
      if (archiveProfile?.position_code === 'developer')
        return jsonResponse(403, { error: 'บัญชีผู้พัฒนาระบบดูได้อย่างเดียว' });
      if (!archiveProfile?.is_active || archiveProfile.position_code !== 'executive')
        return jsonResponse(403, { error: 'อัปโหลดไฟล์เก็บถาวรได้เฉพาะผู้บริหาร' });
    }
    try {
      if (body.action === 'archive')
        return await syncAuditArchives(repository, fetchImpl, environment);
      // เดือนที่ระบุ (ผู้บริหารทำย้อนหลัง) หรือเดือนที่แล้ว
      const monthStart = /^\d{4}-\d{2}-01$/.test(String(body.period_month ?? ''))
        ? String(body.period_month)
        : previousMonthStart(thaiTodayKey(now()));
      if (!zipSync) throw new Error('ไม่มีตัวสร้างไฟล์ Excel (zipSync)');
      return await runMonthlyArchive(repository, fetchImpl, environment, zipSync, monthStart);
    } catch (error) {
      return jsonResponse(502, { error: String((error as Error)?.message ?? error).slice(0, 500) });
    }
  }
  const token = (request.headers.get('Authorization') ?? '').replace(/^Bearer\s+/i, '');
  const user = token ? await repository.getUser(token) : null;
  if (!user) return jsonResponse(401, { error: 'กรุณาเข้าสู่ระบบ' });
  const profile = await repository.getProfile(user.id);
  // ชุด 28: ผู้พัฒนาระบบ = อ่านอย่างเดียว (ตรวจตำแหน่งจริง)
  if (profile?.position_code === 'developer')
    return jsonResponse(403, { error: 'บัญชีผู้พัฒนาระบบดูได้อย่างเดียว' });
  // ชุด 27: อัปโหลดไฟล์เดือนที่ปิดแล้ว = ผู้บริหาร + บัญชีทั้ง 2 ระดับ (ปิดเดือนเองต้องเป็นหัวหน้าบัญชี — ฐานข้อมูลตรวจ)
  if (
    !profile?.is_active ||
    !['executive', 'finance', 'chief_accountant'].includes(profile.position_code ?? '')
  )
    return jsonResponse(403, { error: 'อัปโหลด Google Drive ได้เฉพาะผู้บริหาร/บัญชี' });
  const periodMonth = String(body.period_month ?? '');
  if (!/^\d{4}-\d{2}-01$/.test(periodMonth))
    return jsonResponse(400, { error: 'ระบุเดือน (period_month รูปแบบ 2026-11-01)' });
  const period = await repository.loadPeriod(periodMonth);
  if (!period || period.status !== 'closed')
    return jsonResponse(400, { error: 'เดือนนี้ยังไม่ได้ปิด' });
  try {
    const files = await repository.loadFiles(period.id, period.close_count);
    if (!files.length) throw new Error('ไม่พบไฟล์ของเดือนนี้');
    const { token: accessToken, mode } = await resolveAccess(fetchImpl, environment);
    const root = await ensureRootFolder(fetchImpl, accessToken, repository, environment);
    const folder = await ensureFolder(
      fetchImpl,
      accessToken,
      root.id,
      driveFolderName(periodMonth, period.close_count),
      mode
    );
    for (const file of files) {
      const bytes = await repository.downloadFile(file.storage_path);
      const uploaded = await uploadFile(
        fetchImpl,
        accessToken,
        folder.id,
        file.file_name,
        bytes,
        mode
      );
      await repository.updateFile(file.id, {
        drive_file_id: uploaded.id,
        drive_file_url: uploaded.webViewLink ?? null,
      });
    }
    await repository.updatePeriod(period.id, {
      drive_folder_id: folder.id,
      drive_folder_url: folder.webViewLink ?? `https://drive.google.com/drive/folders/${folder.id}`,
      drive_synced_at: new Date().toISOString(),
      drive_error: null,
    });
    return jsonResponse(200, {
      folder_url: folder.webViewLink ?? `https://drive.google.com/drive/folders/${folder.id}`,
      root_folder_url: root.webViewLink ?? null,
      uploaded: files.length,
    });
  } catch (error) {
    const message = String((error as Error)?.message ?? error).slice(0, 500);
    await repository.updatePeriod(period.id, { drive_error: message });
    return jsonResponse(502, { error: message });
  }
}

/** ต่อฐานข้อมูล/Storage ผ่าน Supabase client (service role) */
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
    async loadPeriod(periodMonth) {
      return check(
        await admin
          .from('accounting_periods')
          .select('*')
          .eq('period_month', periodMonth)
          .maybeSingle()
      );
    },
    async loadFiles(periodId, round) {
      return check(
        await admin
          .from('accounting_period_files')
          .select('*')
          .eq('accounting_period_id', periodId)
          .eq('close_round', round)
          .order('created_at')
      );
    },
    async downloadFile(path) {
      const { data, error } = await admin.storage.from('accounting-exports').download(path);
      if (error) throw new Error(`อ่านไฟล์ ${path} ไม่สำเร็จ: ${error.message}`);
      return new Uint8Array(await data.arrayBuffer());
    },
    async updatePeriod(id, values) {
      check(await admin.from('accounting_periods').update(values).eq('id', id));
    },
    async updateFile(id, values) {
      check(await admin.from('accounting_period_files').update(values).eq('id', id));
    },
    async loadDriveRoot() {
      const row = check(
        await admin
          .from('accounting_settings')
          .select('drive_root_folder_id')
          .limit(1)
          .maybeSingle()
      );
      return { id: row?.drive_root_folder_id ?? null };
    },
    async saveDriveRoot(id, url) {
      check(
        await admin
          .from('accounting_settings')
          .update({ drive_root_folder_id: id, drive_root_folder_url: url })
          .eq('singleton', true)
      );
    },
    async loadArchiveRoot() {
      const row = check(
        await admin.from('system_settings').select('drive_archive_folder_id').limit(1).maybeSingle()
      );
      return { id: row?.drive_archive_folder_id ?? null };
    },
    async saveArchiveRoot(id, url) {
      check(
        await admin
          .from('system_settings')
          .update({ drive_archive_folder_id: id, drive_archive_folder_url: url })
          .eq('singleton', true)
      );
    },
    async loadPendingArchives(limit) {
      return check(
        await admin
          .from('audit_log_archives')
          .select('id, archive_month, storage_path')
          .is('drive_file_id', null)
          .order('archive_month')
          .limit(limit)
      );
    },
    async downloadArchive(path) {
      const { data, error } = await admin.storage.from('audit-archives').download(path);
      if (error) throw new Error(`อ่านไฟล์เก็บถาวร ${path} ไม่สำเร็จ: ${error.message}`);
      return new Uint8Array(await data.arrayBuffer());
    },
    async updateArchive(id, values) {
      check(await admin.from('audit_log_archives').update(values).eq('id', id));
    },
    async loadArchiveFile(periodMonth, kind) {
      return check(
        await admin
          .from('drive_archive_files')
          .select('*')
          .eq('period_month', periodMonth)
          .eq('kind', kind)
          .maybeSingle()
      );
    },
    async saveArchiveFile(row) {
      check(
        await admin.from('drive_archive_files').upsert(row, { onConflict: 'period_month,kind' })
      );
    },
    async callFunction(name, args) {
      return check(await admin.rpc(name, args));
    },
    async loadStockMovements(start, end) {
      const rows = [];
      for (let offset = 0; ; offset += 1000) {
        const page = check(
          await admin
            .from('v_stock_movement_report')
            .select('*')
            .gte('created_at', `${start}T00:00:00+07:00`)
            .lte('created_at', `${end}T23:59:59.999+07:00`)
            .order('created_at')
            .range(offset, offset + 999)
        );
        rows.push(...page);
        if (page.length < 1000) break;
      }
      return rows;
    },
    async loadBoms() {
      const rows = check(
        await admin.from('boms').select('*, skus(code, name)').order('created_at')
      );
      return rows.map((row: any) => ({
        ...row,
        sku_code: row.skus?.code,
        sku_name: row.skus?.name,
      }));
    },
    async loadBomItems() {
      const rows = [];
      for (let offset = 0; ; offset += 1000) {
        const page = check(
          await admin
            .from('v_bom_items')
            .select('*')
            .order('id')
            .range(offset, offset + 999)
        );
        rows.push(...page);
        if (page.length < 1000) break;
      }
      return rows;
    },
    async listBackupTables() {
      return (check(await admin.rpc('drive_backup_tables')) ?? []).map((row: any) =>
        typeof row === 'string' ? row : Object.values(row)[0]
      );
    },
    async backupRows(table, offset, limit) {
      return check(
        await admin.rpc('drive_backup_rows', {
          target_table: table,
          row_offset: offset,
          row_limit: limit,
        })
      );
    },
    async attachmentCandidates(limit) {
      return check(await admin.rpc('drive_attachment_candidates', { max_rows: limit })) ?? [];
    },
    async downloadObject(bucket, path) {
      const { data, error } = await admin.storage.from(bucket).download(path);
      if (error) throw new Error(`อ่านไฟล์ ${bucket}/${path} ไม่สำเร็จ: ${error.message}`);
      return new Uint8Array(await data.arrayBuffer());
    },
    async saveAttachment(row) {
      check(
        await admin
          .from('drive_archive_attachments')
          .upsert(row, { onConflict: 'bucket_id,object_name' })
      );
    },
    async saveAttachmentFailure(candidate, message) {
      const existing = check(
        await admin
          .from('drive_archive_attachments')
          .select('attempts')
          .eq('bucket_id', candidate.bucket_id)
          .eq('object_name', candidate.object_name)
          .maybeSingle()
      );
      check(
        await admin.from('drive_archive_attachments').upsert(
          {
            bucket_id: candidate.bucket_id,
            object_name: candidate.object_name,
            object_created_at: candidate.object_created_at ?? null,
            attempts: (existing?.attempts ?? 0) + 1,
            error: message,
          },
          { onConflict: 'bucket_id,object_name' }
        )
      );
    },
  };
}

// ---------- ส่วนที่ทำงานบน Supabase (Deno) เท่านั้น ----------
declare const Deno: any;
if (typeof Deno !== 'undefined') {
  const { createClient } = await import('npm:@supabase/supabase-js@2');
  const { zipSync } = await import('npm:fflate@0.8.2');
  const admin = createClient(
    Deno.env.get('SUPABASE_URL'),
    Deno.env.get('SUPABASE_SERVICE_ROLE_KEY'),
    {
      auth: { autoRefreshToken: false, persistSession: false },
    }
  );
  const repository = createSupabaseRepository(admin);
  Deno.serve((request: Request) =>
    handleDriveSyncRequest(request, {
      repository,
      fetchImpl: fetch,
      environment: Deno.env.toObject(),
      zipSync,
    })
  );
}
