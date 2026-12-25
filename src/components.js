// Shared UI components: avatars, toasts, modals, post cards.
import { escapeHtml, initials, avatarColor, timeAgo, pollResults, feelingByKey, shouldClearToast, safeMediaUrl } from './utils.js';
import { cldImg } from './cloudinary.js';
import { t } from './i18n.js';
import { icon, iconFill, hasIcon } from './icons.js';

export function toast(message, type = 'info', opts = {}) {
  const root = document.getElementById('toast-root');
  if (!root) return;
  const el = document.createElement('div');
  el.className = `toast toast-${type}`;
  el.textContent = message;
  // Optional action button (e.g. Undo on delete — production checklist
  // #8). The button is a real <button> so it stays tappable on phones;
  // clicking it runs the callback once and dismisses the toast.
  if (opts.actionLabel && typeof opts.onAction === 'function') {
    const btn = document.createElement('button');
    btn.type = 'button';
    btn.className = 'toast-action';
    btn.textContent = opts.actionLabel;
    btn.onclick = () => { el.remove(); opts.onAction(); };
    el.appendChild(btn);
  }
  // Creation stamp: clearToasts(minAgeMs) spares younger toasts, so a
  // toast raised by an action that itself navigates (login, logout,
  // register — handle() toasts, then the branch sets location.hash)
  // is not wiped by its own navigation's hashchange (Audit fix #3).
  el.dataset.at = String(Date.now());
  root.appendChild(el);
  setTimeout(() => el.classList.add('show'), 10);
  setTimeout(() => { el.classList.remove('show'); setTimeout(() => el.remove(), 300); }, opts.duration || 3600);
}

// Drop visible toasts — called on route change so a toast from one
// page never lingers over the next page's content. With minAgeMs > 0
// only toasts at least that old are dropped; fresher ones (typically
// the feedback for the action that caused this very navigation)
// survive the route change they belong to.
export function clearToasts(minAgeMs = 0) {
  const root = document.getElementById('toast-root');
  if (!root) return;
  const now = Date.now();
  for (const el of [...root.children]) {
    if (shouldClearToast(el.dataset.at, now, minAgeMs)) el.remove();
  }
}

export function openModal(html) {
  const root = document.getElementById('modal-root');
  root.innerHTML = `<div class="modal-backdrop" data-close-modal><div class="modal" role="dialog" aria-modal="true">${html}</div></div>`;
  root.querySelector('[data-close-modal]').addEventListener('click', (e) => {
    if (e.target.hasAttribute('data-close-modal')) closeModal();
  });
  return root.querySelector('.modal');
}

export function closeModal() {
  document.getElementById('modal-root').innerHTML = '';
}

export function confirmModal(title, body) {
  return new Promise((resolve) => {
    const modal = openModal(`
      <h3>${escapeHtml(title)}</h3>
      <p class="muted">${escapeHtml(body)}</p>
      <div class="row gap end">
        <button class="btn btn-ghost" data-no>${t('cancel')}</button>
        <button class="btn btn-danger" data-yes>Confirm</button>
      </div>`);
    modal.querySelector('[data-no]').onclick = () => { closeModal(); resolve(false); };
    modal.querySelector('[data-yes]').onclick = () => { closeModal(); resolve(true); };
  });
}

// Admin confirmation dialog with an OPTIONAL reason field (Super Admin
// Pack A): resolves { confirmed: true, reason } on confirm, or null on
// cancel. The reason is stored on the audit-log entry for the action.
export function adminActionModal({ title, body = '', confirmLabel = 'Confirm', danger = true } = {}) {
  return new Promise((resolve) => {
    const modal = openModal(`
      <h3>${escapeHtml(title)}</h3>
      ${body ? `<p class="muted">${escapeHtml(body)}</p>` : ''}
      <label>${t('reasonLabel')}<input name="admin-reason" maxlength="200" placeholder="${t('reasonPlaceholder')}" autocomplete="off" /></label>
      <div class="row gap end">
        <button class="btn btn-ghost" data-no>${t('cancel')}</button>
        <button class="btn ${danger ? 'btn-danger' : 'btn-primary'}" data-yes>${escapeHtml(confirmLabel)}</button>
      </div>`);
    modal.querySelector('[data-no]').onclick = () => { closeModal(); resolve(null); };
    modal.querySelector('[data-yes]').onclick = () => {
      const reason = modal.querySelector('[name="admin-reason"]')?.value?.trim() || '';
      closeModal();
      resolve({ confirmed: true, reason });
    };
  });
}

