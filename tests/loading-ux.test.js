import { describe, it, expect } from 'vitest';
import { readFileSync } from 'node:fs';

// Loading UX (2026-12-22): skeleton placeholders instead of spinners,
// only the loading region occupied, and a busy-button guard that
// disables mutating buttons / form submitters until the action settles
// (duplicate-submit protection on slow networks).
const components = readFileSync(new URL('../src/components.js', import.meta.url), 'utf8');
const mainSrc = readFileSync(new URL('../src/main.js', import.meta.url), 'utf8');
const views = readFileSync(new URL('../src/views.js', import.meta.url), 'utf8');
const css = readFileSync(new URL('../src/styles.css', import.meta.url), 'utf8');

describe('loading UX — skeleton, non-blocking, busy buttons', () => {
  it('loadingHtml renders skeleton cards, not a spinner', () => {
    const fn = components.match(/export function loadingHtml[\s\S]*?\n}/)?.[0] || '';
    expect(fn).toContain('skel-list');
    expect(fn).toContain('aria-busy="true"');
    expect(fn).not.toContain('class="spinner"');
  });

  it('group + admin loading use the skeleton', () => {
    expect(views).toContain('opts.loading ? loadingHtml()');
    expect(mainSrc).toContain('${loadingHtml()}');
    expect(mainSrc).not.toContain('boot-spinner');
  });

  it('busy guard disables mutating buttons and form submitters', () => {
    expect(mainSrc).toContain('MUTATING_ACTS');
    expect(mainSrc).toContain("btn.classList.add('btn-loading')");
    expect(mainSrc).toContain('btn.disabled = true');
    expect(mainSrc).toContain("form.dataset.busy");
    expect(mainSrc).toContain('finally { releaseAllBusy(); }');
  });

  it('skeleton + busy styles exist and stay cheap (opacity pulse)', () => {
    expect(css).toContain('.skel-list');
    expect(css).toContain('button.btn-loading::after');
  });
});
