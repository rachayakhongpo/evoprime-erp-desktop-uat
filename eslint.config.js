/**
 * ตั้งค่า ESLint — ตรวจข้อผิดพลาดพื้นฐานของโค้ด (ตัวแปรไม่ใช้, ชื่อพิมพ์ผิด ฯลฯ)
 * เรื่องการจัดรูปแบบ (เว้นวรรค, เครื่องหมายคำพูด) ให้ Prettier ดูแล ไม่ซ้ำกัน
 */
import js from '@eslint/js';
import globals from 'globals';

export default [
  { ignores: ['public/', 'node_modules/', 'supabase/functions/', '.manuals-build/'] },
  js.configs.recommended,
  {
    files: ['**/*.js'],
    languageOptions: {
      ecmaVersion: 'latest',
      sourceType: 'module',
      globals: { ...globals.browser, __APP_VERSION__: 'readonly' },
    },
    rules: {
      'no-unused-vars': ['error', { argsIgnorePattern: '^_', ignoreRestSiblings: true }],
      eqeqeq: ['error', 'always'],
      'prefer-const': 'error',
    },
  },
  {
    files: ['vite.config.js', 'eslint.config.js', 'tests/**/*.js', 'scripts/**/*.js'],
    languageOptions: { globals: { ...globals.node } },
  },
];