export function avatarHtml(user, size = 40) {
  if (!user) return '';
  if (user.avatar) return `<img class="avatar" style="width:${size}px;height:${size}px" src="${escapeHtml(safeMediaUrl(cldImg(user.avatar, Math.min(192, size * 2))))}" alt="${escapeHtml(user.name)}" loading="lazy" decoding="async" />`;
  return `<span class="avatar avatar-fallback" style="width:${size}px;height:${size}px;background:${avatarColor(user.username || user.name)}" aria-hidden="true">${escapeHtml(initials(user.name))}</span>`;
}

// Verified badge predicate (Professional Pack, 2026-11-22): the blue
// seal is DERIVED, never stored per-render — staff roles (superadmin /
// admin: MeetBook Official, Limon) are always verified, and the
// Admin-granted users.verified flag keeps working alongside. Bots use
// role 'bot', so they earn the seal only if one is ever made staff.
export function isVerifiedUser(user) {
  if (!user) return false;
  return user.role === 'superadmin' || user.role === 'admin' || user.verified === true;
}

// The seal markup itself (no leading space): a brand-blue filled
// badge-check with a white check, announced as "Verified / যাচাইকৃত"
// via the existing i18n key. 'badge-verified' is kept as a legacy
// alias class — older packs' tests and styles keyed off it.
function verifiedBadgeSpan() {
  const label = t('verified');
  return `<span class="verified-badge badge-verified" role="img" aria-label="${label}" title="${label}">${iconFill('badge-check')}</span>`;
}

// Role labels (Super Admin / Admin) are staff-only information
// (Limon, 2026-12-22): ordinary users never see them next to names.
// main.js registers the signed-in viewer on every render; the safe
// default (no viewer / ordinary viewer) hides the labels. Admins and
// superadmins still see them, including on their own name.
let badgeViewer = null;
export function setBadgeViewer(viewer) { badgeViewer = viewer || null; }
export function canSeeRoleBadges(viewer = badgeViewer) {
  return Boolean(viewer) && !viewer.isBot && (viewer.role === 'admin' || viewer.role === 'superadmin');
}

export function userNameHtml(user, viewer = badgeViewer) {
  if (!user) return '<span class="muted">Unknown user</span>';
  // Badges are joined with explicit spaces — concatenated badge spans
  // with nothing between them render (and extract) as one run-on word.
  // The verified seal renders everywhere names appear through this
  // helper. Super Admins get their own gold crown badge; plain admins
  // keep the red "Admin" one. Bot accounts get NO bot badge here
  // (Natural Presence pack): in user surfaces they render exactly
  // like human users; bot identification lives only in the Admin
  // panel, which renders its own markup.
  const badges = [
    isVerifiedUser(user) ? verifiedBadgeSpan() : '',
    canSeeRoleBadges(viewer) && user.role === 'superadmin' ? `<span class="badge badge-superadmin" title="${t('roleSuperadmin')}">${iconFill('crown')} ${t('roleSuperadmin')}</span>` : '',
    canSeeRoleBadges(viewer) && user.role === 'admin' ? `<span class="badge badge-admin">${t('roleAdmin')}</span>` : ''
  ].filter(Boolean).join(' ');
  return `<span class="user-name">${escapeHtml(user.name)}${badges ? ` ${badges}` : ''}</span>`;
}

// Small verified seal for the hand-rolled name markup outside
// userNameHtml (comment threads, list rows, headers): leading space
// included, empty string when the user is not verified. The name at
// the call site stays escaped; this appends static markup after it.
export function verifiedBadgeHtml(user) {
  return isVerifiedUser(user) ? ` ${verifiedBadgeSpan()}` : '';
}

