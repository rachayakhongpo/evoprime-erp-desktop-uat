import { renderAssessmentReport } from '../modules/people/assessment-report.js';
import { renderEmployeeAssessments } from '../modules/people/employee-assessments.js';
import { renderRdHandoffsPage } from '../modules/rd/rd-workflow-page.js';
import { renderWarehouseBomPage } from '../modules/warehouse/warehouse-bom-page.js';
import { renderSalesOrderPage } from '../modules/sales/sales-order-page.js';
import { renderPermissionsPage } from '../modules/settings/permissions-page.js';
/**
 * รายการหน้าทั้งหมดของแอป
 * ทำอะไร: จับคู่ลิงก์ (pattern) กับฟังก์ชันวาดหน้า และระดับการเข้าถึง (access)
 * กติกาสำคัญ:
 *  - หน้าของแต่ละโมดูลให้ import จาก src/modules/<โมดูล>/ แล้วเพิ่มที่นี่
 *  - ไม่ใส่ access = หน้างานของพนักงาน (staff) · จำกัดตำแหน่งด้วย allowedPositions
 *    ความหมายแต่ละระดับดู src/app/auth/access-control.js
 *  - ลำดับสำคัญ: pattern ที่เจาะจงกว่า (เช่น /new) ต้องอยู่ก่อน /:id
 */
