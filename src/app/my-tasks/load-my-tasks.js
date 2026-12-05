/**
 * โหลดข้อมูลสำหรับหน้า "งานของฉัน" ตามตำแหน่ง
 * ทำอะไร: query เฉพาะสิ่งที่ตำแหน่งนั้นใช้ (ไม่ดึงข้อมูลเกินจำเป็น) → ส่งให้ฟังก์ชันสร้างการ์ดงาน
 * กติกาสำคัญ: ตัวเลข/รายการทั้งหมดผ่าน RLS — ตำแหน่งที่ไม่มีสิทธิ์อ่าน จะได้ 0 รายการ
 */
import { canSeeBilling, canSeeCosts } from '../../shared/constants/formula-visibility.js';
import { buildExpenseTasks } from './expense-tasks.js';
import { buildNotificationTasks } from './notification-tasks.js';
import { buildQuotationTasks } from './quotation-tasks.js';
import {
  buildDepositHoldTasks,
  DEPOSIT_HOLD_POSITIONS,
} from '../../modules/finance/invoice-helpers.js';
import { buildRdTasks } from './rd-tasks.js';
import { buildShippingTasks } from './shipping-tasks.js';
import { canWrite } from '../../shared/constants/write-permissions.js';
import { listThaiDateKeys, planningRange } from '../../shared/utils/thai-time.js';
import {
  buildMasterDataTasks,
  findIncompleteSkus,
  findMaterialsWithoutStandardPrice,
} from './master-data-tasks.js';
import {
  buildOrderStats,
  buildOrderTasks,
  buildRescheduleTasks,
  prepareOrderTaskData,
} from './order-tasks.js';
import { describeRescheduleRequest } from '../../modules/production-orders/reschedule-requests.js';
import { ARRIVAL_WATCHER_POSITIONS, buildPurchasingTasks } from './purchasing-tasks.js';
import {
  buildInventoryTasks,
  buildProductionTasks,
  FG_SUMMARY_POSITIONS,
  REORDER_WATCHER_POSITIONS,
} from './inventory-tasks.js';

const EMPTY_RESULT = Promise.resolve({ ok: true, data: [] });

/**
 * @param {object} context
 * @param {string} [positionOverride] ใช้งานของตำแหน่งอื่น (Dashboard ของผู้บริหาร: แท็บคลัง → งานค้างของคลัง)
 *   ข้อมูลยังผ่าน RLS ของผู้ดูจริงเสมอ — แค่เลือกว่าจะสร้างการ์ดงานแบบตำแหน่งไหน
 */