// A page is verified when its OWNER is a verified (staff) user — the
// MeetBook Official page qualifies through MeetBook Official. The
// Official page's id is the fallback for post snapshots that carry no
// ownerId (their page row was not loaded).
export const OFFICIAL_PAGE_ID = 'pg_mwqysd5x_4exnh02';
export function isVerifiedPage(page, usersById = {}) {
  if (!page) return false;
  if (page.ownerId) return isVerifiedUser(usersById[page.ownerId]);
  return page.id === OFFICIAL_PAGE_ID;
}

export function pageVerifiedBadgeHtml(page, usersById = {}) {
  return isVerifiedPage(page, usersById) ? ` ${verifiedBadgeSpan()}` : '';
}

// The five post reactions, in picker order. They are NOT rendered as a
// permanent row under the post (owner's call, 2026-11-25 — the row ate
// a full line on every phone card): main.js opens ONE floating popup
// with these buttons on a long-press of the Like button.
export const REACTION_EMOJIS = ['❤️', '😆', '😮', '😢', '👏'];
export function reactionButtonsHtml(myReaction = '') {
  return REACTION_EMOJIS.map((e) => `<button type="button" class="reaction-btn ${myReaction === e ? 'active' : ''}" data-act="react" data-emoji="${e}" aria-label="React ${e}">${e}</button>`).join('');
}

