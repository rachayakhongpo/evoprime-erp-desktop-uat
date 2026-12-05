/** เทสต์ Edge Function audit-archive (เก็บถาวร audit เก่ากว่าอายุเก็บ) ด้วยฐานข้อมูล/Storage ปลอม */
import { gunzipSync } from 'node:zlib';
import { describe, expect, it } from 'vitest';
import {
  handleAuditArchiveRequest,
  monthBounds,
  sha256Hex,
  toJsonLines,
} from '../../supabase/functions/audit-archive/index.ts';

function createRepository({
  months = ['2019-11-01', '2019-12-01', '2020-01-01', '2020-02-01'],
  rowsPerMonth = 1500,
} = {}) {
  const state = { months: [...months], uploads: {}, archives: [], purged: [] };
  return {
    state,
    getUser: async (token) =>
      ({
        'exec-token': { id: 'exec' },
        'staff-token': { id: 'staff' },
        'dev-token': { id: 'dev' },
      })[token] ?? null,
    getProfile: async (id) => ({
      is_active: true,
      position_code: { exec: 'executive', dev: 'developer' }[id] ?? 'finance',
    }),
    candidates: async () =>
      state.months.map((month) => ({ archive_month: month, row_count: rowsPerMonth })),
    loadRows: async (fromIso, toIso, offset, limit) =>
      Array.from({ length: Math.max(0, Math.min(limit, rowsPerMonth - offset)) }, (_, index) => ({
        id: `${fromIso}-${offset + index}`,
        table_name: 'x',
      })),
    upload: async (path, bytes) => (state.uploads[path] = bytes),
    saveArchive: async (row) => state.archives.push(row),
    purge: async (month) => {
      state.purged.push(month);
      state.months = state.months.filter((item) => item !== month);
      return rowsPerMonth;
    },
  };
}
const call = (headers = {}) =>
  new Request('https://x.supabase.co/functions/v1/audit-archive', {
    method: 'POST',
    headers: { 'Content-Type': 'application/json', ...headers },
    body: '{}',
  });

describe('เก็บถาวร audit', () => {
  it('ขอบเขตเดือนเวลาไทย (รวมข้ามปี)', () => {
    expect(monthBounds('2021-11-01')).toEqual([
      '2021-11-01T00:00:00+07:00',
      '2021-12-01T00:00:00+07:00',
    ]);
    expect(monthBounds('2021-12-01')).toEqual([
      '2021-12-01T00:00:00+07:00',
      '2022-01-01T00:00:00+07:00',
    ]);
    expect(toJsonLines([{ a: 1 }, { b: 'ไทย' }])).toBe('{"a":1}\n{"b":"ไทย"}\n');
  });
  it('cron: ครั้งละ 3 เดือน · อ่านทีละหน้า 1,000 · ไฟล์ gzip ครบทุกแถว · บันทึก sha256 · ลบหลังบันทึก', async () => {
    const repository = createRepository();
    const response = await handleAuditArchiveRequest(call({ 'x-cron-secret': 'c' }), {
      repository,
      environment: { CRON_SECRET: 'c' },
    });
    expect(response.status).toBe(200);
    const body = await response.json();
    expect(body.archived.map((row) => row.month)).toEqual(['2019-11', '2019-12', '2020-01']);
    expect(body.remaining).toBe(1);
    const file = repository.state.uploads['audit/2019-11.jsonl.gz'];
    const lines = gunzipSync(Buffer.from(file)).toString('utf8').trim().split('\n');
    expect(lines).toHaveLength(1500);
    expect(repository.state.archives[0]).toEqual({
      archive_month: '2019-11-01',
      storage_path: 'audit/2019-11.jsonl.gz',
      row_count: 1500,
      sha256: await sha256Hex(file),
      drive_file_id: null,
      drive_synced_at: null,
    });
    expect(repository.state.purged).toEqual(['2019-11-01', '2019-12-01', '2020-01-01']);
  });
  it('หลังเก็บถาวร ส่งต่อ Google Drive · Drive ล้มไม่ทำให้เก็บถาวรล้ม', async () => {
    const ok = await handleAuditArchiveRequest(call({ 'x-cron-secret': 'c' }), {
      repository: createRepository({ months: ['2019-11-01'] }),
      environment: { CRON_SECRET: 'c' },
      syncToDrive: async () => ({ uploaded: 1, failed: 0 }),
    });
    expect((await ok.json()).drive).toEqual({ uploaded: 1, failed: 0 });
    const failed = await handleAuditArchiveRequest(call({ 'x-cron-secret': 'c' }), {
      repository: createRepository({ months: ['2019-11-01'] }),
      environment: { CRON_SECRET: 'c' },
      syncToDrive: async () => {
        throw new Error('network');
      },
    });
    expect(failed.status).toBe(200);
    const body = await failed.json();
    expect(body.archived).toHaveLength(1);
    expect(body.drive).toEqual({ error: 'network' });
  });
  it('สิทธิ์: ไม่มี token 401 · การเงิน 403 · ผู้บริหารสั่งเองได้ · ไม่มีเดือนเก่า = ไม่ทำอะไร', async () => {
    expect(
      (
        await handleAuditArchiveRequest(call(), {
          repository: createRepository(),
          environment: { CRON_SECRET: 'c' },
        })
      ).status
    ).toBe(401);
    expect(
      (
        await handleAuditArchiveRequest(call({ 'x-cron-secret': 'x' }), {
          repository: createRepository(),
          environment: {},
        })
      ).status
    ).toBe(401);
    expect(
      (
        await handleAuditArchiveRequest(call({ Authorization: 'Bearer staff-token' }), {
          repository: createRepository(),
          environment: {},
        })
      ).status
    ).toBe(403);
    // ผู้พัฒนาระบบ (ชุด 28) = อ่านอย่างเดียว
    const developerResponse = await handleAuditArchiveRequest(
      call({ Authorization: 'Bearer dev-token' }),
      { repository: createRepository(), environment: {} }
    );
    expect(developerResponse.status).toBe(403);
    expect((await developerResponse.json()).error).toBe('บัญชีผู้พัฒนาระบบดูได้อย่างเดียว');
    const empty = createRepository({ months: [] });
    const response = await handleAuditArchiveRequest(call({ Authorization: 'Bearer exec-token' }), {
      repository: empty,
      environment: {},
    });
    expect(await response.json()).toEqual({ archived: [], remaining: 0, drive: null });
  });
  it('ลบไม่สำเร็จ (จำนวนไม่ตรง) → 500 พร้อมสาเหตุ', async () => {
    const repository = createRepository({ months: ['2019-11-01'] });
    repository.purge = async () => {
      throw new Error('จำนวนแถวในไฟล์เก็บถาวรไม่ตรง');
    };
    const response = await handleAuditArchiveRequest(call({ 'x-cron-secret': 'c' }), {
      repository,
      environment: { CRON_SECRET: 'c' },
    });
    expect(response.status).toBe(500);
    expect((await response.json()).error).toContain('ไม่ตรง');
  });
});
