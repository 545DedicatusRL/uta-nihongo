// iOS 版的开发服务器：在电脑的浏览器里跑 iOS 版的网页那一半，顶替手机上的 Swift 外壳。
// 用法：node ios/dev-server.mjs [数据目录] [端口]，然后打开 http://localhost:3940
// 它做的事和 App/WebHost.swift 一样（改了一边记得改另一边）：
//   /                 public/index.html，<head> 后面插进 web/inject.html
//   /…                public/ 里的文件
//   /core/server/…    server/ 里的文件（原样，当浏览器模块用）
//   /core/node_modules/kuromoji/…   分词库和词典
//   /ios/…            web/ 里的文件（Node 的替身）
//   /__fs/<路径>       读数据目录里的文件；?stat=1 问大小，?list=1 列目录
//   /__native/<名字>   原生能力：net、fsWrite、fsDelete、player、hans、log
// 注意：这里不连真的播放器。调试时在页面里调 window.__utaPlayerState({...}) 喂假的播放状态。
import http from 'node:http';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const DATA = path.resolve(process.argv[2] || path.join(os.tmpdir(), 'uta-ios-dev-data'));
const PORT = Number(process.argv[3]) || 3940;
fs.mkdirSync(DATA, { recursive: true });

const MIME = { '.html': 'text/html; charset=utf-8', '.js': 'text/javascript; charset=utf-8', '.mjs': 'text/javascript; charset=utf-8', '.css': 'text/css; charset=utf-8', '.svg': 'image/svg+xml', '.png': 'image/png', '.json': 'application/json', '.gz': 'application/octet-stream' };
const MOUNTS = [
  ['/core/server/', path.join(ROOT, 'server')],
  ['/core/node_modules/kuromoji/', path.join(ROOT, 'node_modules/kuromoji')],
  ['/ios/', path.join(ROOT, 'ios/web')],
  ['/', path.join(ROOT, 'public')],
];
const send = (res, status, body, type = 'application/json; charset=utf-8') => { res.writeHead(status, { 'Content-Type': type, 'Cache-Control': 'no-store' }); res.end(typeof body === 'string' || Buffer.isBuffer(body) ? body : JSON.stringify(body)); };
const inside = (dir, rel) => { const f = path.join(dir, rel); return f === dir || f.startsWith(dir + path.sep) ? f : null; };
const dataFile = (p) => (p.startsWith('/data/') || p === '/data' ? inside(DATA, p.slice(5)) : null);
const readBody = (req) => new Promise((resolve) => { let b = ''; req.on('data', (c) => { b += c; }); req.on('end', () => { try { resolve(JSON.parse(b || '{}')); } catch { resolve({}); } }); });

const native = {
  async net({ url, method = 'GET', headers = {}, body = '' }) {
    try {
      const r = await fetch(url, { method, headers, body: method === 'GET' || method === 'HEAD' ? undefined : body, signal: AbortSignal.timeout(15000) });
      return { status: r.status, headers: { 'content-type': r.headers.get('content-type') || '' }, body: Buffer.from(await r.arrayBuffer()).toString('base64') };
    } catch (e) { return { error: e.message }; }
  },
  fsWrite({ path: p, text }) { const f = dataFile(String(p)); if (!f) return { error: 'bad path' }; fs.mkdirSync(path.dirname(f), { recursive: true }); fs.writeFileSync(f, String(text)); return { ok: true }; },
  fsDelete({ path: p }) { const f = dataFile(String(p)); try { if (f) fs.unlinkSync(f); } catch { /* 本来就没有 */ } return { ok: true }; },
  player(msg) { console.log('[player]', JSON.stringify(msg)); return { ok: true }; },
  hans({ text }) { return { text }; }, // 电脑上调试时不转
  log({ msg }) { console.log('[page]', msg); return { ok: true }; },
};

http.createServer(async (req, res) => {
  const url = new URL(req.url, 'http://localhost');
  const p = decodeURIComponent(url.pathname);
  if (req.method === 'POST' && p.startsWith('/__native/')) {
    const fn = native[p.slice(10)];
    return fn ? send(res, 200, await fn(await readBody(req))) : send(res, 404, { error: 'unknown' });
  }
  if (req.method !== 'GET') return send(res, 404, { error: 'not found' });
  if (p.startsWith('/__fs/')) {
    const f = dataFile(p.slice(5));
    let st = null;
    try { st = f && fs.statSync(f); } catch { /* 没有 */ }
    if (!st) return send(res, 404, { error: 'not found' });
    if (url.searchParams.has('stat')) return send(res, 200, { size: st.size, dir: st.isDirectory(), mtime: st.mtimeMs });
    if (url.searchParams.has('list')) return st.isDirectory() ? send(res, 200, fs.readdirSync(f)) : send(res, 404, { error: 'not a directory' });
    return st.isFile() ? send(res, 200, fs.readFileSync(f), 'text/plain; charset=utf-8') : send(res, 404, { error: 'not a file' });
  }
  if (p === '/fonts/noto-sans-jp.css') return send(res, 200, '', 'text/css; charset=utf-8');
  if (p.startsWith('/api/')) return send(res, 404, { error: 'not here' }); // 封面：电脑上调试时没有
  if (p === '/' || p === '/index.html') {
    const html = fs.readFileSync(path.join(ROOT, 'public/index.html'), 'utf8');
    return send(res, 200, html.replace('<head>', `<head>\n${fs.readFileSync(path.join(ROOT, 'ios/web/inject.html'), 'utf8')}`), MIME['.html']);
  }
  for (const [prefix, dir] of MOUNTS) {
    if (!p.startsWith(prefix)) continue;
    const f = inside(dir, p.slice(prefix.length));
    if (f && fs.existsSync(f) && fs.statSync(f).isFile()) return send(res, 200, fs.readFileSync(f), MIME[path.extname(f)] || 'application/octet-stream');
    break;
  }
  send(res, 404, 'Not found', 'text/plain');
}).listen(PORT, '127.0.0.1', () => console.log(`iOS 版开发服务器： http://localhost:${PORT}  数据目录：${DATA}`));
