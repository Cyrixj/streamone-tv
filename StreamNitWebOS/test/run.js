'use strict';
// Drives the app with remote control keys against provider.js. Usage: node run.js <port> <folder for screenshots>
const puppeteer = require('puppeteer-core'), path = require('path'), assert = require('assert');
const port = process.argv[2], out = process.argv[3], base = 'http://127.0.0.1:' + port;
const K = { left: 37, up: 38, right: 39, down: 40, ok: 13, back: 461, chup: 33, chdown: 34, yellow: 405, pause: 19, play: 415, ff: 417 };
const wait = ms => new Promise(r => setTimeout(r, ms));
(async () => {
  const browser = await puppeteer.launch({ executablePath: process.env.CHROME || '/usr/bin/google-chrome', args: ['--no-sandbox', '--disable-web-security', '--allow-file-access-from-files', '--autoplay-policy=no-user-gesture-required', '--mute-audio'] });
  const page = await browser.newPage();
  const errors = [];
  page.on('pageerror', e => errors.push(e.stack || String(e)));
  page.setDefaultTimeout(20000);
  await page.setViewport({ width: 1920, height: 1080 });
  await page.goto('file://' + path.resolve(__dirname, '../app/index.html'));
  const send = (type, code) => page.evaluate((t, c) => { const e = new Event(t, { bubbles: true, cancelable: true }); e.keyCode = c; (document.activeElement || document.body).dispatchEvent(e); }, type, code);
  const key = async (name, times) => { for (let i = 0; i < (times || 1); i++) { const c = K[name] || name; await send('keydown', c); await send('keyup', c); await wait(40); } };
  const focus = () => page.evaluate(() => Focus.el && Focus.el.textContent.trim());
  const until = (f, ...a) => page.waitForFunction(f, {}, ...a);
  const shot = n => page.screenshot({ path: path.join(out, n + '.png') });
  const state = q => fetch(base + '/state' + (q || '')).then(r => r.json());
  let passed = 0;
  const test = async (name, f) => { try { await f(); passed++; console.log('ok   ' + name); } catch (e) { console.log('FAIL ' + name + '\n     ' + (e.message || e).split('\n').slice(0, 4).join('\n     ') + '\n     focus: ' + await focus()); await shot('FAIL-' + name.replace(/\W+/g, '-')); process.exitCode = 1; } };
  const nav = async name => { await page.evaluate(() => { while (Player.active) Player.close(); while (Focus.layers.length) Focus.layers[Focus.layers.length - 1].onBack(); Focus.enter(App.nav); }); await page.evaluate(n => Focus.set([].find.call(App.nav.children, b => b._section === n)), name); await key('ok'); };

  await test('a wrong login is refused', async () => {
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
    assert.match(await focus(), /Browse Live TV/);
  });
  await test('Live TV lists groups and channels', async () => {
    await key('ok'); await until(() => document.querySelectorAll('.channel').length > 4);
    await key('down', 2); assert.match(await focus(), /GOLD/); await key('ok');
    await until(() => /GOLD/.test(document.querySelector('.ctitle').textContent)); await wait(300);
    await key('right'); assert.ok(await page.evaluate(() => Focus.el.classList.contains('channel')));
    await key('down', 2); await until(() => document.querySelector('.channel.focus .now i')); await wait(500);
    await shot('live');
    assert.ok(await page.evaluate(() => document.querySelectorAll('.channel').length) < 20);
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
    assert.strictEqual(await page.evaluate(() => document.querySelectorAll('video').length), 0);
    assert.ok(await page.evaluate(() => Focus.valid()));
    await key('chdown'); assert.ok(await page.evaluate(() => Focus.el.classList.contains('channel')));
  });
  await test('the web player takes over when the TV refuses a stream', async () => {
    await page.evaluate(() => { App.data.forgetPlayers(); const make = App.api.liveAddresses; App.api.liveAddresses = function (c) { const a = make.call(this, c); return { hls: a.hls, ts: a.ts }; };
      Engine.attemptPlain = Engine.attempt; Engine.attempt = function () { const s = Engine.sources[Engine.at]; if (s && !s.web) s.url = s.url.replace('/live/', '/none/'); Engine.attemptPlain(); }; });
    await key('ok'); await until(() => Engine.state === 'playing'); assert.strictEqual(await page.evaluate(() => Engine.player), 'Web player');
    await page.evaluate(() => { Engine.attempt = Engine.attemptPlain; Player.close(); });
  });
  await test('a stream that is refused shows a message and can be retried', async () => {
    await state('?refuse=1'); await key('ok'); await until(() => Engine.state === 'failed'); await wait(100); await shot('player-failed');
    assert.match(await focus(), /Try again/);
    await state('?refuse=0'); await key('ok'); await until(() => Engine.state === 'playing'); await page.evaluate(() => Player.close());
  });
  await test('films play, skip and continue', async () => {
    await nav('movies'); await until(() => document.querySelectorAll('.grid .poster').length > 5);
    await key('down'); await key('right'); await key('right'); await key('down'); await wait(500); await shot('movies');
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
    await nav('series'); await until(() => document.querySelectorAll('.grid .poster').length > 5);
    await key('down'); await key('right'); await key('ok'); await until(() => document.querySelectorAll('.episode').length === 3); await wait(300);
    assert.match(await focus(), /Play S1 E1/); await key('down', 2); await shot('series-details');
    await page.evaluate(() => Focus.set(document.querySelectorAll('.episode')[0])); await key('ok'); await until(() => Engine.state === 'playing');
    await page.evaluate(() => Engine.seek(58)); await until(() => Player.index === 1 && Engine.state === 'playing');
    await page.evaluate(() => Player.close()); await wait(100); assert.ok(await page.evaluate(() => document.querySelector('.episode .icon')));
  });
  await test('search finds channels, films and series', async () => {
    await nav('search'); await key('down'); await key('ok'); await page.keyboard.type('12'); await key('ok');
    await until(() => document.querySelectorAll('.results .shelf').length === 3); await wait(500); await shot('search');
    await key('down'); assert.ok(await page.evaluate(() => Focus.el.classList.contains('hchannel')));
  });
  await test('the guide shows the programme', async () => {
    await nav('guide'); await until(() => document.querySelector('.programme.on')); await key('down', 2); await key('down', 2); await wait(600); await shot('guide');
  });
  await test('groups can be hidden and themes changed', async () => {
    await nav('settings'); await wait(100); await key('down'); await shot('settings'); await key('right'); await key('ok');
    assert.strictEqual(await page.evaluate(() => document.body.className), 'warmdusk');
    await page.evaluate(() => manage('live')); await until(() => document.querySelector('.toggles .cat')); await key('ok'); await wait(200); await shot('groups'); await key('back');
    await nav('live'); await until(() => document.querySelectorAll('.cat').length > 4); await wait(200);
    assert.ok(!/GOLD/.test(await page.evaluate(() => document.querySelector('.cats').textContent)));
    await shot('live-warm');
  });
  await test('home shows what was watched, also after a restart', async () => {
    await page.reload(); await until(() => App.section === 'home'); await until(() => document.querySelectorAll('.shelf').length >= 4); await wait(900); await shot('home');
    assert.ok(await page.evaluate(() => Focus.el.classList.contains('hchannel')));
    await key('down', 2); await wait(400); await shot('home-lower');
    await page.evaluate(() => { Prefs.set('theme', 'deepocean'); App.theme(); }); await wait(200); await shot('home-ocean');
  });
  await test('the pointer selects and opens', async () => {
    await nav('live'); await until(() => document.querySelectorAll('.channel').length > 4); await wait(300);
    const box = await page.evaluate(() => { const r = document.querySelectorAll('.channel')[3].getBoundingClientRect(); return [r.left + 300, r.top + 40]; });
    await page.mouse.move(box[0], box[1]); assert.ok(await page.evaluate(() => Focus.el.classList.contains('channel')));
    await page.mouse.click(box[0], box[1]); await until(() => Player.active); await page.evaluate(() => Player.close());
  });
  await test('Back leads to the menu, home and the question to close', async () => {
    await key('back'); assert.ok(await page.evaluate(() => App.nav.contains(Focus.el))); await key('back'); await until(() => App.section === 'home');
    await key('back'); if (!await page.evaluate(() => Focus.layers.length)) await key('back'); assert.match(await focus(), /Cancel/); await key('back');
  });
  await test('no script errors', async () => assert.ok(!errors.length, errors.join(' | ')));
  console.log(passed + ' passed');
  await browser.close();
})();
