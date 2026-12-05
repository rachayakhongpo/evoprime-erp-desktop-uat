/** เทสต์ drive-sync เก็บถาวรรายเดือน (คำตอบ PR #27: เก็บทั้งหมด · ไม่แชร์) ด้วย Google/ฐานข้อมูลปลอม */
import { strFromU8, unzipSync, zipSync } from 'fflate';
import { describe, expect, it, vi } from 'vitest';
import {
  attachmentDriveName,
  buildXlsxBytes,
  cellValue,
  handleDriveSyncRequest,
  mimeTypeFor,
  monthEnd,
  objectsToRows,
  previousMonthStart,
  thaiTodayKey,
  uniqueSheetName,
} from '../../supabase/functions/drive-sync/index.ts';

describe('ตัวช่วย', () => {
  it('เดือนที่แล้ว / วันสิ้นเดือน / วันที่ไทย', () => {
    expect(previousMonthStart('2026-12-02')).toBe('2026-11-01');
    expect(previousMonthStart('2027-01-05')).toBe('2026-12-01');
    expect(monthEnd('2026-11-01')).toBe('2026-11-30');
    expect(monthEnd('2028-02-01')).toBe('2028-02-29');
    expect(thaiTodayKey(new Date('2026-11-30T18:00:00Z'))).toBe('2026-12-01');
  });
  it('ชื่อชีต ≤31 ไม่ซ้ำ · ค่าเซลล์ · แถวจาก object', () => {
    const used = new Set();
    expect(uniqueSheetName('material_requisition_deliveries_extra', used)).toHaveLength(31);
    expect(uniqueSheetName('material_requisition_deliveries_extra', used)).toMatch(/~2$/);
    expect(uniqueSheetName('a/b:c', used)).toBe('a b c');
    expect(cellValue({ a: 1 })).toBe('{"a":1}');
    expect(cellValue(true)).toBe('TRUE');
    expect(cellValue('x'.repeat(40000))).toHaveLength(32000 + '…(ตัด)'.length);
    expect(objectsToRows([{ a: 1 }, { b: 'x', a: 2 }])).toEqual([
      ['a', 'b'],
      [1, null],
      [2, 'x'],
    ]);
    expect(attachmentDriveName('general/receipt/2026-11/a.jpg')).toBe(
      'general__receipt__2026-11__a.jpg'
    );
    expect(mimeTypeFor('a.JPG')).toBe('image/jpeg');
    expect(mimeTypeFor('a.bin')).toBe('application/octet-stream');
  });
  it('ไฟล์ xlsx: ชีต + ข้อความไทย + escape + แถวแรกตัวหนา', () => {
    const bytes = buildXlsxBytes(
      [
        {
          name: 'สารบัญ',
          rows: [
            ['หัว', 'ค่า'],
            ['<ชื่อ & สาร>', 12.5],
          ],
        },
      ],
      zipSync
    );
    const files = unzipSync(bytes);
    expect(strFromU8(files['xl/workbook.xml'])).toContain('name="สารบัญ"');
    const sheet = strFromU8(files['xl/worksheets/sheet1.xml']);
    expect(sheet).toContain('&lt;ชื่อ &amp; สาร&gt;');
    expect(sheet).toContain('<c r="B2"><v>12.5</v></c>');
    expect(sheet).toContain('<c r="A1" t="inlineStr" s="1">');
  });
});

const OAUTH = {
  GOOGLE_OAUTH_CLIENT_ID: 'client',
  GOOGLE_OAUTH_CLIENT_SECRET: 'secret',
  GOOGLE_OAUTH_REFRESH_TOKEN: 'refresh',
  CRON_SECRET: 'cron',
};

