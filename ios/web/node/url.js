// node:url 的替身：模块的网址当成它的「文件路径」（/core/server/store.js）
export const fileURLToPath = (u) => decodeURIComponent(new URL(u).pathname);
export default { fileURLToPath };
