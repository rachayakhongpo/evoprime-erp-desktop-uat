/**
 * เทสต์ชุด 28: ตำแหน่งผู้พัฒนาระบบ — ดูได้ทุกหน้า แก้ไขไม่ได้
 * ตรวจ: data-service ไม่ส่งคำสั่งเขียน + ขึ้นข้อความ + จดลง audit · RPC ที่ฐานข้อมูลปฏิเสธ → ข้อความเดียวกัน
 *       เมนู "ดูในฐานะ…" ทุกตำแหน่งรวมผู้บริหาร · แถบเตือน (อ่านอย่างเดียว) · ความลับสูตรปิด · audit ชื่อจริง · สีเทา
 */
import { afterEach, describe, expect, it, vi } from 'vitest';
import { canUseViewAs, viewAsBannerText, viewAsChoices } from '../../src/app/auth/view-as.js';
import { describeActor } from '../../src/modules/audit/audit-helpers.js';
import { createDataService } from '../../src/shared/api/data-service.js';
import {
  DATABASE_READ_ONLY_MESSAGE,
  isReadOnlyDatabaseError,
  isReadOnlyProfile,
  READ_ONLY_MESSAGE,
} from '../../src/shared/api/read-only.js';
import {
  canSeeCosts,
  canSeeFormulaPercentages,
  canSeeMaterialNames,
  formatMaterialLabel,
  setSecretsLocked,
} from '../../src/shared/constants/formula-visibility.js';
import { accentColorFor } from '../../src/shared/constants/position-theme.js';
import { POSITION_NAMES_TH, POSITIONS } from '../../src/shared/constants/positions.js';
import { canWrite, WRITE_PERMISSIONS } from '../../src/shared/constants/write-permissions.js';

// client ปลอม: จดทุกคำสั่งที่ถูกส่งไปฐานข้อมูล
function createFakeClient({ rpcError = null } = {}) {
  const calls = [];
  const query = (table, operation) => {
    const chain = {
      select: () => chain,
      eq: () => chain,
      filter: () => chain,
      single: async () => ({ data: { id: 'x' }, error: null }),
      maybeSingle: async () => ({ data: { id: 'x' }, error: null }),
      then: (resolve) => resolve({ data: [], error: null }),
    };
    calls.push({ table, operation });
    return chain;
  };
  return {
    calls,
    from: (table) => ({
      select: () => query(table, 'select'),
      insert: () => query(table, 'insert'),
      update: () => query(table, 'update'),
      delete: () => query(table, 'delete'),
    }),
    rpc: vi.fn(async (name) => {
      calls.push({ rpc: name });
      if (name === 'log_read_only_denial' || name === 'set_view_as_position')
        return { data: null, error: null };
      return { data: rpcError ? null : 'ok', error: rpcError };
    }),
    storage: {
      from: () => ({
        upload: async () => (calls.push({ upload: true }), { data: {}, error: null }),
      }),
    },
    functions: {
      invoke: async (name) => (calls.push({ function: name }), { data: {}, error: null }),
    },
  };
}

const flush = () => new Promise((resolve) => setTimeout(resolve, 0));

describe('ตำแหน่งผู้พัฒนาระบบ', () => {
  it('มี code developer ชื่อ "ผู้พัฒนาระบบ" · สีเทา แยกจากทุกฝ่าย', () => {
    expect(POSITIONS.DEVELOPER).toBe('developer');
    expect(POSITION_NAMES_TH.developer).toBe('ผู้พัฒนาระบบ');
    expect(accentColorFor('developer')).toBe('var(--color-gray)');
    const others = Object.values(POSITIONS).filter((code) => code !== 'developer');
    for (const code of others) expect(accentColorFor(code)).not.toBe('var(--color-gray)');
  });

  it('write-permissions: ผู้พัฒนาระบบไม่มีสิทธิ์เขียนชุดใดเลย', () => {
    for (const resource of Object.keys(WRITE_PERMISSIONS)) {
      expect(canWrite('developer', resource)).toBe(false);
    }
  });

  it('isReadOnlyProfile ดูตำแหน่งจริง (สลับดูในฐานะผู้บริหารแล้วก็ยังอ่านอย่างเดียว)', () => {
    expect(isReadOnlyProfile({ realPositionCode: 'developer', positionCode: 'executive' })).toBe(
      true
    );
    expect(isReadOnlyProfile({ realPositionCode: 'executive', positionCode: 'executive' })).toBe(
      false
    );
    expect(isReadOnlyProfile(null)).toBe(false);
  });
});

describe('ดูในฐานะ… (ผู้พัฒนาระบบ)', () => {
  it('สลับได้ทุกตำแหน่ง รวมผู้บริหาร (ยกเว้นตัวเอง)', () => {
    const choices = viewAsChoices('developer').map((choice) => choice.value);
    expect(choices).toContain('executive');
    expect(choices).toContain('rd');
    expect(choices).toContain('finance');
    expect(choices).not.toContain('developer');
    expect(choices).toHaveLength(Object.keys(POSITIONS).length - 1);
    expect(canUseViewAs({ canSwitchRole: true, realPositionCode: 'developer' })).toBe(true);
  });

  it('แถบเตือน "กำลังดูในฐานะ: X (อ่านอย่างเดียว)"', () => {
    expect(
      viewAsBannerText({
        realPositionCode: 'developer',
        viewingAs: 'executive',
        positionName: 'ผู้บริหาร',
      })
    ).toBe('กำลังดูในฐานะ: ผู้บริหาร (อ่านอย่างเดียว)');
    expect(viewAsBannerText({ realPositionCode: 'developer', viewingAs: null })).toBe(
      'บัญชีผู้พัฒนาระบบ (อ่านอย่างเดียว)'
    );
    // ผู้บริหารยังเหมือนเดิม
    expect(
      viewAsBannerText({ realPositionCode: 'executive', viewingAs: 'qc', positionName: 'QC' })
    ).toBe('กำลังดูในฐานะ: QC');
  });

  it('audit: "ชื่อจริง (ผู้พัฒนาระบบ ดูในฐานะ X)"', () => {
    expect(describeActor('สมชาย', 'executive', 'developer')).toBe(
      'สมชาย (ผู้พัฒนาระบบ ดูในฐานะ ผู้บริหาร)'
    );
    expect(describeActor('สมชาย', null, 'developer')).toBe('สมชาย (ผู้พัฒนาระบบ)');
    expect(describeActor('นภา', 'warehouse', 'executive')).toBe('นภา (ในฐานะ คลังสินค้า)');
  });
});