import { POSITIONS } from '../shared/constants/positions.js';
import { WRITE_PERMISSIONS } from '../shared/constants/write-permissions.js';
import { ACCESS, LOGIN_PATH, NO_ACCESS_PATH } from './auth/access-control.js';
import { RESET_PASSWORD_PATH } from './auth/password-recovery.js';
import { renderLoginPage } from './auth/login-page.js';
import { renderNoAccessPage } from './auth/no-access-page.js';
import { renderForgotPasswordPage } from './auth/forgot-password-page.js';
import { renderResetPasswordPage } from './auth/reset-password-page.js';
import { renderMyTasksPage } from './my-tasks/my-tasks-page.js';
import { renderDriveArchivePage } from '../modules/audit/drive-archive-page.js';
import { renderQuotationListPage } from '../modules/quotations/quotation-list-page.js';
import { renderQuotationFormPage } from '../modules/quotations/quotation-form-page.js';
import {
  renderQuotationDetailPage,
  renderQuotationPrintPage,
} from '../modules/quotations/quotation-detail-page.js';
import { renderInitialImportPage } from '../modules/settings/initial-import/initial-import-page.js';
import { renderRdListPage } from '../modules/rd/rd-list-page.js';
import { renderRdProjectFormPage } from '../modules/rd/rd-project-form-page.js';
import { renderRdProjectDetailPage } from '../modules/rd/rd-project-detail-page.js';
import { renderRdTrialFormPage } from '../modules/rd/rd-trial-form-page.js';
import { renderRdTrialPage, renderRdTrialPrintPage } from '../modules/rd/rd-trial-page.js';
import { renderDashboardPage } from '../modules/dashboard/dashboard-page.js';
import { authFrame } from './auth/auth-frame.js';
import { renderAccountPage } from '../modules/settings/account-page.js';
import {
  renderUserEditPage,
  renderUsersPage,
  renderUserViewPage,
} from '../modules/settings/users-page.js';
import { renderEntityListPage } from '../modules/settings/master-data/entity-list-page.js';
import { renderEntityFormPage } from '../modules/settings/master-data/entity-form-page.js';
import { renderSkuDetailPage } from '../modules/settings/sku-detail-page.js';
import { renderBomPage } from '../modules/settings/bom-page.js';
import { renderBomFormulaEditorPage } from '../modules/settings/bom-formula-editor-page.js';
import { renderCustomerPoListPage } from '../modules/customers/customer-po-list-page.js';
import { renderCustomerPoFormPage } from '../modules/customers/customer-po-form-page.js';
import { renderCustomerPoDetailPage } from '../modules/customers/customer-po-detail-page.js';
import { renderProductionOrderListPage } from '../modules/production-orders/production-order-list-page.js';
import { renderProductionOrderFormPage } from '../modules/production-orders/production-order-form-page.js';
import { renderProductionOrderDetailPage } from '../modules/production-orders/production-order-detail-page.js';
import { renderPlanningBoardPage } from '../modules/planning/planning-board-page.js';
import { renderPlanActivityFormPage } from '../modules/planning/plan-activity-form-page.js';
import { renderReservationsPage } from '../modules/planning/reservations-page.js';
import { renderPurchasingListPage } from '../modules/purchasing/purchasing-list-page.js';
import { renderPurchaseRequestFormPage } from '../modules/purchasing/purchase-request-form-page.js';
import { renderPurchaseRequestPage } from '../modules/purchasing/purchase-request-page.js';
import { renderPurchaseOrderFormPage } from '../modules/purchasing/purchase-order-form-page.js';
import { renderPurchaseOrderPage } from '../modules/purchasing/purchase-order-page.js';
import { renderReceivingListPage } from '../modules/warehouse/receiving-list-page.js';
import { renderReceiptPage } from '../modules/warehouse/receipt-page.js';
import { renderFgReceivePage } from '../modules/warehouse/fg-receive-page.js';
import { renderStockPage } from '../modules/warehouse/stock-page.js';
import { renderLotPage } from '../modules/warehouse/lot-page.js';
import { renderStockAdjustPage } from '../modules/warehouse/stock-adjust-page.js';
import { renderStockAdjustmentDecisionPage } from '../modules/warehouse/stock-adjustment-decision-page.js';
import { renderQcQueuePage } from '../modules/qc/qc-queue-page.js';
import { renderQcInspectionPage } from '../modules/qc/qc-inspection-page.js';
import { renderQcFormTemplatesPage } from '../modules/qc/qc-form-templates-page.js';
import { renderInventorySettingsPage } from '../modules/settings/inventory-settings-page.js';
import { renderNonPoReceiptFormPage } from '../modules/warehouse/non-po-receipt-form-page.js';
import { renderNonPoReceiptPage } from '../modules/warehouse/non-po-receipt-page.js';
import { renderFgDispatchDecisionPage } from '../modules/warehouse/fg-dispatch-decision-page.js';
import { renderRequisitionListPage } from '../modules/warehouse/requisition-list-page.js';
import { renderRequisitionPage } from '../modules/warehouse/requisition-page.js';
import { renderSupplementaryRequisitionPage } from '../modules/warehouse/supplementary-requisition-page.js';
import { renderBatchListPage } from '../modules/production/batch-list-page.js';
import { renderBatchPage } from '../modules/production/batch-page.js';
import { renderBatchClosePage } from '../modules/production/batch-close-page.js';
import { renderBatchReportPage } from '../modules/production/batch-report-page.js';
import { renderPackingPage } from '../modules/shipping/packing-page.js';
import { renderFgLabelsPage } from '../modules/shipping/fg-labels-page.js';
import { renderDeliveryListPage } from '../modules/shipping/delivery-list-page.js';
import { renderDeliveryFormPage } from '../modules/shipping/delivery-form-page.js';
import { renderDeliveryDetailPage } from '../modules/shipping/delivery-detail-page.js';
import { renderDeliveryPrintPage } from '../modules/shipping/delivery-print-page.js';
import { renderBillingListPage } from '../modules/finance/billing-list-page.js';
import {
  renderInvoiceDetailPage,
  renderInvoicePrintPage,
} from '../modules/finance/invoice-detail-page.js';
import {
  renderReceiptDetailPage,
  renderReceiptPrintPage,
} from '../modules/finance/receipt-detail-page.js';
import {
  renderBillingDetailPage,
  renderBillingPrintPage,
} from '../modules/finance/billing-detail-page.js';
import { renderCompanyProfilePage } from '../modules/settings/company-profile-page.js';
import { renderAccountingPage } from '../modules/accounting/accounting-page.js';
import { renderExpenseListPage } from '../modules/finance/expense-list-page.js';
import { renderExpenseFormPage } from '../modules/finance/expense-form-page.js';
import { renderExpenseDetailPage } from '../modules/finance/expense-detail-page.js';
import { renderAccountingSettingsPage } from '../modules/settings/accounting-settings-page.js';
import { renderMonthClosePage } from '../modules/accounting/month-close-page.js';
import { renderNotificationSettingsPage } from '../modules/settings/notification-settings-page.js';
import { renderReportsPage } from '../modules/reports/reports-page.js';
import { renderAuditLogPage } from '../modules/audit/audit-log-page.js';
import { renderLotTracePage } from '../modules/trace/lot-trace-page.js';
import { renderQrLabelsPage } from '../modules/trace/qr-labels-page.js';
import { renderFinanceDashboardPage } from '../modules/finance/finance-dashboard-page.js';
import { renderFinanceReportsPage } from '../modules/finance/finance-reports-page.js';
import { renderExpenseCategoriesPage } from '../modules/settings/expense-categories-page.js';
import { renderBomDeductionFormPage } from '../modules/warehouse/bom-deduction-form-page.js';
import {
  renderBomDeductionDetailPage,
  renderBomDeductionListPage,
} from '../modules/warehouse/bom-deduction-pages.js';

