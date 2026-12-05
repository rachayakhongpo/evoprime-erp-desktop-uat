/**
 * เทสต์ LINE แจ้งเตือน (เฟส 4): Edge Function line-notify ด้วยฐานข้อมูล/LINE ปลอม
 * + รายการเหตุการณ์ในหน้าเว็บตรงกับค่าเริ่มต้นใน migration ชุด 16
 */
import { createHmac } from 'node:crypto';
import { readFileSync } from 'node:fs';
import { describe, expect, it, vi } from 'vitest';
import {
  buildLineText,
  dispatchPending,
  extractGroupEvents,
  handleLineNotifyRequest,
  verifyLineSignature,
} from '../../supabase/functions/line-notify/index.ts';
import {
  configureNotifications,
  NOTIFICATION_EVENTS,
  NOTIFICATION_GROUPS,
  notifyEvent,
} from '../../src/shared/api/notification-hooks.js';

const GROUP_REF = `C${'a'.repeat(32)}`;
const ENVIRONMENT = {
  LINE_CHANNEL_ACCESS_TOKEN: 'token',
  LINE_CHANNEL_SECRET: 'secret',
  APP_URL: 'https://erp.example.com/',
  CRON_SECRET: 'cron-123',
};

function createRepository({ pending = [], groups, deliveries = [] } = {}) {
  const state = {
    pending,
    deliveries: [...deliveries],
    notificationUpdates: [],
    candidates: [],
    summaries: 0,
  };
  return {
    state,
    getUser: async (token) =>
      ['staff-token', 'exec-token', 'dev-token'].includes(token) ? { id: token } : null,
    getProfile: async (id) => ({
      is_active: true,
      position_code: { 'exec-token': 'executive', 'dev-token': 'developer' }[id] ?? 'packing',
    }),
    loadPending: async () => state.pending,
    loadRouting: async () => ({
      rules: [{ event_type: 'qc_failed', description: 'QC ไม่ผ่าน → กักกัน' }],
      groups: groups ?? [
        { id: 'g1', name: 'ERP-คลัง-QC', is_active: true, line_group_ref: GROUP_REF },
        { id: 'g2', name: 'ERP-ผู้บริหาร', is_active: true, line_group_ref: null },
      ],
      ruleGroups: [
        { event_type: 'qc_failed', line_group_id: 'g1' },
        { event_type: 'qc_failed', line_group_id: 'g2' },
        { event_type: 'plan_published', line_group_id: 'g2' },
      ],
    }),
    loadDeliveries: async (id) => state.deliveries.filter((row) => row.notification_id === id),
    createDelivery: async (notificationId, groupId) => {
      const row = {
        id: `d-${state.deliveries.length + 1}`,
        notification_id: notificationId,
        line_group_id: groupId,
        status: 'pending',
      };
      state.deliveries.push(row);
      return row;
    },
    updateDelivery: async (id, values) =>
      Object.assign(
        state.deliveries.find((row) => row.id === id),
        values
      ),
    updateNotification: async (id, values) => state.notificationUpdates.push({ id, ...values }),
    enqueueDailySummary: async () => {
      state.summaries += 1;
      return 2;
    },
    findGroup: async (id) =>
      id === 'g1' ? { id: 'g1', name: 'ERP-คลัง-QC', line_group_ref: GROUP_REF } : null,
    upsertCandidate: async (row) => state.candidates.push(row),
  };
}

const lineFetch = (status = 200) =>
  vi.fn(async () => new Response(status === 200 ? '{}' : 'error body', { status }));

