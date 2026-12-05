/** เทสต์ตัวเปลี่ยนหน้า (ลิงก์จาก LINE ต้องเปิดหน้าถูก) */
import { describe, expect, it } from 'vitest';
import { hashToPath, matchRoute } from '../../src/app/router.js';

const ROUTES = [
  { pattern: '/', render: () => {} },
  { pattern: '/settings', render: () => {} },
  { pattern: '/production-orders/:id', render: () => {} },
];

describe('router', () => {
  it('แปลง hash เป็น path', () => {
    expect(hashToPath('')).toBe('/');
    expect(hashToPath('#/')).toBe('/');
    expect(hashToPath('#/settings')).toBe('/settings');
    expect(hashToPath('#/settings?tab=users')).toBe('/settings');
  });

  it('จับคู่ route และดึงตัวแปร', () => {
    expect(matchRoute('/', ROUTES).route.pattern).toBe('/');
    expect(matchRoute('/settings/', ROUTES).route.pattern).toBe('/settings');
    expect(matchRoute('/production-orders/MO-2569-0001', ROUTES).params).toEqual({
      id: 'MO-2569-0001',
    });
  });

  it('ไม่พบ → null', () => {
    expect(matchRoute('/unknown', ROUTES)).toBeNull();
    expect(matchRoute('/production-orders', ROUTES)).toBeNull();
  });
});
