// iOS 版：最先运行的一段（普通脚本，排在所有模块前面）。
// iOS 上没有 Node。server/ 里的代码原样搬到网页里跑，这里和 node/ 下面的几个文件把它用到的 Node 能力垫上：
//   · 全局的 process、Buffer
//   · fetch：发给 /api/… 的交给页面里的「服务端」（node/http.js）；发给别的网站的交给原生去发
//     （网页自己发不了：不能自己设 Referer / User-Agent，对方也不允许跨域）
//   · EventSource('/api/events')：同样接到页面里的服务端
// 「原生」= Swift 外壳（ios/App）。在电脑上调试时没有外壳，由 ios/dev-server.mjs 顶替，接口一样。
(() => {
  const W = window;
  const realFetch = W.fetch.bind(W);
  const handler = W.webkit?.messageHandlers?.uta;
  // 调用原生的能力：net（发网络请求）、fsWrite / fsDelete（存文件）、player（控制播放）、hans（繁体转简体）、log
  const native = (name, payload = {}) => (handler
    ? handler.postMessage({ name, payload })
    : realFetch(`/__native/${name}`, { method: 'POST', body: JSON.stringify(payload) }).then((r) => r.json()));

  let ready;
  const server = new Promise((r) => { ready = r; }); // 页面里的服务端准备好了（node/http.js 的 listen）
  W.__uta = { native, realFetch, server, ready, ios: !!handler };

  const report = (msg) => { try { native('log', { msg: String(msg).slice(0, 2000) }).catch(() => {}); } catch { /* 忽略 */ } };
  W.addEventListener('error', (e) => report(`error: ${e.message} @ ${e.filename}:${e.lineno}`));
  W.addEventListener('unhandledrejection', (e) => report(`unhandled: ${e.reason?.stack || e.reason}`));

  // ios：iOS 版自己的样式都挂在这个 class 下面（ios.css）。
  // mac-app：沿用 Mac App 那套「歌词不用模糊滤镜」的画法（style.css 里的 .mac-app …）——iOS 的网页内核和 Mac App 是同一个，
  // 带模糊滤镜的图层边上同样会画出一条线。mac-full：没有红黄绿按钮，顶栏不用让位置
  document.documentElement.classList.add('ios', 'mac-app', 'mac-full');

  // 界面铺到刘海和底部横条下面（留边在 ios.css 里），不让双指缩放整个页面
  document.addEventListener('DOMContentLoaded', () => {
    document.querySelector('meta[name=viewport]')?.setAttribute('content', 'width=device-width, initial-scale=1, maximum-scale=1, user-scalable=no, viewport-fit=cover');
  });

  // ---- process ----
  W.process = {
    env: { UTA_DATA: '/data', UTA_PLAYER: 'apple', UTA_NO_SHORTCUT: '1', UTA_IOS: '1' },
    pid: 1, ppid: 1, argv: [], arch: 'arm64', platform: 'ios',
    on() {}, exit() {},
  };
  // Node 里 setInterval(…).unref() 很常见；浏览器的定时器是个数字，没有这个方法
  Number.prototype.unref = function unref() { return this; }; // eslint-disable-line no-extend-native

  // ---- Buffer（只垫用到的那几样）----
  const hex = (s) => { const out = new Buffer(s.length >> 1); for (let i = 0; i < out.length; i++) out[i] = parseInt(s.substr(i * 2, 2), 16); return out; };
  const b64 = (s) => { const bin = atob(s); const out = new Buffer(bin.length); for (let i = 0; i < bin.length; i++) out[i] = bin.charCodeAt(i); return out; };
  class Buffer extends Uint8Array {
    static from(v, enc) {
      if (typeof v !== 'string') { const out = new Buffer(v.length); out.set(v); return out; }
      if (enc === 'hex') return hex(v);
      if (enc === 'base64') return b64(v);
      if (enc === 'ascii' || enc === 'latin1' || enc === 'binary') { const out = new Buffer(v.length); for (let i = 0; i < v.length; i++) out[i] = v.charCodeAt(i) & 255; return out; }
      const u = new TextEncoder().encode(v); const out = new Buffer(u.length); out.set(u); return out;
    }
    static alloc(n) { return new Buffer(n); }
    static isBuffer(v) { return v instanceof Buffer; }
    toString(enc) {
      if (enc === 'hex') return [...this].map((b) => b.toString(16).padStart(2, '0')).join('');
      if (enc === 'base64') { let s = ''; for (const b of this) s += String.fromCharCode(b); return btoa(s); }
      return new TextDecoder().decode(this);
    }
  }
  W.Buffer = Buffer;

  // ---- fetch ----
  const headersOf = (h) => (h instanceof Headers ? Object.fromEntries(h.entries()) : { ...(h || {}) });
  W.fetch = async (input, init = {}) => {
    const url = new URL(typeof input === 'string' || input instanceof URL ? input : input.url, location.href);
    if (url.origin === location.origin) {
      // 封面由原生直接给（见 App/WebHost.swift），不经过页面里的服务端
      if (url.pathname.startsWith('/api/') && url.pathname !== '/api/artwork') return (await server).dispatch(init.method || 'GET', url, init.body);
      return realFetch(input, init);
    }
    const r = await native('net', { url: url.href, method: init.method || 'GET', headers: headersOf(init.headers), body: typeof init.body === 'string' ? init.body : '' });
    if (r.error) throw new TypeError(r.error);
    const body = [101, 204, 205, 304].includes(r.status) ? null : Buffer.from(r.body || '', 'base64');
    return new Response(body, { status: r.status, headers: r.headers || {} });
  };

  // ---- EventSource ----
  W.EventSource = class EventSource {
    constructor(url) {
      this.readyState = 0;
      let rest = '';
      server.then((s) => {
        if (this.readyState === 2) return;
        this.stop = s.stream(new URL(url, location.href), (chunk) => {
          rest += chunk;
          for (let at; (at = rest.indexOf('\n\n')) >= 0;) {
            const data = rest.slice(0, at).split('\n').filter((l) => l.startsWith('data:')).map((l) => l.slice(5).trimStart()).join('\n');
            rest = rest.slice(at + 2);
            if (data) this.onmessage?.({ data });
          }
        });
        this.readyState = 1;
        this.onopen?.({});
      });
    }
    close() { this.readyState = 2; this.stop?.(); }
  };
})();
