// server/update.js 的替身：iOS 版不自己更新
export const CURRENT = '';
export const newer = () => false;
export async function checkUpdate() { return { current: CURRENT, newer: false }; }
export const progress = { phase: 'idle', pct: 0, error: '' };
export async function installUpdate() { throw new Error('iOS 版不支持自动更新'); }
