import { element } from './dom.js';

export function createFileChooser({ label, accept, multiple = false, selectionUnit = 'ไฟล์' }) {
  const input = element('input', {
    attributes: { type: 'file', accept, multiple, hidden: true, 'aria-label': label },
  });
  const button = element('button', {
    className: 'button is-compact file-chooser-button',
    text: 'Choose File',
    attributes: { type: 'button', 'aria-label': `Choose File · ${label}` },
    on: { click: () => input.click() },
  });
  const names = element('span', {
    className: 'file-selection',
    attributes: { role: 'status', hidden: true },
  });
  const displaySelection = (files = input.files ?? []) => {
    const filenames = Array.from(files, ({ name }) => name).join(', ');
    button.title = filenames || label;
    names.hidden = !files.length;
    names.textContent =
      files.length > 1 ? `เลือกแล้ว ${files.length} ${selectionUnit} · ${filenames}` : filenames;
    button.setAttribute(
      'aria-label',
      `Choose File · ${label}${files.length ? ` · ${files.length} ไฟล์` : ''}`
    );
  };
  input.addEventListener('change', () => displaySelection());
  return {
    input,
    button,
    displaySelection,
    element: element('span', { className: 'file-chooser' }, [button, input, names]),
  };
}
