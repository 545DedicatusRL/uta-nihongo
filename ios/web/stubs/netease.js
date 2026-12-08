// server/netease.js 的替身：iOS 上读不到别的 App 在播什么，没有网易云模式
import { EventEmitter } from 'node:events';
export const NAME = '网易云音乐';
export const caps = { library: false, queue: false };
export const player = new EventEmitter();
player.state = { running: false };
export async function relaunch() {}
export function startWatcher() {}
export function stopWatcher() {}
export async function control() { return 'ok'; }
export async function getLibrary() { return []; }
export async function getPlaylists() { return []; }
export function getArtwork() { return null; }
export function getThumb() { return null; }
