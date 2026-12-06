/** Master data entries available in the sidebar. */
import { POSITIONS } from '../../shared/constants/positions.js';
import { isEntityVisibleTo, MASTER_DATA_ENTITIES } from './master-data/entity-registry.js';

// ตำแหน่งที่ฐานข้อมูลไม่ให้เห็น Supplier (ชื่อ Supplier บอกใบ้ชนิดสาร — DECISIONS ค่าเริ่มต้น #1)
const POSITIONS_WITHOUT_SUPPLIERS = [POSITIONS.PRODUCTION, POSITIONS.PACKING, POSITIONS.ASSISTANT];

/** เมนูข้อมูลหลักที่ตำแหน่งนี้เห็น */
export function visibleMasterDataEntities(positionCode) {
  return MASTER_DATA_ENTITIES.filter(
    (entity) =>
      isEntityVisibleTo(entity, positionCode) &&
      !(entity.key === 'suppliers' && POSITIONS_WITHOUT_SUPPLIERS.includes(positionCode))
  );
}
