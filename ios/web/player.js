// server/music.js 的替身：接口一样，播放器换成 iPhone 上的「音乐」App。
// 读播放状态、控制播放都在原生那边（App/Player.swift）：
//   · 原生每 250ms 调一次 window.__utaPlayerState(状态)，格式和 Mac 上那个监听进程输出的一样
//   · 控制命令（播放 / 暂停 / 上一首 / 下一首 / 拖动）通过 native('player', …) 交给原生
import { EventEmitter } from 'node:events';

export const NAME = 'Apple Music';
export const caps = { library: false, queue: false }; // 资料库、程序自己的播放队列：以后再做

export const player = new EventEmitter();
player.state = { running: false, waiting: true };

export function startWatcher() {
  window.__utaPlayerState = (s) => { player.state = s; player.emit('state', s); };
  window.__uta.native('player', { cmd: 'watch' }).catch(() => {});
}
export function stopWatcher() {}
export const control = async (cmd, a = '', b = '') => { await window.__uta.native('player', { cmd, a: String(a), b: String(b) }); return 'ok'; };
export async function getLibrary() { return []; }
export async function getPlaylists() { return []; }
export function getThumb() { return null; }
export async function getArtwork() { return null; } // 封面由原生直接给（/api/artwork 不经过这里）
