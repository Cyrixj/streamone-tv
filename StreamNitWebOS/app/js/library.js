'use strict';
/// The provider's library, loaded once and filtered by the hidden groups.
class Library {
  constructor(api, data) {
    this.api = api;
    this.data = data;
    this.categoryLoads = {};
    this.allLoads = {};
    this.all = {};
    this.partial = {};
    this.facts = {};
    this.epg = {};
    this.epgQueue = [];
    this.epgActive = 0;
  }
  allCategories(kind) {
    if (!this.categoryLoads[kind]) {
      this.categoryLoads[kind] = this.api.categories(kind).catch(e => { this.categoryLoads[kind] = null; throw e; });
    }
    return this.categoryLoads[kind];
  }
  categories(kind) { return this.allCategories(kind).then(list => list.filter(c => !this.data.hidden[kind][c.id])); }
  visible(kind, items) {
    const hidden = this.data.hidden[kind];
    return Object.keys(hidden).length ? items.filter(i => !hidden[i.category]) : items;
  }
  load(kind) {
    if (!this.allLoads[kind]) {
      this.allLoads[kind] = this.api.items(kind).then(items => { this.all[kind] = items; return items; }, e => { this.allLoads[kind] = null; throw e; });
    }
    return this.allLoads[kind];
  }
  /// Everything, or one group. A group does not wait for a complete list that is still on its way.
  items(kind, category) {
    if (!category) return this.load(kind).then(items => this.visible(kind, items));
    if (this.all[kind]) return Promise.resolve(this.all[kind].filter(i => i.category === category));
    if (kind === 'live') return this.load(kind).then(items => items.filter(i => i.category === category));
    const key = kind + ':' + category;
    if (!this.partial[key]) this.partial[key] = this.api.items(kind, category).catch(e => { delete this.partial[key]; throw e; });
    return this.partial[key];
  }
  pick(kind, ids) {
    if (!ids.length) return Promise.resolve([]);
    return this.items(kind).then(items => {
      const wanted = {}, found = {};
      ids.forEach(id => { wanted[id] = 1; });
      items.forEach(i => { if (wanted[i.id]) found[i.id] = i; });
      return ids.map(id => found[id]).filter(i => i);
    });
  }
  added(kind, count) {
    return this.items(kind).then(items => items.filter(i => i.added > 0 && (kind !== 'live' || !Names.isSeparator(i.name)))
      .sort((a, b) => b.added - a.added).slice(0, count || 24));
  }
  /// Description, pictures and episodes of a film or a series.
  details(kind, item) {
    const key = kind + ':' + item.id;
    if (!this.facts[key]) {
      const keys = Object.keys(this.facts);
      if (keys.length > 120) delete this.facts[keys[0]];
      this.facts[key] = (kind === 'movies' ? this.api.movieDetails(item) : this.api.seriesDetails(item)).catch(e => { delete this.facts[key]; throw e; });
      this.facts[key].then(d => { this.facts[key].ready = d; }, () => {});
    }
    return this.facts[key];
  }
  search(kind, query) {
    const words = query.toLowerCase().split(/\s+/).filter(w => w);
    return this.items(kind).then(items => {
      const result = [];
      for (let i = 0; i < items.length && result.length < 60; i++) {
        const name = items[i].name.toLowerCase();
        if (!Names.isSeparator(items[i].name) && words.every(w => name.indexOf(w) >= 0)) result.push(items[i]);
      }
      return result;
    });
  }

  /// The guide of one channel. The newest requests go first, and at most three run at a time.
  programmes(channel) {
    const known = this.epg[channel.id];
    if (known && known.until > Date.now()) return known.promise;
    let resolve;
    const promise = new Promise(r => { resolve = r; });
    const entry = { promise: promise, until: Infinity, channel: channel, resolve: resolve };
    this.epg[channel.id] = entry;
    this.epgQueue.push(entry);
    if (this.epgQueue.length > 30) {
      const old = this.epgQueue.shift();
      delete this.epg[old.channel.id];
      old.resolve(null);
    }
    this.nextEPG();
    return promise;
  }
  nextEPG() {
    while (this.epgActive < 3 && this.epgQueue.length) {
      const entry = this.epgQueue.pop();
      this.epgActive++;
      const done = (list, minutes) => {
        const now = Date.now(), current = Library.current(list);
        entry.list = list;
        entry.until = Math.min(current ? current.end : Infinity, now + minutes * 60000);
        this.epgActive--;
        entry.resolve(list);
        this.nextEPG();
      };
      this.api.programmes(entry.channel).then(list => done(list, 30), () => done([], 3));
    }
  }
  known(channel) { const e = this.epg[channel.id]; return e && e.list || null; }
  static current(list) { const now = Date.now(); return (list || []).filter(p => p.start <= now && now < p.end)[0] || null; }
  static next(list) {
    const current = Library.current(list), after = current ? current.end : Date.now();
    return (list || []).filter(p => p.start >= after)[0] || null;
  }
}
