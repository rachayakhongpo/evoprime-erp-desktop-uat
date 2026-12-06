let turnstileScript;

function loadTurnstile() {
  if (window.turnstile) return Promise.resolve(window.turnstile);
  turnstileScript ??= new Promise((resolve, reject) => {
    const script = document.createElement('script');
    script.src = 'https://challenges.cloudflare.com/turnstile/v0/api.js?render=explicit';
    script.async = true;
    script.onload = () =>
      window.turnstile ? resolve(window.turnstile) : reject(new Error('Turnstile is unavailable'));
    script.onerror = () => {
      turnstileScript = undefined;
      script.remove();
      reject(new Error('Turnstile failed to load'));
    };
    document.head.append(script);
  });
  return turnstileScript;
}

export async function startRecoveryChallenge(host, sitekey, onToken, onError) {
  const turnstile = await loadTurnstile();
  if (!host.isConnected) return () => {};
  const widget = turnstile.render(host, {
    sitekey,
    action: 'password_recovery',
    callback: onToken,
    'expired-callback': () => onToken(''),
    'error-callback': () => {
      onToken('');
      onError();
    },
  });
  return () => {
    onToken('');
    if (host.isConnected) turnstile.reset(widget);
  };
}
