// Remote client-error tracking (production checklist #13, 2026-12-25).
// Complements the existing on-device collector (utils.recordClientError):
// uncaught errors and unhandled promise rejections are also beaconed to
// the Supabase `client_errors` table (insert-only RLS, see
// supabase/client-errors-2026-12-25.sql) so breakage on cheap phones is
// visible without asking the user. Best-effort only: deduped, capped per
// session, every failure swallowed — tracking must never break the app.
// Until the SQL is applied the insert simply fails silently.
import { supabase, supabaseReady } from './supabase.js';
import { recordClientError } from './utils.js';
import { flags } from './flags.js';

export const ERROR_REPORT_CAP = 5;

// Pure gate: same message once per session, hard cap per session.
export function shouldReport(seen, message, cap = ERROR_REPORT_CAP) {
  if (!message) return false;
  if (seen.size >= cap) return false;
  return !seen.has(message);
}

const seen = new Set();

export function reportClientError(rawMessage, source = 'error') {
  const message = String(rawMessage || 'Unknown error').slice(0, 300);
  recordClientError(message);
  if (!flags.errorTracking || !supabaseReady || !supabase) return;
  if (!shouldReport(seen, message)) return;
  seen.add(message);
  try {
    supabase.from('client_errors').insert({
      message,
      source,
      page: String(location.hash || '').slice(0, 200),
      ua: String(navigator.userAgent || '').slice(0, 200)
    }).then(() => {}, () => {});
  } catch { /* best-effort */ }
}

export function installErrorTracking() {
  window.addEventListener('error', (e) => reportClientError(e.message, 'error'));
  window.addEventListener('unhandledrejection', (e) => {
    const reason = e.reason;
    reportClientError(reason?.message || String(reason || 'Unhandled rejection'), 'unhandledrejection');
  });
}
