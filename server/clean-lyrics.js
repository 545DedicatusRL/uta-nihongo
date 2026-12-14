// 歌词里用括号标的读音：冬(あなた)、故郷（ふるさと）、噎ぶ（むせぶ）——括号里是前面那个词实际唱的读音。
//   认法：括号里全是假名，而且正好能当成紧挨在前面那段文字的读音（汉字随便读，假名要一样）。
//   处理：读音标到汉字上（seg.src = 'paren'），括号连同里面的假名不显示。
// 别的括号（(Yes!)青春と音楽！、どんな日も(Give you my blessing)）不是读音，原样不动；
// 一句里既有读音括号又有别的括号时分不清，整句不动。
// 词不删、不挪，只是打上记号（x = 不显示），所以词的下标和原来一样（读音修正是按下标记的）。
// 只有两种情况下标会变：括号和别的符号被分词器并成了一个词（「！)」）要拆开；一个读音盖住的几个词要合成一个。

const OPEN = new Set(['(', '（']), CLOSE = new Set([')', '）']);
const isKanji = (c) => /[㐀-䶿一-鿿々〆]/.test(c);
const isKana = (c) => /[ぁ-ゖァ-ヺー]/.test(c);
const toHira = (s) => s.replace(/[ァ-ヶ]/g, (c) => String.fromCharCode(c.charCodeAt(0) - 0x60));
const escapeRe = (s) => s.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');

// 一行里的括号：[[开, 闭], …]（字符位置）。括号套括号、不成对的 → null，这一行不动
function groupsOf(text) {
  const out = [];
  let open = -1;
  for (let i = 0; i < text.length; i++) {
    if (OPEN.has(text[i])) { if (open >= 0) return null; open = i; }
    else if (CLOSE.has(text[i])) { if (open < 0) return null; out.push([open, i]); open = -1; }
  }
  return open >= 0 ? null : out;
}

// 括号里的假名是不是前面那段文字的读音。是的话返回每一段汉字各读什么：[{ from, to, r }]
// 从括号往前找一个起点（只能是某个词里一段汉字的开头），让「起点到括号」这段文字读出来正好是括号里的假名：
// 汉字随便读（一个字最多四个假名），假名要一样（噎ぶ ← むせぶ）。先用离括号最近的起点（四畳半灯火(ともしび) 只管 灯火），
// 再看要不要往前多带一点：
//   · 前面紧挨着的词，词典读音正好是这个读音的开头 → 带上（二｜轮车 ← にりんしゃ）
//   · 隔着假名的前一段也对得上，而且这样一来原来那段照词典读就行 → 带上（日の丸 ← ひのまる：丸 读 まる，不是 ひのまる）
function readingMatch(text, a, content, tokens) {
  if (!content || ![...content].every(isKana)) return null;
  const want = toHira(content);
  const e = a > 0 && /\s/.test(text[a - 1]) ? a - 1 : a; // 中间隔一个空格的也算
  // 每一段汉字（注音段）从哪开始、词典怎么读
  const segAt = new Map();
  for (const tok of tokens) { let p = tok.i0; for (const g of tok.segs) { if ([...g.t].every(isKanji)) segAt.set(p, g); p += g.t.length; } }
  const dictOf = (from, to) => { let r = ''; for (let p = from; p < to;) { const g = segAt.get(p); if (!g || !g.r) return ''; r += g.r; p += g.t.length; } return r; };
  const match = (s) => {
    const runs = [];
    let re = '^';
    for (let p = s; p < e;) {
      const k = isKanji(text[p]);
      let q = p;
      while (q < e && isKanji(text[q]) === k) q++;
      if (k) { runs.push([p, q]); re += `(.{1,${(q - p) * 4}}?)`; }
      else re += escapeRe(toHira(text.slice(p, q)));
      p = q;
    }
    const m = new RegExp(re + '$').exec(want);
    return m && { s, runs: runs.map(([from, to], k) => ({ from, to, r: m[k + 1] })) };
  };
  let pick = null, tried = 0;
  for (let i = e; i > 0 && (isKanji(text[i - 1]) || isKana(text[i - 1])) && tried < 6; i--) {
    if (!segAt.has(i - 1)) continue;
    tried++;
    const c = match(i - 1);
    if (!c) continue;
    if (!pick) { pick = c; continue; }
    const first = pick.runs[0], same = c.runs.length === pick.runs.length;
    const lead = dictOf(c.s, pick.s);
    if (same ? lead && first.r.startsWith(lead) : c.runs[c.runs.length - pick.runs.length].r === dictOf(first.from, first.to)) pick = c;
  }
  return pick && pick.runs;
}

