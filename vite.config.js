/**
 * ตั้งค่า Vite (ตัว build เว็บแอป)
 * ทำอะไร: build ไฟล์ออกที่โฟลเดอร์ public/ ให้ Cloudflare Workers (static assets) ใน wrangler.jsonc เสิร์ฟ
 * กติกาสำคัญ:
 *  - public/ เป็น "ผลลัพธ์ build" ไม่ใช่ไฟล์ต้นฉบับ (อยู่ใน .gitignore) ห้ามแก้ไฟล์ในนั้นด้วยมือ
 *  - ไฟล์ที่ต้องคัดลอกไปตรง ๆ (ไอคอน, manifest) ให้วางที่ static/ แทน (Vite เรียกว่า publicDir)
 *  - คู่มืออบรม PDF (docs/manuals/*.pdf สร้างด้วย npm run manuals) ถูกคัดลอกไปที่ <outDir>/manuals/ ตอน build
 *  - เลขเวอร์ชันจาก package.json ถูกฝังเป็น __APP_VERSION__ ใช้แสดงในหน้าตั้งค่าเพื่อตรวจว่า deploy สำเร็จ
 */
import { copyFileSync, existsSync, mkdirSync, readdirSync, readFileSync } from 'node:fs';
import { join } from 'node:path';
import { defineConfig } from 'vite';

const packageJson = JSON.parse(readFileSync(new URL('./package.json', import.meta.url), 'utf8'));

// คัดลอกคู่มือ PDF ไปเสิร์ฟที่ /manuals/<ตำแหน่ง>.pdf (ปุ่ม "ดาวน์โหลดคู่มือของฉัน" ในหน้าตั้งค่า)
function copyManualsPlugin() {
  let outDir = 'public';
  return {
    name: 'copy-manuals',
    apply: 'build',
    configResolved(config) {
      outDir = config.build.outDir;
    },
    writeBundle() {
      const sourceDir = new URL('./docs/manuals/', import.meta.url).pathname;
      if (!existsSync(sourceDir)) return;
      const targetDir = join(outDir, 'manuals');
      mkdirSync(targetDir, { recursive: true });
      for (const file of readdirSync(sourceDir).filter((name) => name.endsWith('.pdf'))) {
        copyFileSync(join(sourceDir, file), join(targetDir, file));
      }
    },
  };
}

export default defineConfig({
  plugins: [copyManualsPlugin()],
  publicDir: 'static',
  build: {
    outDir: 'public',
    emptyOutDir: true,
  },
  define: {
    __APP_VERSION__: JSON.stringify(packageJson.version),
  },
  test: {
    include: ['tests/unit/**/*.test.js'],
    environment: 'node',
  },
});