export async function loadMyTasks(context, positionOverride) {
  const { dataService } = context;
  const position = positionOverride ?? context.sessionStore.getState().profile.positionCode;
  const needsSkuCheck = canWrite(position, 'sku_packaging_levels') || canWrite(position, 'boms');

  const [
    profiles,
    materials,
    prices,
    skus,
    packaging,
    boms,
    materialCount,
    skuCount,
    customerCount,
  ] = await Promise.all([
    canWrite(position, 'profiles')
      ? dataService.list('profiles', {
          filters: [
            ['is_active', 'eq', true],
            ['position_code', 'is', null],
          ],
        })
      : EMPTY_RESULT,
    canSeeCosts(position)
      ? dataService.list('materials', {
          filters: [['is_active', 'eq', true]],
          order: [['code', true]],
        })
      : EMPTY_RESULT,
    canSeeCosts(position) ? dataService.list('v_material_latest_prices') : EMPTY_RESULT,
    needsSkuCheck
      ? dataService.list('skus', { filters: [['is_active', 'eq', true]], order: [['code', true]] })
      : EMPTY_RESULT,
    needsSkuCheck ? dataService.list('sku_packaging_levels', { select: 'sku_id' }) : EMPTY_RESULT,
    needsSkuCheck
      ? dataService.list('boms', { select: 'id, sku_id, status, version, skus(code)' })
      : EMPTY_RESULT,
    dataService.count('materials', [['is_active', 'eq', true]]),
    dataService.count('skus', [['is_active', 'eq', true]]),
    dataService.count('customers', [['is_active', 'eq', true]]),
  ]);

  const incompleteSkus = findIncompleteSkus(skus.data ?? [], packaging.data ?? [], boms.data ?? []);
  const tasks = buildMasterDataTasks(position, {
    pendingProfiles: profiles.data ?? [],
    materialsWithoutStandardPrice: findMaterialsWithoutStandardPrice(
      materials.data ?? [],
      prices.data ?? []
    ),
    skusWithoutPackaging: incompleteSkus.withoutPackaging,
    skusWithoutActiveBom: incompleteSkus.withoutActiveBom,
    draftBoms: (boms.data ?? []).filter((bom) => bom.status === 'draft'),
  });

  const [orderData, purchasingTasks, inventoryTasks, productionTasks, shippingTasks] =
    await Promise.all([
      loadOrderTaskData(context, position),
      loadPurchasingTasks(context, position),
      loadInventoryTasks(context, position),
      loadProductionTasks(context, position),
      loadShippingTasks(context, position),
    ]);
  if (orderData) {
    // งานจัดซื้อ (อนุมัติ PO/ของเข้า) และใบสั่งผลิต/แผนขึ้นก่อน (งานประจำวัน) แล้วตามด้วยงานข้อมูลหลัก
    return {
      tasks: [
        ...productionTasks,
        ...shippingTasks,
        ...purchasingTasks,
        ...inventoryTasks,
        ...buildRescheduleTasks(position, orderData.rescheduleRequests, describeRescheduleRequest),
        ...buildOrderTasks(position, orderData),
        ...tasks,
      ],
      stats: buildOrderStats(orderData.orders, orderData.openPoItems.length),
      errorMessage: null,
    };
  }

  return {
    tasks: [...productionTasks, ...shippingTasks, ...purchasingTasks, ...inventoryTasks, ...tasks],
    stats: [
      {
        label: 'สาร/วัสดุ',
        value: materialCount.data ?? 0,
        tone: 'purple',
        href: '#/settings/data/materials',
      },
      { label: 'SKU', value: skuCount.data ?? 0, tone: 'gold', href: '#/settings/data/skus' },
      {
        label: 'ลูกค้า',
        value: customerCount.data ?? 0,
        tone: 'teal',
        href: '#/settings/data/customers',
      },
    ],
    errorMessage: [profiles, materials, skus].find((result) => !result.ok)?.errorMessage ?? null,
  };
}

/**
 * ข้อมูลงานใบสั่งผลิต/แผน — ถ้าฐานข้อมูลยังไม่ได้รันชุด 2 (ตารางไม่มี) คืน null แล้วหน้าแสดงแค่งานข้อมูลหลัก
 */
async function loadOrderTaskData(context, position) {
  const { dataService } = context;
  const today = planningRange(1);
  const planner = canWrite(position, 'plan_activities');
  const [orders, progress, poItems, planned, conflicts, todayActivities, rescheduleRequests] =
    await Promise.all([
      dataService.list('v_production_orders', {
        filters: [['status', 'not.in', '(shipped_closed,cancelled)']],
      }),
      planner ? dataService.list('v_customer_po_item_progress') : EMPTY_RESULT,
      planner
        ? dataService.list('customer_po_items', {
            select:
              'id, requested_delivery_date, skus(name), customer_purchase_orders(status, requested_delivery_date, customers(name))',
          })
        : EMPTY_RESULT,
      planner
        ? dataService.list('plan_activities', {
            select: 'production_order_id',
            filters: [['status', 'neq', 'cancelled']],
          })
        : EMPTY_RESULT,
      planner
        ? dataService.list('v_room_schedule_conflicts', {
            filters: [['second_end', 'gt', today.start.toISOString()]],
          })
        : EMPTY_RESULT,
      dataService.list('v_master_schedule', {
        filters: [
          ['planned_start', 'lt', today.end.toISOString()],
          ['planned_end', 'gt', today.start.toISOString()],
        ],
        order: [['planned_start', true]],
      }),
      // ชุด 3: ถ้าฐานข้อมูลยังไม่ได้รัน MIGRATIONS-03 จะได้ error → ถือว่าไม่มีคำขอ
      canWrite(position, 'reschedule_decision')
        ? dataService.list('v_reschedule_requests', {
            filters: [['status', 'eq', 'pending']],
            order: [['created_at', true]],
          })
        : EMPTY_RESULT,
    ]);
  if (!orders.ok) return null;
  const { openPoItems, ordersWithoutPlan } = prepareOrderTaskData({
    progressRows: progress.data ?? [],
    poItems: poItems.data ?? [],
    orders: orders.data,
    plannedOrderIds: (planned.data ?? []).map((row) => row.production_order_id),
  });
  return {
    orders: orders.data,
    openPoItems,
    ordersWithoutPlan,
    conflicts: conflicts.data ?? [],
    todayActivities: todayActivities.data ?? [],
    rescheduleRequests: rescheduleRequests.ok ? rescheduleRequests.data : [],
    todayKey: listThaiDateKeys(today)[0],
  };
}

