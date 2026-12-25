# Production checklist — MeetBook (audited 2026-12-25)

| # | Item | Status |
|---|------|--------|
| 1 | CDN | ✅ Cloudflare Pages (www.meetbook.qd.je) |
| 2 | Database indexes | ✅ 41 indexes in supabase/schema.sql |
| 3 | Code splitting | ✅ adminViews lazy chunk + Supabase vendor chunk (vite manualChunks) |
| 4 | Connection pooling | ✅ Supabase-managed (PgBouncer); nothing to configure client-side |
| 5 | Dark mode | ✅ theme toggle, persisted |
| 6 | Toast messages | ✅ components.toast (+ action button since 2026-12-25) |
| 7 | Clear form errors | ✅ inline form errors + toasts |
| 8 | Undo button | ✅ post delete 6s undo window (flags.undoDelete) |
| 9 | Two-factor login | ⚠️ /mfa.html live; enrollment + AAL2 parked by owner decision |
| 10 | Row level security | ✅ RLS on 27 tables + security fix packs |
| 11 | Webhook signatures | N/A — no incoming webhooks exist |
| 12 | Dependencies updated | ✅ supabase-js 2.121.0 (2026-12-25); firebase/vite/vitest majors deferred (breaking, no security need) |
| 13 | Error tracking | ✅ on-device collector + deduped beacon to insert-only client_errors (apply supabase/client-errors-2026-12-25.sql) |
| 14 | Feature flags | ✅ src/flags.js (+ localStorage override meetbook_flags_v1) |
| 15 | Health checks | ✅ meetbook-health checker every 300s + Telegram |
| 16 | Staging site | ⚠️ Cloudflare Pages preview deployments per branch if git-connected; not verified — verify before relying |

Phone rendering: NOT TESTED for 2026-12-25 changes.
