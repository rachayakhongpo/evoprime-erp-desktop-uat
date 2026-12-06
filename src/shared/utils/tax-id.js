export const TAX_ID_MESSAGE = 'เลขประจำตัวผู้เสียภาษีต้องเป็นตัวเลข 13 หลัก';

export function taxIdError(value) {
  if (value === null || value === undefined || value === '') return null;
  if (typeof value !== 'string') return TAX_ID_MESSAGE;
  if (value.length > 13) return 'เลขประจำตัวผู้เสียภาษีเกิน 13 หลัก';
  return /^[0-9]{13}$/.test(value) ? null : TAX_ID_MESSAGE;
}

export function bindTaxIdField(input, errorElement) {
  input.inputMode = 'numeric';
  const validate = () => {
    const error = taxIdError(input.value);
    input.setCustomValidity(error ?? '');
    input.setAttribute('aria-invalid', String(Boolean(error)));
    errorElement.textContent = error ?? '';
  };
  input.addEventListener('input', validate);
  input.addEventListener('blur', validate);
  validate();
}
