/** เทสต์ Edge Function drive-sync ด้วย Google/ฐานข้อมูลปลอม — ลายเซ็น JWT ตรวจด้วยกุญแจจริงที่สร้างในเทสต์ */
import { createVerify, generateKeyPairSync } from 'node:crypto';
import { describe, expect, it, vi } from 'vitest';
import {
  auditArchiveFileName,
  buildMultipartBody,
  buildServiceAccountJwt,
  driveFolderName,
  handleDriveSyncRequest,
  parseServiceAccount,
} from '../../supabase/functions/drive-sync/index.ts';

const { privateKey, publicKey } = generateKeyPairSync('rsa', { modulusLength: 2048 });
const SERVICE_ACCOUNT = {
  client_email: 'erp-drive@evoprime.iam.gserviceaccount.com',
  private_key: privateKey.export({ type: 'pkcs8', format: 'pem' }),
};
const ENVIRONMENT = {
  GOOGLE_SERVICE_ACCOUNT_JSON: JSON.stringify(SERVICE_ACCOUNT),
  GOOGLE_DRIVE_FOLDER_ID: 'root-folder',
};
const decode = (part) =>
  JSON.parse(Buffer.from(part.replace(/-/g, '+').replace(/_/g, '/'), 'base64').toString('utf8'));

describe('ตัวช่วย Google Drive', () => {
  it('ชื่อโฟลเดอร์ต่อเดือน/รอบ', () => {
    expect(driveFolderName('2026-11-01', 1)).toBe('2026-11');
    expect(driveFolderName('2026-11-01', 2)).toBe('2026-11 รอบ 2');
  });
  it('JWT RS256 เซ็นถูก · scope Drive · หมดอายุ 1 ชม.', async () => {
    const jwt = await buildServiceAccountJwt(SERVICE_ACCOUNT, 1700000000);
    const [header, claims, signature] = jwt.split('.');
    expect(decode(header)).toEqual({ alg: 'RS256', typ: 'JWT' });
    expect(decode(claims)).toMatchObject({
      iss: SERVICE_ACCOUNT.client_email,
      scope: 'https://www.googleapis.com/auth/drive',
      aud: 'https://oauth2.googleapis.com/token',
      exp: 1700003600,
    });
    const verifier = createVerify('RSA-SHA256');
    verifier.update(`${header}.${claims}`);
    expect(
      verifier.verify(
        publicKey,
        Buffer.from(signature.replace(/-/g, '+').replace(/_/g, '/'), 'base64')
      )
    ).toBe(true);
  });
  it('อ่าน secret service account', () => {
    expect(() => parseServiceAccount(undefined)).toThrow('GOOGLE_SERVICE_ACCOUNT_JSON');
    expect(() => parseServiceAccount('{')).toThrow('ไม่ใช่ JSON');
    expect(() => parseServiceAccount('{"client_email":"a"}')).toThrow('private_key');
  });
  it('multipart: metadata + ไฟล์', () => {
    const body = buildMultipartBody(
      { name: 'a.xlsx' },
      new Uint8Array([1, 2, 3]),
      'application/x',
      'B'
    );
    const text = Buffer.from(body).toString('latin1');
    expect(text.startsWith('--B\r\nContent-Type: application/json')).toBe(true);
    expect(text).toContain('{"name":"a.xlsx"}');
    expect(text.endsWith('\r\n--B--')).toBe(true);
    expect(body.length).toBe(Buffer.byteLength(text, 'latin1'));
  });
});

function createRepository({ position = 'finance', status = 'closed' } = {}) {
  const state = { periodUpdates: [], fileUpdates: [] };
  return {
    state,
    getUser: async (token) => (token === 'user-token' ? { id: 'u1' } : null),
    getProfile: async () => ({ is_active: true, position_code: position }),
    loadPeriod: async () => ({ id: 'p1', status, close_count: 2 }),
    loadFiles: async () => [
      {
        id: 'f1',
        file_name: 'FlowAccount-Sales-2026-11.xlsx',
        storage_path: 'FlowAccount/2026-11/round-2/FlowAccount-Sales-2026-11.xlsx',
      },
      {
        id: 'f2',
        file_name: 'Report-Cash-2026-11.xlsx',
        storage_path: 'FlowAccount/2026-11/round-2/Report-Cash-2026-11.xlsx',
      },
    ],
    downloadFile: async () => new Uint8Array([80, 75]),
    updatePeriod: async (id, values) => state.periodUpdates.push(values),
    updateFile: async (id, values) => state.fileUpdates.push({ id, ...values }),
    loadDriveRoot: async () => ({ id: state.rootId ?? null }),
    saveDriveRoot: async (id, url) => {
      state.rootId = id;
      state.rootUrl = url;
    },
  };
}

