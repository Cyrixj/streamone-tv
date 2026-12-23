'use strict';
const App = {
  version: '1.1.0', api: null, data: null, library: null, memory: {}, section: null, pendingFocus: false,
  sections: [['search', 'Search'], ['home', 'Home'], ['live', 'Live TV'], ['movies', 'Movies'], ['series', 'Series'], ['guide', 'Guide'], ['settings', 'Settings']],

  theme() { document.body.className = Prefs.get('theme') + ['playing', 'behind', 'detail', 'covered', 'menu'].filter(c => document.body.classList.contains(c)).map(c => ' ' + c).join(''); },

  boot() {
    App.theme();
    const login = Store.get('login', null);
    if (login && login.server && login.username) App.restore(login, 0); else App.login();
  },
  /// After the TV is switched on, its network can need some seconds.
  restore(login, tries) {
    const root = App.clear();
    root.appendChild(h('div.start', null, logo(110), h('div.spinner'), h('p.sub', null, 'Connecting…')));
    new Xtream(login).authenticate().then(api => App.start(api), e => {
      if (e.code === 'rejected' || e.code === 'expired') { App.login(ERRORS[e.code]); return; }
      if (tries < 3 && e.code === 'connection') { setTimeout(() => App.restore(login, tries + 1), 2000); return; }
      const page = h('div.start', null, logo(110), h('p', null, ERRORS[e.code] || ERRORS.connection),
        h('div.buttons.group', null, button('Try again', () => App.restore(login, 3)), button('Change account', () => App.login())));
      App.clear().appendChild(page);
      Focus.first();
    });
  },
  clear() {
    Player.leave();
    Focus.layers.length = 0;
    Scene.history = [];
    Scene.show(null);
    document.body.classList.remove('detail');
    Focus.el = null;
    empty(document.getElementById('layers'));
    App.section = null;
    return empty(document.getElementById('app'));
  },
  login(notice) { Screens.login(App.clear(), notice); },
  start(api) {
    App.api = api;
    App.data = new AccountData(api.scope);
    App.library = new Library(api, App.data);
    App.memory = {};
    const root = App.clear();
    const icons = { search: 'search', home: 'home', live: 'tv', movies: 'movies', series: 'series', guide: 'guide', settings: 'settings' };
    App.glide = h('div.navglide');
    App.nav = h('div.nav-items.group', null, App.sections.map(s => {
      const b = h('div.nav.f', null, h('i'), icon(icons[s[0]]), h('span', null, s[1]));
      b._section = s[0];
      b._click = () => App.pick(b);
      return b;
    }));
    App.rail = h('div.rail', null, h('div.railbg'), h('div.railwide'), App.glide, App.nav);
    App.clockEl = h('span.clock');
    App.content = h('div.content');
    add(root, [App.content, h('div.railshade'), h('div.brand', null, logo(64)), App.rail, App.clockEl]);
    const startup = Prefs.get('startup');
    const wanted = startup === 'last' ? Prefs.get('last') : startup;
    App.show(App.sections.some(s => s[0] === wanted) ? wanted : 'home', { focus: true });
  },
  pick(item) { if (item._section === App.section) App.enter(); else App.show(item._section, { focus: true }); },
  enter() { if (Screens.active) Screens.active.enter(); },
  toRail() { Focus.set(App.nav.querySelector('.sel')); return true; },
  /// A page calls this when it has something to select.
  ready() {
    if (!App.pendingFocus) return;
    App.pendingFocus = false;
    if (!Focus.layers.length) App.enter();
  },
  /// Opens and closes the menu with the focus, and moves its highlight.
  focusChanged(el) {
    if (!App.section) return;
    const inside = App.nav.contains(el);
    document.body.classList.toggle('menu', inside);
    if (!inside) return;
    if (el._section !== App.section) App.pendingFocus = false;
    App.glide.style.transform = 'translate3d(0,' + el.offsetTop + 'px,0)';
  },
  /// options.focus moves the focus into the page as soon as it has something. Otherwise it stays in the menu.
  show(section, options) {
    const o = options || {};
    if (Focus.el && App.content.contains(Focus.el)) Focus.drop();
    if (Player.behind && section !== 'live' && section !== 'guide') { Player.onleave = null; Player.leave(); }
    App.section = section;
    App.shownAt = Date.now();
    App.pendingFocus = !!o.focus;
    Prefs.set('last', section);
    Array.prototype.forEach.call(App.nav.children, b => b.classList.toggle('sel', b._section === section));
    // A new element starts its entrance again.
    const old = App.content;
    App.content = h('div.content.enter');
    old.parentNode.replaceChild(App.content, old);
    if (section === 'search' || section === 'settings') Scene.show(null);
    App.tick();
    Screens.active = null;
    Screens[section](App.content, o);
    if (!Focus.valid()) { const waiting = App.pendingFocus; Focus.set(App.nav.querySelector('.sel')); App.pendingFocus = waiting; }
  },
  play(queue, index, options) { Player.open(queue, index, options); },
  signOut() {
    Store.drop('login');
    App.api = App.data = App.library = null;
    App.login();
  },
  hidden() { return document.hidden; },
  tick() { if (App.clockEl) App.clockEl.textContent = clockText(Date.now()); },

  back() {
    const typing = document.activeElement;
    if (typing && typing.tagName === 'INPUT') { typing.blur(); return; }
    const layer = Focus.layers[Focus.layers.length - 1];
    if (layer) { layer.onBack(); return; }
    if (App.section && Focus.el && !App.nav.contains(Focus.el)) { App.toRail(); return; }
    if (App.section && App.section !== 'home') { App.show('home'); return; }
    confirmBox('Close StreamNit?', '', 'Close', App.exit);
  },
  exit() {
    const system = window.webOSSystem || window.PalmSystem;
    if (system && system.platformBack) system.platformBack(); else window.close();
  }
};

