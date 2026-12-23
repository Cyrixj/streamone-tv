'use strict';
// A pretend Xtream provider with generated pictures. Usage: node provider.js <port> <folder with media>
const http = require('http'), fs = require('fs'), path = require('path');
const media = process.argv[3], state = { open: 0, most: 0, streams: [], refuse: false, cut: false, down: false };
const b64 = s => Buffer.from(s).toString('base64');
const cats = { live: ['CH| GOLD RAW', 'UK| ENTERTAINMENT HD', 'DE: Sport', 'Kids', 'News'], vod: ['Action', 'Drama', 'Comedy'], series: ['New Series', 'Classics'] };
const names = ['Nord One', 'Lake TV', 'Studio 4', 'Orbit Sport', 'Pulse Music', 'Atlas Doku', 'Metro News', 'Comet Kids', 'Velvet Film', 'Harbor'];
const host = r => 'http://' + r.headers.host;
const live = r => Array.from({ length: 12000 }, (_, i) => i % 40 === 0
  ? { num: i + 1, stream_id: i + 1, name: '###### ' + ['SWISS', 'SPORT', 'WORLD'][i / 40 % 3] + ' ######', category_id: String(i % 5 + 1) }
  : { num: i + 1, stream_id: i + 1, name: (i % 3 ? 'CH: ' : '') + names[i % 10] + ' ' + (i + 1) + (i % 4 ? '' : ' GOLD RAW'), stream_icon: i % 3 ? host(r) + '/logo/' + i % 10 + '.svg' : '', category_id: String(i % 5 + 1), added: String(1.7e9 + i) });
