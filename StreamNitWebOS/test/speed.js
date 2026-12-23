'use strict';
// Measures how evenly the app moves on a slow processor. Usage: node speed.js <port> [app folder]
const path = require('path'), port = process.argv[2], app = path.resolve(process.argv[3] || path.join(__dirname, '../app'));
const wait = ms => new Promise(r => setTimeout(r, ms));
(async () => {
  const browser = await require('puppeteer-core').launch({ executablePath: process.env.CHROME || '/usr/bin/google-chrome', args: ['--no-sandbox', '--disable-web-security', '--allow-file-access-from-files', '--mute-audio'] });
  const page = await browser.newPage();
  await page.setViewport({ width: 1920, height: 1080 });
  await page.evaluateOnNewDocument(p => {
    localStorage.setItem('streamnit.login', JSON.stringify({ server: 'http://127.0.0.1:' + p, username: 'demo', password: 'p@ss word' }));
    window.longest = 0;
    window.blocked = 0;
    new PerformanceObserver(l => l.getEntries().forEach(e => { window.blocked += e.duration; window.longest = Math.max(window.longest, e.duration); })).observe({ entryTypes: ['longtask'] });
  }, port);
  const cdp = await page.createCDPSession();
  await cdp.send('Performance.enable');
  await cdp.send('Emulation.setCPUThrottlingRate', { rate: 6 });
  const metrics = async () => { const m = {}; (await cdp.send('Performance.getMetrics')).metrics.forEach(x => { m[x.name] = x.value; }); return m; };
  await page.goto('file://' + app + '/index.html');
  await page.waitForFunction(() => App.section === 'home' && App.library.all.series, { timeout: 90000 });
  await wait(1500);
  console.log('start and load   longest stop ' + Math.round(await page.evaluate(() => window.longest)) + ' ms, stopped in total ' + Math.round(await page.evaluate(() => window.blocked)) + ' ms');
  const hold = async (name, code, count, selector) => {
    const before = await metrics();
    const r = await page.evaluate((c, n, q) => new Promise(done => {
      const gaps = [], places = [], inner = document.querySelector(q)._list.inner, across = document.querySelector(q)._list.across;
      let last = performance.now(), sent = 0, running = true;
      const frame = () => { const t = performance.now(); gaps.push(t - last); last = t; const m = /matrix\((.*)\)/.exec(getComputedStyle(inner).transform); if (m && sent > 13 && sent < n) places.push([t, Number(m[1].split(',')[across ? 4 : 5])]); if (running) requestAnimationFrame(frame); };
      requestAnimationFrame(frame);
      // How much the speed changes from picture to picture: 0 % is a perfectly even movement.
      const uneven = p => { const v = []; for (let i = 1; i < p.length; i++) v.push((p[i - 1][1] - p[i][1]) / (p[i][0] - p[i - 1][0])); const mean = v.reduce((a, b) => a + b, 0) / v.length; return Math.round(100 * Math.sqrt(v.reduce((a, b) => a + (b - mean) * (b - mean), 0) / v.length) / Math.abs(mean)); };
      const timer = setInterval(() => {
        const e = new Event('keydown', { bubbles: true, cancelable: true });
        e.keyCode = c;
        Object.defineProperty(e, 'repeat', { value: sent > 0 });
        document.body.dispatchEvent(e);
        if (++sent === n) { clearInterval(timer); const up = new Event('keyup', { bubbles: true }); up.keyCode = c; document.body.dispatchEvent(up); setTimeout(() => { running = false; gaps.sort((a, b) => a - b); done({ late: gaps.filter(g => g > 34).length, frames: gaps.length, worst: Math.round(gaps[gaps.length - 1]), uneven: uneven(places) }); }, 300); }
      }, 100);
    }), code, count, selector);
    const after = await metrics(), ms = k => ((after[k] - before[k]) * 1000 / count).toFixed(1);
    console.log(name.padEnd(16) + ' uneven ' + r.uneven + ' %, late frames ' + r.late + ' of ' + r.frames + ', worst ' + r.worst + ' ms, work per key ' + ms('TaskDuration') + ' ms (layout ' + ms('LayoutDuration') + ', style ' + ms('RecalcStyleDuration') + ', script ' + ms('ScriptDuration') + ')');
  };
  const open = async (section, selector) => { await page.evaluate(s => App.show(s, { focus: true }), section); await page.waitForFunction(q => document.querySelector(q), { timeout: 60000 }, selector); await wait(1200); await page.evaluate(q => { const l = document.querySelector(q)._list; l.enter(); }, selector); await wait(600); };
  await open('home', '.poster'); await hold('Home, right', 39, 20, '.poster');
  await open('live', '.channel'); await hold('Channels, down', 40, 50, '.channel');
  await open('movies', '.grid .poster'); await hold('Movies, down', 40, 40, '.grid .poster');
  await browser.close();
})();
