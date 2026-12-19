import { expect, it } from 'vitest';
import { attachQuotationSubmitters } from '../../src/modules/quotations/quotation-submitter.js';

it('uses the approval requester, direct sender, or draft creator in that order', async () => {
  const dataService = {
    list: async (relation) => ({
      ok: true,
      data:
        relation === 'quotations'
          ? [{ id: 'approval', approval_requested_by: 'requester' }]
          : [
              { id: 'requester', full_name: 'ผู้ยื่นจริง', nickname: 'ชื่อเล่น' },
              { id: 'sender', full_name: 'ผู้ส่งตรง' },
              { id: 'creator', full_name: 'ผู้สร้างร่าง' },
            ],
    }),
  };
  const rows = await attachQuotationSubmitters(dataService, [
    { id: 'approval', sent_by: 'sender', created_by: 'creator' },
    { id: 'direct', sent_by: 'sender', created_by: 'creator' },
    { id: 'draft', created_by: 'creator' },
  ]);
  expect(rows.map(({ submitter_name }) => submitter_name)).toEqual([
    'ผู้ยื่นจริง',
    'ผู้ส่งตรง',
    'ผู้สร้างร่าง',
  ]);
});