const KEYS = {
  37: 'left', 38: 'up', 39: 'right', 40: 'down', 13: 'ok', 461: 'back', 27: 'back',
  415: 'play', 19: 'pause', 179: 'playpause', 10252: 'playpause', 413: 'stop', 412: 'rewind', 417: 'fastforward',
  33: 'channelup', 34: 'channeldown', 427: 'channelup', 428: 'channeldown', 403: 'red', 404: 'green', 405: 'yellow', 406: 'blue'
};
let pressed = null, lastKey = 0;
Focus.changed = el => App.focusChanged(el);
document.addEventListener('keydown', e => {
  const typing = document.activeElement && document.activeElement.tagName === 'INPUT';
  const key = KEYS[e.keyCode];
  const list = Focus.el && Focus.el._list, along = list && (list.across ? key === 'left' || key === 'right' : key === 'up' || key === 'down');
  if (e.repeat && along && !typing && (!Player.active || Player.mode === 'channels')) { e.preventDefault(); lastKey = Date.now(); Focus.hold(key); return; }
  if (Focus.holding) Focus.release();
  Focus.held = !!e.repeat;
  // A slow TV would otherwise collect keys and keep moving after the release.
  if (e.repeat && key && Date.now() - lastKey < 75) { e.preventDefault(); return; }
  if (key) lastKey = Date.now();
  if (typing) {
    if (key === 'left' || key === 'right' || !key || key === 'channelup' || key === 'channeldown') return;
    e.preventDefault();
    if (key === 'back') { if (!e.repeat) App.back(); return; }
    document.activeElement.blur();
    if (key === 'ok') { pressed = null; if (!App.section) Focus.move('down'); return; }
  }
  if (!key) {
    if (e.keyCode >= 48 && e.keyCode <= 57 && Player.active) { e.preventDefault(); Player.digit(e.keyCode - 48); }
    return;
  }
  e.preventDefault();
  if (key === 'back') { if (!e.repeat) App.back(); return; }
  const inPlayer = Player.active && Focus.layers[Focus.layers.length - 1] === Player.layer;
  if (key === 'ok') {
    if (e.repeat || pressed) return;
    if (inPlayer && (Player.mode === 'none' || Player.mode === 'banner' || Player.mode === 'seek')) { Player.key('ok'); return; }
    if (inPlayer) Player.key('ok');
    if (!Focus.valid()) { Focus.first(); return; }
    // The click comes with the release, so that holding OK can do something else.
    const el = Focus.el;
    pressed = { el: el };
    if (el._hold) pressed.timer = setTimeout(() => { if (pressed) { pressed.held = true; el._hold(); } }, 650);
    el.classList.add('press');
    return;
  }
  if (inPlayer && Player.key(key)) return;
  if (key === 'right' && App.section && !Focus.layers.length && Focus.el && App.nav.contains(Focus.el)) { App.pick(Focus.el); return; }
  if (['left', 'right', 'up', 'down'].indexOf(key) >= 0) { Focus.move(key); return; }
  if (key === 'stop' || key === 'red') { Player.leave(); return; }
  if (list && !list.across && key === 'channelup') list.page(-1);
  if (list && !list.across && key === 'channeldown') list.page(1);
  if (key === 'yellow' && !Focus.layers.length && Screens.active && Screens.active.yellow) Screens.active.yellow();
});
document.addEventListener('keyup', e => {
  Focus.release();
  if (KEYS[e.keyCode] !== 'ok' || !pressed) return;
  const p = pressed;
  pressed = null;
  clearTimeout(p.timer);
  p.el.classList.remove('press');
  if (!p.held && document.body.contains(p.el) && Focus.el === p.el && p.el._click) p.el._click();
});

// The Magic Remote's pointer. Content that scrolls under a resting pointer must not take the focus.
let pointer = { x: -1, y: -1 };
document.addEventListener('mousemove', e => {
  if (e.clientX === pointer.x && e.clientY === pointer.y) return;
  pointer = { x: e.clientX, y: e.clientY };
  const el = e.target.closest && e.target.closest('.f');
  if (el && el !== Focus.el && Focus.root.contains(el)) Focus.set(el, { pointer: true });
  if (Player.active) { if (Player.mode === 'none') Player.show('controls'); else Player.rest(); }
});
document.addEventListener('click', e => {
  const el = e.target.closest && e.target.closest('.f');
  if (!el || !Focus.root.contains(el) || (el._input && e.target === el._input)) return;
  Focus.set(el, { pointer: true });
  if (el._click) el._click();
});

// In the background the stream is closed, because another app may need the decoder and the provider's connection.
document.addEventListener('visibilitychange', () => {
  if (App.hidden()) Player.leave();
  if (!Player.active) return;
  if (App.hidden()) {
    Player.save();
    Player.resumeAt = Player.live ? 0 : Engine.position();
    Engine.stop();
  } else Player.load(Player.resumeAt);
});
setInterval(App.tick, 5000);
App.boot();
