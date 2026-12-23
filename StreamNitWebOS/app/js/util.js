'use strict';
// The code runs on LG TVs from 2018 (webOS 4, Chrome 53), so newer syntax and functions are not used.

/// Creates an element: h('div.row.f', {onclick: …}, child, 'text').
function h(spec, props) {
  const parts = spec.split('.');
  const el = document.createElement(parts[0] || 'div');
  if (parts.length > 1) el.className = parts.slice(1).join(' ');
  if (props) Object.keys(props).forEach(k => {
    if (k === 'style') el.style.cssText = props[k];
    else if (k === 'html') el.innerHTML = props[k];
    else el[k] = props[k];
  });
  for (let i = 2; i < arguments.length; i++) add(el, arguments[i]);
  return el;
}
function add(el, child) {
  if (child === null || child === undefined || child === false) return;
  if (Array.isArray(child)) child.forEach(c => add(el, c));
  else el.appendChild(typeof child === 'object' ? child : document.createTextNode(String(child)));
}
function empty(el) { while (el.firstChild) el.removeChild(el.firstChild); return el; }
function remove(el) { if (el && el.parentNode) el.parentNode.removeChild(el); }
function clamp(v, low, high) { return Math.max(low, Math.min(high, v)); }
function two(n) { return (n < 10 ? '0' : '') + n; }
function clockText(ms) {
  const d = new Date(ms);
  return two(d.getHours()) + ':' + two(d.getMinutes());
}
function durationText(seconds) {
  const v = Math.floor(Math.max(0, seconds));
  const rest = two(Math.floor(v / 60) % 60) + ':' + two(v % 60);
  return v >= 3600 ? Math.floor(v / 3600) + ':' + rest : rest;
}

const ICONS = {
  search: '<circle cx="10.5" cy="10.5" r="6.5"/><path d="M15.5 15.5L21 21"/>',
  settings: '<path d="M4 7h9M17 7h3M4 17h3M11 17h9"/><circle cx="15" cy="7" r="2"/><circle cx="9" cy="17" r="2"/>',
  clock: '<circle cx="12" cy="12" r="8.5"/><path d="M12 7v5l3.5 2"/>',
  heart: '<path d="M12 20S4 15 4 9.2A4.2 4.2 0 0 1 12 7a4.2 4.2 0 0 1 8 2.2C20 15 12 20 12 20z"/>',
  heartFill: '<path fill="currentColor" d="M12 20S4 15 4 9.2A4.2 4.2 0 0 1 12 7a4.2 4.2 0 0 1 8 2.2C20 15 12 20 12 20z"/>',
  all: '<rect x="4" y="8" width="12" height="12" rx="2.5"/><path d="M8 8V6.500A2.500 2.500 0 0 1 10.500 4H17.500A2.500 2.500 0 0 1 20 6.500V13.500A2.500 2.500 0 0 1 17.500 16H16"/>',
  list: '<path d="M4 7h16M4 12h16M4 17h16"/>',
  play: '<path fill="currentColor" d="M8 5.500v13l10.500-6.500z"/>',
  pause: '<path d="M8.500 6v12M15.500 6v12" stroke-width="3.500"/>',
  back: '<path d="M4.500 12a7.500 7.500 0 1 0 2.600-5.700"/><path d="M8 2.500L6.700 6.700 11 7.800"/>',
  forward: '<path d="M19.500 12a7.500 7.500 0 1 1-2.600-5.700"/><path d="M16 2.500l1.300 4.200L13 7.800"/>',
  next: '<path fill="currentColor" d="M6 5.500v13l9.500-6.500z"/><path d="M18 6v12"/>',
  subtitles: '<rect x="3.500" y="5" width="17" height="12.500" rx="3"/><path d="M7 13h4M13.500 13H17M9 17.500l-1.500 3 5-3"/>',
  audio: '<path d="M4 10v4M8 7v10M12 4v16M16 7v10M20 10v4"/>',
  more: '<g fill="currentColor" stroke="none"><circle cx="5.500" cy="12" r="1.900"/><circle cx="12" cy="12" r="1.900"/><circle cx="18.500" cy="12" r="1.900"/></g>',
  home: '<path d="M4 11.500L12 4.500l8 7V19a1.500 1.500 0 0 1-1.500 1.500H5.500A1.500 1.500 0 0 1 4 19z"/><path d="M9.500 20.500V14.500h5v6"/>',
  movies: '<rect x="3.500" y="5" width="17" height="14" rx="2.500"/><path d="M8 5v14M16 5v14M3.500 12h17"/>',
  series: '<rect x="4" y="9" width="16" height="11" rx="2.500"/><path d="M6.500 5.800h11M8.500 3h7"/>',
  guide: '<rect x="3.500" y="5" width="17" height="15" rx="2.500"/><path d="M3.500 9.500h17M8 3v3.500M16 3v3.500M7 13.500h6M10 16.700h7"/>',
  back2: '<path d="M14.500 6L8.500 12l6 6"/>',
  tv: '<rect x="3" y="5" width="18" height="12" rx="2.500"/><path d="M8.500 20h7"/>',
  bars: '<path d="M6 19v-6M12 19V5M18 19v-9" stroke-width="3.200"/>',
  check: '<path d="M5 12.500l4.500 4.500L19 7.500"/>'
};
function icon(name) {
  return h('span.icon', { html: '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round">' + ICONS[name] + '</svg>' });
}

/// The same rules as StreamNitStyle in the Apple TV app.
const Names = {
  tags: ['RAW', 'GOLD', 'PREMIUM', 'VIP', 'HD', 'FHD', 'UHD', 'SD', 'HEVC', '4K', '8K'],
  isSeparator(name) { return /^\s*######[^]*######\s*$/.test(name); },
  code(name) { const m = /^\s*([A-Z]{2})[:|]/.exec(name); return m ? m[1] : null; },
  display(name) {
    const title = name.trim();
    if (!/^[A-Z]{2}[:|]/.test(title)) return title;
    return title.slice(3).trim() || title;
  },
  split(name, isCategory) {
    const words = Names.display(name).split(' ').filter(w => w);
    const tags = [];
    while (words.length > 1) {
      const last = words[words.length - 1].toUpperCase();
      if (Names.tags.indexOf(last) < 0 && !(isCategory && last === 'KIDS')) break;
      tags.unshift(last);
      words.pop();
    }
    return { name: words.join(' '), tag: tags.join(' ') };
  }
};

let toastTimer = 0;
function toast(text) {
  const el = document.getElementById('toast');
  el.textContent = text;
  el.className = 'show';
  clearTimeout(toastTimer);
  toastTimer = setTimeout(() => { el.className = ''; }, 2600);
}