export function postCardHtml(post, ctx) {
  const { usersById, me, friendIds } = ctx;
  const author = usersById[post.authorId];
  // Page posts render AS the page (authorId is the owner's uid; the page's
  // identity comes from ctx.pagesById, falling back to the name/avatar
  // snapshot stored on the post). Group posts get a context note linking
  // back to their group (suppressed inside the group feed itself).
  const page = post.pageId
    ? ((ctx.pagesById || {})[post.pageId] || { id: post.pageId, name: post.pageName || 'Page', avatar: post.pageAvatar || '', category: '' })
    : null;
  const group = post.groupId ? (ctx.groupsById || {})[post.groupId] : null;
  const liked = post.likes?.includes(me?.id);
  const saved = post.savedBy?.includes(me?.id);
  const reactionCounts = {};
  for (const e of Object.values(post.reactions || {})) reactionCounts[e] = (reactionCounts[e] || 0) + 1;
  // Facebook-style stats: ONE total (likes + emoji reactions) next to the
  // top reaction emojis — never a misleading "0 likes" beside reactions
  // that exist. The whole stats row hides when there is nothing to show.
  const totalReactions = (post.likes?.length || 0) + Object.keys(post.reactions || {}).length;
  // Reaction values are attacker-controlled strings via direct PostgREST
  // (RLS pins whose uid moved, not the value) — escape before rendering.
  const topEmojis = Object.entries(reactionCounts).sort((a, b) => b[1] - a[1]).slice(0, 3).map(([e]) => escapeHtml(e)).join('');
  const commentTotal = (post.comments || []).reduce((n, c) => n + 1 + (c.replies || []).length, 0);
  const statsHtml = (totalReactions > 0 || commentTotal > 0 || (post.shares || 0) > 0) ? `
    <div class="post-stats muted small">
      ${totalReactions > 0 ? `<span class="stats-reactions">${topEmojis || '❤️'} ${totalReactions}</span>` : '<span></span>'}
      <span class="spacer"></span>
      ${commentTotal > 0 ? `<span>${commentTotal} ${commentTotal === 1 ? 'comment' : 'comments'}</span>` : ''}
      ${(post.shares || 0) > 0 ? `<span>${post.shares} ${post.shares === 1 ? 'share' : 'shares'}</span>` : ''}
    </div>` : '';
  const comments = (post.comments || []).map((c) => commentHtml(c, post, ctx)).join('');
  const sharedNote = post.sharedFrom ? `<div class="shared-note">${icon('repeat')} Shared from ${escapeHtml(usersById[post.sharedFrom]?.name || 'a post')}</div>` : '';
  const groupNote = group && ctx.showGroupContext !== false ? `<div class="shared-note">${icon('users-round')} Posted in <a href="#/group/${escapeHtml(group.id)}">${escapeHtml(group.name)}</a></div>` : '';
  const pinnedNote = post.pinned && post.groupId ? `<div class="pinned-note">${icon('pin')} ${t('announcement')}</div>` : '';
  const visIcon = icon(post.visibility === 'friends' ? 'users' : post.visibility === 'close' ? 'star' : (post.visibility === 'only-me' || post.visibility === 'private') ? 'lock' : 'globe', 'ic-sm');
  // Facebook-style header suffix: "— feeling grateful 🙏 at Lalbagh Fort".
  const feelingObj = feelingByKey(post.feeling);
  const feelBits = [];
  if (feelingObj) feelBits.push(`${t('feelingLabel')} ${feelingObj.labelKey ? t(feelingObj.labelKey) : feelingObj.label} ${feelingObj.emoji}`);
  if (post.location) feelBits.push(`at <b>${escapeHtml(post.location)}</b>`);
  const feelSuffix = feelBits.length ? ` <span class="post-feeling">— ${feelBits.join(' ')}</span>` : '';
  const authorBlock = page
    ? `<a href="#/page/${escapeHtml(page.id)}" class="row gap-sm">${avatarHtml({ name: page.name, username: page.name, avatar: page.avatar }, 44)}<span>
        <span class="user-name">${escapeHtml(page.name)}${pageVerifiedBadgeHtml(page, usersById)} <span class="badge">${t('pageLabel')}</span></span><br/>
        <span class="muted small">${escapeHtml(page.category || t('pageLabel'))} · ${timeAgo(post.createdAt)} · ${visIcon}${post.editedAt ? ' · edited' : ''}</span>
      </span></a>`
    : `<a href="#/profile/${escapeHtml(post.authorId)}" class="row gap-sm">${avatarHtml(author, 44)}<span>
        ${userNameHtml(author)}${feelSuffix}<br/>
        <span class="muted small">@${escapeHtml(author?.username || '')} · ${timeAgo(post.createdAt)} · ${visIcon}${post.editedAt ? ' · edited' : ''}</span>
      </span></a>`;
  return `
  <article class="card post-card" data-post="${escapeHtml(post.id)}">
    ${pinnedNote}
    ${sharedNote}
    ${groupNote}
    <header class="post-head">
      ${authorBlock}
      <div class="post-menu-wrap">
        <button class="icon-btn" data-menu="${escapeHtml(post.id)}" aria-label="Post options">${icon('more-horizontal')}</button>
        <div class="menu hidden" id="menu-${escapeHtml(post.id)}">
          ${post.authorId === me?.id ? `<button data-act="edit-post">${icon('pencil')} ${t('edit')}</button><button data-act="delete-post">${icon('trash')} ${t('delete')}</button>` : ''}
          ${post.groupId && group?.createdBy === me?.id ? `<button data-act="toggle-pin">${icon('pin')} ${post.pinned ? t('unpinAnnouncement') : t('pinAnnouncement')}</button>` : ''}
          <button data-act="save-post">${saved ? iconFill('bookmark') + ' ' + t('saved') : icon('bookmark') + ' ' + t('save')}</button>
          ${post.authorId !== me?.id ? `<button data-act="report-post">${icon('flag')} ${t('report')}</button>` : ''}
        </div>
      </div>
    </header>
    <p class="post-text">${linkify(post.text)}</p>
    ${post.image ? `<img class="post-image" src="${escapeHtml(safeMediaUrl(cldImg(post.image, 1080)))}" alt="Post photo" loading="lazy" decoding="async" />` : ''}
    ${post.poll ? pollBlockHtml(post, me) : ''}
    ${statsHtml}
    <div class="post-actions">
      <button class="action-btn ${liked ? 'active' : ''}" data-act="like">${liked ? iconFill('heart') : icon('heart')} ${t('like')}</button>
      <button class="action-btn" data-act="focus-comment">${icon('message-circle')} ${t('comment')}</button>
      <button class="action-btn" data-act="share">${icon('share-2')} ${t('share')}</button>
    </div>
    <div class="comments">${comments || `<p class="muted small">${t('noCommentsYet')}</p>`}</div>
    <form class="comment-form" data-comment-form="${escapeHtml(post.id)}">
      ${avatarHtml(me, 32)}
      <input name="text" placeholder="${t('writeComment')}" autocomplete="off" maxlength="500" />
      <button class="btn btn-primary btn-sm" type="submit">${t('send')}</button>
    </form>
  </article>`;
}

