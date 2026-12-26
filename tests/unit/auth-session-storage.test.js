// @vitest-environment jsdom
import { expect, it } from 'vitest';
import { createAuthSessionStorage } from '../../src/shared/api/auth-session-storage.js';

it('remembers only opted-in sessions and clears storage on sign-out', () => {
  const key = 'test-supabase-session';
  const auth = createAuthSessionStorage(window);
  auth.storage.setItem(key, 'tab session');
  expect(sessionStorage.getItem(key)).toBe('tab session');
  expect(localStorage.getItem(key)).toBeNull();

  auth.choosePersistence(true);
  auth.storage.setItem(key, 'remembered session');
  expect(sessionStorage.getItem(key)).toBeNull();
  expect(localStorage.getItem(key)).toBe('remembered session');
  const reopened = createAuthSessionStorage(window);
  expect(reopened.storage.getItem(key)).toBe('remembered session');
  reopened.storage.setItem(key, 'refreshed session');
  expect(localStorage.getItem(key)).toBe('refreshed session');

  reopened.choosePersistence(false);
  reopened.storage.setItem(key, 'new tab session');
  expect(localStorage.getItem(key)).toBeNull();
  expect(sessionStorage.getItem(key)).toBe('new tab session');
  reopened.storage.removeItem(key);
  expect(reopened.storage.getItem(key)).toBeNull();
});
