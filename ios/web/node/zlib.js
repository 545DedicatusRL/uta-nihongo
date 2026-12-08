// node:zlib 的替身：只有解压（QQ 的逐字歌词解密后是 zlib 压缩的，见 server/qrc.js）。
// 浏览器自带的解压是异步的，而那边要同步的，所以这里自己解（标准的 deflate 解法）。
const LBASE = [3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19, 23, 27, 31, 35, 43, 51, 59, 67, 83, 99, 115, 131, 163, 195, 227, 258];
const LEXT = [0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2, 3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5, 0];
const DBASE = [1, 2, 3, 4, 5, 7, 9, 13, 17, 25, 33, 49, 65, 97, 129, 193, 257, 385, 513, 769, 1025, 1537, 2049, 3073, 4097, 6145, 8193, 12289, 16385, 24577];
const DEXT = [0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6, 7, 7, 8, 8, 9, 9, 10, 10, 11, 11, 12, 12, 13, 13];
const ORDER = [16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15];

// 每个符号的码长 → 解码表
function build(lens) {
  const count = new Uint16Array(16), symbol = new Uint16Array(lens.length), offs = new Uint16Array(16);
  for (let s = 0; s < lens.length; s++) count[lens[s]]++;
  count[0] = 0;
  for (let i = 1; i < 16; i++) offs[i] = offs[i - 1] + count[i - 1];
  for (let s = 0; s < lens.length; s++) if (lens[s]) symbol[offs[lens[s]]++] = s;
  return { count, symbol };
}
let FIXED = null;
function fixed() {
  if (!FIXED) {
    const l = new Uint8Array(288);
    l.fill(8, 0, 144); l.fill(9, 144, 256); l.fill(7, 256, 280); l.fill(8, 280, 288);
    FIXED = { lit: build(l), dist: build(new Uint8Array(30).fill(5)) };
  }
  return FIXED;
}

export function inflateSync(input) {
  const src = input instanceof Uint8Array ? input : new Uint8Array(input);
  if (src.length < 6 || (src[0] & 15) !== 8 || ((src[0] << 8) | src[1]) % 31) throw new Error('incorrect header check');
  let pos = 2, buf = 0, cnt = 0, n = 0;
  let out = new Uint8Array(Math.max(4096, src.length * 4));
  const need = (k) => { if (n + k > out.length) { const b = new Uint8Array(Math.max(out.length * 2, n + k)); b.set(out.subarray(0, n)); out = b; } };
  const bits = (k) => {
    while (cnt < k) { if (pos >= src.length) throw new Error('unexpected end of file'); buf |= src[pos++] << cnt; cnt += 8; }
    const v = buf & ((1 << k) - 1);
    buf >>>= k; cnt -= k;
    return v;
  };
  const decode = (h) => {
    let code = 0, first = 0, index = 0;
    for (let len = 1; len < 16; len++) {
      code |= bits(1);
      const c = h.count[len];
      if (code - c < first) return h.symbol[index + (code - first)];
      index += c; first += c; first <<= 1; code <<= 1;
    }
    throw new Error('invalid code');
  };
  let last;
  do {
    last = bits(1);
    const type = bits(2);
    if (type === 0) {
      buf = 0; cnt = 0;
      const len = src[pos] | (src[pos + 1] << 8);
      pos += 4;
      if (pos + len > src.length) throw new Error('unexpected end of file');
      need(len); out.set(src.subarray(pos, pos + len), n); n += len; pos += len;
      continue;
    }
    if (type === 3) throw new Error('invalid block type');
    let lit, dist;
    if (type === 1) ({ lit, dist } = fixed());
    else {
      const nlen = bits(5) + 257, ndist = bits(5) + 1, ncode = bits(4) + 4;
      const cl = new Uint8Array(19);
      for (let i = 0; i < ncode; i++) cl[ORDER[i]] = bits(3);
      const ch = build(cl), lens = new Uint8Array(nlen + ndist);
      for (let i = 0; i < nlen + ndist;) {
        const sym = decode(ch);
        if (sym < 16) { lens[i++] = sym; continue; }
        let prev = 0, rep;
        if (sym === 16) { if (!i) throw new Error('invalid code lengths'); prev = lens[i - 1]; rep = 3 + bits(2); } else if (sym === 17) rep = 3 + bits(3); else rep = 11 + bits(7);
        if (i + rep > nlen + ndist) throw new Error('invalid code lengths');
        while (rep--) lens[i++] = prev;
      }
      lit = build(lens.subarray(0, nlen)); dist = build(lens.subarray(nlen));
    }
    for (;;) {
      const sym = decode(lit);
      if (sym < 256) { need(1); out[n++] = sym; continue; }
      if (sym === 256) break;
      const s = sym - 257;
      if (s >= 29) throw new Error('invalid length code');
      const len = LBASE[s] + bits(LEXT[s]);
      const d = decode(dist);
      if (d >= 30) throw new Error('invalid distance code');
      const back = DBASE[d] + bits(DEXT[d]);
      if (back > n) throw new Error('invalid distance');
      need(len);
      for (let k = 0; k < len; k++, n++) out[n] = out[n - back];
    }
  } while (!last);
  return Buffer.from(out.subarray(0, n));
}
export default { inflateSync };
