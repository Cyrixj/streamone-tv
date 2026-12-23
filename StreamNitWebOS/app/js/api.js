'use strict';
/// The Xtream provider API. Error texts are fixed and never contain an address, because addresses hold the login.
const ERRORS = {
  address: 'Enter a valid server address, such as http://provider.example:8080.',
  connection: 'Could not reach the provider. Check the address and your network.',
  provider: 'The provider is not available right now. Try again later.',
  rejected: 'The provider did not accept this username and password.',
  expired: 'This account has expired.',
  response: 'The provider sent an answer that StreamNit does not understand. Check the address.'
};
function fail(code) { const e = new Error(ERRORS[code]); e.code = code; return e; }

function text(value) {
  if (typeof value === 'number') return String(value);
  return typeof value === 'string' && value !== '' ? value : null;
}
function firstText(o, keys) {
  for (let i = 0; i < keys.length; i++) { const v = text(o[keys[i]]); if (v !== null && v.trim()) return v.trim(); }
  return null;
}
function webAddress(value) { return value && /^https?:\/\/[^\/\s]+/i.test(value) ? value : null; }
function firstAddress(o, keys) {
  for (let i = 0; i < keys.length; i++) { const v = webAddress(text(o[keys[i]])); if (v) return v; }
  return null;
}

/// The login in an M3U link of an Xtream provider: http://server:port/get.php?username=…&password=…
function parseProviderLink(input) {
  const word = input.split(/\s+/).filter(w => w.indexOf('://') > 0)[0];
  if (!word) return null;
  let url;
  try { url = new URL(word); } catch (e) { return null; }
  if (!/^https?:$/.test(url.protocol) || !url.hostname) return null;
  const values = {};
  url.search.slice(1).split('&').forEach(pair => {
    const i = pair.indexOf('=');
    if (i < 1) return;
    let value = pair.slice(i + 1);
    try { value = decodeURIComponent(value); } catch (e) { /* Keep it as it is. */ }
    values[pair.slice(0, i).toLowerCase()] = value;
  });
  if (!values.username || !values.password) return null;
  const folder = url.pathname.split('/').filter(p => p).slice(0, -1);
  return { server: url.protocol + '//' + url.host + (folder.length ? '/' + folder.join('/') : ''), username: values.username, password: values.password };
}

function parseServer(input) {
  const trimmed = input.trim();
  if (!trimmed) return null;
  let url;
  try { url = new URL(trimmed.indexOf('://') > 0 ? trimmed : 'https://' + trimmed); } catch (e) { return null; }
  if (!/^https?:$/.test(url.protocol) || !url.hostname || url.username || url.password || url.search || url.hash) return null;
  const parts = url.pathname.split('/').filter(p => p);
  if (parts.length && parts[parts.length - 1].toLowerCase() === 'player_api.php') parts.pop();
  return url.protocol + '//' + url.host + (parts.length ? '/' + parts.join('/') : '');
}

function requestJSON(url, seconds) {
  return new Promise((resolve, reject) => {
    const x = new XMLHttpRequest();
    x.open('GET', url);
    x.timeout = (seconds || 30) * 1000;
    x.setRequestHeader('Accept', 'application/json');
    x.onload = () => {
      if (x.status && (x.status < 200 || x.status >= 300)) { reject(fail(x.status === 401 || x.status === 403 ? 'rejected' : 'provider')); return; }
      let data;
      try { data = JSON.parse(x.responseText); } catch (e) { reject(fail('response')); return; }
      resolve(data);
    };
    x.onerror = x.ontimeout = () => reject(fail('connection'));
    x.send();
  });
}

