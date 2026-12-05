/**
 * รายการคู่มือทั้งหมด — เรียงตามลำดับงานจริง (เล่มก่อนสร้างงานให้เล่มถัดไป เช่น วางแผนสร้าง MO → คลังจ่ายของ)
 * code = รหัสตำแหน่ง (positions.code) = ชื่อไฟล์ docs/manuals/<code>.pdf
 */
import planner from './planner.js';
import purchasing from './purchasing.js';
import executive from './executive.js';
import warehouse from './warehouse.js';
import qc from './qc.js';
import production from './production.js';
import packing from './packing.js';
import finance from './finance.js';
import chiefAccountant from './chief_accountant.js';
import factoryManager from './factory_manager.js';
import rd from './rd.js';
import assistant from './assistant.js';
import developer from './developer.js';

export const MANUALS = [
  planner,
  purchasing,
  executive,
  warehouse,
  qc,
  production,
  packing,
  finance,
  chiefAccountant,
  factoryManager,
  rd,
  assistant,
  developer,
];