function createRepository({ existing = {}, failBackup = false, position = 'executive' } = {}) {
  const state = { files: [], attachments: [], failures: [], archiveRootId: null };
  return {
    state,
    getUser: async (token) => (token === 'user-token' ? { id: 'u1' } : null),
    getProfile: async () => ({ is_active: true, position_code: position }),
    loadArchiveRoot: async () => ({ id: state.archiveRootId }),
    saveArchiveRoot: async (id) => {
      state.archiveRootId = id;
    },
    loadPendingArchives: async () => [],
    downloadArchive: async () => new Uint8Array([1]),
    updateArchive: async () => {},
    loadArchiveFile: async (month, kind) => existing[kind] ?? null,
    saveArchiveFile: async (row) => state.files.push(row),
    callFunction: async (name) =>
      name.startsWith('dashboard_')
        ? { kpis: { total: 3 } }
        : name === 'report_production_batches'
          ? [{ batch_number: 'B-1', yield_percent: 98.5 }]
          : [],
    loadStockMovements: async () => [{ item_code: 'M-0001', quantity: 10 }],
    loadBoms: async () => [
      { id: 'b1', sku_code: 'SKU-A', sku_name: 'ตัวอย่าง', version: 2, status: 'active' },
    ],
    loadBomItems: async () => [
      {
        bom_id: 'b1',
        material_code: 'M-0001',
        material_name: 'สารตัวอย่าง',
        usage_basis: 'per_batch',
        quantity: '12.5',
        stock_unit: 'kg',
        formula_percentage: '61.2',
        sort_order: 1,
      },
    ],
    listBackupTables: async () => {
      if (failBackup) throw new Error('อ่านตารางไม่ได้');
      return ['customers', 'positions'];
    },
    backupRows: async (table, offset) =>
      offset > 0 ? [] : table === 'customers' ? [{ id: 'c1', name: 'ลูกค้าตัวอย่าง' }] : [],
    attachmentCandidates: async () => [
      {
        bucket_id: 'erp-attachments',
        object_name: 'general/receipt/2026-11/a.jpg',
        object_created_at: '2026-11-05T03:00:00Z',
      },
      {
        bucket_id: 'erp-attachments',
        object_name: 'general/receipt/2026-11/missing.jpg',
        object_created_at: '2026-11-06T03:00:00Z',
      },
    ],
    downloadObject: async (bucket, path) => {
      if (path.includes('missing')) throw new Error('ไม่พบไฟล์');
      return new Uint8Array([255, 216]);
    },
    saveAttachment: async (row) => state.attachments.push(row),
    saveAttachmentFailure: async (candidate, message) =>
      state.failures.push({ ...candidate, message }),
  };
}

function googleFetch() {
  let created = 0;
  const uploads = [];
  const fetchImpl = vi.fn(async (url, init = {}) => {
    const json = (body) => new Response(JSON.stringify(body), { status: 200 });
    if (url.startsWith('https://oauth2.googleapis.com/token')) return json({ access_token: 't' });
    if (url.includes('/drive/v3/files?q=')) return json({ files: [] });
    if (url.includes('/drive/v3/files?supportsAllDrives')) {
      created += 1;
      const body = JSON.parse(init.body);
      return json({ id: `${body.name}#${created}`, webViewLink: `https://drive/${created}` });
    }
    const text = Buffer.from(init.body).toString('latin1');
    uploads.push({
      name: text.match(/"name":"([^"]+)"/)?.[1],
      parent: text.match(/"parents":\["([^"]+)"\]/)?.[1],
      bytes: init.body,
    });
    return json({
      id: `file-${uploads.length}`,
      webViewLink: `https://drive/file-${uploads.length}`,
    });
  });
  return { fetchImpl, uploads };
}

const monthlyCall = (headers, body = {}) =>
  new Request('https://x.supabase.co/functions/v1/drive-sync', {
    method: 'POST',
    headers: { 'Content-Type': 'application/json', ...headers },
    body: JSON.stringify({ action: 'monthly', ...body }),
  });
const run = (request, repository, fetchImpl) =>
  handleDriveSyncRequest(request, {
    repository,
    fetchImpl,
    environment: OAUTH,
    zipSync,
    now: () => new Date('2026-12-02T01:00:00Z'),
  });
const decode = (bytes) => {
  const files = unzipSync(
    new Uint8Array(Buffer.from(bytes).subarray(Buffer.from(bytes).indexOf('PK')))
  );
  return files;
};