/// Providers send a list, an object around the list, or an object with numbered entries.
function listOf(data, wrappers) {
  if (Array.isArray(data)) return data;
  if (!data || typeof data !== 'object') return [];
  for (let i = 0; i < wrappers.length; i++) if (Array.isArray(data[wrappers[i]])) return data[wrappers[i]];
  return Object.keys(data).map(k => data[k]).filter(v => v && typeof v === 'object' && !Array.isArray(v));
}
function mapList(data, wrappers, make) {
  const seen = {}, result = [];
  listOf(data, wrappers).forEach(raw => {
    const item = raw && typeof raw === 'object' ? make(raw) : null;
    if (item && !seen[item.id]) { seen[item.id] = 1; result.push(item); }
  });
  return result;
}
/// Only what the lists need is kept, because a TV has little memory and providers send very large lists.
function libraryItem(o, kind, category) {
  const id = firstText(o, kind === 'series' ? ['series_id', 'id'] : ['stream_id', 'movie_id', 'id']);
  if (!id) return null;
  const item = {
    id: id, kind: kind,
    name: firstText(o, ['name', 'title']) || { live: 'Channel ', movies: 'Movie ', series: 'Series ' }[kind] + id,
    art: firstAddress(o, kind === 'live' ? ['stream_icon', 'logo', 'icon'] : ['stream_icon', 'cover', 'movie_image', 'cover_url']),
    category: category || firstText(o, ['category_id']),
    added: Number(o.added || o.last_modified) || 0
  };
  if (kind === 'live') item.number = firstText(o, ['num']);
  if (kind === 'movies') item.ext = cleanExtension(firstText(o, ['container_extension', 'extension']));
  if (kind !== 'live') item.rating = firstText(o, ['rating']);
  if (kind !== 'series') { const direct = firstAddress(o, ['stream_url', 'direct_source', 'url']); if (direct) item.direct = direct; }
  return item;
}
function readItems(data, kind, category) {
  return mapList(data, ['streams', 'channels', 'movies', 'series', 'data'], o => libraryItem(o, kind, category));
}

/// Large lists are read beside the app, so that it keeps moving meanwhile. They come back in small parts.
const ListReader = {
  jobs: {}, count: 0, worker: undefined,
  start() {
    if (ListReader.worker !== undefined) return ListReader.worker;
    ListReader.worker = null;
    try {
      const parts = [text, firstText, webAddress, firstAddress, listOf, mapList, cleanExtension, libraryItem, readItems].map(String);
      parts.push('onmessage = ' + String(function (e) {
        const job = e.data;
        try {
          const items = readItems(JSON.parse(new TextDecoder().decode(job.bytes)), job.kind, job.category);
          for (let i = 0; i < items.length; i += 1500) postMessage({ id: job.id, items: items.slice(i, i + 1500) });
          postMessage({ id: job.id, done: true });
        } catch (x) { postMessage({ id: job.id, failed: true }); }
      }));
      const w = new Worker(URL.createObjectURL(new Blob([parts.join('\n')], { type: 'text/javascript' })));
      w.onmessage = e => {
        const job = ListReader.jobs[e.data.id];
        if (!job) return;
        if (e.data.items) { for (let i = 0; i < e.data.items.length; i++) job.items.push(e.data.items[i]); return; }
        delete ListReader.jobs[e.data.id];
        if (e.data.failed) job.reject(fail('response')); else job.resolve(job.items);
      };
      // Without it the lists are read in the app, which only is less smooth.
      w.onerror = () => {
        ListReader.worker = null;
        Object.keys(ListReader.jobs).forEach(k => { const j = ListReader.jobs[k]; delete ListReader.jobs[k]; j.reject(fail('connection')); });
      };
      ListReader.worker = w;
    } catch (e) { /* Not allowed on this TV. */ }
    return ListReader.worker;
  },
  read(bytes, kind, category) {
    const w = ListReader.start();
    if (!w) {
      return new Promise((resolve, reject) => { try { resolve(readItems(JSON.parse(new TextDecoder().decode(bytes)), kind, category)); } catch (e) { reject(fail('response')); } });
    }
    return new Promise((resolve, reject) => {
      const id = ++ListReader.count;
      ListReader.jobs[id] = { resolve: resolve, reject: reject, items: [] };
      w.postMessage({ id: id, bytes: bytes, kind: kind, category: category }, [bytes]);
    });
  }
};
function requestItems(url, kind, category) {
  return new Promise((resolve, reject) => {
    const x = new XMLHttpRequest();
    x.open('GET', url);
    x.responseType = 'arraybuffer';
    x.timeout = 120000;
    x.onload = () => {
      if (x.status && (x.status < 200 || x.status >= 300)) { reject(fail(x.status === 401 || x.status === 403 ? 'rejected' : 'provider')); return; }
      ListReader.read(x.response, kind, category).then(resolve, reject);
    };
    x.onerror = x.ontimeout = () => reject(fail('connection'));
    x.send();
  });
}
function cleanExtension(value) { return value && /^[a-z0-9]+$/i.test(value) ? value.toLowerCase() : 'mp4'; }
function firstOf(value) { return Array.isArray(value) ? text(value[0]) : text(value); }

