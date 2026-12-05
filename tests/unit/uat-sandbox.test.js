import { afterEach, describe, expect, it, vi } from 'vitest';

vi.mock('@supabase/supabase-js', () => ({ createClient: vi.fn(() => ({ sandbox: true })) }));

const sandbox = 'abcdefghijklmnopqrst';

afterEach(() => {
  vi.unstubAllEnvs();
  vi.resetModules();
});

describe('Sandbox configuration', () => {
  it.each([
    ['', '', ''],
    [sandbox, 'https://differentprojectxxxx.supabase.co', 'sb_publishable_fixture'],
    ['bpzosysetgbwpuxaepts', 'https://bpzosysetgbwpuxaepts.supabase.co', 'sb_publishable_fixture'],
    [sandbox, `https://${sandbox}.supabase.co`, 'sb_secret_fixture'],
    [sandbox, `https://${sandbox}.supabase.co.example.test`, 'sb_publishable_fixture'],
  ])('blocks invalid configuration before opening a client (%s)', async (ref, url, key) => {
    vi.stubEnv('VITE_UAT_SUPABASE_PROJECT_REF', ref);
    vi.stubEnv('VITE_SUPABASE_URL', url);
    vi.stubEnv('VITE_SUPABASE_PUBLISHABLE_KEY', key);
    const { isSupabaseConfigured, getSupabaseClient } =
      await import('../../src/shared/api/supabase-client.js');
    expect(isSupabaseConfigured()).toBe(false);
    expect(() => getSupabaseClient()).toThrow();
  });

  it('accepts the matching sandbox URL and publishable key', async () => {
    vi.stubEnv('VITE_UAT_SUPABASE_PROJECT_REF', sandbox);
    vi.stubEnv('VITE_SUPABASE_URL', `https://${sandbox}.supabase.co`);
    vi.stubEnv('VITE_SUPABASE_PUBLISHABLE_KEY', 'sb_publishable_fixture');
    const { getSupabaseClient } = await import('../../src/shared/api/supabase-client.js');
    expect(getSupabaseClient()).toEqual({ sandbox: true });
  });
});