describe('ข้อความ LINE', () => {
  it('หัวข้อ · เลขเอกสาร + ข้อความ · ลิงก์เต็ม', () => {
    expect(
      buildLineText(
        { document_number: 'B-2611-004-2', message: 'Yield 93%', link: '#/batches/x' },
        'Yield ต่ำกว่าเกณฑ์',
        'https://erp.example.com/'
      )
    ).toBe('🔔 Yield ต่ำกว่าเกณฑ์\nB-2611-004-2 · Yield 93%\nhttps://erp.example.com/#/batches/x');
  });
  it('ตัดข้อความยาวเกิน 1,000 ตัวอักษร', () => {
    const text = buildLineText({ message: 'ก'.repeat(2000) }, 'x', '');
    expect(text.length).toBe(1000);
    expect(text.endsWith('…')).toBe(true);
  });
  it('ลายเซ็น webhook', async () => {
    const body = '{"events":[]}';
    const signature = createHmac('sha256', 'secret').update(body).digest('base64');
    expect(await verifyLineSignature(body, signature, 'secret')).toBe(true);
    expect(await verifyLineSignature(body, signature, 'other')).toBe(false);
    expect(await verifyLineSignature(body, '', 'secret')).toBe(false);
  });
  it('webhook: เก็บเฉพาะกลุ่ม (ไม่เก็บแชตส่วนตัว)', () => {
    expect(
      extractGroupEvents({
        events: [
          { type: 'join', source: { type: 'group', groupId: GROUP_REF } },
          { type: 'message', source: { type: 'user', userId: 'U1' } },
          { type: 'join', source: { type: 'group', groupId: 'bad' } },
        ],
      })
    ).toEqual([{ groupId: GROUP_REF, eventType: 'join' }]);
  });
});

describe('ส่งข้อความในคิว', () => {
  const notification = {
    id: 'n1',
    event_type: 'qc_failed',
    document_number: 'M-0001-2611-001',
    message: 'ถุง M-0001 ฉีก',
    link: '#/stock/lots/x',
    attempts: 0,
  };
  it('ส่งเข้ากลุ่มที่ตั้ง Group ID แล้ว · ใช้ id แถวการส่งเป็น X-Line-Retry-Key', async () => {
    const repository = createRepository({ pending: [notification] });
    const fetchImpl = lineFetch();
    expect(await dispatchPending(repository, fetchImpl, ENVIRONMENT)).toEqual({
      sent: 1,
      failed: 0,
      skipped: 0,
    });
    expect(fetchImpl).toHaveBeenCalledTimes(1);
    const [url, options] = fetchImpl.mock.calls[0];
    expect(url).toBe('https://api.line.me/v2/bot/message/push');
    expect(options.headers['X-Line-Retry-Key']).toBe('d-1');
    expect(JSON.parse(options.body)).toEqual({
      to: GROUP_REF,
      messages: [
        {
          type: 'text',
          text: '🔔 QC ไม่ผ่าน → กักกัน\nM-0001-2611-001 · ถุง M-0001 ฉีก\nhttps://erp.example.com/#/stock/lots/x',
        },
      ],
    });
    expect(repository.state.notificationUpdates.at(-1)).toMatchObject({ id: 'n1', status: 'sent' });
  });
  it('กลุ่มที่ส่งสำเร็จแล้วไม่ส่งซ้ำ · 409 (LINE รับแล้ว) นับว่าส่ง', async () => {
    const repository = createRepository({
      pending: [notification],
      deliveries: [{ id: 'd-0', notification_id: 'n1', line_group_id: 'g1', status: 'sent' }],
    });
    const fetchImpl = lineFetch();
    await dispatchPending(repository, fetchImpl, ENVIRONMENT);
    expect(fetchImpl).not.toHaveBeenCalled();
    const conflict = createRepository({ pending: [notification] });
    expect(await dispatchPending(conflict, lineFetch(409), ENVIRONMENT)).toMatchObject({ sent: 1 });
  });
  it('LINE ตอบผิด → failed + attempts +1 + ข้อความผิด', async () => {
    const repository = createRepository({ pending: [notification] });
    expect(await dispatchPending(repository, lineFetch(401), ENVIRONMENT)).toMatchObject({
      failed: 1,
    });
    expect(repository.state.notificationUpdates.at(-1)).toMatchObject({
      status: 'failed',
      attempts: 1,
    });
    expect(repository.state.notificationUpdates.at(-1).last_error).toContain(
      'ERP-คลัง-QC: error body'
    );
    expect(repository.state.deliveries[0]).toMatchObject({ status: 'failed', http_status: 401 });
  });
  it('ไม่มีกลุ่มที่ตั้ง Group ID → skipped', async () => {
    const repository = createRepository({
      pending: [{ ...notification, event_type: 'plan_published' }],
    });
    expect(await dispatchPending(repository, lineFetch(), ENVIRONMENT)).toMatchObject({
      skipped: 1,
    });
  });
  it('สรุปรายวันส่งเฉพาะกลุ่มเป้าหมาย', async () => {
    const repository = createRepository({
      pending: [
        {
          id: 'n2',
          event_type: 'daily_summary',
          target_group_id: 'g1',
          message: 'สรุปงานค้าง 03/12\n• Lot รอ QC 4 รายการ',
          link: '#/',
        },
      ],
    });
    const fetchImpl = lineFetch();
    await dispatchPending(repository, fetchImpl, ENVIRONMENT);
    expect(JSON.parse(fetchImpl.mock.calls[0][1].body).messages[0].text).toContain(
      '🔔 สรุปงานค้างวันนี้\nสรุปงานค้าง 03/12'
    );
  });
  it('ไม่มี token → แจ้งให้ตั้ง secrets', async () => {
    await expect(
      dispatchPending(createRepository({ pending: [notification] }), lineFetch(), {})
    ).rejects.toThrow('LINE_CHANNEL_ACCESS_TOKEN');
  });
});

