'use strict';
/// Channel logos on a tile in their own color, as ChannelTileStyle does on Apple TV.
const Logos = {
  cache: {}, order: [], queue: [], active: 0,

  load(url) {
    const known = Logos.cache[url];
    if (known) return known;
    let resolve;
    const promise = new Promise(r => { resolve = r; });
    Logos.cache[url] = promise;
    Logos.order.push(url);
    if (Logos.order.length > 400) {
      const old = Logos.order.shift(), dropped = Logos.cache[old];
      delete Logos.cache[old];
      dropped.then(l => { if (l && l.blob) URL.revokeObjectURL(l.src); });
    }
    Logos.queue.push({ url: url, resolve: resolve });
    Logos.next();
    return promise;
  },
  next() {
    while (Logos.active < 4 && Logos.queue.length) {
      const job = Logos.queue.pop();
      Logos.active++;
      Logos.fetch(job.url).then(logo => { Logos.active--; job.resolve(logo); Logos.next(); });
    }
  },
  /// As a file of the app's own, a logo's pixels may be read. If that fails, the picture is shown without its color.
  fetch(url) {
    return new Promise(resolve => {
      // Decoding a large logo beside the app keeps the lists moving.
      const measured = blob => {
        const src = URL.createObjectURL(blob);
        if (!window.createImageBitmap || /svg/.test(blob.type)) { show(src, true); return; }
        createImageBitmap(blob).then(bitmap => {
          const style = Logos.style(bitmap);
          if (bitmap.close) bitmap.close();
          resolve({ src: src, blob: true, style: style });
        }, () => show(src, true));
      };
      const show = (src, blob) => {
        const img = new Image();
        img.onload = () => resolve({ src: src, blob: blob, style: blob ? Logos.style(img) : null });
        img.onerror = () => { if (blob) { URL.revokeObjectURL(src); show(url, false); } else resolve(null); };
        img.src = src;
      };
      const x = new XMLHttpRequest();
      x.open('GET', url);
      x.responseType = 'blob';
      x.timeout = 12000;
      x.onload = () => { if (x.status && x.status >= 400 || !x.response || !x.response.size) resolve(null); else measured(x.response); };
      x.onerror = () => show(url, false);
      x.ontimeout = () => resolve(null);
      x.send();
    });
  },

  tone(r, g, b) {
    const high = Math.max(r, g, b), range = high - Math.min(r, g, b);
    if (range <= 0.0001) return { h: 0, s: 0, b: high };
    let hue = high === r ? (g - b) / range : high === g ? (b - r) / range + 2 : (r - g) / range + 4;
    hue /= 6;
    return { h: hue < 0 ? hue + 1 : hue, s: range / high, b: high };
  },
  css(t) {
    const f = n => { const k = (n + t.h * 6) % 6; return Math.round(255 * t.b * (1 - t.s * Math.max(0, Math.min(k, 4 - k, 1)))); };
    return 'rgb(' + f(5) + ',' + f(3) + ',' + f(1) + ')';
  },
  style(img) {
    const side = 24, canvas = document.createElement('canvas');
    canvas.width = canvas.height = side;
    let p;
    try {
      const c = canvas.getContext('2d');
      c.drawImage(img, 0, 0, side, side);
      p = c.getImageData(0, 0, side, side).data;
    } catch (e) { return null; }
    let count = 0, solid = 0, er = 0, eg = 0, eb = 0, visible = 0, light = 0;
    const bins = [];
    for (let i = 0; i < 12; i++) bins.push([0, 0, 0, 0]);
    for (let y = 0; y < side; y++) for (let x = 0; x < side; x++) {
      const i = (y * side + x) * 4, alpha = p[i + 3] / 255;
      const edge = x === 0 || y === 0 || x === side - 1 || y === side - 1;
      if (edge) count++;
      if (alpha <= 0.5) continue;
      const r = p[i] / 255, g = p[i + 1] / 255, b = p[i + 2] / 255;
      visible++;
      light += 0.2126 * r + 0.7152 * g + 0.0722 * b;
      if (edge && alpha > 0.95) { solid++; er += r; eg += g; eb += b; }
      const t = Logos.tone(r, g, b), weight = t.s * t.b;
      if (weight <= 0.15) continue;
      const bin = bins[Math.min(11, Math.floor(t.h * 12))];
      bin[0] += weight; bin[1] += r * weight; bin[2] += g * weight; bin[3] += b * weight;
    }
    if (!visible) return null;
    const top = bins.reduce((a, b) => b[0] > a[0] ? b : a);
    const strong = top[0] > visible * 0.04 ? Logos.tone(top[1] / top[0], top[2] / top[0], top[3] / top[0]) : null;
    const accent = strong ? Logos.css({ h: strong.h, s: Math.min(strong.s, 0.55), b: 0.95 }) : null;
    // A logo with its own background continues to the edges of the tile.
    if (solid * 10 >= count * 9) return { tile: 'rgb(' + [er, eg, eb].map(v => Math.round(v / solid * 255)).join(',') + ')', accent: accent };
    const hue = strong ? strong.h : 0.67;
    const tile = light / visible > 0.42 ? { h: hue, s: strong ? Math.min(0.55, strong.s) : 0.18, b: 0.30 } : { h: hue, s: strong ? 0.12 : 0.02, b: 0.96 };
    return { tile: Logos.css(tile), accent: accent };
  },

  colors: [['#D9484F', '#fff'], ['#8CC6F5', '#12306B'], ['#D5E6F8', '#12306B'], ['#A5A1EC', '#1C1850'], ['#B92A3A', '#fff'],
    ['#F4F1EA', '#B3202C'], ['#F2C14E', '#3A2600'], ['#2F6FD0', '#fff'], ['#1F7A56', '#fff']],
  placeholder(name) {
    let sum = 7;
    const upper = name.toUpperCase();
    for (let i = 0; i < upper.length; i++) sum = (Math.imul(sum, 31) + upper.charCodeAt(i)) >>> 0;
    return Logos.colors[sum % Logos.colors.length];
  }
};