describe('เก็บถาวรรายเดือน (action monthly)', () => {
  it('เดือนที่แล้ว: รายงาน · สูตร/BOM (ชื่อจริง + %) · สำรองข้อมูล · ไฟล์แนบทีละชุด · ทุกอย่างอยู่ใต้ "เก็บถาวร"', async () => {
    const repository = createRepository();
    const { fetchImpl, uploads } = googleFetch();
    const response = await run(monthlyCall({ 'x-cron-secret': 'cron' }), repository, fetchImpl);
    expect(response.status).toBe(200);
    const body = await response.json();
    expect(body).toMatchObject({
      month: '2026-11',
      reports: 'อัปโหลด reports-2026-11.xlsx',
      bom_formulas: 'อัปโหลด bom-formulas-2026-11.xlsx',
      backup: 'อัปโหลด backup-2026-11.xlsx',
      attachments_uploaded: 1,
      attachments_failed: 1,
    });
    const folders = fetchImpl.mock.calls
      .filter(([url]) => url.includes('/drive/v3/files?supportsAllDrives'))
      .map(([, init]) => JSON.parse(init.body));
    expect(folders[0]).toEqual({
      name: 'ERP Evoprime – เก็บถาวร',
      mimeType: 'application/vnd.google-apps.folder',
    });
    expect(folders.map((folder) => folder.name)).toEqual([
      'ERP Evoprime – เก็บถาวร',
      'reports',
      'bom-formulas',
      'backup',
      'attachments',
      '2026-11',
      'erp-attachments',
    ]);
    expect(folders.slice(1).every((folder) => folder.parents?.length === 1)).toBe(true);
    expect(uploads.map((upload) => upload.name)).toEqual([
      'reports-2026-11.xlsx',
      'bom-formulas-2026-11.xlsx',
      'backup-2026-11.xlsx',
      'general__receipt__2026-11__a.jpg',
    ]);
    const bomSheet = strFromU8(decode(uploads[1].bytes)['xl/worksheets/sheet2.xml']);
    expect(bomSheet).toContain('สารตัวอย่าง');
    expect(bomSheet).toContain('<v>61.2</v>');
    const backupBook = decode(uploads[2].bytes);
    expect(strFromU8(backupBook['xl/workbook.xml'])).toContain('name="customers"');
    expect(strFromU8(backupBook['xl/worksheets/sheet2.xml'])).toContain('ลูกค้าตัวอย่าง');
    // ไม่มีการแชร์ (ไม่มีเรียก permissions)
    expect(fetchImpl.mock.calls.some(([url]) => url.includes('/permissions'))).toBe(false);
    expect(
      repository.state.files.map((row) => [row.kind, row.drive_file_id !== undefined])
    ).toEqual([
      ['reports', true],
      ['bom_formulas', true],
      ['backup', true],
    ]);
    expect(repository.state.files.find((row) => row.kind === 'backup').row_count).toBe(1);
    expect(repository.state.attachments[0]).toMatchObject({
      bucket_id: 'erp-attachments',
      object_name: 'general/receipt/2026-11/a.jpg',
      drive_file_id: 'file-4',
    });
    expect(repository.state.failures[0]).toMatchObject({ message: 'ไม่พบไฟล์' });
  });

  it('ทำแล้ว = ข้าม · ชนิดหนึ่งล้มไม่กระทบชนิดอื่น · ระบุเดือนย้อนหลังได้', async () => {
    const repository = createRepository({
      existing: { reports: { drive_file_id: 'old' } },
      failBackup: true,
    });
    const { fetchImpl, uploads } = googleFetch();
    const response = await run(
      monthlyCall({ Authorization: 'Bearer user-token' }, { period_month: '2026-10-01' }),
      repository,
      fetchImpl
    );
    const body = await response.json();
    expect(body.month).toBe('2026-10');
    expect(body.reports).toBe('มีแล้ว');
    expect(body.bom_formulas).toBe('อัปโหลด bom-formulas-2026-10.xlsx');
    expect(body.backup).toBe('ไม่สำเร็จ: อ่านตารางไม่ได้');
    expect(repository.state.files.find((row) => row.kind === 'backup')).toMatchObject({
      error: 'อ่านตารางไม่ได้',
    });
    expect(uploads.some((upload) => upload.name.startsWith('reports'))).toBe(false);
  });

  it('สิทธิ์: การเงิน 403 · ไม่มี token 401', async () => {
    const { fetchImpl } = googleFetch();
    expect(
      (
        await run(
          monthlyCall({ Authorization: 'Bearer user-token' }),
          createRepository({ position: 'finance' }),
          fetchImpl
        )
      ).status
    ).toBe(403);
    expect((await run(monthlyCall({}), createRepository(), fetchImpl)).status).toBe(401);
  });
});

describe('หน้าเก็บถาวร Google Drive', async () => {
  const { groupArchiveFiles, describeMonthlyResult } =
    await import('../../src/modules/audit/drive-archive-page.js');
  it('จัดกลุ่มต่อเดือน (ใหม่ก่อน) · สถานะ ทำแล้ว/ล้ม/ยังไม่ทำ', () => {
    const groups = groupArchiveFiles([
      { period_month: '2026-10-01', kind: 'backup', drive_file_id: 'x' },
      { period_month: '2026-11-01', kind: 'reports', drive_file_id: 'y' },
      { period_month: '2026-11-01', kind: 'backup', error: 'quota' },
    ]);
    expect(groups.map((group) => group.month)).toEqual(['2026-11', '2026-10']);
    expect(groups[0].items.map((item) => item.state)).toEqual(['done', 'missing', 'failed']);
    expect(groups[1].items.map((item) => item.state)).toEqual(['missing', 'missing', 'done']);
  });
  it('ข้อความผลลัพธ์', () => {
    const text = describeMonthlyResult({
      month: '2026-11',
      reports: 'มีแล้ว',
      backup: 'อัปโหลด backup-2026-11.xlsx',
      attachments_uploaded: 25,
      attachments_more: true,
    });
    expect(text).toContain('เดือน 2026-11');
    expect(text).toContain('สำรองข้อมูลทั้งระบบ: อัปโหลด backup-2026-11.xlsx');
    expect(text).toContain('ยังมีต่อ');
  });
});