/** Google ปลอม: token · ค้นหา (โฟลเดอร์ยังไม่มี · ไฟล์ Sales มีแล้ว) · สร้าง · อัปโหลด/อัปเดต */
function googleFetch({ failUpload = false } = {}) {
  return vi.fn(async (url, init = {}) => {
    const json = (body, status = 200) => new Response(JSON.stringify(body), { status });
    if (url.startsWith('https://oauth2.googleapis.com/token'))
      return json({ access_token: 'g-token' });
    if (url.includes('/drive/v3/files?q=')) {
      const query = decodeURIComponent(url.split('q=')[1].split('&')[0]);
      if (query.includes("name = 'FlowAccount-Sales-2026-11.xlsx'"))
        return json({ files: [{ id: 'existing-sales' }] });
      return json({ files: [] });
    }
    if (url.includes('/drive/v3/files?supportsAllDrives'))
      return json({
        id: 'folder-1',
        webViewLink: 'https://drive.google.com/drive/folders/folder-1',
      });
    if (failUpload) return new Response('quota', { status: 403 });
    if (init.method === 'PATCH')
      return json({
        id: 'existing-sales',
        webViewLink: 'https://drive.google.com/file/d/existing-sales',
      });
    return json({ id: 'new-file', webViewLink: 'https://drive.google.com/file/d/new-file' });
  });
}

const call = (body, token = 'user-token') =>
  new Request('https://x.supabase.co/functions/v1/drive-sync', {
    method: 'POST',
    headers: { Authorization: `Bearer ${token}`, 'Content-Type': 'application/json' },
    body: JSON.stringify(body),
  });

describe('อัปโหลดไฟล์ปิดเดือน', () => {
  it('สร้างโฟลเดอร์ "2026-11 รอบ 2" · ไฟล์ชื่อซ้ำ = อัปเดต · บันทึกลิงก์', async () => {
    const repository = createRepository();
    const fetchImpl = googleFetch();
    const response = await handleDriveSyncRequest(call({ period_month: '2026-11-01' }), {
      repository,
      fetchImpl,
      environment: ENVIRONMENT,
    });
    expect(response.status).toBe(200);
    expect(await response.json()).toEqual({
      folder_url: 'https://drive.google.com/drive/folders/folder-1',
      root_folder_url: null,
      uploaded: 2,
    });
    const createFolder = fetchImpl.mock.calls.find(([url]) =>
      url.includes('/drive/v3/files?supportsAllDrives')
    );
    expect(JSON.parse(createFolder[1].body)).toEqual({
      name: '2026-11 รอบ 2',
      mimeType: 'application/vnd.google-apps.folder',
      parents: ['root-folder'],
    });
    expect(
      fetchImpl.mock.calls.some(
        ([url, init]) =>
          url.includes('/files/existing-sales?uploadType=media') && init.method === 'PATCH'
      )
    ).toBe(true);
    expect(fetchImpl.mock.calls.some(([url]) => url.includes('uploadType=multipart'))).toBe(true);
    expect(
      fetchImpl.mock.calls.every(
        ([url, init]) => url.includes('oauth2') || init?.headers?.Authorization === 'Bearer g-token'
      )
    ).toBe(true);
    expect(repository.state.fileUpdates.map((row) => row.drive_file_id)).toEqual([
      'existing-sales',
      'new-file',
    ]);
    expect(repository.state.periodUpdates.at(-1)).toMatchObject({
      drive_folder_id: 'folder-1',
      drive_error: null,
    });
  });
  it('Google ปฏิเสธ → 502 + บันทึกข้อผิดพลาด', async () => {
    const repository = createRepository();
    const response = await handleDriveSyncRequest(call({ period_month: '2026-11-01' }), {
      repository,
      fetchImpl: googleFetch({ failUpload: true }),
      environment: ENVIRONMENT,
    });
    expect(response.status).toBe(502);
    expect(repository.state.periodUpdates.at(-1).drive_error).toContain('403');
  });
  it('สิทธิ์และข้อมูลที่ส่งมา', async () => {
    const run = (request, repository = createRepository()) =>
      handleDriveSyncRequest(request, {
        repository,
        fetchImpl: googleFetch(),
        environment: ENVIRONMENT,
      });
    expect((await run(call({ period_month: '2026-11-01' }, 'bad'))).status).toBe(401);
    expect(
      (await run(call({ period_month: '2026-11-01' }), createRepository({ position: 'packing' })))
        .status
    ).toBe(403);
    // ผู้พัฒนาระบบ (ชุด 28) = อ่านอย่างเดียว
    const developerResponse = await run(
      call({ period_month: '2026-11-01' }),
      createRepository({ position: 'developer' })
    );
    expect(developerResponse.status).toBe(403);
    expect((await developerResponse.json()).error).toBe('บัญชีผู้พัฒนาระบบดูได้อย่างเดียว');
    expect((await run(call({ period_month: '2026-11' }))).status).toBe(400);
    expect(
      (await run(call({ period_month: '2026-11-01' }), createRepository({ status: 'reopened' })))
        .status
    ).toBe(400);
    const missing = await handleDriveSyncRequest(call({ period_month: '2026-11-01' }), {
      repository: createRepository(),
      fetchImpl: googleFetch(),
      environment: {},
    });
    expect(missing.status).toBe(502);
    expect((await missing.json()).error).toContain('ยังไม่ได้ตั้งค่า Google Drive');
  });
});

