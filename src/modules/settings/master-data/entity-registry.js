/**
 * รายการข้อมูลหลักทั้งหมดที่หน้า "ตั้งค่า" จัดการได้
 * เพิ่มข้อมูลหลักใหม่: สร้างไฟล์ใน entities/ แล้วเพิ่มในรายการนี้
 */
import { CUSTOMERS_ENTITY } from './entities/customers.js';
import { MATERIALS_ENTITY } from './entities/materials.js';
import { MATERIAL_GROUPS_ENTITY } from './entities/material-groups.js';
import { PRODUCTION_ROOMS_ENTITY } from './entities/production-rooms.js';
import { SKUS_ENTITY } from './entities/skus.js';
import { STORAGE_LOCATIONS_ENTITY } from './entities/storage-locations.js';
import { SUPPLIERS_ENTITY } from './entities/suppliers.js';

export const MASTER_DATA_ENTITIES = [
  MATERIALS_ENTITY,
  MATERIAL_GROUPS_ENTITY,
  SUPPLIERS_ENTITY,
  CUSTOMERS_ENTITY,
  SKUS_ENTITY,
  PRODUCTION_ROOMS_ENTITY,
  STORAGE_LOCATIONS_ENTITY,
];

/** ตำแหน่งนี้เห็นข้อมูลหลักนี้ไหม (ค่าเริ่มต้น: ทุกตำแหน่ง) */
export function isEntityVisibleTo(entity, positionCode) {
  return entity.isVisibleTo ? entity.isVisibleTo(positionCode) : true;
}

export function findEntity(key) {
  return MASTER_DATA_ENTITIES.find((entity) => entity.key === key) ?? null;
}
