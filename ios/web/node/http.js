// node:http 的替身：没有真的网络服务。server/index.js 交来的那个「来了请求怎么办」的函数存起来，
// 页面里的 fetch('/api/…') 和 EventSource（见 ../pre.js）直接调用它，请求 / 回应都是装出来的对象。
let handler = null;

function makeReq(method, url, body) {
  const on = {};
  const req = {
    method, url: url.pathname + url.search, headers: {},
    // 请求内容什么时候来要，什么时候给（index.js 的 readBody 是在处理函数里才挂上监听的）
    on(ev, fn) {
      (on[ev] ||= []).push(fn);
      if (ev === 'data' && body) queueMicrotask(() => fn(body));
      if (ev === 'end') queueMicrotask(() => queueMicrotask(fn));
      return req;
    },
    destroy() {},
    emit(ev, ...a) { for (const fn of on[ev] || []) fn(...a); },
  };
  return req;
}

function makeRes(onWrite, onEnd) {
  const chunks = [];
  const res = {
    statusCode: 200, headers: {}, headersSent: false,
    writeHead(status, headers = {}) { res.statusCode = status; Object.assign(res.headers, headers); res.headersSent = true; return res; },
    setHeader(k, v) { res.headers[k] = v; },
    write(chunk) { res.headersSent = true; if (onWrite) onWrite(String(chunk)); else chunks.push(chunk); return true; },
    end(chunk) { if (chunk !== undefined && chunk !== null) chunks.push(chunk); res.headersSent = true; onEnd?.(res, chunks); },
  };
  return res;
}

// 一问一答的请求 → Response
function dispatch(method, url, body) {
  return new Promise((resolve) => {
    const res = makeRes(null, (r, chunks) => {
      // 回应头里的中文（文件名之类）放不进 Response，去掉
      const headers = Object.fromEntries(Object.entries(r.headers).filter(([, v]) => /^[\x20-\x7e]*$/.test(String(v))));
      const empty = [204, 304].includes(r.statusCode);
      resolve(new Response(empty ? null : new Blob(chunks), { status: r.statusCode, headers }));
    });
    handler(makeReq(String(method).toUpperCase(), url, typeof body === 'string' ? body : ''), res);
  });
}

// 一直开着、不断往下发的请求（/api/events）。返回一个「关掉」的函数
function stream(url, onChunk) {
  const req = makeReq('GET', url, '');
  handler(req, makeRes(onChunk, null));
  return () => req.emit('close');
}

export function createServer(fn) {
  handler = fn;
  return {
    listen(port, host, cb) {
      (typeof host === 'function' ? host : cb)?.();
      window.__uta.ready({ dispatch, stream });
      return this;
    },
    close() {},
  };
}
export default { createServer };
