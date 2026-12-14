// iOS 版另加的一点交互（只有 iOS 版会载入，见 inject.html）。样式在 ios.css。
// app.js 是个模块，里面的函数从这里够不着；要让它做事只能像用户一样去点它的按钮、给它发鼠标事件。
(() => {
  const root = document.documentElement;
  const $ = (q, el = document) => el.querySelector(q);
  const $$ = (q, el = document) => [...el.querySelectorAll(q)];
  const has = (c) => !!$('#app')?.classList.contains(c);
  const portrait = () => matchMedia('(max-width: 760px) and (orientation: portrait)').matches;
  const phoneWide = () => matchMedia('(orientation: landscape) and (max-height: 500px)').matches;
  // 自己发出去的点击带上这个记号：下面拦点击的地方看到它就放行
  const click = (el) => { if (!el) return; const ev = new MouseEvent('click', { bubbles: true, cancelable: true }); ev.uta = true; el.dispatchEvent(ev); };

  // ---------------- 播放区的收放 ----------------
  // 说的「往后翻 / 往回翻」是歌词滚动的方向：往后翻 = 看后面的歌词（手指往上推），往回翻 = 看前面的（手指往下拉）。
  //   竖屏：往后翻，底下的播放区收起来，只留封面、歌名和进度条；往回翻，或者点一下它，再展开。
  //   横屏（滚动）：平时没有播放按钮；往回翻一下，歌词区底下浮出一块播放条，过几秒自己收起；往后翻立刻收起。
  const STEP = 24;       // 翻过这么远才算数，免得轻轻一碰就收放
  const SHOW_MS = 4500;  // 横屏那块播放条露出来多久
  let hideTimer = 0;
  const hideSoon = () => { clearTimeout(hideTimer); hideTimer = setTimeout(() => root.classList.remove('bar-show'), SHOW_MS); };
  function turned(back) {
    if (portrait()) root.classList.toggle('bar-min', !back);
    else if (phoneWide() && has('view-apple')) {
      root.classList.toggle('bar-show', back);
      if (back) hideSoon(); else clearTimeout(hideTimer);
    }
  }
  // 只认手指：手指还按在屏幕上时歌词滚了多少。松手以后歌词自己滑的那一段、滑到头弹回来的那一下、
  // 程序跟着歌词自动滚的，都不算。
  // （不直接量手指挪了多少：歌词正在滚的时候，系统不一定把手指移动的消息交给网页；滚动框滚了多少是一定知道的）
  let touching = false, lastTop = 0, acc = 0;
  document.addEventListener('scroll', (e) => {
    const el = e.target;
    if (el.id !== 'scroll') return;
    const d = el.scrollTop - lastTop;
    lastTop = el.scrollTop;
    if (!touching) { acc = 0; return; }
    acc = (d > 0) === (acc > 0) ? acc + d : d;
    if (acc > STEP) { turned(false); acc = 0; } else if (acc < -STEP) { turned(true); acc = 0; }
  }, true);
  // 大字：没有可滚的东西，直接看手指划的方向
  let y0 = null;
  document.addEventListener('touchstart', (e) => {
    touching = true; acc = 0; lastTop = $('#scroll')?.scrollTop || 0;
    y0 = e.touches.length === 1 && e.target.closest?.('#focus') ? e.touches[0].clientY : null;
  }, { passive: true });
  document.addEventListener('touchmove', (e) => {
    if (y0 === null || e.touches.length !== 1) return;
    const y = e.touches[0].clientY;
    if (y - y0 < -STEP) { turned(false); y0 = y; } else if (y - y0 > STEP) { turned(true); y0 = y; }
  }, { passive: true });
  for (const ev of ['touchend', 'touchcancel']) document.addEventListener(ev, (e) => { if (!e.touches.length) { touching = false; y0 = null; acc = 0; } }, { passive: true });
  // 横屏那块播放条：正在用它（按按钮、拖进度）的时候不收
  for (const ev of ['pointerdown', 'input']) document.addEventListener(ev, (e) => { if (root.classList.contains('bar-show') && e.target.closest?.('#transport')) hideSoon(); }, true);

  // ---------------- 大字：放不下时怎么让 ----------------
  // 一句连同翻译、标注比大字区还高（横屏时很容易）就看不全。依次：标注卡片缩小 → 不显示上一句 / 下一句 → 整句按比例缩小。
  // 另外两条只管正文：一个文节（不能从中间断开的一小段）比一行还宽，缩到放得下；竖屏时稍微缩一点就能少折一行的，缩。
  // 滚动样式下大字区也排着（只是看不见，见 ios.css），所以每换一句这里都提前量好，切到大字的那一刻尺寸已经是对的。
  function fitFocus() {
    const box = $('#focus'), inner = $('#focus-inner');
    if (!box || !inner || !box.clientHeight) return;
    const jp = $('#f-cur > .jp');
    let k = 1;
    const set = (v) => { k = v; root.style.setProperty('--fk', v.toFixed(2)); };
    const cs = getComputedStyle(box), avail = box.clientWidth - parseFloat(cs.paddingLeft) - parseFloat(cs.paddingRight);
    const room = box.clientHeight - parseFloat(cs.paddingTop) - parseFloat(cs.paddingBottom) - 6; // 竖屏时底下那截留白是给播放区的
    const tooWide = () => !!jp && Math.max(jp.scrollWidth, jp.offsetWidth) > avail + 1;
    const tooTall = () => inner.offsetHeight > room;
    // 正文折成了几行：按每个字块的底边分（带注音的行比较高，不能拿总高度除以行高）
    const rows = () => {
      if (!jp) return 1;
      const lh = parseFloat(getComputedStyle(jp).lineHeight) || 1;
      const ys = $$('.seg', jp).map((el) => el.getBoundingClientRect().bottom).sort((a, b) => a - b);
      let n = ys.length ? 1 : 0;
      for (let i = 1; i < ys.length; i++) if (ys[i] - ys[i - 1] > lh * 0.5) n++;
      return Math.max(1, n);
    };
    const shrink = (test, min) => { while (k > min + 0.001 && test()) set(k - 0.03); };
    box.classList.remove('f-compact', 'f-tight');
    set(1);
    shrink(tooWide, 0.5);
    if (portrait()) {
      const k0 = k, r0 = rows();
      if (r0 > 2) { shrink(() => rows() >= r0, k0 * 0.86); if (rows() >= r0) set(k0); }
    }
    if (!tooTall()) return;
    box.classList.add('f-compact');
    if (!tooTall()) return;
    box.classList.add('f-tight');
    shrink(tooTall, 0.45);
  }
  let barFull = 0;
  let fitQueued = false;
  const fitSoon = () => { if (fitQueued) return; fitQueued = true; queueMicrotask(() => { fitQueued = false; fitFocus(); }); };

  // ---------------- 标注卡片：没有鼠标悬停，换成点和长按 ----------------
  // 电脑上修改模式里：鼠标悬停在卡片上 = 弹出别的义项来选，点一下 = 在这首歌里隐藏 / 恢复这张卡片。
  // 手机上改成：点一下 = 弹出别的义项（只有一个义项的卡片点了没反应），长按 = 隐藏 / 恢复。
  const inEdit = () => has('edit-mode');
  const editChip = (t) => (inEdit() && !t.closest?.('#sense-pop') ? t.closest?.('.chip[data-key]') : null);
  const hover = (el, x, y) => el.dispatchEvent(new MouseEvent('mouseover', { bubbles: true, clientX: x, clientY: y }));
  // 义项小窗现在是为哪张卡片弹着的（哪一句里的哪个词），手指按下的那一刻它开没开着。
  // 要在按下时就记：手指抬起后系统会先替网页补一个「鼠标悬停」，等点击到的时候小窗已经被它弹出来了，分不清是不是刚弹的
  const chipId = (chip) => `${chip.closest('.line')?.dataset.i ?? 'f'}|${chip.dataset.key}`;
  let popFor = '', popWasOpen = false;

  // ---------------- 长按 ----------------
  // 长按的三处：修改模式里的标注卡片（隐藏 / 恢复）；横屏时的「大字」按钮（进 KTV 样式）。
  // 手指按住不动满 LONG_MS 算长按；长按完松手时系统还会补一下点击，那一下不算
  const LONG_MS = 480;
  let press = null, swallow = false;
  const LONG = [
    { find: (t) => editChip(t), fire: (el) => click(el) },
    { find: (t) => (phoneWide() && !has('view-ktv') ? t.closest?.('[data-view=focus]') : null), fire: () => click($('[data-view=ktv]')) },
  ];
  const endPress = () => { if (!press) return; clearTimeout(press.timer); press.el.classList.remove('lp'); press = null; };
  document.addEventListener('pointerdown', (e) => {
    endPress(); swallow = false;
    popWasOpen = !!$('#sense-pop') && !$('#sense-pop').hidden;
    // 义项小窗开着的时候点了别处：收起来（电脑上是鼠标移开就收，这里补一个「鼠标移到了这儿」）
    const pop = $('#sense-pop');
    if (pop && !pop.hidden && !e.target.closest?.('#sense-pop, .chip.multi')) document.dispatchEvent(new MouseEvent('mousemove', { bubbles: true, clientX: e.clientX, clientY: e.clientY }));
    for (const rule of LONG) {
      const el = rule.find(e.target);
      if (!el) continue;
      el.classList.add('lp'); // 按住时缩一点，告诉用户「按着呢」（ios.css）
      press = { el, x: e.clientX, y: e.clientY, timer: setTimeout(() => { const p = press; endPress(); swallow = true; rule.fire(p.el); }, LONG_MS) };
      break;
    }
  }, true);
  document.addEventListener('pointermove', (e) => { if (press && Math.hypot(e.clientX - press.x, e.clientY - press.y) > 10) endPress(); }, true);
  for (const ev of ['pointerup', 'pointercancel']) document.addEventListener(ev, endPress, true);

  // ---------------- 点击：该拦的拦，该转的转 ----------------
  let tap = { t: 0, x: 0, y: 0 }; // 上一次点在哪、什么时候（认双击用）
  document.addEventListener('click', (e) => {
    if (e.uta) return; // 自己发的
    const t = e.target;
    const stop = () => { e.stopPropagation(); e.preventDefault(); };
    // 长按完松手补的那一下
    if (swallow) { swallow = false; return stop(); }
    // 竖屏播放区收着的时候点它：展开（这一下不算点了封面 / 进度条）
    if (portrait() && root.classList.contains('bar-min') && t.closest?.('#player')) { root.classList.remove('bar-min'); return stop(); }
    // 修改模式里点标注卡片：弹出别的义项，而不是隐藏它；义项已经为它弹着的，再点一下收起
    const chip = editChip(t);
    if (chip) {
      stop();
      if (!chip.classList.contains('multi')) return;
      const id = chipId(chip);
      if (popWasOpen && popFor === id) { popFor = ''; document.dispatchEvent(new MouseEvent('mousemove', { bubbles: true, clientX: -99, clientY: -99 })); } // 「鼠标移开了」
      else { popFor = id; hover(chip, e.clientX, e.clientY); }
      return;
    }
    // 横屏大字：双击屏幕左半边 = 上一句，右半边 = 下一句（记词 / 修改 / 敲击对齐时不管，那时点的是词）
    if (phoneWide() && has('view-focus') && !has('dict-mode') && !inEdit() && !has('tap-align')
      && t.closest?.('#focus') && !t.closest?.('.chip, #f-prev, #f-next, button, a, input')) {
      const now = performance.now(), twice = now - tap.t < 340 && Math.hypot(e.clientX - tap.x, e.clientY - tap.y) < 60;
      tap = twice ? { t: 0, x: 0, y: 0 } : { t: now, x: e.clientX, y: e.clientY };
      if (twice) click($(e.clientX < innerWidth / 2 ? '#f-prev' : '#f-next'));
    }
  }, true);

  // ---------------- KTV 样式 ----------------
  // 只在手机横屏时能进（长按「大字」，见上）；竖过来放不下那个场景，自动退回大字
  const leaveKtvIfPortrait = () => { if (portrait() && has('view-ktv')) click($('[data-view=focus]')); };

  // ---------------- 启动、转屏 ----------------
  addEventListener('DOMContentLoaded', () => {
    const inner = $('#focus-inner');
    // 歌词换了一句、标注出来了：在画到屏幕上之前量好
    if (inner) new MutationObserver(fitSoon).observe(inner, { childList: true, subtree: true });
    // 换了样式或模式（#app 的 class 变了）、大字区的大小变了（转屏、播放区收放、记词栏出来）
    new MutationObserver(fitSoon).observe($('#app'), { attributes: true, attributeFilter: ['class'] });
    if ($('#focus')) new ResizeObserver(fitFocus).observe($('#focus'));
    // 播放区有多高：
    //   --bar       现在多高（竖屏：歌词在它上沿之前淡出；它收放的那零点几秒里每一帧都跟着变）
    //   --bar-full  展开时多高（竖屏：大字的内容排在这条线以上，播放区收起时不跟着挪）
    //   --fbar      横屏大字样式下那条播放区多高（滚动样式下那个看不见的大字区按它留位置，才和切过去以后一样大）
    const player = $('#player');
    const measureBar = () => {
      const h = player.offsetHeight;
      root.style.setProperty('--bar', `${h}px`);
      if (!root.classList.contains('bar-min')) { barFull = Math.max(barFull, h); root.style.setProperty('--bar-full', `${barFull}px`); }
      if (has('view-focus') && !portrait()) root.style.setProperty('--fbar', `${h}px`);
    };
    if (player) {
      new ResizeObserver(measureBar).observe(player);
      // 换了样式 / 模式（记词模式下播放区是另一个样子、大字 + 记词时根本没有）：展开时的高度重新量
      new MutationObserver(() => { barFull = 0; measureBar(); }).observe($('#app'), { attributes: true, attributeFilter: ['class'] });
    }
  });
  addEventListener('load', () => setTimeout(leaveKtvIfPortrait, 600)); // 上次退出时停在 KTV 样式、这次竖着打开

  // 两种拿法的播放区不是一套东西，转过来时各自回到平时的样子。
  // 另外：转屏以后，正显示着的那句大字有时还按转屏前的屏幕尺寸排（字号是按屏幕宽度算的，系统的网页内核没及时重算），
  // 位置就不对，要等换下一句才好。这里让大字区重新排一遍
  const relayout = () => {
    const inner = $('#focus-inner');
    if (inner) { const d = inner.style.display; inner.style.display = 'none'; void inner.offsetHeight; inner.style.display = d; }
    fitFocus();
  };
  let w0 = innerWidth;
  addEventListener('resize', () => {
    if (Math.abs(innerWidth - w0) < 2) return; // 只是高度变了（键盘之类）：不算转屏
    w0 = innerWidth;
    root.classList.remove('bar-min', 'bar-show'); clearTimeout(hideTimer); acc = 0; barFull = 0;
    leaveKtvIfPortrait();
    relayout(); setTimeout(relayout, 400);
  });

  // ---------------- 键盘 ----------------
  // 键盘弹出来时网页自己不知道，底下的记词栏会被盖住。量出键盘占了多高（--kb），整个界面缩到键盘上面（ios.css）；
  // 系统为了露出输入框会把页面往上推，推完再拉回原位
  const vv = window.visualViewport;
  if (vv) {
    const kb = () => {
      root.style.setProperty('--kb', `${Math.max(0, Math.round(innerHeight - vv.height - vv.offsetTop))}px`);
      if (scrollY || vv.offsetTop) scrollTo(0, 0);
    };
    vv.addEventListener('resize', kb);
    vv.addEventListener('scroll', kb);
  }
})();
