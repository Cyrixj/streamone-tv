'use strict';
/// Settings and viewing data, kept on the TV. A TV's storage can be full or blocked, so every access is guarded.
const Store = {
  get(key, fallback) {
    try {
      const value = localStorage.getItem('streamnit.' + key);
      return value === null ? fallback : JSON.parse(value);
    } catch (e) { return fallback; }
  },
  set(key, value) {
    try { localStorage.setItem('streamnit.' + key, JSON.stringify(value)); return true; } catch (e) { return false; }
  },
  drop(key) { try { localStorage.removeItem('streamnit.' + key); } catch (e) { /* Nothing to remove. */ } }
};

const Prefs = {
  defaults: { theme: 'midnight', startup: 'home', compact: false, player: 'auto', last: 'home' },
  get(name) { const v = Store.get('pref.' + name, null); return v === null ? Prefs.defaults[name] : v; },
  set(name, value) { Store.set('pref.' + name, value); }
};

/// What belongs to one account: favourites, history, hidden groups and the player that worked for each channel.
class AccountData {
  constructor(scope) {
    this.key = 'account.' + scope + '.';
    this.favorites = Store.get(this.key + 'favorites', { live: [], movies: [], series: [] });
    this.history = Store.get(this.key + 'history', []);
    this.hidden = Store.get(this.key + 'hidden', { live: {}, movies: {}, series: {} });
    this.players = Store.get(this.key + 'players', {});
    this.recentSearches = [];
  }
  isFavorite(kind, id) { return this.favorites[kind].indexOf(id) >= 0; }
  toggleFavorite(kind, id) {
    const list = this.favorites[kind], i = list.indexOf(id);
    if (i >= 0) list.splice(i, 1); else list.unshift(id);
    Store.set(this.key + 'favorites', this.favorites);
    return i < 0;
  }
  /// record: {id: 'live:12', kind, title, parent, position, duration}
  watched(record) {
    record.at = Date.now();
    this.history = [record].concat(this.history.filter(r => r.id !== record.id)).slice(0, 200);
    Store.set(this.key + 'history', this.history);
  }
  record(id) { return this.history.filter(r => r.id === id)[0] || null; }
  resumeAt(id) {
    const r = this.record(id);
    return r && r.duration > 0 && r.position > 10 && r.duration - r.position > 20 ? r.position : 0;
  }
  setHidden(kind, ids, hidden) {
    ids.forEach(id => { if (hidden) this.hidden[kind][id] = 1; else delete this.hidden[kind][id]; });
    Store.set(this.key + 'hidden', this.hidden);
  }
  rememberPlayer(id, player) {
    if (this.players[id] === player) return;
    const ids = Object.keys(this.players);
    if (ids.length > 400) delete this.players[ids[0]];
    this.players[id] = player;
    Store.set(this.key + 'players', this.players);
  }
  forgetPlayers() { this.players = {}; Store.drop(this.key + 'players'); }
  clearViewing() {
    this.favorites = { live: [], movies: [], series: [] };
    this.history = [];
    Store.drop(this.key + 'favorites');
    Store.drop(this.key + 'history');
  }
}