describe('แบบ Gmail ธรรมดา (OAuth refresh token · คำตอบ PR #24 ข้อ 1)', () => {
  const OAUTH = {
    GOOGLE_OAUTH_CLIENT_ID: 'client',
    GOOGLE_OAUTH_CLIENT_SECRET: 'secret',
    GOOGLE_OAUTH_REFRESH_TOKEN: 'refresh',
  };
  /** Google ปลอม: token จาก refresh · โฟลเดอร์หลักที่จำไว้ถูกลบ (trashed) · สร้างโฟลเดอร์ใหม่ */
  function oauthFetch({ savedTrashed = false } = {}) {
    let created = 0;
    return vi.fn(async (url, init = {}) => {
      const json = (body, status = 200) => new Response(JSON.stringify(body), { status });
      if (url.startsWith('https://oauth2.googleapis.com/token')) {
        const params = new URLSearchParams(init.body);
        return params.get('grant_type') === 'refresh_token' &&
          params.get('refresh_token') === 'refresh'
          ? json({ access_token: 'o-token' })
          : json({ error: 'invalid_grant' }, 400);
      }
      if (url.includes('/drive/v3/files/saved-root?'))
        return json({ id: 'saved-root', trashed: savedTrashed });
      if (url.includes('/drive/v3/files?q=')) return json({ files: [] });
      if (url.includes('/drive/v3/files?supportsAllDrives')) {
        created += 1;
        return json({
          id: `folder-${created}`,
          webViewLink: `https://drive.google.com/drive/folders/folder-${created}`,
        });
      }
      return json({ id: 'file', webViewLink: 'https://drive.google.com/file/d/file' });
    });
  }
  it('ครั้งแรก: ระบบสร้างโฟลเดอร์หลักใน "ไดรฟ์ของฉัน" แล้วจำไว้ · ค้นแบบไดรฟ์ของตัวเอง', async () => {
    const repository = createRepository();
    const fetchImpl = oauthFetch();
    const response = await handleDriveSyncRequest(call({ period_month: '2026-11-01' }), {
      repository,
      fetchImpl,
      environment: OAUTH,
    });
    expect(response.status).toBe(200);
    const body = await response.json();
    expect(body.root_folder_url).toBe('https://drive.google.com/drive/folders/folder-1');
    const creations = fetchImpl.mock.calls
      .filter(([url]) => url.includes('/drive/v3/files?supportsAllDrives'))
      .map(([, init]) => JSON.parse(init.body));
    expect(creations[0]).toEqual({
      name: 'ERP Evoprime – FlowAccount',
      mimeType: 'application/vnd.google-apps.folder',
    });
    expect(creations[1]).toMatchObject({ name: '2026-11 รอบ 2', parents: ['folder-1'] });
    expect(repository.state.rootId).toBe('folder-1');
    const searches = fetchImpl.mock.calls.filter(([url]) => url.includes('/drive/v3/files?q='));
    expect(searches.every(([url]) => !url.includes('corpora=allDrives'))).toBe(true);
    expect(
      fetchImpl.mock.calls.every(
        ([url, init]) => url.includes('oauth2') || init?.headers?.Authorization === 'Bearer o-token'
      )
    ).toBe(true);
  });
  it('โฟลเดอร์หลักที่จำไว้ยังอยู่ → ใช้เดิม · ถูกลบลงถังขยะ → สร้างใหม่', async () => {
    const kept = createRepository();
    kept.state.rootId = 'saved-root';
    const fetchKept = oauthFetch();
    await handleDriveSyncRequest(call({ period_month: '2026-11-01' }), {
      repository: kept,
      fetchImpl: fetchKept,
      environment: OAUTH,
    });
    const createdKept = fetchKept.mock.calls
      .filter(([url]) => url.includes('/drive/v3/files?supportsAllDrives'))
      .map(([, init]) => JSON.parse(init.body));
    expect(createdKept).toEqual([
      {
        name: '2026-11 รอบ 2',
        mimeType: 'application/vnd.google-apps.folder',
        parents: ['saved-root'],
      },
    ]);
    const trashed = createRepository();
    trashed.state.rootId = 'saved-root';
    await handleDriveSyncRequest(call({ period_month: '2026-11-01' }), {
      repository: trashed,
      fetchImpl: oauthFetch({ savedTrashed: true }),
      environment: OAUTH,
    });
    expect(trashed.state.rootId).toBe('folder-1');
  });
  it('ตั้ง secret ไม่ครบ / refresh token ใช้ไม่ได้ → บอกสาเหตุ', async () => {
    const partial = await handleDriveSyncRequest(call({ period_month: '2026-11-01' }), {
      repository: createRepository(),
      fetchImpl: oauthFetch(),
      environment: { GOOGLE_OAUTH_REFRESH_TOKEN: 'refresh' },
    });
    expect((await partial.json()).error).toContain('GOOGLE_OAUTH_CLIENT_ID');
    const revoked = await handleDriveSyncRequest(call({ period_month: '2026-11-01' }), {
      repository: createRepository(),
      fetchImpl: oauthFetch(),
      environment: { ...OAUTH, GOOGLE_OAUTH_REFRESH_TOKEN: 'old' },
    });
    expect(revoked.status).toBe(502);
    expect((await revoked.json()).error).toContain('refresh token');
  });
});

