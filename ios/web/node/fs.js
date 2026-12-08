// node:fs 的替身。server/ 里读写文件都是「同步」的（readFileSync…），而网页和原生之间的通道是异步的，所以：
//   · 读：用同步的请求向 /__fs/<路径> 要（原生那边直接读 App 的数据目录），读过的记在内存里
//   · 写 / 删：先改内存里的那一份（之后再读就是新的），这一轮代码跑完就交给原生落盘
// 只有文本文件（都是 JSON）。路径都是 /data/… 开头（见 ../pre.js 里的 UTA_DATA）。
const mem = new Map(); // 路径 → 内容；null = 已经删了
const dirty = new Set();
let queued = false;

const ask = (p, query = '') => {
  const x = new XMLHttpRequest();
  x.open('GET', `/__fs${encodeURI(p)}${query}`, false);
  x.send();
  return x;
};
const missing = (p) => Object.assign(new Error(`ENOENT: no such file or directory, '${p}'`), { code: 'ENOENT' });

function flush() {
  queued = false;
  for (const p of dirty) {
    const text = mem.get(p);
    // 先写临时文件再改名的那种（store.js 的 writeJSON）：临时文件到这时已经不在了，不用落盘
    if (text === null || text === undefined) window.__uta.native('fsDelete', { path: p }).catch(() => {});
    else window.__uta.native('fsWrite', { path: p, text }).catch((e) => console.error('写文件失败', p, e));
  }
  dirty.clear();
}
// 这一轮代码跑完马上落盘（不用定时器：页面在后台时定时器会被系统拖慢甚至停掉，那样刚改的东西可能来不及存）
const touch = (p) => { dirty.add(p); if (!queued) { queued = true; queueMicrotask(flush); } };

export function readFileSync(p) {
  p = String(p);
  if (mem.has(p)) { const v = mem.get(p); if (v === null) throw missing(p); return v; }
  const x = ask(p);
  if (x.status !== 200) { mem.set(p, null); throw missing(p); } // 没有的也记住：只有这个页面会写这些文件，不用每次都去问
  mem.set(p, x.responseText);
  return x.responseText;
}
export function writeFileSync(p, data) { mem.set(String(p), String(data)); touch(String(p)); }
export function renameSync(a, b) { a = String(a); b = String(b); mem.set(b, readFileSync(a)); mem.set(a, null); touch(a); touch(b); }
export function unlinkSync(p) { p = String(p); if (!existsSync(p)) throw missing(p); mem.set(p, null); touch(p); }
export function mkdirSync() {}
export function accessSync(p) { if (!existsSync(p)) throw missing(p); }

export function statSync(p) {
  p = String(p);
  if (mem.get(p) === null) throw missing(p);
  if (typeof mem.get(p) === 'string') { const size = new Blob([mem.get(p)]).size; return { size, mtimeMs: Date.now(), isFile: () => true, isDirectory: () => false }; }
  const x = ask(p, '?stat=1');
  if (x.status !== 200) throw missing(p);
  const st = JSON.parse(x.responseText);
  return { size: st.size, mtimeMs: st.mtime || 0, isFile: () => !st.dir, isDirectory: () => !!st.dir };
}
export function existsSync(p) { try { statSync(p); return true; } catch { return false; } }

export function readdirSync(p) {
  p = String(p).replace(/\/$/, '');
  const x = ask(p, '?list=1');
  const names = new Set(x.status === 200 ? JSON.parse(x.responseText) : []);
  // 加上还没落盘的、去掉刚删的
  for (const [k, v] of mem) {
    if (!k.startsWith(`${p}/`) || k.slice(p.length + 1).includes('/')) continue;
    if (v === null) names.delete(k.slice(p.length + 1)); else names.add(k.slice(p.length + 1));
  }
  if (x.status !== 200 && !names.size) throw missing(p);
  return [...names];
}

// 只有「把文件发给请求方」这一种用法；页面里的服务端不负责发文件（图片、字体都由原生直接给），留个样子
export function createReadStream(p) { return { pipe(res) { try { res.end(readFileSync(p)); } catch { res.end(''); } return res; } }; }

export const constants = { R_OK: 4, W_OK: 2 };
export default { readFileSync, writeFileSync, renameSync, unlinkSync, mkdirSync, accessSync, statSync, existsSync, readdirSync, createReadStream, constants };
