// Feature flags (production checklist #14, 2026-12-25).
// Static defaults ship in code; a device-local override in localStorage
// ('meetbook_flags_v1', JSON object) can flip a flag for testing/kill-switch
// without a deploy. Flags gate only optional behaviour — core flows never
// depend on them, so a bad override cannot break the app.
export const FLAG_DEFAULTS = {
  errorTracking: true, // remote client-error beacon (see errorTracking.js)
  undoDelete: true // 6-second undo window on post deletion
};

export function resolveFlags(overrides = {}) {
  const out = { ...FLAG_DEFAULTS };
  for (const key of Object.keys(FLAG_DEFAULTS)) {
    if (typeof overrides?.[key] === 'boolean') out[key] = overrides[key];
  }
  return out;
}

export function loadFlags() {
  if (typeof localStorage === 'undefined') return { ...FLAG_DEFAULTS };
  try {
    return resolveFlags(JSON.parse(localStorage.getItem('meetbook_flags_v1') || '{}'));
  } catch {
    return { ...FLAG_DEFAULTS };
  }
}

export const flags = loadFlags();
