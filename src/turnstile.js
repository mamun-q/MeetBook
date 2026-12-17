// Cloudflare Turnstile (explicit render) for the auth forms.
// Frontend FIRST: the widget + captchaToken are wired into sign-up,
// sign-in and password-reset while Supabase captcha is still OFF, so
// enabling it server-side later needs no app change. The sitekey is
// public by design. Google OAuth never touches this module.
export const TURNSTILE_SITEKEY = '0x4AAAAAAG0TQ5QSYhMY75Uz';
export const TURNSTILE_MISSING_MSG = 'আগে যাচাই বক্সটা সম্পূর্ণ করো, তারপর আবার চেষ্টা করো।';

let scriptPromise = null;
let currentToken = '';
let currentWidgetId = null;

function loadTurnstileScript() {
  if (typeof window === 'undefined') return Promise.reject(new Error('no window'));
  if (window.turnstile) return Promise.resolve(window.turnstile);
  if (!scriptPromise) {
    scriptPromise = new Promise((resolve, reject) => {
      const s = document.createElement('script');
      s.src = 'https://challenges.cloudflare.com/turnstile/v0/api.js?render=explicit';
      s.async = true;
      s.defer = true;
      s.onload = () => resolve(window.turnstile);
      s.onerror = () => { scriptPromise = null; reject(new Error('Turnstile script failed to load')); };
      document.head.appendChild(s);
    });
  }
  return scriptPromise;
}

// Render the widget into every [data-turnstile] box under root (the
// login and register forms each carry one). Safe to call after every
// render(): boxes already holding a widget are skipped, and a token
// earned before a DOM rebuild stays valid until it is used/reset.
export function mountTurnstile(root = document) {
  const boxes = root.querySelectorAll('[data-turnstile]:not([data-turnstile-ready])');
  if (!boxes.length) return;
  loadTurnstileScript().then((turnstile) => {
    boxes.forEach((box) => {
      if (!box.isConnected || box.dataset.turnstileReady) return;
      box.dataset.turnstileReady = '1';
      try {
        currentWidgetId = turnstile.render(box, {
          sitekey: TURNSTILE_SITEKEY,
          theme: 'auto',
          size: 'flexible',
          language: 'bn',
          callback: (token) => { currentToken = token || ''; },
          'expired-callback': () => { currentToken = ''; },
          'error-callback': () => { currentToken = ''; }
        });
      } catch { /* widget failure surfaces as the missing-token error */ }
    });
  }).catch(() => { /* offline/blocked: submit shows the Bangla error */ });
}

export function getTurnstileToken() {
  return currentToken;
}

// Tokens are single-use: clear + reset the widget after every attempt
// (success or failure) so the next try earns a fresh one.
export function resetTurnstile() {
  currentToken = '';
  try {
    if (typeof window !== 'undefined' && window.turnstile && currentWidgetId !== null) {
      window.turnstile.reset(currentWidgetId);
    }
  } catch { /* best-effort */ }
}