function decodeBase64Text(raw) {
  if (!raw) return null;
  const value = raw.trim();
  if (value.length < 4 || value.length % 4 || !/^[A-Za-z0-9+\/]+=*$/.test(value)) return raw;
  try {
    const decoded = decodeURIComponent(escape(atob(value)));
    return decoded && !/[\x00-\x09\x0b-\x1f\x7f]/.test(decoded) ? decoded : raw;
  } catch (e) { return raw; }
}

class Xtream {
  constructor(login) {
    this.login = login;
    this.formats = [];
    this.zoneOffset = null;
    this.expires = null;
    // Only separates the data of several accounts. It does not reveal the login.
    let a = 5381, b = 52711;
    const identity = login.server + '\n' + login.username;
    for (let i = 0; i < identity.length; i++) {
      a = (a * 33 ^ identity.charCodeAt(i)) >>> 0;
      b = (b * 31 + identity.charCodeAt(i)) >>> 0;
    }
    this.scope = a.toString(36) + b.toString(36);
  }

  url(action, extra) {
    const q = ['username=' + encodeURIComponent(this.login.username), 'password=' + encodeURIComponent(this.login.password)];
    if (action) q.push('action=' + action);
    Object.keys(extra || {}).forEach(k => { if (extra[k] !== null && extra[k] !== undefined) q.push(k + '=' + encodeURIComponent(extra[k])); });
    return this.login.server + '/player_api.php?' + q.join('&');
  }
  request(action, extra) { return requestJSON(this.url(action, extra)); }

  authenticate() {
    return this.request(null).then(data => {
      if (!data || typeof data !== 'object') throw fail('response');
      const user = data.user_info || data;
      const auth = user.auth === undefined ? data.auth : user.auth;
      const status = (firstText(user, ['status', 'account_status']) || '').toLowerCase();
      const accepted = auth === true || /^(1|true|yes)$/i.test(String(auth));
      const refused = auth === false || /^(0|false|no)$/i.test(String(auth));
      if (refused) throw fail('rejected');
      if (status === 'expired') throw fail('expired');
      if (['disabled', 'banned', 'blocked', 'inactive'].indexOf(status) >= 0) throw fail('rejected');
      if (!accepted && status !== 'active' && status !== 'trial') throw fail('response');
      const expiry = Number(user.exp_date);
      this.expires = expiry > 0 ? expiry * 1000 : null;
      if (this.expires && this.expires <= Date.now()) throw fail('expired');
      const formats = user.allowed_output_formats;
      this.formats = (Array.isArray(formats) ? formats : typeof formats === 'string' ? formats.split(',') : [])
        .map(f => String(f).trim().toLowerCase()).filter(f => f);
      const server = data.server_info || {};
      const local = this.localTime(server.time_now), now = Number(server.timestamp_now);
      if (local !== null && now > 0) this.zoneOffset = Math.round((local / 1000 - now) / 900) * 900;
      return this;
    });
  }

  categories(kind) {
    const action = { live: 'get_live_categories', movies: 'get_vod_categories', series: 'get_series_categories' }[kind];
    return this.request(action).then(data => mapList(data, ['categories', 'data'], o => {
      const id = firstText(o, ['category_id', 'id']);
      return id && { id: id, name: firstText(o, ['category_name', 'name']) || 'Group ' + id };
    }));
  }

  items(kind, category) {
    const action = { live: 'get_live_streams', movies: 'get_vod_streams', series: 'get_series' }[kind];
    return requestItems(this.url(action, { category_id: category }), kind, category || null);
  }

  movieDetails(movie) {
    return this.request('get_vod_info', { vod_id: movie.id }).then(data => {
      const info = Object.assign({}, data && data.info, data && data.movie_data);
      return Object.assign(this.details(info), { ext: cleanExtension(firstText(info, ['container_extension']) || movie.ext) });
    });
  }
  details(info) {
    let runtime = firstText(info, ['duration_secs', 'duration']);
    if (/^\d+$/.test(runtime || '')) {
      const m = Math.floor(Number(runtime) / 60);
      runtime = m >= 60 ? Math.floor(m / 60) + 'h ' + m % 60 + 'm' : m ? m + 'm' : null;
    }
    return {
      plot: firstText(info, ['plot', 'description', 'overview']), genre: firstText(info, ['genre']), runtime: runtime,
      cast: firstText(info, ['cast']), director: firstText(info, ['director']),
      date: firstText(info, ['releasedate', 'releaseDate', 'release_date', 'year']), rating: firstText(info, ['rating']),
      art: firstAddress(info, ['cover', 'movie_image', 'cover_big']), backdrop: webAddress(firstOf(info.backdrop_path))
    };
  }