const EXECUTIVE_ONLY = [POSITIONS.EXECUTIVE];

export const ROUTES = [
  {
    pattern: '/people/assessment-report',
    render: renderAssessmentReport,
    allowedPositions: [POSITIONS.EXECUTIVE, 'developer'],
    allowedRealPositions: [POSITIONS.EXECUTIVE, 'developer'],
  },
  ...['self', 'peer'].map((kind) => ({
    pattern: `/people/assessments/${kind}`,
    render: (container, _params, context) =>
      renderEmployeeAssessments(container, { kind }, context),
  })),

  {
    pattern: LOGIN_PATH,
    render: renderLoginPage,
    access: ACCESS.PUBLIC,
    redirectWhenSignedIn: true,
  },
  {
    pattern: '/forgot-password',
    render: renderForgotPasswordPage,
    access: ACCESS.PUBLIC,
    redirectWhenSignedIn: true,
  },
  { pattern: NO_ACCESS_PATH, render: renderNoAccessPage, access: ACCESS.SIGNED_IN },
  { pattern: RESET_PASSWORD_PATH, render: renderResetPasswordPage, access: ACCESS.SIGNED_IN },
  {
    pattern: '/',
    render: (container) =>
      container.append(
        authFrame('ยินดีต้อนรับเข้าสู่ระบบ ERP 2.0 OEM Factory', [], 'workspace-welcome')
      ),
  },
  { pattern: '/tasks', render: renderMyTasksPage },
  // Dashboard ต่อฝ่าย (ชุด 20) — ฝ่ายที่เห็นตัดสินในหน้า (dashboardsFor) · ตัวเลขผ่าน RLS ของผู้ดู
  { pattern: '/dashboard', render: renderDashboardPage },
  { pattern: '/dashboard/:department', render: renderDashboardPage },
  { pattern: '/dashboard/:department/:range', render: renderDashboardPage },
  { pattern: '/dashboard/:department/:range/:start/:end', render: renderDashboardPage },
  { pattern: '/settings', redirectTo: '/' },
  {
    pattern: '/settings/change-password',
    render: (container, params, context) =>
      renderResetPasswordPage(container, params, context, { inAccount: true }),
  },
  { pattern: '/settings/account', render: renderAccountPage },
  {
    pattern: '/settings/permissions',
    render: renderPermissionsPage,
    allowedPositions: ['developer'],
  },
  { pattern: '/settings/users', render: renderUsersPage, allowedPositions: EXECUTIVE_ONLY },
  {
    pattern: '/settings/users/:id/view',
    render: renderUserViewPage,
    allowedPositions: EXECUTIVE_ONLY,
  },
  { pattern: '/settings/users/:id', render: renderUserEditPage, allowedPositions: EXECUTIVE_ONLY },
  { pattern: '/settings/data/:entity', render: renderEntityListPage },
  {
    pattern: '/settings/data/:entity/new',
    render: (container, params, context) =>
      renderEntityFormPage(container, { entity: params.entity }, context),
  },
  {
    pattern: '/settings/data/customers/:id/view',
    render: (container, params, context) =>
      renderEntityFormPage(container, { ...params, entity: 'customers', viewOnly: true }, context),
  },
  {
    pattern: '/settings/data/material-groups/:id/view',
    render: (container, params, context) =>
      renderEntityFormPage(
        container,
        { ...params, entity: 'material-groups', viewOnly: true },
        context
      ),
  },
  { pattern: '/settings/data/:entity/:id', render: renderEntityFormPage },
  { pattern: '/settings/skus/:id', render: renderSkuDetailPage },
  {
    pattern: '/settings/data/skus/:id/view',
    render: (container, params, context) =>
      renderSkuDetailPage(container, { ...params, viewOnly: true }, context),
  },
  {
    pattern: '/settings/skus/:skuId/formula',
    render: renderBomFormulaEditorPage,
    allowedPositions: WRITE_PERMISSIONS.bom_formula,
  },
  { pattern: '/settings/boms/:id', render: renderBomPage },
  { pattern: '/customer-pos', render: renderCustomerPoListPage },
  {
    pattern: '/customer-pos/new',
    render: renderCustomerPoFormPage,
    allowedPositions: WRITE_PERMISSIONS.customer_purchase_orders,
  },
  { pattern: '/customer-pos/:id', render: renderCustomerPoDetailPage },
  {
    pattern: '/customer-pos/:id/view',
    render: (node, params, context) =>
      renderCustomerPoDetailPage(node, { ...params, viewOnly: true }, context),
  },
  {
    pattern: '/customer-pos/:id/edit',
    render: (node, params, context) =>
      renderCustomerPoDetailPage(node, { ...params, edit: true }, context),
  },
  { pattern: '/customer-pos/:id/so', render: renderSalesOrderPage },
  { pattern: '/production-orders', render: renderProductionOrderListPage },
  {
    pattern: '/production-orders/new',
    render: renderProductionOrderFormPage,
    allowedPositions: WRITE_PERMISSIONS.production_orders,
  },
  {
    pattern: '/production-orders/new/:poItemId',
    render: renderProductionOrderFormPage,
    allowedPositions: WRITE_PERMISSIONS.production_orders,
  },
  { pattern: '/production-orders/:id', render: renderProductionOrderDetailPage },
  { pattern: '/planning', render: renderPlanningBoardPage },
  { pattern: '/planning/reservations', render: renderReservationsPage },
  {
    pattern: '/planning/activities/new/:orderId',
    render: renderPlanActivityFormPage,
    allowedPositions: WRITE_PERMISSIONS.plan_activities,
  },
  {
    pattern: '/planning/activities/:id',
    render: renderPlanActivityFormPage,
    allowedPositions: WRITE_PERMISSIONS.plan_activities,
  },
  { pattern: '/purchasing', render: renderPurchasingListPage },
  {
    pattern: '/purchasing/requests/new',
    render: renderPurchaseRequestFormPage,
    allowedPositions: WRITE_PERMISSIONS.purchase_requests,
  },
  { pattern: '/purchasing/requests/:id', render: renderPurchaseRequestPage },
  {
    pattern: '/purchasing/orders/new',
    render: renderPurchaseOrderFormPage,
    allowedPositions: WRITE_PERMISSIONS.purchase_orders,
  },
  {
    pattern: '/purchasing/orders/new/:requestId',
    render: renderPurchaseOrderFormPage,
    allowedPositions: WRITE_PERMISSIONS.purchase_orders,
  },
  {
    pattern: '/purchasing/orders/:id/edit',
    render: renderPurchaseOrderFormPage,
    allowedPositions: WRITE_PERMISSIONS.purchase_orders,
  },
  { pattern: '/purchasing/orders/:id', render: renderPurchaseOrderPage },
  // เฟส 2 ชุด A: รับของ · QC · สต็อก (อ่านได้ทุกพนักงาน — ชื่อสาร/รูปกรองที่ฐานข้อมูล)
  { pattern: '/warehouse/receiving', render: renderReceivingListPage },
  {
    pattern: '/warehouse/receiving/:deliveryId',
    render: renderReceiptPage,
  },
  {
    pattern: '/warehouse/fg/receive',
    render: renderFgReceivePage,
    allowedPositions: WRITE_PERMISSIONS.fg_manual,
  },
  { pattern: '/stock', render: renderStockPage },
  {
    pattern: '/stock/wip',
    render: (container, _params, context) => renderStockPage(container, { tab: 'wip' }, context),
  },
  {
    pattern: '/stock/packaging',
    render: (container, _params, context) =>
      renderStockPage(container, { tab: 'packaging' }, context),
  },
  ...[
    ['/stock/rm/new', 'raw_material'],
    ['/stock/packaging/new', 'packaging'],
  ].map(([pattern, stockTab]) => ({
    pattern,
    render: (container, _params, context) =>
      renderEntityFormPage(container, { entity: 'materials', stockTab }, context),
  })),
  { pattern: '/warehouse/bom', render: renderWarehouseBomPage },
  {
    pattern: '/stock/fg',
    render: (container, _params, context) => renderStockPage(container, { tab: 'fg' }, context),
  },
  { pattern: '/stock/lots/:lotId', render: renderLotPage },
  {
    pattern: '/stock/adjust',
    render: renderStockAdjustPage,
    allowedPositions: WRITE_PERMISSIONS.stock_operations,
  },
  {
    pattern: '/stock/adjust/:mode',
    render: renderStockAdjustPage,
    allowedPositions: WRITE_PERMISSIONS.stock_operations,
  },
  {
    pattern: '/stock/adjust/:mode/:lotId',
    render: renderStockAdjustPage,
    allowedPositions: WRITE_PERMISSIONS.stock_operations,
  },
  { pattern: '/stock/adjustments/:id', render: renderStockAdjustmentDecisionPage },
  { pattern: '/qc', render: renderQcQueuePage },
  { pattern: '/qc/lots/:lotId', render: renderQcInspectionPage },
  { pattern: '/settings/qc-forms', render: renderQcFormTemplatesPage },
  { pattern: '/settings/inventory', render: renderInventorySettingsPage },
  { pattern: '/settings/company', render: renderCompanyProfilePage },
  { pattern: '/settings/expense-categories', render: renderExpenseCategoriesPage },
  { pattern: '/settings/accounting', render: renderAccountingSettingsPage },
  // เฟส 4: ย้อนรอย Lot · ป้าย QR (ทุกตำแหน่ง — เห็นตามสิทธิ์)
  { pattern: '/trace/lots/:lotId', render: renderLotTracePage },
  { pattern: '/labels/qr', render: renderQrLabelsPage },
  { pattern: '/labels/qr/:lotIds', render: renderQrLabelsPage },
  // เฟส 4 PR #24: รายงาน (เห็นตามสิทธิ์) · audit log (ผู้บริหาร)
  {
    pattern: '/reports',
    render: renderReportsPage,
    allowedPositions: WRITE_PERMISSIONS.reports_view,
  },
  {
    pattern: '/reports/:kind',
    render: renderReportsPage,
    allowedPositions: WRITE_PERMISSIONS.reports_view,
  },
  // ใบเสนอราคา QT (ชุด 24) — มีราคาขาย · ฐานข้อมูลบังคับอีกชั้น
  // ชุด 27: ดู/พิมพ์ = รวมพนักงานบัญชี · ทำ/แก้ร่าง = หัวหน้าบัญชี/ผู้บริหาร/วางแผน
  ...[
    ['/quotations', renderQuotationListPage, WRITE_PERMISSIONS.quotations_view],
    ['/quotations/tab/:tab', renderQuotationListPage, WRITE_PERMISSIONS.quotations_view],
    ['/quotations/new', renderQuotationFormPage, WRITE_PERMISSIONS.quotations],
    ['/quotations/:id/edit', renderQuotationFormPage, WRITE_PERMISSIONS.quotations],
    ['/quotations/:id/print', renderQuotationPrintPage, WRITE_PERMISSIONS.quotations_view],
    ['/quotations/:id', renderQuotationDetailPage, WRITE_PERMISSIONS.quotations_view],
  ].map(([pattern, render, allowedPositions]) => ({ pattern, render, allowedPositions })),
  ...['/rd-handoffs', '/rd-handoffs/:id'].map((pattern) => ({
    pattern,
    render: renderRdHandoffsPage,
    allowedPositions: [
      'rd',
      'executive',
      'production',
      'planner',
      'factory_manager',
      'warehouse',
      'purchasing',
    ],
  })),
  // R&D พัฒนาสูตร (ชุด 25) — R&D/ผู้บริหาร (ความลับสูงสุด · ฐานข้อมูลบังคับอีกชั้น)
  ...[
    ['/rd', renderRdListPage],
    ['/rd/tab/:tab', renderRdListPage],
    ['/rd/new', renderRdProjectFormPage],
    ['/rd/:id/edit', renderRdProjectFormPage],
    ['/rd/:id/trials/new', renderRdTrialFormPage],
    ['/rd/:id/trials/new/:fromTrialId', renderRdTrialFormPage],
    ['/rd/:id/trials/:trialId/edit', renderRdTrialFormPage],
    ['/rd/:id/trials/:trialId/print', renderRdTrialPrintPage],
    ['/rd/:id/trials/:trialId', renderRdTrialPage],
    ['/rd/:id', renderRdProjectDetailPage],
  ].map(([pattern, render]) => ({
    pattern,
    render,
    allowedPositions: WRITE_PERMISSIONS.rd_projects,
  })),
  // นำเข้าข้อมูลตั้งต้นจาก Excel (ชุด 23) — ฐานข้อมูลบังคับผู้บริหารอีกชั้น
  {
    pattern: '/settings/import',
    render: renderInitialImportPage,
    allowedPositions: EXECUTIVE_ONLY,
  },
  {
    pattern: '/settings/drive-archive',
    render: renderDriveArchivePage,
    allowedPositions: EXECUTIVE_ONLY,
  },
  {
    pattern: '/settings/audit',
    render: renderAuditLogPage,
    allowedPositions: WRITE_PERMISSIONS.profiles,
  },
  // เฟส 4: แจ้งเตือน LINE (ผู้บริหาร · ผู้จัดการโรงงานดูประวัติอย่างเดียว)
  {
    pattern: '/settings/notifications',
    render: renderNotificationSettingsPage,
    allowedPositions: WRITE_PERMISSIONS.line_history,
  },
  {
    pattern: '/settings/notifications/:tab',
    render: renderNotificationSettingsPage,
    allowedPositions: WRITE_PERMISSIONS.line_history,
  },
  // เฟส 3.5 บัญชีโรงงาน: ส่งออก FlowAccount
  {
    pattern: '/accounting',
    render: renderAccountingPage,
    allowedPositions: WRITE_PERMISSIONS.accounting_export,
  },
  // ชุด 14: ค่าใช้จ่าย/เจ้าหนี้ (หน้าคงที่ก่อน :id)
  {
    pattern: '/expenses',
    render: renderExpenseListPage,
    allowedPositions: WRITE_PERMISSIONS.expenses_record,
  },
  {
    pattern: '/expenses/new',
    render: renderExpenseFormPage,
    allowedPositions: WRITE_PERMISSIONS.expenses_record,
  },
  {
    pattern: '/expenses/tab/:tab',
    render: renderExpenseListPage,
    allowedPositions: WRITE_PERMISSIONS.expenses_record,
  },
  {
    pattern: '/expenses/:id',
    render: renderExpenseDetailPage,
    allowedPositions: WRITE_PERMISSIONS.expenses_record,
  },
  // ชุด 15: ปิดเดือน · Dashboard การเงิน · รายงาน (ผู้บริหาร + การเงิน)
  ...[
    ['/accounting/close', renderMonthClosePage],
    ['/accounting/close/:month', renderMonthClosePage],
    ['/finance/dashboard', renderFinanceDashboardPage],
    ['/finance/dashboard/:month/:range', renderFinanceDashboardPage],
    ['/finance/reports', renderFinanceReportsPage],
  ].map(([pattern, render]) => ({
    pattern,
    render,
    allowedPositions: WRITE_PERMISSIONS.accounting_export,
  })),
  // ชุด 12: ตัดสต็อค BOM+FIFO (เมนูแยก)
  { pattern: '/stock/deductions', render: renderBomDeductionListPage },
  {
    pattern: '/stock/deductions/new',
    render: renderBomDeductionFormPage,
    allowedPositions: WRITE_PERMISSIONS.stock_deductions_request,
  },
  { pattern: '/stock/deductions/:id', render: renderBomDeductionDetailPage },
  // เฟส 3 ชุด C: แพ็ค · ใบส่งของ · ใบวางบิล (หน้าคงที่ก่อน :id)
  { pattern: '/packing', render: renderPackingPage },
  { pattern: '/packing/labels/:lotId', render: renderFgLabelsPage },
  { pattern: '/shipping', render: renderDeliveryListPage },
  {
    pattern: '/shipping/new',
    render: renderDeliveryFormPage,
    allowedPositions: WRITE_PERMISSIONS.delivery_notes,
  },
  { pattern: '/shipping/tab/:tab', render: renderDeliveryListPage },
  { pattern: '/shipping/:id/print', render: renderDeliveryPrintPage },
  { pattern: '/shipping/:id', render: renderDeliveryDetailPage },
  {
    pattern: '/billing',
    render: renderBillingListPage,
    allowedPositions: WRITE_PERMISSIONS.billing,
  },
  {
    pattern: '/billing/tab/:tab',
    render: renderBillingListPage,
    allowedPositions: WRITE_PERMISSIONS.billing,
  },
  {
    pattern: '/invoices/:id/print',
    render: renderInvoicePrintPage,
    allowedPositions: WRITE_PERMISSIONS.billing,
  },
  {
    pattern: '/invoices/:id',
    render: renderInvoiceDetailPage,
    allowedPositions: WRITE_PERMISSIONS.billing,
  },
  {
    pattern: '/receipts/:id/print',
    render: renderReceiptPrintPage,
    allowedPositions: WRITE_PERMISSIONS.billing,
  },
  {
    pattern: '/receipts/:id',
    render: renderReceiptDetailPage,
    allowedPositions: WRITE_PERMISSIONS.billing,
  },
  {
    pattern: '/billing/:id/print',
    render: renderBillingPrintPage,
    allowedPositions: WRITE_PERMISSIONS.billing,
  },
  {
    pattern: '/billing/:id',
    render: renderBillingDetailPage,
    allowedPositions: WRITE_PERMISSIONS.billing,
  },
  // เฟส 2 ชุด B: รับเข้าไม่มี PO · ใบเบิก · อนุมัติส่งออก FG
  {
    pattern: '/warehouse/non-po/new',
    render: renderNonPoReceiptFormPage,
    allowedPositions: WRITE_PERMISSIONS.non_po_receipts,
  },
  { pattern: '/warehouse/non-po/:id', render: renderNonPoReceiptPage },
  { pattern: '/stock/fg-dispatches/:id', render: renderFgDispatchDecisionPage },
  { pattern: '/requisitions', render: renderRequisitionListPage },
  {
    pattern: '/requisitions/new/:orderId',
    render: renderSupplementaryRequisitionPage,
    allowedPositions: WRITE_PERMISSIONS.requisitions_supplementary,
  },
  { pattern: '/requisitions/:id', render: renderRequisitionPage },
  // เฟส 3 ชุด A: ผลิต 3 ขั้น
  { pattern: '/production', render: renderBatchListPage },
  {
    pattern: '/batches/:id/close',
    render: renderBatchClosePage,
    allowedPositions: WRITE_PERMISSIONS.production_close,
  },
  { pattern: '/batches/:id/report', render: renderBatchReportPage },
  { pattern: '/batches/:id', render: renderBatchPage },
];

export const NOT_FOUND_ROUTE = {
  pattern: '*',
  access: ACCESS.PUBLIC,
  render: (container) => {
    container.textContent = 'ไม่พบหน้านี้';
  },
};