/// A channel's tile. `size` is a CSS class with the width, height and corner.
function channelTile(name, url, size, onAccent) {
  const el = h('div.tile.' + size);
  const named = () => {
    const c = Logos.placeholder(name);
    el.style.backgroundColor = c[0];
    el.style.color = c[1];
    el.appendChild(h('span', null, name));
  };
  if (!url) { named(); return el; }
  // Rows that only pass by while scrolling ask for nothing.
  setTimeout(() => {
    if (!document.body.contains(el)) return;
    Logos.load(url).then(logo => {
      if (!logo) { named(); return; }
      if (logo.style) el.style.backgroundColor = logo.style.tile;
      const img = h('img');
      img.src = logo.src;
      el.appendChild(img);
      if (onAccent) onAccent(logo.style && logo.style.accent);
    });
  }, 90);
  return el;
}

/// The Movie Database has every picture in several sizes. Providers mostly link the largest, which is slow on a TV.
function sized(url, size) { return url && url.replace(/^(https?:\/\/image\.tmdb\.org\/t\/p\/)(original|w\d+(?:_and_h\d+[^\/]*)?|h\d+)\//, '$1' + size + '/'); }

function poster(item, extra) {
  const el = h('div.poster', null, h('span.ptitle', null, item.name));
  if (item.art) setTimeout(() => {
    if (!document.body.contains(el)) return;
    const img = new Image();
    img.onload = () => {
      if (img.width < 3) return;
      el.insertBefore(img, el.firstChild);
      el.classList.add('art');
      if (Focus.held) img.className = 'in now'; else requestAnimationFrame(() => { img.className = 'in'; });
    };
    img.src = sized(item.art, 'w342');
  }, Focus.held ? 220 : 60);
  add(el, extra);
  return el;
}

/// The picture that fills the screen behind everything. It changes only after the viewer has stopped for a moment.
const Scene = {
  now: '', turn: 0, history: [],
  /// {image, poster, color, mode}. Without an image, the poster becomes a soft picture, and a color a glow.
  show(o) {
    const key = JSON.stringify(o || null);
    if (key === Scene.now) return;
    Scene.now = key;
    Scene.last = o;
    const mine = ++Scene.turn, box = document.getElementById('picture');
    const put = layer => {
      if (mine !== Scene.turn) { return; }
      const old = Array.prototype.slice.call(box.children);
      if (layer) {
        box.appendChild(layer);
        layer.offsetWidth; // So that the next line is a change that glides.
        layer.classList.add('in');
      }
      document.body.classList.remove('covered');
      clearTimeout(Scene.cover);
      if (layer) Scene.cover = setTimeout(() => document.body.classList.add('covered'), 480);
      old.forEach(l => { if (!layer) l.classList.remove('in'); setTimeout(() => remove(l), 480); });
    };
    if (!o || !o.image && !o.poster && !o.color) { put(null); return; }
    if (o.color && !o.image && !o.poster) {
      put(h('div.pic.glow', null, h('div', { style: 'background-image:radial-gradient(1200px 900px at 76% 40%,' + o.color + ',transparent),radial-gradient(1000px 640px at 6% 104%,' + o.color + ',transparent)' })));
      return;
    }
    const img = new Image();
    img.onload = () => {
      if (mine !== Scene.turn) return;
      if (o.image) { put(h('div.pic', null, img)); return; }
      // Made small and large again in steps, a poster looks like a blurred picture, without a costly blur.
      let source = img;
      [[12, 7], [48, 27], [192, 108]].forEach(size => {
        const c = document.createElement('canvas');
        c.width = size[0];
        c.height = size[1];
        const g = c.getContext('2d');
        if (source === img) g.drawImage(img, 0, img.height * 0.12, img.width, img.width * 9 / 16, 0, 0, size[0], size[1]);
        else g.drawImage(source, 0, 0, size[0], size[1]);
        source = c;
      });
      put(h('div.pic.soft', null, source));
    };
    img.onerror = () => { if (mine === Scene.turn && o.image) { Scene.now = ''; Scene.show({ poster: o.poster, color: o.color }); } };
    img.src = o.image ? sized(o.image, 'w1280') : sized(o.poster, 'w342');
  },
  /// For something on top, such as the page of a film.
  push() { Scene.history.push(Scene.last); },
  pop() { Scene.show(Scene.history.pop()); }
};

/// The logo of the app.
function logo(size) {
  return h('div.logo', { style: 'font-size:' + size + 'px' },
    h('span.mark', { html: '<svg viewBox="0 0 84 84"><path d="M35 29.500L56.500 42 35 54.500z" fill="#fff" stroke="#fff" stroke-width="9" stroke-linejoin="round"/></svg>' }),
    h('span.word', null, 'Stream', h('b', null, 'Nit')));
}