const vod = r => Array.from({ length: 30000 }, (_, i) => ({ num: i, stream_id: 50000 + i, name: 'Sample Film ' + (i + 1), stream_icon: host(r) + '/poster/' + i % 8 + '.svg', category_id: String(i % 3 + 1), container_extension: 'mp4', added: String(1.7e9 + i), rating: '7.4' }));
const series = r => Array.from({ length: 800 }, (_, i) => ({ series_id: 900 + i, name: 'Sample Series ' + (i + 1), cover: host(r) + '/poster/' + i % 8 + '.svg', category_id: String(i % 2 + 1), last_modified: String(1.7e9 + i) }));
const svg = (w, hh, body) => `<svg xmlns="http://www.w3.org/2000/svg" width="${w}" height="${hh}" viewBox="0 0 ${w} ${hh}">${body}</svg>`;
http.createServer((q, r) => {
  const u = new URL(q.url, 'http://x'), p = u.pathname, a = u.searchParams.get('action');
  const json = d => { r.setHeader('content-type', 'application/json'); r.end(JSON.stringify(d)); };
  if (p === '/state') { ['refuse', 'cut', 'down'].forEach(k => { if (u.searchParams.has(k)) state[k] = u.searchParams.get(k) === '1'; }); return json(state); }
  // The provider is gone, or only its streams are.
  if (state.down || state.cut && /^\/(seg|live)\//.test(p)) return q.socket.destroy();
  if (p === '/player_api.php') {
    if (u.searchParams.get('username') !== 'demo' || u.searchParams.get('password') !== 'p@ss word') return json({ user_info: { auth: 0 } });
    const c = u.searchParams.get('category_id'), only = l => json(c ? l.filter(x => x.category_id === c) : l);
    const now = Math.floor(Date.now() / 1000);
    switch (a) {
      case null: return json({ user_info: { auth: 1, status: 'Active', exp_date: String(now + 9e6), allowed_output_formats: ['m3u8', 'ts'] }, server_info: { timezone: 'Europe/Berlin', timestamp_now: now, time_now: '2026-01-01 00:00:00' } });
      case 'get_live_categories': return json(cats.live.map((n, i) => ({ category_id: String(i + 1), category_name: n })));
      case 'get_vod_categories': return json(cats.vod.map((n, i) => ({ category_id: String(i + 1), category_name: n })));
      case 'get_series_categories': return json(cats.series.map((n, i) => ({ category_id: String(i + 1), category_name: n })));
      case 'get_live_streams': return only(live(q));
      case 'get_vod_streams': return only(vod(q));
      case 'get_series': return only(series(q));
      case 'get_vod_info': return json({ info: { plot: 'A quiet harbour town wakes up to a signal nobody can explain, and two sisters set out to follow it across the water.', genre: 'Drama, Mystery', releasedate: '2026-03-12', rating: '7.4', duration_secs: 6900, cast: 'A. Example, B. Sample', director: 'C. Fixture' }, movie_data: { stream_id: 1, name: 'x', container_extension: 'mp4' } });
      case 'get_series_info': return json({ info: { plot: 'A small observatory keeps finding things it was not looking for.', genre: 'Science fiction', rating: '8.1' }, seasons: [{ season_number: 1, name: 'Season 1' }], episodes: { 1: [1, 2, 3].map(n => ({ id: String(7000 + n), episode_num: n, title: 'Chapter ' + n, container_extension: 'mp4', season: 1, info: { duration: '00:45:00', plot: 'What happens in chapter ' + n + '.' } })), 2: [1, 2].map(n => ({ id: String(7100 + n), episode_num: n, title: 'Return ' + n, container_extension: 'mp4', season: 2, info: [] })) } });
      case 'get_short_epg': return Number(u.searchParams.get('stream_id')) % 7 === 0 ? json({ epg_listings: [] }) : json({ epg_listings: ['Morning Report', 'The Long Way Home', 'Open Studio', 'Late Edition', 'Night Trains'].map((t, i) => ({ id: i, title: b64(t), description: b64('A closer look at the stories of the day – with guests.'), start_timestamp: String(now - 1500 + i * 3600), stop_timestamp: String(now + 2100 + i * 3600) })) });
    }
    return json([]);
  }
  let m;
  if ((m = /^\/logo\/(\d)/.exec(p))) { r.setHeader('content-type', 'image/svg+xml'); const c = ['#e2574c', '#fff', '#3fb37f', '#f5c33b', '#ff7ab8', '#7fb4ff', '#fff', '#ffa24d', '#b48cff', '#4dd0e1'][m[1]]; return r.end(svg(240, 120, `<circle cx="50" cy="60" r="34" fill="${c}"/><rect x="100" y="38" width="120" height="44" rx="12" fill="${c}"/>`)); }
  if ((m = /^\/poster\/(\d)/.exec(p))) { r.setHeader('content-type', 'image/svg+xml'); const k = m[1] * 45; return r.end(svg(400, 600, `<defs><linearGradient id="g" x2="0" y2="1"><stop stop-color="hsl(${k},45%,55%)"/><stop offset="1" stop-color="hsl(${k + 50},50%,18%)"/></linearGradient></defs><rect width="400" height="600" fill="url(#g)"/><circle cx="${120 + m[1] * 22}" cy="220" r="90" fill="hsl(${k + 30},70%,75%)" opacity=".7"/><path d="M0 460L130 330 240 440 320 360 400 450V600H0z" fill="hsl(${k + 60},40%,12%)"/>`)); }
  const file = (name, type) => {
    const f = path.join(media, name);
    if (!fs.existsSync(f)) { r.statusCode = 404; return r.end(); }
    const size = fs.statSync(f).size, range = /bytes=(\d+)-(\d*)/.exec(q.headers.range || '');
    r.setHeader('content-type', type);
    r.setHeader('accept-ranges', 'bytes');
    const from = range ? +range[1] : 0, to = range && range[2] ? +range[2] : size - 1;
    if (range) { r.statusCode = 206; r.setHeader('content-range', `bytes ${from}-${to}/${size}`); }
    r.setHeader('content-length', to - from + 1);
    fs.createReadStream(f, { start: from, end: to }).pipe(r);
  };
  if (/^\/(live|movie|series)\//.test(p)) {
    const [, kind, user, pass, name] = p.split('/').map(decodeURIComponent);
    if (user !== 'demo' || pass !== 'p@ss word' || state.refuse) { r.statusCode = 403; return r.end(); }
    state.streams.push(kind + ' ' + name);
    if (kind !== 'live') { state.open++; state.most = Math.max(state.most, state.open); r.once('close', () => state.open--); return file('film.mp4', 'video/mp4'); }
    if (name.endsWith('.ts')) { r.statusCode = 404; return r.end(); }
    r.setHeader('content-type', 'application/vnd.apple.mpegurl');
    const n = Math.floor(Date.now() / 2000), list = [0, 1, 2, 3].map(i => `${(n + i) % 30 === 0 ? '#EXT-X-DISCONTINUITY\n' : ''}#EXTINF:2.0,\n/seg/${(n + i) % 30}.ts`);
    return r.end(`#EXTM3U\n#EXT-X-VERSION:3\n#EXT-X-TARGETDURATION:2\n#EXT-X-MEDIA-SEQUENCE:${n}\n#EXT-X-DISCONTINUITY-SEQUENCE:${Math.ceil(n / 30)}\n${list.join('\n')}\n`);
  }
  if ((m = /^\/seg\/(\d+)\.ts/.exec(p))) return file('seg' + m[1] + '.ts', 'video/mp2t');
  r.statusCode = 404; r.end();
}).listen(Number(process.argv[2]));
