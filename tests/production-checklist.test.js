// Production checklist 2026-12-25: feature flags + error-report gate.
import { describe, it, expect } from 'vitest';
import { FLAG_DEFAULTS, resolveFlags } from '../src/flags.js';
import { shouldReport, ERROR_REPORT_CAP } from '../src/errorTracking.js';

describe('feature flags', () => {
  it('defaults on for errorTracking and undoDelete', () => {
    expect(FLAG_DEFAULTS.errorTracking).toBe(true);
    expect(FLAG_DEFAULTS.undoDelete).toBe(true);
  });
  it('boolean overrides win, junk is ignored', () => {
    expect(resolveFlags({ undoDelete: false }).undoDelete).toBe(false);
    expect(resolveFlags({ undoDelete: 'no' }).undoDelete).toBe(true);
    expect(resolveFlags({ nope: false })).toEqual(FLAG_DEFAULTS);
    expect(resolveFlags(null)).toEqual(FLAG_DEFAULTS);
  });
});

describe('error report gate', () => {
  it('reports a new message once, then dedupes', () => {
    const seen = new Set();
    expect(shouldReport(seen, 'boom')).toBe(true);
    seen.add('boom');
    expect(shouldReport(seen, 'boom')).toBe(false);
  });
  it('caps reports per session and rejects empty', () => {
    const seen = new Set(Array.from({ length: ERROR_REPORT_CAP }, (_, i) => 'e' + i));
    expect(shouldReport(seen, 'new')).toBe(false);
    expect(shouldReport(new Set(), '')).toBe(false);
  });
});
