// server/window.js 的替身：iOS 上界面就是 App 自己，不用挑浏览器、开窗口
export const installedBrowsers = () => [];
export const pickBrowser = () => 'default';
export async function showUI() { return 'none'; }
