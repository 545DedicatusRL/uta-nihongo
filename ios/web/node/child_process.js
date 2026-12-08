// node:child_process 的替身：iOS 上不能运行别的程序。
// 唯一接住的一种：server/lyrics.js 用系统自带的转换把繁体转成简体——iOS 有同样的转换，交给原生做。
// 其余的一律报错（调用的地方本来就准备了「运行不了」时的退路）。
const no = (file) => Object.assign(new Error(`iOS 上不能运行 ${file}`), { code: 'ENOENT' });
export function execFile(file, args, opts, cb) {
  if (typeof opts === 'function') cb = opts;
  if (/osascript$/.test(file) && (args || []).some((a) => String(a).includes('Hant-Hans'))) {
    window.__uta.native('hans', { text: String(args[args.length - 1]) }).then((r) => cb?.(null, `${r.text}\n`, ''), (e) => cb?.(e, '', ''));
    return;
  }
  queueMicrotask(() => cb?.(no(file), '', ''));
}
export function execFileSync(file) { throw no(file); }
export function spawn(file) { throw no(file); }
export default { execFile, execFileSync, spawn };
