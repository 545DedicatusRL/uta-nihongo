// node:events 的替身
export class EventEmitter {
  on(ev, fn) { ((this._ev ||= {})[ev] ||= []).push(fn); return this; }
  once(ev, fn) { const w = (...a) => { this.off(ev, w); fn(...a); }; return this.on(ev, w); }
  off(ev, fn) { const l = this._ev?.[ev]; if (l) this._ev[ev] = l.filter((f) => f !== fn); return this; }
  emit(ev, ...a) { const l = this._ev?.[ev]; if (!l?.length) return false; for (const fn of [...l]) fn(...a); return true; }
  removeAllListeners(ev) { if (this._ev) { if (ev) delete this._ev[ev]; else this._ev = {}; } return this; }
  setMaxListeners() { return this; }
}
EventEmitter.prototype.addListener = EventEmitter.prototype.on;
EventEmitter.prototype.removeListener = EventEmitter.prototype.off;
export default EventEmitter;
