// @vitest-environment jsdom
import { expect, it } from 'vitest';
import { createDesktopNavigation } from '../../src/app/desktop-navigation.js';

it('keeps the home link active when the logo reopens a collapsed sidebar', () => {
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
  expect(logo.getAttribute('aria-label')).toBe('กลับหน้าหลักและขยายแถบด้านข้าง');
  expect(logo.getAttribute('href')).toBe('#/');
  expect(logo.dispatchEvent(new MouseEvent('click', { cancelable: true }))).toBe(true);
  expect(shell.classList.contains('desktop-collapsed')).toBe(false);
  expect(toggle.hidden).toBe(false);
  expect(top.querySelector('.desktop-account-panel a[href="#/settings"]')).toBeNull();
});