// 括号和别的符号并成一个词的（「！)」「)(」）拆开，让每个括号自己是一个词。拆不了（带读音的词）→ false
function splitParenTokens(tokens) {
  for (let i = tokens.length - 1; i >= 0; i--) {
    const tok = tokens[i];
    if (tok.s.length < 2 || ![...tok.s].some((c) => OPEN.has(c) || CLOSE.has(c))) continue;
    if (tok.segs.length !== 1 || tok.segs[0].r) return false;
    let p = tok.i0;
    tokens.splice(i, 1, ...tok.s.split(/([()（）])/).filter(Boolean).map((s, k) => {
      const t = { s, i0: p, b: s, pos: tok.pos, segs: [{ t: s }], raw: k ? [] : tok.raw || [] };
      if (/^\s+$/.test(s)) t.sp = 1;
      p += s.length;
      return t;
    }));
  }
  return true;
}

// 把 [from, to) 这段汉字的读音改成 r。这一段正好是一个注音段 → 直接改；是几个整词拼成的 → 合成一个词
function setRunReading(tokens, from, to, r, mergeTokens) {
  const hits = [];
  tokens.forEach((tok, ti) => {
    let p = tok.i0;
    for (const seg of tok.segs) { const q = p + seg.t.length; if (p < to && q > from) hits.push({ ti, seg, p, q }); p = q; }
  });
  if (!hits.length) return false;
  if (hits.length === 1) {
    const { seg, p, q } = hits[0];
    if (p !== from || q !== to) return false;
    if (seg.r !== r) { if (seg.r && !seg.auto) seg.auto = seg.r; seg.r = r; seg.src = 'paren'; }
    return true;
  }
  const tis = [...new Set(hits.map((h) => h.ti))], first = tokens[tis[0]], last = tokens[tis[tis.length - 1]];
  const whole = tis.every((ti, k) => tokens[ti].segs.length === 1 && (!k || ti === tis[k - 1] + 1)) && first.i0 === from && last.i0 + last.s.length === to;
  if (!whole || !mergeTokens) return false;
  mergeTokens(tokens, tis[0], tis[tis.length - 1], r, 'paren');
  return true;
}

// 一行分好的词 → 把括号里的读音标上、给不显示的词打上记号。这一行不用动 → null
export function cleanLine(tokens, text, { mergeTokens } = {}) {
  if (/\s[-–—]\s/.test(text)) return null; // 「歌名 (Live) - 歌手 (カナ)」那种说明行
  const groups = groupsOf(text);
  if (!groups?.length) return null;
  const kinds = groups.map(([a, b]) => ({ a, b, rd: readingMatch(text, a, text.slice(a + 1, b), tokens) }));
  // 没有读音括号：分好的词一点不动
  if (!kinds.some((g) => g.rd)) return null;
  // 一句里既有读音又有别的括号（未来(きみと)つくる(歌で)）：多半是一唱一和，括号里的假名不是读音。分不清，整句不动
  if (kinds.some((g) => !g.rd)) return null;
  if (!splitParenTokens(tokens)) return null;
  const hide = []; // 不显示的字符范围 [from, to)
  for (const g of kinds) if (g.rd.every((run) => setRunReading(tokens, run.from, run.to, run.r, mergeTokens))) hide.push([g.a, g.b + 1]);
  if (!hide.length) return null;
  for (const tok of tokens) {
    const p = tok.i0, q = p + tok.s.length;
    if (hide.some(([from, to]) => p >= from && q <= to)) tok.x = 1;
  }
  return {};
}

// 一行分析完以后（out = 要发给界面的那一行）：不显示的词上不留生词标记，压在它们上面的语法点不要
export function finishClean(out) {
  const toks = out.tokens;
  for (const t of toks) if (t.x) { delete t.v; delete t.h; }
  out.grammar = (out.grammar || []).filter((g) => !toks.slice(g.start, g.end).some((t) => t.x));
  out.ctext = toks.filter((t) => !t.x).map((t) => t.s).join('').trim(); // 不带括号的那一行文字（大字样式的上一句 / 下一句用）
  return out;
}
