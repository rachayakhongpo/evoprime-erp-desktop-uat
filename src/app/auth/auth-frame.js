import { element } from '../../shared/ui/dom.js';

export function authFrame(title, children) {
  return element('div', { className: 'auth-screen' }, [
    element(
      'section',
      { className: 'auth-panel', attributes: { 'aria-labelledby': 'auth-title' } },
      [
        element('img', {
          className: 'auth-logo',
          attributes: {
            src: '/evo-prime-logo-v45.webp',
            alt: 'EVO Prime',
            width: '112',
            height: '112',
          },
        }),
        element('h1', { className: 'auth-title', text: title, attributes: { id: 'auth-title' } }),
        ...children,
      ]
    ),
  ]);
}