// Poll block on a post card: each option is a vote button with a
// percentage bar behind it; the viewer's current choice is highlighted
// and clicking another option changes the vote (votes are a uid map).
function pollBlockHtml(post, meUser) {
  const res = pollResults(post);
  const myVote = post.poll?.votes?.[meUser?.id] || '';
  return `<div class="poll">
    ${res.options.map((o) => `<button class="poll-option ${myVote === o.id ? 'mine' : ''}" data-act="poll-vote" data-option="${escapeHtml(o.id)}" aria-pressed="${myVote === o.id}">
      <span class="poll-bar" style="width:${o.pct}%"></span>
      <span class="poll-option-text">${escapeHtml(o.text)}${myVote === o.id ? ` ${icon('check', 'ic-sm')}` : ''}</span>
      <span class="poll-pct">${o.pct}%</span>
    </button>`).join('')}
    <p class="muted small poll-total">${res.totalVotes} ${res.totalVotes === 1 ? t('voter') : t('voters')}</p>
  </div>`;
}

function commentHtml(c, post, ctx) {
  const { usersById, me } = ctx;
  const author = usersById[c.authorId];
  const replies = (c.replies || []).map((r) => {
    const ra = usersById[r.authorId];
    return `<div class="comment reply">
      ${avatarHtml(ra, 28)}
      <div class="comment-body"><span class="comment-author">${userNameHtml(ra)}</span> <span class="comment-text">${linkify(r.text)}</span>
      <div class="muted small">${timeAgo(r.createdAt)}${r.authorId === me?.id || post.authorId === me?.id ? ` · <button class="link-btn" data-act="delete-comment" data-comment="${escapeHtml(r.id)}">delete</button>` : ''}</div></div>
    </div>`;
  }).join('');
  return `<div class="comment">
    ${avatarHtml(author, 32)}
    <div class="comment-body">
      <span class="comment-author">${userNameHtml(author)}</span> <span class="comment-text">${linkify(c.text)}</span>
      <div class="muted small">${timeAgo(c.createdAt)} · <button class="link-btn" data-act="reply-toggle" data-comment="${escapeHtml(c.id)}">Reply</button>${c.authorId === me?.id || post.authorId === me?.id ? ` · <button class="link-btn" data-act="delete-comment" data-comment="${escapeHtml(c.id)}">delete</button>` : ''}</div>
      <form class="reply-form hidden" data-reply-form="${escapeHtml(c.id)}">
        <input name="text" placeholder="${t('writeReply')}" autocomplete="off" maxlength="500" />
        <button class="btn btn-primary btn-sm" type="submit">${t('send')}</button>
      </form>
      ${replies}
    </div>
  </div>`;
}

export function linkify(text) {
  return escapeHtml(text || '').replace(/@([a-zA-Z0-9_.]{3,24})/g, '<span class="mention">@$1</span>');
}

// Empty state: the first argument is an ICON NAME from icons.js
// (rendered as a large vector glyph). A value that is not a known
// icon name is rendered as-is, so legacy callers keep working.
export function emptyState(iconName, text) {
  const glyph = hasIcon(iconName) ? icon(iconName, 'ic-xl') : iconName;
  return `<div class="card empty-state"><div class="empty-icon">${glyph}</div><p class="muted">${escapeHtml(text)}</p></div>`;
}

// Skeleton loading (2026-12-22): feed-shaped placeholder cards instead
// of a spinner, so the layout is visible while data lands and only the
// loading region is occupied — the rest of the screen stays usable.
// Opacity pulse only (cheap on low-end phones); aria-busy + visually
// hidden text keep it announced for screen readers.
export function loadingHtml(text = 'Loading…') {
  const card = `<div class="card skel-post" aria-hidden="true"><div class="skel-row"><div class="skel skel-avatar"></div><div class="skel-lines"><div class="skel skel-line short"></div><div class="skel skel-line tiny"></div></div></div><div class="skel skel-line"></div><div class="skel skel-line"></div><div class="skel skel-card"></div></div>`;
  return `<div class="skel-list" role="status" aria-busy="true" aria-label="${escapeHtml(text)}"><span class="sr-only">${escapeHtml(text)}</span>${card}${card}</div>`;
}