describe('ความลับสูตรบนหน้าจอ', () => {
  afterEach(() => setSecretsLocked(false));

  it('ล็อกแล้ว: แม้ดูในฐานะผู้บริหาร ก็ไม่แสดงชื่อสารจริง/% สูตร/ต้นทุน', () => {
    setSecretsLocked(true);
    expect(canSeeMaterialNames('executive')).toBe(false);
    expect(canSeeFormulaPercentages('rd')).toBe(false);
    expect(canSeeCosts('purchasing')).toBe(false);
    expect(formatMaterialLabel('executive', 'M-0001', 'ชื่อตัวอย่าง')).toBe('M-0001');
    setSecretsLocked(false);
    expect(canSeeMaterialNames('executive')).toBe(true);
  });
});

describe('data-service: บัญชีอ่านอย่างเดียว', () => {
  it('เพิ่ม/แก้/ลบ/อัปโหลด/Edge Function ที่เขียน → ไม่ส่งไปฐานข้อมูล · ขึ้นข้อความ · จดลง audit', async () => {
    const client = createFakeClient();
    const service = createDataService(client, { isReadOnly: () => true });
    const results = await Promise.all([
      service.insert('customers', { name: 'ตัวอย่าง' }),
      service.insertMany('stock_movements', [{}]),
      service.update('production_orders', 'id-1', { notes: 'x' }),
      service.updateWhere('notification_rules', [['event_type', 'eq', 'x']], {}),
      service.remove('bom_items', 'id-2'),
      service.removeWhere('tag_links', [['tag_id', 'eq', 't']]),
      service.uploadFile('erp-attachments', 'general/a.jpg', new Blob()),
      service.invokeFunction('invite-employee', {}),
      service.invokeFunction('line-notify', {}),
    ]);
    for (const result of results) {
      expect(result).toMatchObject({ ok: false, errorMessage: READ_ONLY_MESSAGE, readOnly: true });
    }
    await flush();
    expect(client.calls.filter((call) => call.operation && call.operation !== 'select')).toEqual(
      []
    );
    expect(client.calls.some((call) => call.upload || call.function)).toBe(false);
    const logged = client.rpc.mock.calls.filter(([name]) => name === 'log_read_only_denial');
    expect(logged.map(([, args]) => args.denied_action)).toEqual([
      'insert:customers',
      'insert:stock_movements',
      'update:production_orders',
      'update:notification_rules',
      'delete:bom_items',
      'delete:tag_links',
      'upload:erp-attachments',
      'function:invite-employee',
      'function:line-notify',
    ]);
  });

  it('อ่านได้ตามปกติ · สลับมุมมองได้ · RPC รายงานผ่าน', async () => {
    const client = createFakeClient();
    const service = createDataService(client, { isReadOnly: () => true });
    expect((await service.list('customers')).ok).toBe(true);
    expect((await service.rpc('set_view_as_position', { target_position: 'executive' })).ok).toBe(
      true
    );
    expect((await service.rpc('dashboard_overview', {})).data).toBe('ok');
  });

  it('RPC ที่ฐานข้อมูลปฏิเสธ (อนุมัติ/ปิดเดือน) → ข้อความเดียวกับปุ่มอื่น + จด', async () => {
    const client = createFakeClient({
      rpcError: { code: '42501', message: DATABASE_READ_ONLY_MESSAGE, hint: 'read_only_user' },
    });
    const service = createDataService(client, { isReadOnly: () => true });
    const result = await service.rpc('close_month', {});
    expect(result).toMatchObject({ ok: false, errorMessage: READ_ONLY_MESSAGE });
    await flush();
    expect(client.rpc).toHaveBeenCalledWith('log_read_only_denial', {
      denied_action: 'rpc:close_month',
      denied_target: null,
    });
  });

  it('ผู้ใช้ทั่วไปเขียนได้ตามปกติ (ไม่กระทบตำแหน่งอื่น)', async () => {
    const client = createFakeClient();
    const service = createDataService(client);
    expect((await service.insert('customers', { name: 'ตัวอย่าง' })).ok).toBe(true);
    expect(client.calls).toContainEqual({ table: 'customers', operation: 'insert' });
  });

  it('แยก error อ่านอย่างเดียวจาก error อื่น', () => {
    expect(isReadOnlyDatabaseError({ message: DATABASE_READ_ONLY_MESSAGE })).toBe(true);
    expect(isReadOnlyDatabaseError({ hint: 'read_only_user' })).toBe(true);
    expect(isReadOnlyDatabaseError({ code: '42501', message: 'อื่น' })).toBe(false);
    expect(isReadOnlyDatabaseError(null)).toBe(false);
  });
});
