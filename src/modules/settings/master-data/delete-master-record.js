import { element } from '../../../shared/ui/dom.js';
import { setBusy } from '../../../shared/ui/form-helpers.js';

export function deleteMasterRecordButton({ context, entityKey, id, name, onError }) {
  if (context.sessionStore.getState().profile.realPositionCode !== 'developer') return null;
  const button = element('button', {
    className: 'button is-danger',
    text: 'ลบรายการ',
    attributes: { type: 'button' },
  });
  button.addEventListener('click', async () => {
    if (!window.confirm(`ลบรายการ “${name}” หรือไม่? การลบจะมีผลทันที`)) return;
    setBusy(button, true, 'กำลังลบ…');
    const result = await context.dataService.rpc('delete_master_record', {
      entity_key: entityKey,
      target_id: id,
    });
    setBusy(button, false);
    if (!result.ok || !result.data) {
      onError(result.errorMessage ?? 'ไม่พบรายการที่จะลบ กรุณาตรวจข้อมูลอีกครั้ง');
      return;
    }
    if (context.onEditSaved) return context.onEditSaved();
    window.location.hash = `#/settings/data/${entityKey}`;
  });
  return button;
}