describe('สิทธิ์การเรียก Edge Function', () => {
  const call = (body, headers = {}) =>
    new Request('https://x.supabase.co/functions/v1/line-notify', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json', ...headers },
      body: typeof body === 'string' ? body : JSON.stringify(body),
    });
  const run = (request, repository = createRepository()) =>
    handleLineNotifyRequest(request, {
      repository,
      fetchImpl: lineFetch(),
      environment: ENVIRONMENT,
    });

  it('ผู้พัฒนาระบบ (ชุด 28) สั่งส่งคิว/สรุป/ทดสอบไม่ได้ → 403', async () => {
    for (const action of ['dispatch', 'daily_summary', 'test']) {
      const response = await run(call({ action }, { Authorization: 'Bearer dev-token' }));
      expect(response.status).toBe(403);
      expect((await response.json()).error).toBe('บัญชีผู้พัฒนาระบบดูได้อย่างเดียว');
    }
  });
  it('ไม่มี token / cron secret ผิด → 401', async () => {
    expect((await run(call({ action: 'dispatch' }))).status).toBe(401);
    expect(
      (await run(call({ action: 'daily_summary' }, { 'x-cron-secret': 'wrong' }))).status
    ).toBe(401);
  });
  it('cron (08:00) สั่งสรุปรายวันได้ · พนักงานทั่วไปสั่งไม่ได้แต่ส่งคิวได้', async () => {
    const repository = createRepository();
    const response = await run(
      call({ action: 'daily_summary' }, { 'x-cron-secret': 'cron-123' }),
      repository
    );
    expect(response.status).toBe(200);
    expect(repository.state.summaries).toBe(1);
    expect(
      (await run(call({ action: 'daily_summary' }, { Authorization: 'Bearer staff-token' }))).status
    ).toBe(403);
    expect(
      (await run(call({ action: 'dispatch' }, { Authorization: 'Bearer staff-token' }))).status
    ).toBe(200);
    expect(
      (await run(call({ action: 'quota' }, { Authorization: 'Bearer staff-token' }))).status
    ).toBe(403);
  });
  it('ผู้บริหารทดสอบส่งเข้ากลุ่ม', async () => {
    expect(
      (
        await run(
          call({ action: 'test', line_group_id: 'g1' }, { Authorization: 'Bearer exec-token' })
        )
      ).status
    ).toBe(200);
    expect(
      (
        await run(
          call({ action: 'test', line_group_id: 'g9' }, { Authorization: 'Bearer exec-token' })
        )
      ).status
    ).toBe(400);
  });
  it('webhook: ลายเซ็นผิด 401 · ถูก → จด Group ID', async () => {
    const body = JSON.stringify({
      events: [{ type: 'join', source: { type: 'group', groupId: GROUP_REF } }],
    });
    expect((await run(call(body, { 'x-line-signature': 'bad' }))).status).toBe(401);
    const repository = createRepository();
    const signature = createHmac('sha256', 'secret').update(body).digest('base64');
    expect((await run(call(body, { 'x-line-signature': signature }), repository)).status).toBe(200);
    expect(repository.state.candidates[0]).toMatchObject({
      line_group_ref: GROUP_REF,
      last_event: 'join',
    });
  });
});

