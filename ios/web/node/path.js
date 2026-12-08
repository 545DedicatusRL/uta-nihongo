// node:path 的替身（只有 / 分隔的那一种）
export const sep = '/';
export function normalize(p) {
  const abs = p.startsWith('/'), out = [];
  for (const part of p.split('/')) {
    if (!part || part === '.') continue;
    if (part === '..') { if (out.length && out[out.length - 1] !== '..') out.pop(); else if (!abs) out.push('..'); } else out.push(part);
  }
  return (abs ? '/' : '') + out.join('/') || (abs ? '/' : '.');
}
export const join = (...parts) => normalize(parts.filter(Boolean).join('/'));
export function resolve(...parts) {
  let p = '';
  for (const part of parts) p = String(part).startsWith('/') ? String(part) : `${p}/${part}`;
  return normalize(p.startsWith('/') ? p : `/${p}`);
}
export const dirname = (p) => { const i = p.replace(/\/+$/, '').lastIndexOf('/'); return i < 0 ? '.' : i === 0 ? '/' : p.slice(0, i); };
export const basename = (p, ext = '') => { const b = p.replace(/\/+$/, '').split('/').pop(); return ext && b.endsWith(ext) ? b.slice(0, -ext.length) : b; };
export const extname = (p) => { const b = basename(p), i = b.lastIndexOf('.'); return i > 0 ? b.slice(i) : ''; };
export default { sep, normalize, join, resolve, dirname, basename, extname };
