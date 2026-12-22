// Cloudinary image uploads (free tier) — MeetBook's photo storage while the
// Firebase project stays on the Spark plan (Firebase Storage needs Blaze).
//
// A Cloudinary *cloud name* and an *unsigned upload preset* are NOT secrets:
// unsigned presets are designed to be used from public web code, and uploads
// through them are constrained by the preset's settings in the Cloudinary
// console. The API key/secret are never used by this app and never appear
// here. If this config is emptied, uploads fall back to Firebase Storage
// (Blaze) and then to compressed data URLs in Firestore, as before.
export const CLOUDINARY_CONFIG = {
  cloudName: 'e3sdmsgs',
  uploadPreset: 'meetbook'
};

export function isCloudinaryConfigured(cfg = CLOUDINARY_CONFIG) {
  return Boolean(cfg && cfg.cloudName && cfg.uploadPreset);
}

// --- Upload validation (security audit 2026-12-22) -------------------------
// The unsigned preset is public by design, so these client checks are
// defence-in-depth for honest users (the preset's own console settings
// remain the server-side backstop): they stop an SVG/HTML/script file
// being shared through MeetBook as a "photo" or chat attachment, and cap
// image size (previously uncapped — a huge file burned the free
// Cloudinary quota and the sender's mobile data).
export const MAX_IMAGE_BYTES = 10 * 1024 * 1024;
export const MAX_MESSAGE_FILE_BYTES = 10 * 1024 * 1024;

// Raster formats only. image/svg+xml is deliberately absent: SVG can
// carry script and must never be stored/shared as a user photo.
const SAFE_IMAGE_TYPES = new Set([
  'image/jpeg', 'image/png', 'image/gif', 'image/webp', 'image/avif',
  'image/bmp', 'image/heic', 'image/heif'
]);

// Extensions that execute or render as active content when the shared
// link is opened. Documents/archives/media stay allowed.
const BLOCKED_FILE_EXTS = new Set([
  'html', 'htm', 'xhtml', 'shtml', 'svg', 'xml', 'js', 'mjs', 'cjs',
  'exe', 'msi', 'dll', 'com', 'scr', 'bat', 'cmd', 'sh', 'ps1', 'vbs',
  'wsf', 'hta', 'jar', 'apk', 'php', 'asp', 'aspx', 'jsp'
]);
const BLOCKED_FILE_TYPES = new Set([
  'text/html', 'application/xhtml+xml', 'image/svg+xml',
  'text/javascript', 'application/javascript', 'application/x-msdownload',
  'application/x-executable', 'application/vnd.android.package-archive'
]);

function fileExt(name) {
  const m = /\.([a-z0-9]+)$/i.exec(String(name || '').trim());
  return m ? m[1].toLowerCase() : '';
}

// Returns an error string, or '' when the image may be uploaded.
export function validateImageFile(file) {
  if (!file) return 'Please choose an image file.';
  if (Number(file.size) > MAX_IMAGE_BYTES) return 'That image is over the 10 MB limit.';
  const type = String(file.type || '').toLowerCase();
  if (!SAFE_IMAGE_TYPES.has(type)) return 'Please choose a JPG, PNG, GIF, WebP or similar photo file.';
  if (BLOCKED_FILE_EXTS.has(fileExt(file.name))) return 'Please choose a JPG, PNG, GIF, WebP or similar photo file.';
  return '';
}

// Returns an error string, or '' when the chat attachment may be uploaded.
export function validateMessageFile(file) {
  if (!file) return 'No file selected.';
  if (Number(file.size) > MAX_MESSAGE_FILE_BYTES) return 'That file is over the 10 MB chat limit.';
  const type = String(file.type || '').toLowerCase();
  if (BLOCKED_FILE_TYPES.has(type) || BLOCKED_FILE_EXTS.has(fileExt(file.name))) {
    return 'That file type cannot be shared for safety (web pages, scripts and apps are blocked).';
  }
  return '';
}

export function cloudinaryUploadUrl(cfg = CLOUDINARY_CONFIG) {
  return `https://api.cloudinary.com/v1_1/${cfg.cloudName}/image/upload`;
}

// Upload one image file via the unsigned preset; resolves to the hosted
// secure_url. Throws on any failure so callers can fall back.
export async function uploadToCloudinary(file, cfg = CLOUDINARY_CONFIG, fetchImpl = fetch) {
  const body = new FormData();
  body.append('file', file);
  body.append('upload_preset', cfg.uploadPreset);
  const res = await fetchImpl(cloudinaryUploadUrl(cfg), { method: 'POST', body });
  if (!res || !res.ok) throw new Error(`Cloudinary upload failed (HTTP ${res ? res.status : 'no response'})`);
  const data = await res.json();
  if (!data || !data.secure_url) throw new Error('Cloudinary upload returned no URL');
  return data.secure_url;
}

// Upload ANY file (documents, PDFs, archives) through the same unsigned
// preset using Cloudinary's `auto` resource type — images stay images,
// everything else is stored as a raw file. Verified live against the
// meetbook preset (raw uploads accepted).
export function cloudinaryAutoUploadUrl(cfg = CLOUDINARY_CONFIG) {
  return `https://api.cloudinary.com/v1_1/${cfg.cloudName}/auto/upload`;
}

export async function uploadFileToCloudinary(file, cfg = CLOUDINARY_CONFIG, fetchImpl = fetch) {
  const body = new FormData();
  body.append('file', file);
  body.append('upload_preset', cfg.uploadPreset);
  const res = await fetchImpl(cloudinaryAutoUploadUrl(cfg), { method: 'POST', body });
  if (!res || !res.ok) throw new Error(`Cloudinary file upload failed (HTTP ${res ? res.status : 'no response'})`);
  const data = await res.json();
  const url = data?.secure_url || data?.url;
  if (!url) throw new Error('Cloudinary file upload returned no URL');
  return url;
}

// Right-size a Cloudinary delivery URL at render time: f_auto serves
// WebP/AVIF where the browser supports them, q_auto picks a sane quality,
// and w_<n>,c_limit caps the width without ever upscaling — so a phone on a
// slow connection downloads a few hundred KB instead of the full-size
// original. Non-Cloudinary URLs (data:, Firebase Storage, anything else)
// and URLs that already carry a transformation pass through untouched.
export function cldImg(url, width = 1080) {
  if (!url || typeof url !== 'string') return url;
  if (!url.includes('res.cloudinary.com') || !url.includes('/image/upload/')) return url;
  const after = url.split('/image/upload/')[1] || '';
  const firstSegment = after.split('/')[0] || '';
  if (/(^|,)(f_auto|q_auto|w_\d+)/.test(firstSegment)) return url;
  const w = Math.max(16, Math.min(2048, Math.round(Number(width) || 1080)));
  return url.replace('/image/upload/', `/image/upload/f_auto,q_auto,w_${w},c_limit/`);
}