/**
 * งานจัดซื้อ — ถ้าฐานข้อมูลยังไม่ได้รันชุด 4 (ตารางไม่มี) ได้ error → ถือว่าไม่มีงาน
 * โหลดเฉพาะตำแหน่งที่เกี่ยวข้อง (ผู้บริหาร จัดซื้อ วางแผน คลัง QC ผู้จัดการ)
 */
async function loadPurchasingTasks(context, position) {
  const { dataService } = context;
  const watchesArrivals = ARRIVAL_WATCHER_POSITIONS.includes(position);
  const handlesOrders =
    canWrite(position, 'purchase_order_approval') || canWrite(position, 'purchase_orders');
  if (!watchesArrivals && !handlesOrders) return [];
  const [orders, requests, arrivals] = await Promise.all([
    handlesOrders
      ? dataService.list('v_purchase_orders', {
          filters: [['status', 'in', '(draft,pending_approval,approved)']],
          order: [['created_at', true]],
        })
      : EMPTY_RESULT,
    canWrite(position, 'purchase_orders')
      ? dataService.list('purchase_requests', {
          select: '*, purchase_request_items(id)',
          filters: [['status', 'eq', 'open']],
          order: [['created_at', true]],
        })
      : EMPTY_RESULT,
    dataService.list('v_material_arrivals', { filters: [['status', 'eq', 'scheduled']] }),
  ]);
  return buildPurchasingTasks(position, {
    orders: orders.ok ? orders.data : [],
    openRequests: requests.ok ? requests.data : [],
    scheduledArrivals: arrivals.ok ? arrivals.data : [],
    todayKey: listThaiDateKeys(planningRange(1))[0],
  });
}

/**
 * งานคลัง/QC — ถ้าฐานข้อมูลยังไม่ได้รันชุด 5 ได้ error → ถือว่าไม่มีงาน
 */
async function loadInventoryTasks(context, position) {
  const { dataService } = context;
  const { profile } = context.sessionStore.getState();
  const wantsFg = FG_SUMMARY_POSITIONS.includes(position);
  const isManager = canWrite(position, 'stock_manager_actions');
  const wantsRequisitions =
    canWrite(position, 'requisitions_issue') || canWrite(position, 'requisitions_receive');
  // ใบเบิกอัตโนมัติของกิจกรรม "เบิก-ชั่ง" ที่ถึงกำหนด (ทำซ้ำได้ ไม่สร้างซ้ำ · ล้มเงียบถ้ายังไม่รันชุด 6)
  if (wantsRequisitions || canWrite(position, 'requisitions_create')) {
    await dataService.rpc('create_due_requisitions');
  }
  const [
    qcQueue,
    adjustments,
    rejected,
    reorder,
    fgSummary,
    levels,
    requisitions,
    nonPo,
    fgDispatch,
  ] = await Promise.all([
    canWrite(position, 'qc_inspections') ? dataService.list('v_qc_queue') : EMPTY_RESULT,
    canWrite(position, 'stock_manager_actions')
      ? dataService.list('v_stock_adjustments', {
          filters: [['status', 'eq', 'pending_approval']],
          order: [['created_at', true]],
        })
      : EMPTY_RESULT,
    canWrite(position, 'supplier_returns')
      ? dataService.list('v_stock_lots', {
          filters: [
            ['status', 'eq', 'rejected'],
            ['location_type', 'eq', 'quarantine'],
          ],
        })
      : EMPTY_RESULT,
    REORDER_WATCHER_POSITIONS.includes(position)
      ? dataService.list('v_material_stock', { filters: [['is_below_reorder', 'is', true]] })
      : EMPTY_RESULT,
    wantsFg
      ? dataService.list('v_fg_stock_summary', { order: [['sku_code', true]] })
      : EMPTY_RESULT,
    wantsFg || isManager ? dataService.list('sku_packaging_levels') : EMPTY_RESULT,
    wantsRequisitions || isManager
      ? dataService.list('v_material_requisitions', {
          filters: [['status', 'in', '(requested,partially_delivered,delivered,disputed)']],
          order: [['created_at', true]],
        })
      : EMPTY_RESULT,
    isManager
      ? dataService.list('v_non_po_receipts', { filters: [['status', 'eq', 'pending_approval']] })
      : EMPTY_RESULT,
    isManager
      ? dataService.list('v_fg_dispatch_requests', {
          filters: [['status', 'eq', 'pending_approval']],
        })
      : EMPTY_RESULT,
  ]);
  const levelsBySku = {};
  for (const row of levels.data ?? []) (levelsBySku[row.sku_id] ??= []).push(row);
  const okData = (result) => (result.ok ? result.data : []);
  return buildInventoryTasks(position, {
    userId: profile?.id,
    qcQueue: okData(qcQueue),
    pendingAdjustments: okData(adjustments),
    rejectedLots: okData(rejected),
    belowReorder: okData(reorder),
    fgSummary: okData(fgSummary),
    levelsBySku,
    requisitions: okData(requisitions),
    nonPoPending: okData(nonPo),
    fgDispatchPending: okData(fgDispatch),
  });
}

