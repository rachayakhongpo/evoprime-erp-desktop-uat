/** เทสต์ลิงก์ลืมรหัสผ่าน + กติการหัสผ่านใหม่ */
import { describe, expect, it } from 'vitest';
import {
  buildRecoveryRedirectUrl,
  isRecoveryReturn,
  parseAuthLink,
  validateNewPassword,
} from '../../src/app/auth/password-recovery.js';

describe('ลืมรหัสผ่าน', () => {
  it('ลิงก์กลับใช้ query ไม่ใช้ hash (Supabase ต่อ ?code= ได้ถูกที่)', () => {
    expect(buildRecoveryRedirectUrl('https://erp.example.com')).toBe(
      'https://erp.example.com/?flow=recovery'
    );
    expect(buildRecoveryRedirectUrl('https://erp.example.com')).not.toContain('#');
  });

  it('ตรวจว่ากลับมาจากลิงก์รีเซ็ต', () => {
    expect(isRecoveryReturn('?flow=recovery&code=abc')).toBe(true);
    expect(isRecoveryReturn('?code=abc&flow=recovery')).toBe(true);
    expect(isRecoveryReturn('')).toBe(false);
    expect(isRecoveryReturn('?flow=other')).toBe(false);
  });

  it('รหัสผ่านใหม่: อย่างน้อย 8 ตัว และสองช่องต้องตรงกัน', () => {
    expect(validateNewPassword('1234567', '1234567')).toContain('อย่างน้อย 8');
    expect(validateNewPassword('', '')).toContain('อย่างน้อย 8');
    expect(validateNewPassword('12345678', '12345679')).toContain('ไม่ตรงกัน');
    expect(validateNewPassword('12345678', '12345678')).toBeNull();
  });

  it('ลิงก์ token_hash จากอีเมล (เชิญ/ลืมรหัส) · ลิงก์ PKCE เดิม · ไม่ใช่ลิงก์', () => {
    expect(parseAuthLink('?flow=invite&token_hash=abc&type=invite')).toEqual({
      flow: 'invite',
      tokenHash: 'abc',
      type: 'invite',
    });
    expect(parseAuthLink('?flow=recovery&code=xyz')).toEqual({
      flow: 'recovery',
      tokenHash: null,
      type: null,
    });
    expect(parseAuthLink('?flow=invite&token_hash=abc&type=hack').type).toBeNull();
    expect(parseAuthLink('')).toBeNull();
    expect(isRecoveryReturn('?flow=invite&token_hash=abc')).toBe(true);
  });
});

it('builds a recovery link with query parameters from the Thai email template', async () => {
  const { readFileSync } = await import('node:fs');
  const template = readFileSync(
    new URL('../../docs/PASSWORD-RECOVERY-EMAIL-TH.html', import.meta.url),
    'utf8'
  );
  const href = template
    .match(/href="([^"]*TokenHash[^"]*)"/)[1]
    .replace('{{ .SiteURL }}', 'https://erp.example.test')
    .replace('{{ .TokenHash }}', 'test-token')
    .replaceAll('&amp;', '&');
  const link = new URL(href);
  expect(link.host).toBe('erp.example.test');
  expect(link.searchParams.get('flow')).toBe('recovery');
  expect(link.searchParams.get('token_hash')).toBe('test-token');
  expect(link.searchParams.get('type')).toBe('recovery');
});