  seriesDetails(series) {
    return this.request('get_series_info', { series_id: series.id }).then(data => {
      if (!data || typeof data !== 'object') throw fail('response');
      const info = data.info || data, source = data.episodes || info.episodes || {};
      const seasons = {};
      const put = (number, raw) => { if (raw && typeof raw === 'object') (seasons[number] = seasons[number] || []).push(raw); };
      if (Array.isArray(source) && !source.some(Array.isArray)) source.forEach(e => put(firstText(e, ['season', 'season_number']) || '1', e));
      else Object.keys(source).forEach(n => {
        const v = source[n];
        (Array.isArray(v) ? v : Object.keys(v || {}).map(k => v[k])).forEach(e => put(firstText(e || {}, ['season', 'season_number']) || n, e));
      });
      const names = {};
      (Array.isArray(data.seasons) ? data.seasons : []).forEach(s => { const n = firstText(s, ['season_number', 'season']); if (n) names[n] = firstText(s, ['name']); });
      const result = this.details(info);
      result.seasons = Object.keys(seasons).sort((a, b) => Number(a) - Number(b)).map(n => ({
        number: n, name: names[n] || 'Season ' + n,
        episodes: seasons[n].map(raw => {
          const id = firstText(raw, ['id', 'stream_id']), more = raw.info && !Array.isArray(raw.info) ? raw.info : {};
          return id && {
            id: id, kind: 'series', season: n, number: firstText(raw, ['episode_num', 'episode']),
            title: firstText(raw, ['title', 'episode_name', 'name']) || 'Episode ' + (firstText(raw, ['episode_num']) || ''),
            ext: cleanExtension(firstText(raw, ['container_extension', 'extension'])), direct: firstAddress(raw, ['stream_url', 'direct_source']),
            plot: firstText(raw, ['plot']) || firstText(more, ['plot']), duration: firstText(raw, ['duration']) || firstText(more, ['duration']),
            art: firstAddress(raw, ['movie_image', 'cover']) || firstAddress(more, ['movie_image', 'cover'])
          };
        }).filter(e => e).sort((a, b) => (Number(a.number) || 0) - (Number(b.number) || 0))
      }));
      return result;
    });
  }

  localTime(value) {
    const m = /^(\d{4})-(\d\d)-(\d\d)[ T](\d\d):(\d\d)(?::(\d\d))?/.exec(value || '');
    return m ? Date.UTC(m[1], m[2] - 1, m[3], m[4], m[5], m[6] || 0) : null;
  }
  time(o, stampKeys, textKeys) {
    const stamp = Number(firstText(o, stampKeys));
    if (stamp > 0) return stamp > 1e10 ? stamp : stamp * 1000;
    const local = this.localTime(firstText(o, textKeys));
    if (local === null) return null;
    return this.zoneOffset === null ? local + new Date(local).getTimezoneOffset() * 60000 : local - this.zoneOffset * 1000;
  }
  programmes(channel) {
    return this.request('get_short_epg', { stream_id: channel.id, limit: 12 }).then(data =>
      listOf(data, ['epg_listings', 'programmes', 'data']).map(o => ({
        title: (decodeBase64Text(firstText(o, ['title', 'name'])) || '').trim(),
        summary: decodeBase64Text(firstText(o, ['description', 'plot', 'text'])),
        start: this.time(o, ['start_timestamp'], ['start', 'start_date']),
        end: this.time(o, ['stop_timestamp', 'end_timestamp'], ['end', 'stop', 'end_date'])
      })).filter(p => p.title && p.start && p.end > p.start).sort((a, b) => a.start - b.start));
  }

  address(folder, id, ext) {
    const l = this.login;
    return l.server + '/' + [folder, l.username, l.password, id + '.' + ext].map(encodeURIComponent).join('/');
  }
  liveAddresses(channel) {
    const any = !this.formats.length, has = f => any || this.formats.indexOf(f) >= 0;
    const direct = channel.direct || null, directIsHLS = direct && /\.m3u8(\?|$)/i.test(direct);
    return {
      hls: directIsHLS ? direct : has('m3u8') || has('hls') ? this.address('live', channel.id, 'm3u8') : null,
      ts: direct && !directIsHLS ? direct : has('ts') || has('mpegts') ? this.address('live', channel.id, 'ts') : null
    };
  }
  fileAddress(item) { return item.direct || this.address(item.kind === 'series' ? 'series' : 'movie', item.id, item.ext); }
}