describe('รายการเหตุการณ์ตรงกับ migration ชุด 16', () => {
  const sql = readFileSync(
    new URL('../../supabase/migrations/202612101000_line_notifications.sql', import.meta.url),
    'utf8'
  );
  it('ทุกกลุ่มและทุกเหตุการณ์มีในค่าเริ่มต้น', () => {
    for (const group of NOTIFICATION_GROUPS)
      expect(sql).toContain(`('${group.code}', '${group.name}'`);
    for (const [eventType, event] of Object.entries(NOTIFICATION_EVENTS)) {
      expect(sql).toContain(
        `('${eventType}', '${event.description.replace(/'/g, "''")}', '${event.kind ?? 'instant'}'`
      );
      for (const group of event.groups) expect(sql).toContain(`('${eventType}', '${group}')`);
    }
  });
  it('กลุ่มปลายทางเป็นกลุ่มที่มีจริงเท่านั้น', () => {
    const codes = NOTIFICATION_GROUPS.map((group) => group.code);
    for (const event of Object.values(NOTIFICATION_EVENTS))
      for (const group of event.groups) expect(codes).toContain(group);
  });
});

describe('notifyEvent (หน้าเว็บ)', () => {
  it('บันทึกเข้าคิวแล้วเรียกส่ง · ปิดเหตุการณ์ = ไม่เรียกส่ง · ล้มไม่ทำงานหลักพัง', async () => {
    const calls = [];
    const service = {
      rpc: async (name, args) => {
        calls.push([name, args]);
        return { ok: true, data: args.event_type === 'plan_published' ? null : 'n1' };
      },
      invokeFunction: async (name, body) => {
        calls.push([name, body]);
        return { ok: true };
      },
    };
    configureNotifications(service);
    expect(
      await notifyEvent('qc_failed', { documentNumber: 'L1', link: '#/x', message: 'ฉีก' })
    ).toEqual({ queued: true });
    expect(calls[0]).toEqual([
      'enqueue_notification',
      { event_type: 'qc_failed', document_number: 'L1', link: '#/x', message: 'ฉีก' },
    ]);
    expect(calls[1]).toEqual(['line-notify', { action: 'dispatch' }]);
    expect(await notifyEvent('plan_published', {})).toEqual({ queued: false });
    expect(calls).toHaveLength(3);
    configureNotifications({ rpc: async () => ({ ok: false, errorMessage: 'x' }) });
    expect(await notifyEvent('qc_failed', {})).toEqual({ queued: false });
    expect(await notifyEvent('no_such_event', {})).toEqual({ queued: false });
    configureNotifications(null);
  });
});

describe('invite-employee รู้จักทุกตำแหน่งในระบบ', () => {
  it('รวมตำแหน่งการเงิน/บัญชี (เพิ่มในชุด 11)', async () => {
    const { POSITION_CODES } = await import('../../supabase/functions/invite-employee/index.ts');
    const { POSITIONS } = await import('../../src/shared/constants/positions.js');
    expect([...POSITION_CODES].sort()).toEqual(Object.values(POSITIONS).sort());
  });
});

describe('การ์ดงานของฉัน — LINE', async () => {
  const { buildNotificationTasks } = await import('../../src/app/my-tasks/notification-tasks.js');
  it('ผู้บริหาร: ล้ม + ข้าม · ตำแหน่งอื่นไม่เห็น', () => {
    const notifications = [
      { status: 'failed', event_description: 'QC ไม่ผ่าน → กักกัน', document_number: 'L1' },
      { status: 'skipped', event_description: 'เผยแพร่แผนผลิต' },
    ];
    expect(buildNotificationTasks('executive', { notifications }).map((task) => task.key)).toEqual([
      'line-failed',
      'line-skipped',
    ]);
    expect(buildNotificationTasks('finance', { notifications })).toEqual([]);
    expect(buildNotificationTasks('executive', { notifications: [] })).toEqual([]);
  });
});