/** งานผลิต (ชุด 8) — ล้มเงียบถ้ายังไม่ได้รัน MIGRATIONS-08 */
async function loadProductionTasks(context, position) {
  const { dataService } = context;
  const wantsBatches = canWrite(position, 'production_steps');
  const wantsSteps =
    canWrite(position, 'qc_inspections') || canWrite(position, 'stock_manager_actions');
  const isManager = canWrite(position, 'stock_manager_actions');
  const [batches, steps, issues, closures, outputs] = await Promise.all([
    wantsBatches
      ? dataService.list('v_production_batches', {
          filters: [['status', 'not.in', '(closed,cancelled)']],
        })
      : EMPTY_RESULT,
    wantsSteps
      ? dataService.list('v_batch_steps', { filters: [['status', 'in', '(qc_pending,failed)']] })
      : EMPTY_RESULT,
    canWrite(position, 'stock_manager_actions')
      ? dataService.list('v_production_issues', { filters: [['status', 'eq', 'open']] })
      : EMPTY_RESULT,
    // ชุด 10: รายงาน Batch รอผู้จัดการรับทราบ · ใบสั่งผลิตปิดครบทุก Batch แต่ WIP ค้าง
    isManager
      ? dataService.list('v_batch_closures', { filters: [['acknowledged_at', 'is', null]] })
      : EMPTY_RESULT,
    isManager
      ? dataService.list('v_production_order_output', {
          filters: [
            ['open_batch_count', 'eq', 0],
            ['closed_batch_count', 'gt', 0],
            ['wip_balance', 'gt', 0],
          ],
        })
      : EMPTY_RESULT,
  ]);
  const okData = (result) => (result.ok ? result.data : []);
  return buildProductionTasks(position, {
    batches: okData(batches),
    steps: okData(steps),
    issues: okData(issues),
    closures: okData(closures),
    wipLeftovers: okData(outputs),
    profileId: context.sessionStore.getState().profile.id,
  });
}

