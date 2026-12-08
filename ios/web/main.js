// iOS 版：把「服务端」在页面里跑起来。出了错直接显示在屏幕上（手机上看不到控制台）。
try {
  await import('/core/server/index.js');
} catch (e) {
  const text = `唱歌学日语启动失败：\n${e?.stack || e}`;
  window.__uta.native('log', { msg: text }).catch(() => {});
  const box = document.createElement('pre');
  box.style.cssText = 'position:fixed;inset:0;z-index:99999;margin:0;padding:60px 16px 16px;background:#200;color:#fff;font:12px/1.5 ui-monospace,monospace;white-space:pre-wrap;overflow:auto';
  box.textContent = text;
  (document.body || document.documentElement).append(box);
}
