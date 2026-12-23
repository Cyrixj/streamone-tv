'use strict';
// Drives the app with remote control keys against provider.js. Usage: node run.js <port> <folder for screenshots>
// ELECTRON=<path> uses an old Electron, whose browser is as old as the one of an LG TV.
const path = require('path'), assert = require('assert');
const port = process.argv[2], out = process.argv[3], base = 'http://127.0.0.1:' + port;
const K = { left: 37, up: 38, right: 39, down: 40, ok: 13, back: 461, chup: 33, chdown: 34, yellow: 405, pause: 19, play: 415, ff: 417 };
const wait = ms => new Promise(r => setTimeout(r, ms));
(async () => {
  const errors = [], electron = process.env.ELECTRON;
  let page, close;
  if (electron) {
    page = await require('./engine').open(electron);
    close = page.close;
    console.log('Chrome ' + await page.version());
  } else {
    const browser = await require('puppeteer-core').launch({ executablePath: process.env.CHROME || '/usr/bin/google-chrome', args: ['--no-sandbox', '--disable-web-security', '--allow-file-access-from-files', '--autoplay-policy=no-user-gesture-required', '--mute-audio'] });
    page = await browser.newPage();
    close = () => browser.close();
    page.setDefaultTimeout(20000);
    await page.setViewport({ width: 1920, height: 1080 });
    await page.goto('file://' + path.resolve(__dirname, '../app/index.html'));
  }
  page.on('pageerror', e => errors.push(e.stack || String(e)));
  const send = (type, code) => page.evaluate((t, c) => { const e = new Event(t, { bubbles: true, cancelable: true }); e.keyCode = c; e.repeat = false; (document.activeElement || document.body).dispatchEvent(e); }, type, code);
  const key = async (name, times) => { for (let i = 0; i < (times || 1); i++) { const c = K[name] || name; await send('keydown', c); await send('keyup', c); await wait(40); } };
  const focus = () => page.evaluate(() => Focus.el && Focus.el.textContent.trim());
  const until = (f, ...a) => page.waitForFunction(f, {}, ...a);
  const shot = n => page.screenshot({ path: path.join(out, n + '.png') });
  const state = q => fetch(base + '/state' + (q || '')).then(r => r.json());
  let passed = 0;
  const test = async (name, f) => { try { await f(); passed++; console.log('ok   ' + name); } catch (e) { console.log('FAIL ' + name + '\n     ' + (e.message || e).split('\n').slice(0, 4).join('\n     ') + '\n     focus: ' + await focus()); await shot('FAIL-' + name.replace(/\W+/g, '-')); process.exitCode = 1; } };
  const has = c => until(k => Focus.el && Focus.el.classList.contains(k), c);
  const nav = async name => { await page.evaluate(() => { while (Player.active) Player.close(); while (Focus.layers.length) Focus.layers[Focus.layers.length - 1].onBack(); App.toRail(); if (App.section === 'settings') App.show('home'); }); await page.evaluate(n => Focus.set([].find.call(App.nav.children, b => b._section === n)), name); await key('ok'); };

  await test('a wrong login is refused', async () => {
    // Where the desktop's own pointer rests must not matter.
    await wait(500); await page.mouse.move(5, 5); await page.evaluate(() => Focus.set(document.querySelector('.field')));
    await key('ok'); await page.keyboard.type(base); await key('ok');
    assert.match(await focus(), /Username/);
    await key('ok'); await page.keyboard.type('demo'); await key('ok');
    await key('ok'); await page.keyboard.type('wrong'); await key('ok');
    await shot('login');
    await key('down'); assert.match(await focus(), /Connect/); await key('ok');
    await until(() => /did not accept/.test(document.querySelector('.error').textContent));
  });
  await test('an M3U link logs in', async () => {
    await key('up', 4); assert.match(await focus(), /Server/);
    await key('ok'); await page.evaluate(v => { document.activeElement.value = v; }, base + '/get.php?username=demo&password=p%40ss%20word&type=m3u_plus'); await key('ok');
    await key('down', 6); await key('ok');
    await until(() => App.section === 'home');
    await until(() => document.querySelectorAll('.poster img').length > 4);
    await has('poster'); assert.ok(await page.evaluate(() => ListReader.worker !== null));
  });
  await test('Live TV lists groups and channels', async () => {
    await nav('live'); await has('channel'); await key('left'); assert.match(await focus(), /All Live/);
    await key('down', 2); assert.match(await focus(), /GOLD/); await key('ok');
    await until(() => /GOLD/.test(document.querySelector('.ctitle').textContent)); await has('channel');
    await key('down', 2); await until(() => document.querySelector('.hero .next')); await wait(500);
    await shot('live');
    assert.ok(await page.evaluate(() => document.querySelectorAll('.channel').length) < 24);
  });
  await test('holding OK adds a favorite', async () => {
    await send('keydown', 13); await wait(800); await send('keyup', 13);
    assert.strictEqual(await page.evaluate(() => App.data.favorites.live.length), 1);
    assert.ok(!await page.evaluate(() => Player.active));
  });
  let channel;
  await test('a channel plays with its bar', async () => {
    channel = await page.evaluate(() => Focus.el.querySelector('strong').textContent);
    await key('ok'); await until(() => Engine.state === 'playing');
    await wait(500); await shot('player-banner');
    assert.ok(await page.evaluate(() => Engine.video.videoWidth) === 1920);
    assert.match(await page.evaluate(() => document.querySelector('.pill').textContent), /1080p/);
  });
  await test('up and down change the channel once', async () => {
    const before = (await state()).streams.length;
    await key('down', 4); await until(() => Engine.state === 'playing'); await wait(300);
    const opened = new Set((await state()).streams.slice(before).map(s => s.replace(/\.\w+$/, '')));
    assert.ok(opened.size <= 2, 'opened ' + [...opened]);
    assert.strictEqual(await page.evaluate(() => document.querySelectorAll('video').length), 1);
  });
  await test('the controls, channel list and guide open', async () => {
    await key('ok'); await wait(300); assert.match(await focus(), /Channels/); await shot('player-controls');
    await key('back'); await key('left'); await wait(400); await shot('player-channels');
    await key('down'); await key('ok'); await until(() => Engine.state === 'playing');
    await wait(4500); await key('right'); await wait(200); await shot('player-guide'); await key('back');
  });
  await test('a number opens that channel', async () => {
    await key(49); await key(50); await wait(200); await until(() => Player.item().number === '12'); await until(() => Engine.state === 'playing');
  });
  await test('Back returns to the list with the focus on the channel', async () => {
    await key('back', 1); if (await page.evaluate(() => Player.active)) await key('back');
    assert.ok(!await page.evaluate(() => Player.active));
    await page.evaluate(() => { window.list0 = () => Focus.el._list; });
    assert.ok(await page.evaluate(() => Focus.valid()));
    // It goes on behind the list, and OK brings the same stream to the front.
    assert.ok(await page.evaluate(() => Player.behind && document.querySelectorAll('video').length === 1)); await shot('live-behind');
    const before = (await state()).streams.length; await page.evaluate(() => { window.kept = Engine.video; });
    if (await page.evaluate(() => list0().items[list0().index].id === Player.kept)) { await key('ok'); assert.ok(await page.evaluate(() => Player.active && Engine.video === window.kept)); await page.evaluate(() => Player.close()); }
    await key('chdown'); assert.ok(await page.evaluate(() => Focus.el.classList.contains('channel')));
  });
  await test('the web player takes over when the TV refuses a stream', async () => {
    await page.evaluate(() => { Player.leave(); App.data.forgetPlayers(); const make = App.api.liveAddresses; App.api.liveAddresses = function (c) { const a = make.call(this, c); return { hls: a.hls, ts: a.ts }; };
      Engine.attemptPlain = Engine.attempt; Engine.attempt = function () { const s = Engine.sources[Engine.at]; if (s && !s.web) s.url = s.url.replace('/live/', '/none/'); Engine.attemptPlain(); }; });
    await key('ok'); await until(() => Engine.state === 'playing'); assert.strictEqual(await page.evaluate(() => Engine.player), 'Web player');
    await page.evaluate(() => { Engine.attempt = Engine.attemptPlain; Player.close(); });
  });
  await test('a stream that is refused shows a message and can be retried', async () => {
    await page.evaluate(() => Player.leave()); await state('?refuse=1'); await key('ok'); await until(() => Engine.state === 'failed'); await wait(100); await shot('player-failed');
    assert.match(await focus(), /Try again/);
    await state('?refuse=0'); await key('ok'); await until(() => Engine.state === 'playing'); await page.evaluate(() => Player.close());
  });
  await test('films play, skip and continue', async () => {
    await nav('movies'); assert.strictEqual(await page.evaluate(() => document.querySelectorAll('video').length), 0); await until(() => document.querySelectorAll('.grid .poster').length > 5); await has('poster');
    await key('right'); await key('right'); await key('down'); await wait(500); await shot('movies');
    assert.ok(await page.evaluate(() => { const r = [].map.call(document.querySelectorAll('.grid .poster'), p => p.getBoundingClientRect()); return r[1].top === r[0].top && r[1].left > r[0].right; }));
    await key('ok'); await until(() => document.querySelector('.plot') && document.querySelector('.plot').textContent); await wait(300); await shot('movie-details');
    await key('ok'); await until(() => Engine.state === 'playing');
    await wait(4300); await key('right', 3); await until(() => Engine.position() > 28); await wait(200); await shot('player-film');
    await key('pause'); assert.strictEqual(await page.evaluate(() => Engine.state), 'paused'); await key('play');
    await page.evaluate(() => Player.close());
    assert.match(await focus(), /Continue from/);
    await key('ok'); await until(() => Engine.state === 'playing'); assert.ok(await page.evaluate(() => Engine.position()) > 25);
    await page.evaluate(() => Player.close()); await key('back');
    assert.ok(await page.evaluate(() => Focus.el.classList.contains('poster')));
  });
  await test('episodes play and the next one follows', async () => {
    await nav('series'); await until(() => document.querySelectorAll('.grid .poster').length > 5); await has('poster');
    await key('right'); await key('ok'); await until(() => document.querySelectorAll('.episode').length === 3); await wait(300);
    assert.match(await focus(), /Play S1 E1/); await key('down', 2); await shot('series-details');
    await page.evaluate(() => Focus.set(document.querySelectorAll('.episode')[0])); await key('ok'); await until(() => Engine.state === 'playing');
    await page.evaluate(() => Engine.seek(58)); await until(() => Player.index === 1 && Engine.state === 'playing');
    await page.evaluate(() => Player.close()); await wait(100); assert.ok(await page.evaluate(() => document.querySelector('.episode .icon')));
  });
  await test('search finds channels, films and series', async () => {
    await nav('search'); await has('field'); await key('ok'); await page.keyboard.type('12'); await key('ok');
    await until(() => document.querySelectorAll('.results .shelf').length === 3); await wait(500); await shot('search');
    await key('down'); assert.ok(await page.evaluate(() => Focus.el.classList.contains('hchannel')));
  });
  await test('the guide shows the programme', async () => {
    await nav('guide'); await has('grow'); await until(() => document.querySelector('.gblock.on') && document.querySelector('.hero h1')); await wait(400); const first = await page.evaluate(() => document.querySelector('.hero h1').textContent); await key('right'); await key('down', 2); await wait(600); await shot('guide');
    assert.notStrictEqual(await page.evaluate(() => document.querySelector('.hero h1').textContent), first); assert.strictEqual(await page.evaluate(() => document.querySelectorAll('.gblock.on').length), 1);
    await key('right', 3); await wait(300); assert.ok(await page.evaluate(() => { const a = document.querySelector('.gblock.on').getBoundingClientRect(); return a.left >= 540 && a.left < 1800; })); for (let i = 0; i < 12 && !await page.evaluate(() => document.querySelector('.open')); i++) await key('left'); assert.match(await focus(), /All Channels/);
  });
  await test('groups can be hidden and themes changed', async () => {
    await nav('settings'); await has('tab'); await shot('settings'); await key('right'); await key('ok');
    assert.strictEqual(await page.evaluate(() => document.body.className), 'warmdusk');
    await page.evaluate(() => manage('live')); await until(() => document.querySelector('.toggles .cat')); await key('ok'); await wait(200); await shot('groups'); await key('back');
    await nav('live'); await has('channel'); await key('left'); await until(() => document.querySelectorAll('.cat').length > 5); await wait(300);
    assert.ok(!/GOLD/.test(await page.evaluate(() => document.querySelector('.cats').textContent)));
    await shot('live-warm');
  });
  await test('home shows what was watched, also after a restart', async () => {
    await page.reload(); await until(() => App.section === 'home'); await until(() => document.querySelectorAll('.shelf').length >= 4); await has('hchannel'); await wait(900); await shot('home');
    assert.ok(await page.evaluate(() => Focus.el.classList.contains('hchannel')));
    await key('down', 2); await wait(400); await shot('home-lower');
    await page.evaluate(() => { Prefs.set('theme', 'deepocean'); App.theme(); }); await wait(200); await shot('home-ocean');
  });
  await test('the pointer selects and opens', async () => {
    await nav('live'); await until(() => document.querySelectorAll('.channel').length > 4); await wait(300);
    const box = await page.evaluate(() => { const r = document.querySelectorAll('.channel')[3].getBoundingClientRect(); return [r.left + 300, r.top + 40]; });
    await page.mouse.move(box[0], box[1]); await wait(100); assert.ok(await page.evaluate(() => Focus.el.classList.contains('channel')));
    await page.mouse.click(box[0], box[1]); await until(() => Player.active); await page.evaluate(() => Player.close());
    await page.mouse.move(60, 600); await until(() => document.body.classList.contains('menu'));
  });
  await test('Back leads to the menu, home and the question to close', async () => {
    await nav('live'); await has('channel'); await key('back'); assert.ok(await page.evaluate(() => App.nav.contains(Focus.el))); await key('back'); await until(() => App.section === 'home'); await wait(200);
    for (let i = 0; i < 3 && !await page.evaluate(() => Focus.layers.length); i++) await key('back'); assert.match(await focus(), /Cancel/); await key('back');
  });
  await test('a stream that breaks off comes back by itself', async () => {
    await nav('live'); await until(() => document.querySelectorAll('.channel').length > 4); await has('channel'); await key('ok');
    await until(() => Engine.state === 'playing');
    await state('?cut=1'); await until(() => Engine.state === 'buffering' || Engine.state === 'reconnecting'); await shot('player-reconnecting'); await wait(3000);
    await state('?cut=0'); await until(() => Engine.state === 'playing');
    assert.strictEqual(await page.evaluate(() => document.querySelectorAll('video').length), 1);
  });
  await test('the stream closes in the background and opens again', async () => {
    const hide = v => page.evaluate(h => { App.hidden = () => h; document.dispatchEvent(new Event('visibilitychange')); }, v);
    await hide(true); assert.strictEqual(await page.evaluate(() => document.querySelectorAll('video').length), 0);
    const before = (await state()).streams.length; await wait(3000); assert.strictEqual((await state()).streams.length, before);
    await hide(false); await until(() => Engine.state === 'playing');
  });
  await test('25 channel changes leave one stream', async () => {
    for (let i = 0; i < 25; i++) { await key(i % 5 ? 'chup' : 'down'); await wait(i % 4 ? 60 : 700); }
    await until(() => Engine.state === 'playing');
    assert.strictEqual(await page.evaluate(() => document.querySelectorAll('video').length), 1);
    await page.evaluate(() => { Player.close(); Player.leave(); }); await wait(2500);
    const before = (await state()).streams.length; await wait(2500); assert.strictEqual((await state()).streams.length, before);
  });
  await test('film connections are closed', async () => { await wait(500); assert.strictEqual((await state()).open, 0); });
  await test('a held key scrolls evenly and stops at the selected row', async () => {
    await nav('live'); await has('channel');
    await page.evaluate(() => {
      window.held = null;
      const send = (type, repeat) => { const e = new Event(type, { bubbles: true, cancelable: true }); e.keyCode = 40; Object.defineProperty(e, 'repeat', { value: repeat }); document.body.dispatchEvent(e); };
      const list = Focus.el._list, places = [], y = el => Number(/matrix\((.*)\)/.exec(getComputedStyle(el).transform)[1].split(',')[5]);
      let n = 0;
      send('keydown', false);
      const timer = setInterval(() => {
        send('keydown', true);
        if (n > 14 && list.cruising) places.push([performance.now(), -y(list.inner), y(list.glide) + y(list.inner)]);
        if (++n < 40) return;
        clearInterval(timer);
        send('keyup', false);
        setTimeout(() => { window.held = { places: places, glide: y(list.glide) + y(list.inner), box: Focus.el.getBoundingClientRect().top - list.el.getBoundingClientRect().top, moved: list.index, held: Focus.held }; }, 500);
      }, 70);
    });
    await until(() => window.held); const r = await page.evaluate(() => window.held);
    const speeds = r.places.slice(1).map((p, i) => (p[1] - r.places[i][1]) / (p[0] - r.places[i][0])), mean = speeds.reduce((a, b) => a + b, 0) / speeds.length;
    assert.ok(speeds.length > 10, 'only ' + speeds.length); assert.ok(speeds.every(v => Math.abs(v - mean) < mean * 0.35), speeds.map(v => v.toFixed(2)).join(' '));
    assert.ok(r.places.every(p => Math.abs(p[2] - r.places[0][2]) < 3)); assert.ok(Math.abs(r.glide - r.box) < 2, r.glide + ' ' + r.box); assert.ok(r.moved > 20 && !r.held);
  });
  await test('a long list stays small and quick', async () => {
    await page.evaluate(() => { App.memory = {}; }); await nav('live'); await has('channel');
    const ms = await page.evaluate(() => { const t = performance.now(); for (let i = 0; i < 2000; i++) Focus.move('down'); return Math.round(performance.now() - t); });
    const nodes = await page.evaluate(() => document.querySelectorAll('.channel').length);
    assert.ok(nodes < 26, nodes + ' rows'); assert.ok(await page.evaluate(() => Focus.el._index) >= 2000);
    console.log('     2000 rows in ' + ms + ' ms');
  });
  await test('without the provider the app waits, explains and recovers', async () => {
    await state('?down=1').catch(() => {}); await page.reload();
    await until(() => /Try again/.test(document.body.textContent)); await wait(200); assert.match(await focus(), /Try again/); await shot('offline');
    await state('?down=0'); await key('ok'); await until(() => App.section === 'home');
  });
  await test('no script errors', async () => assert.ok(!errors.length, errors.join(' | ')));
  console.log(passed + ' passed');
  await close();
})();
