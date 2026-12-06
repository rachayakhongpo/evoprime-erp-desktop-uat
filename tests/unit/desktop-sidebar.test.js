// @vitest-environment jsdom
import { expect, it } from 'vitest';
import { createDesktopNavigation } from '../../src/app/desktop-navigation.js';

it('uses the logo to reopen a collapsed sidebar without navigating away', () => {
  const shell = document.createElement('div');
  const { nav, top } = createDesktopNavigation(
    shell,
    [],
    () => [],
    () => {}
  );
  shell.append(nav, top);
  const toggle = nav.querySelector('.desktop-collapse');
  const logo = nav.querySelector('.desktop-brand-logo');
  toggle.click();
  expect(shell.classList.contains('desktop-collapsed')).toBe(true);
  expect(toggle.hidden).toBe(true);
  expect(logo.getAttribute('aria-label')).toBe('ขยายแถบด้านข้าง');
  expect(logo.dispatchEvent(new MouseEvent('click', { cancelable: true }))).toBe(false);
  expect(shell.classList.contains('desktop-collapsed')).toBe(false);
  expect(toggle.hidden).toBe(false);
  expect(top.querySelector('.desktop-account-panel a[href="#/settings"]')).toBeNull();
});
