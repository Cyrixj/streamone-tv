'use strict';
// The few functions of a Puppeteer page that run.js needs, over the debugging protocol of an old Electron.
const { spawn } = require('child_process'), fs = require('fs'), path = require('path');
const wait = ms => new Promise(r => setTimeout(r, ms));
exports.open = async electron => {
  const port = 9400 + Math.floor(Math.random() * 400);
  const child = spawn(electron, ['--no-sandbox', '--disable-gpu', '--mute-audio', '--remote-debugging-port=' + port, path.join(__dirname, 'shell')], { stdio: 'ignore' });
  let target;
  for (let i = 0; i < 60 && !target; i++) {
    await wait(300);
    try { target = (await (await fetch('http://127.0.0.1:' + port + '/json')).json()).find(t => t.type === 'page' && t.url.startsWith('file:')); } catch (e) { /* Still starting. */ }
  }
  if (!target) { child.kill(); throw new Error('Electron did not start'); }
  const socket = new WebSocket(target.webSocketDebuggerUrl), pending = {}, listeners = {};
  let id = 0;
  await new Promise((r, x) => { socket.onopen = r; socket.onerror = x; });
  const send = (method, params) => new Promise((resolve, reject) => { pending[++id] = { resolve, reject }; socket.send(JSON.stringify({ id, method, params: params || {} })); });
  socket.onmessage = m => {
    const d = JSON.parse(m.data);
    if (d.id) { const p = pending[d.id]; delete pending[d.id]; if (d.error) p.reject(new Error(d.error.message)); else p.resolve(d.result); }
    else if (d.method === 'Runtime.exceptionThrown' && listeners.pageerror) { const e = d.params.exceptionDetails; listeners.pageerror({ stack: e.exception && e.exception.description || e.text }); }
  };
  await send('Runtime.enable');
  await send('Page.enable');
  const evaluate = async (f, ...args) => {
    const r = await send('Runtime.evaluate', { expression: '(' + f + ')(' + args.map(a => JSON.stringify(a)).join(',') + ')', returnByValue: true });
    if (r.exceptionDetails) throw new Error(r.exceptionDetails.exception && r.exceptionDetails.exception.description || r.exceptionDetails.text);
    return r.result.value;
  };
  const mouse = (type, x, y) => send('Input.dispatchMouseEvent', { type, x, y, button: type === 'mouseMoved' ? 'none' : 'left', clickCount: type === 'mouseMoved' ? 0 : 1 });
  return {
    evaluate,
    on: (name, f) => { listeners[name] = f; },
    version: () => evaluate(() => /Chrome\/(\d+)/.exec(navigator.userAgent)[1]),
    waitForFunction: async (f, options, ...args) => {
      const end = Date.now() + 25000;
      while (Date.now() < end) { try { if (await evaluate('(...a) => !!(' + f + ')(...a)', ...args)) return; } catch (e) { /* The page is loading. */ } await wait(60); }
      throw new Error('Waited too long for ' + f);
    },
    screenshot: async o => { const r = await send('Page.captureScreenshot', { format: 'png' }); fs.writeFileSync(o.path, Buffer.from(r.data, 'base64')); },
    reload: async () => { await evaluate(() => { window.old = 1; }); await send('Page.reload'); for (let i = 0; i < 100; i++) { await wait(100); try { if (await evaluate(() => !window.old && document.readyState === 'complete')) return; } catch (e) { /* Loading. */ } } },
    keyboard: { type: async text => {
      const before = await evaluate(() => document.activeElement.value);
      for (const c of text) await send('Input.dispatchKeyEvent', { type: 'char', text: c });
      await wait(50);
      // The oldest one ignores keys of the debugging protocol.
      if (await evaluate(() => document.activeElement.value) === before) await evaluate(t => { const i = document.activeElement; i.value += t; i.dispatchEvent(new Event('input', { bubbles: true })); }, text);
    } },
    mouse: { move: (x, y) => mouse('mouseMoved', x, y), click: async (x, y) => { await mouse('mousePressed', x, y); await mouse('mouseReleased', x, y); } },
    close: () => { socket.close(); child.kill('SIGKILL'); }
  };
};
