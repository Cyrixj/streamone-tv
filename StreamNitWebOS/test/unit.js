'use strict';
// Checks how unusual answers of providers are read. Usage: node unit.js
const fs = require('fs'), path = require('path'), vm = require('vm'), assert = require('assert');
const box = { URL, setTimeout, clearTimeout, console, atob, escape, localStorage: { getItem: () => null, setItem() { throw new Error('full'); }, removeItem() {} }, document: { getElementById: () => null } };
vm.createContext(box);
['util', 'store', 'api', 'library'].forEach(f => vm.runInContext(fs.readFileSync(path.join(__dirname, '../app/js', f + '.js'), 'utf8'), box));
const run = code => vm.runInContext(code, box);
const plain = v => JSON.parse(JSON.stringify(v));
const login = { server: 'http://p.example:8080', username: 'a b', password: 'x/y#1' };
const api = answer => { box.answer = answer; box.login = login; return run('{ const x = new Xtream(login); x.request = () => Promise.resolve(answer); x; }'); };
const b64 = s => Buffer.from(s).toString('base64');
let count = 0;
const test = async (name, f) => { try { await f(); count++; console.log('ok   ' + name); } catch (e) { console.log('FAIL ' + name + '\n     ' + e.message); process.exitCode = 1; } };
(async () => {
  await test('server addresses', () => {
    const s = v => { box.v = v; return run('parseServer(v)'); };
    assert.strictEqual(s(' http://p.example:8080/ '), 'http://p.example:8080');
    assert.strictEqual(s('http://p.example/tv/player_api.php'), 'http://p.example/tv');
    assert.strictEqual(s('p.example'), 'https://p.example');
    ['', 'ftp://p.example', 'http://u:p@p.example', 'http://p.example/?a=1', 'no address'].forEach(v => assert.strictEqual(s(v), null, v));
  });
  await test('M3U links', () => {
    const s = v => { box.v = v; return plain(run('parseProviderLink(v)')); };
    assert.deepStrictEqual(s('Your link: http://p.example:80/get.php?username=ab&password=c%2Fd&type=m3u_plus&output=ts'), { server: 'http://p.example', username: 'ab', password: 'c/d' });
    assert.strictEqual(s('http://p.example/list.m3u'), null);
    assert.strictEqual(s('hello'), null);
  });
  await test('stream addresses hide nothing and break nothing', () => {
    const x = api(null);
    assert.strictEqual(x.liveAddresses({ id: '7' }).hls, 'http://p.example:8080/live/a%20b/x%2Fy%231/7.m3u8');
    x.formats = ['ts'];
    assert.strictEqual(x.liveAddresses({ id: '7' }).hls, null);
    assert.ok(x.liveAddresses({ id: '7' }).ts);
    assert.strictEqual(x.fileAddress({ kind: 'series', id: '9', ext: 'mkv' }).split('/').slice(3, 4)[0], 'series');
  });
  await test('login answers', async () => {
    const refused = async (a, code) => { let e; try { await api(a).authenticate(); } catch (x) { e = x; } assert.ok(e, 'accepted ' + JSON.stringify(a)); assert.strictEqual(e.code, code); };
    await api({ user_info: { auth: 1 } }).authenticate();
    await api({ user_info: { auth: '1', status: 'Active', exp_date: null } }).authenticate();
    await api({ user_info: { status: 'Trial', exp_date: '0' } }).authenticate();
    await refused({ user_info: { auth: 0 } }, 'rejected');
    await refused({ user_info: { auth: 1, status: 'Banned' } }, 'rejected');
    await refused({ user_info: { auth: 1, status: 'Expired' } }, 'expired');
    await refused({ user_info: { auth: 1, exp_date: '1000' } }, 'expired');
    await refused([], 'response'); await refused(null, 'response'); await refused('no', 'response');
  });
  await test('lists as an array, an object or with gaps', async () => {
    const good = { stream_id: 5, name: ' One ', category_id: 3, stream_icon: 'not an address', num: 12 };
    for (const a of [[good, null, 'x', {}, good], { data: [good] }, { 1: good, 2: null }]) {
      box.a = a; const r = plain(run('readItems(a, "live", null)'));
      assert.strictEqual(r.length, 1);
      assert.deepStrictEqual([r[0].id, r[0].name, r[0].category, r[0].art, r[0].number], ['5', 'One', '3', null, '12']);
    }
    for (const a of [null, [], {}, false, 'text']) { box.a = a; assert.strictEqual(run('readItems(a, "movies", null)').length, 0); }
    assert.strictEqual(run('readItems([{ stream_id: 1, container_extension: "../x" }], "movies", null)')[0].ext, 'mp4');
  });
  await test('series with episodes in every known form', async () => {
    const e = n => ({ id: n, episode_num: n, title: 'E' + n, info: [] });
    for (const episodes of [{ 1: [e(2), e(1)] }, [[e(2), e(1)]], { 1: { a: e(2), b: e(1) } }, [Object.assign({ season: 1 }, e(2)), Object.assign({ season: 1 }, e(1))]]) {
      const r = plain(await api({ info: {}, episodes }).seriesDetails({ id: '1' }));
      assert.deepStrictEqual(r.seasons.map(s => s.episodes.map(x => x.id)), [['1', '2']], JSON.stringify(episodes));
    }
    assert.strictEqual((await api({ info: [], episodes: [] }).seriesDetails({ id: '1' })).seasons.length, 0);
    const s = plain(await api({ info: {}, seasons: null, episodes: { 10: [e(1)], 2: [e(3)] } }).seriesDetails({ id: '1' }));
    assert.deepStrictEqual(s.seasons.map(x => x.number), ['2', '10']);
  });
  await test('film details that are empty', async () => {
    for (const a of [{ info: [], movie_data: [] }, { info: null }, {}, null]) await api(a).movieDetails({ id: '1', ext: 'mkv' }).then(d => assert.strictEqual(d.ext, 'mkv'));
  });
  await test('the guide reads text, time stamps and local times', async () => {
    const x = api({ epg_listings: [{ title: b64('Zürich – Ärzte'), start: '2026-07-01 20:00:00', end: '2026-07-01 21:00:00' }, { title: 'News', start_timestamp: '1782900000', stop_timestamp: '1782903600' }, { title: '', start: 'x' }] });
    x.zoneOffset = 7200;
    const r = plain(await x.programmes({ id: '1' }));
    assert.strictEqual(r.length, 2);
    const film = r.find(p => p.title === 'Zürich – Ärzte');
    assert.strictEqual(new Date(film.start).toISOString(), '2026-07-01T18:00:00.000Z');
    assert.ok(r.some(p => p.title === 'News'));
  });
  await test('names, tags and headings', () => {
    assert.deepStrictEqual(plain(run('Names.split("CH: RTK 1 GOLD RAW")')), { name: 'RTK 1', tag: 'GOLD RAW' });
    assert.strictEqual(run('Names.split("HD").name'), 'HD');
    assert.ok(run('Names.isSeparator("###### SPORT ######")'));
  });
  await test('a full storage does not stop the app', () => { assert.strictEqual(run('Store.set("x", 1)'), false); run('new AccountData("s").toggleFavorite("live", "1")'); });
  console.log(count + ' passed');
})();