/** แพ็ค/ส่ง/การเงิน (ชุด 11) + ค่าใช้จ่าย/เจ้าหนี้ (ชุด 14) — ถ้ายังไม่ได้รัน SQL ชุดนั้น (view ไม่มี) ได้ 0 การ์ด */
async function loadShippingTasks(context, position) {
  const { dataService } = context;
  const wantsNotes =
    canWrite(position, 'stock_manager_actions') || canWrite(position, 'delivery_transport');
  const billing = canSeeBilling(position);
  const wantsExpenses = billing || canWrite(position, 'stock_manager_actions');
  const [
    packingQueue,
    deliveryNotes,
    unbilled,
    bills,
    deductions,
    expenses,
    returns,
    periods,
    lineIssues,
    quotations,
    rdProjects,
    depositHolds,
  ] = await Promise.all([
    canWrite(position, 'packing') ? dataService.list('v_packing_queue') : EMPTY_RESULT,
    wantsNotes
      ? dataService.list('v_delivery_notes', {
          filters: [['status', 'in', '(pending_release,released,in_transit)']],
          order: [['created_at', true]],
        })
      : EMPTY_RESULT,
    billing ? dataService.list('v_unbilled_delivery_notes') : EMPTY_RESULT,
    billing
      ? dataService.list('v_receivable_documents', {
          filters: [['status', 'in', '(billed,partially_paid)']],
          order: [['due_date', true]],
        })
      : EMPTY_RESULT,
    canWrite(position, 'stock_manager_actions')
      ? dataService.list('v_bom_stock_deductions', {
          filters: [['status', 'eq', 'pending_approval']],
        })
      : EMPTY_RESULT,
    wantsExpenses
      ? dataService.list('v_expenses', {
          filters: [['status', 'in', '(pending_approval,approved,partially_paid)']],
          order: [['due_date', true]],
        })
      : EMPTY_RESULT,
    billing
      ? dataService.list('v_supplier_return_adjustments', {
          filters: [['adjusted_at', 'is', null]],
        })
      : EMPTY_RESULT,
    billing
      ? dataService.list('accounting_periods', { select: 'period_month, status' })
      : EMPTY_RESULT,
    // เฟส 4: LINE ส่งไม่สำเร็จ/ข้าม ใน 3 วันล่าสุด (ผู้บริหาร)
    canWrite(position, 'line_groups')
      ? dataService.list('v_notifications', {
          select: 'id, status, event_description, document_number',
          filters: [
            ['status', 'in', '(failed,skipped)'],
            ['created_at', 'gte', new Date(Date.now() - 3 * 864e5).toISOString()],
          ],
        })
      : EMPTY_RESULT,
    // ชุด 24: ใบเสนอราคาที่ยังไม่จบ (ร่าง/ส่งแล้ว)
    billing
      ? dataService.list('v_quotations', {
          select:
            'id, document_number, customer_name, status, price_approval_status, valid_until, missing_price_count',
          filters: [['status', 'in', '(draft,sent)']],
        })
      : EMPTY_RESULT,
    // ชุด 25: งาน R&D ที่ยังไม่ปิด (R&D/ผู้บริหาร)
    canWrite(position, 'rd_projects')
      ? dataService.list('v_rd_projects', {
          select:
            'id, document_number, project_name, status, due_date, sku_code, bom_id, bom_version, bom_status',
          filters: [['status', 'neq', 'closed']],
        })
      : EMPTY_RESULT,
    // ชุด 26: มัดจำยังไม่เข้า = ยังไม่เริ่มผลิต (ไม่มียอดเงิน)
    DEPOSIT_HOLD_POSITIONS.includes(position)
      ? dataService.list('v_deposit_holds', { order: [['requested_delivery_date', true]] })
      : EMPTY_RESULT,
  ]);
  const okData = (result) => (result.ok ? result.data : []);
  const expenseTasks = buildExpenseTasks(position, {
    expenses: okData(expenses),
    profileId: context.sessionStore.getState().profile.id,
    returns: okData(returns),
    // ยังไม่ได้รัน SQL ชุด 15 (ตารางไม่มี) → ไม่เตือนปิดเดือน
    periods: periods.ok && billing ? periods.data : null,
    todayKey: new Date(Date.now() + 7 * 36e5).toISOString().slice(0, 10),
  });
  return [
    ...buildNotificationTasks(position, { notifications: okData(lineIssues) }),
    ...buildDepositHoldTasks(position, okData(depositHolds)),
    ...buildRdTasks(position, {
      projects: okData(rdProjects),
      todayKey: new Date(Date.now() + 7 * 36e5).toISOString().slice(0, 10),
    }),
    ...buildQuotationTasks(position, {
      quotations: okData(quotations),
      todayKey: new Date(Date.now() + 7 * 36e5).toISOString().slice(0, 10),
    }),
    ...expenseTasks.filter(
      (task) => task.key.startsWith('expense-approve') || task.key.startsWith('month-close')
    ),
    ...buildShippingTasks(position, {
      packingQueue: okData(packingQueue),
      deliveryNotes: okData(deliveryNotes),
      unbilled: okData(unbilled),
      bills: okData(bills),
      deductions: okData(deductions),
      profileId: context.sessionStore.getState().profile.id,
    }),
    ...expenseTasks.filter(
      (task) => !task.key.startsWith('expense-approve') && !task.key.startsWith('month-close')
    ),
  ];
}
