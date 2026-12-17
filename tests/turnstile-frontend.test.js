import { describe, it, expect } from 'vitest';
import { readFileSync } from 'node:fs';

const read = (p) => readFileSync(new URL(p, import.meta.url), 'utf8');

describe('Turnstile frontend (Supabase captcha still OFF)', () => {
  it('explicit-render helper with public sitekey, callback + reset', () => {
    const src = read('../src/turnstile.js');
    expect(src).toContain('0x4AAAAAAG0TQ5QSYhMY75Uz');
    expect(src).toContain('challenges.cloudflare.com/turnstile/v0/api.js?render=explicit');
    expect(src).toContain('turnstile.render');
    expect(src).toContain('callback');
    expect(src).toContain('turnstile.reset');
  });
  it('login + register + settings carry a widget box', () => {
    const views = read('../src/views.js');
    expect(views.match(/data-turnstile/g)).toHaveLength(3);
  });
  it('logged-in settings change-password sends the token', () => {
    const main = read('../src/main.js');
    expect(main).toContain("case 'change-password': {");
    expect(main).toContain('api.resetPassword(user.email, captchaToken)');
    expect(main).toContain("route === 'settings') mountTurnstile(appEl)");
  });
  it('api passes captchaToken to signUp/signIn/reset, OAuth untouched', () => {
    const api = read('../src/api.js');
    expect(api).toContain('signUp({ email: email.trim(), password, options: { captchaToken } })');
    expect(api).toContain('signInWithPassword({ email: email.trim(), password, options: { captchaToken } })');
    expect(api).toContain('resetPasswordForEmail(email.trim(), { redirectTo, captchaToken })');
    expect(api).toContain("signInWithOAuth({ provider: 'google', options: { redirectTo } })");
  });
  it('CSP allows Turnstile script + frame', () => {
    const html = read('../index.html');
    expect(html).toContain("script-src 'self' https://challenges.cloudflare.com");
    expect(html).toContain('frame-src https://challenges.cloudflare.com');
  });
});