describe('โฟลเดอร์เก็บถาวร (คำตอบ PR #26 ข้อ 5)', () => {
  const OAUTH = {
    GOOGLE_OAUTH_CLIENT_ID: 'client',
    GOOGLE_OAUTH_CLIENT_SECRET: 'secret',
    GOOGLE_OAUTH_REFRESH_TOKEN: 'refresh',
    CRON_SECRET: 'cron',
  };
  function archiveRepository({ position = 'executive', pending = 2 } = {}) {
    const repository = createRepository({ position });
    repository.state.archiveUpdates = [];
    repository.loadArchiveRoot = async () => ({ id: repository.state.archiveRootId ?? null });
    repository.saveArchiveRoot = async (id, url) => {
      repository.state.archiveRootId = id;
      repository.state.archiveRootUrl = url;
    };
    repository.loadPendingArchives = async () =>
      [
        { id: 'a1', archive_month: '2019-11-01', storage_path: 'audit/2019-11.jsonl.gz' },
        { id: 'a2', archive_month: '2019-12-01', storage_path: 'audit/2019-12.jsonl.gz' },
      ].slice(0, pending);
    repository.downloadArchive = async (path) => {
      if (path.includes('2019-12')) throw new Error('ไม่พบไฟล์');
      return new Uint8Array([31, 139]);
    };
    repository.updateArchive = async (id, values) =>
      repository.state.archiveUpdates.push({ id, ...values });
    return repository;
  }
  const fetchFor = () => {
    let created = 0;
    return vi.fn(async (url) => {
      const json = (body) => new Response(JSON.stringify(body), { status: 200 });
      if (url.startsWith('https://oauth2.googleapis.com/token')) return json({ access_token: 't' });
      if (url.includes('/drive/v3/files?q=')) return json({ files: [] });
      if (url.includes('/drive/v3/files?supportsAllDrives')) {
        created += 1;
        return json({ id: `folder-${created}`, webViewLink: `https://drive/folder-${created}` });
      }
      return json({ id: 'gz', webViewLink: 'https://drive/file/gz' });
    });
  };
  const archiveCall = (headers) =>
    new Request('https://x.supabase.co/functions/v1/drive-sync', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json', ...headers },
      body: JSON.stringify({ action: 'archive' }),
    });

  it('สร้าง "ERP Evoprime – เก็บถาวร" › audit-log · อัปโหลด .jsonl.gz · ไฟล์ล้มบันทึกสาเหตุแล้วทำต่อ', async () => {
    const repository = archiveRepository();
    const fetchImpl = fetchFor();
    const response = await handleDriveSyncRequest(archiveCall({ 'x-cron-secret': 'cron' }), {
      repository,
      fetchImpl,
      environment: OAUTH,
    });
    expect(response.status).toBe(200);
    expect(await response.json()).toMatchObject({ uploaded: 1, failed: 1 });
    const creations = fetchImpl.mock.calls
      .filter(([url]) => url.includes('/drive/v3/files?supportsAllDrives'))
      .map(([, init]) => JSON.parse(init.body));
    expect(creations[0]).toEqual({
      name: 'ERP Evoprime – เก็บถาวร',
      mimeType: 'application/vnd.google-apps.folder',
    });
    expect(creations[1]).toMatchObject({ name: 'audit-log', parents: ['folder-1'] });
    expect(repository.state.archiveRootId).toBe('folder-1');
    expect(repository.state.rootId).toBeUndefined();
    const upload = fetchImpl.mock.calls.find(([url]) => url.includes('uploadType=multipart'));
    const text = Buffer.from(upload[1].body).toString('latin1');
    expect(text).toContain('"name":"audit-2019-11.jsonl.gz"');
    expect(text).toContain('Content-Type: application/gzip');
    expect(repository.state.archiveUpdates[0]).toMatchObject({
      id: 'a1',
      drive_file_id: 'gz',
      drive_error: null,
    });
    expect(repository.state.archiveUpdates[1]).toMatchObject({
      id: 'a2',
      drive_error: 'ไม่พบไฟล์',
    });
    expect(auditArchiveFileName('2021-03-01')).toBe('audit-2021-03.jsonl.gz');
  });

  it('สิทธิ์: การเงิน 403 · ผู้บริหารได้ · ไม่มีไฟล์ค้าง = ไม่เรียก Google · Workspace ต้องตั้งโฟลเดอร์แยก', async () => {
    const finance = await handleDriveSyncRequest(
      archiveCall({ Authorization: 'Bearer user-token' }),
      {
        repository: archiveRepository({ position: 'finance' }),
        fetchImpl: fetchFor(),
        environment: OAUTH,
      }
    );
    expect(finance.status).toBe(403);
    expect(
      (
        await handleDriveSyncRequest(archiveCall({ 'x-cron-secret': 'wrong' }), {
          repository: archiveRepository(),
          fetchImpl: fetchFor(),
          environment: OAUTH,
        })
      ).status
    ).toBe(401);
    const idleFetch = fetchFor();
    const idle = await handleDriveSyncRequest(archiveCall({ Authorization: 'Bearer user-token' }), {
      repository: archiveRepository({ pending: 0 }),
      fetchImpl: idleFetch,
      environment: OAUTH,
    });
    expect(await idle.json()).toMatchObject({ uploaded: 0 });
    expect(idleFetch).not.toHaveBeenCalled();
    const workspace = await handleDriveSyncRequest(archiveCall({ 'x-cron-secret': 'cron' }), {
      repository: archiveRepository({ pending: 1 }),
      fetchImpl: googleFetch(),
      environment: { ...ENVIRONMENT, CRON_SECRET: 'cron' },
    });
    expect(workspace.status).toBe(502);
    expect((await workspace.json()).error).toContain('GOOGLE_DRIVE_ARCHIVE_FOLDER_ID');
  });
});
