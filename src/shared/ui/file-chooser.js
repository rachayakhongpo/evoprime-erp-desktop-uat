import { element } from './dom.js';

export function createFileChooser({ label, accept, multiple = false }) {
  const input = element('input', {
    attributes: { type: 'file', accept, multiple, hidden: true, 'aria-label': label },
  });
  const button = element('button', {
    className: 'button is-compact file-chooser-button',
    text: 'Choose File',
    attributes: { type: 'button', 'aria-label': `Choose File · ${label}` },
    on: { click: () => input.click() },
  });
  const displaySelection = (files = input.files ?? []) => {
    button.title = Array.from(files, (file) => file.name).join(', ') || label;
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
    element: element('span', { className: 'file-chooser' }, [button, input]),
  };
}
