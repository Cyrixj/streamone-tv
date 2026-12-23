'use strict';
function button(title, action, cls) {
  const el = h('div.btn.f' + (cls ? '.' + cls : ''), null, title);
  el._click = action;
  return el;
}
function tag(textValue) { return textValue ? h('span.tag', null, textValue) : null; }
function spinner(label) { return h('div.center', null, h('div.spinner'), h('p', null, label)); }
function problem(error, retry) {
  return h('div.center', null, h('p', null, error && ERRORS[error.code] || ERRORS.connection), button('Try again', retry));
}

/// A small window with a list of choices: [{name, on, choose}].
function choose(title, options) {
  const box = h('div.dialog', null, h('h2', null, title));
  const wrap = h('div.layer', null, box);
  const layer = Focus.push(wrap, () => close());
  const close = () => { remove(wrap); Focus.pop(layer); };
  let first = null;
  options.forEach(o => {
    const b = button([h('span', null, o.name), o.on ? icon('check') : null], () => { close(); o.choose(); }, 'wide');
    if (o.on || !first) first = b;
    box.appendChild(b);
  });
  document.getElementById('layers').appendChild(wrap);
  Focus.set(first);
}
function confirmBox(title, message, yes, action) {
  const box = h('div.dialog', null, h('h2', null, title), message ? h('p', null, message) : null);
  const wrap = h('div.layer', null, box);
  const layer = Focus.push(wrap, () => close());
  const close = () => { remove(wrap); Focus.pop(layer); };
  const no = button('Cancel', close, 'wide');
  add(box, [button(yes, () => { close(); action(); }, 'wide'), no]);
  document.getElementById('layers').appendChild(wrap);
  Focus.set(no);
}

/// A text field. The TV opens its keyboard when the field is selected with OK.
function field(label, value, options) {
  const o = options || {};
  const input = h('input', { type: o.secret ? 'password' : 'text', value: value || '', placeholder: o.hint || '', spellcheck: false, autocomplete: 'off' });
  input.setAttribute('autocapitalize', 'none');
  input.tabIndex = -1;
  const el = h('div.field.f' + (o.cls ? '.' + o.cls : ''), null, label ? h('label', null, label) : null, input);
  el._input = input;
  el._click = () => { input.focus(); input.setSelectionRange(input.value.length, input.value.length); };
  input.addEventListener('focus', () => { el.classList.add('typing'); if (Focus.el !== el) Focus.set(el); });
  input.addEventListener('blur', () => { el.classList.remove('typing'); if (o.done) o.done(input.value); });
  if (o.input) input.addEventListener('input', () => o.input(input.value));
  return el;
}

const Screens = {};

Screens.login = function (root, notice) {
  const saved = Store.get('login', null) || {};
  let remember = true, busy = false;
  const message = h('p.error', null, notice || '');
  const server = field('Server URL', saved.server, { hint: 'http://provider.example:8080', done: split });
  const user = field('Username', saved.username, { hint: 'Provider username' });
  const pass = field('Password', saved.password, { hint: 'Provider password', secret: true });
  const keep = button('', () => { remember = !remember; draw(); }, 'wide');
  const go = button('Connect', connect, 'wide');
  function draw() { empty(keep); add(keep, [h('span', null, 'Remember login on this TV'), h('span.value', null, remember ? 'On' : 'Off')]); }
  /// An M3U link from the provider holds all three.
  function split() {
    const link = parseProviderLink(server._input.value);
    if (!link) return;
    server._input.value = link.server;
    user._input.value = link.username;
    pass._input.value = link.password;
  }
  function connect() {
    if (busy) return;
    split();
    const login = { server: parseServer(server._input.value), username: user._input.value.trim(), password: pass._input.value };
    if (!login.server) { message.textContent = ERRORS.address; Focus.set(server); return; }
    if (!login.username) { message.textContent = 'Enter your username.'; Focus.set(user); return; }
    if (!login.password) { message.textContent = 'Enter your password.'; Focus.set(pass); return; }
    busy = true;
    message.textContent = '';
    go.textContent = 'Connecting…';
    new Xtream(login).authenticate().then(api => {
      if (remember) Store.set('login', login); else Store.drop('login');
      App.start(api);
    }).catch(e => { busy = false; go.textContent = 'Connect'; message.textContent = ERRORS[e.code] || ERRORS.connection; });
  }
  draw();
  root.appendChild(h('div.login.panel', null, logo(76), h('p.sub', null, 'Connect your TV provider'), server, user, pass, keep,
    h('p.hint', null, 'An M3U link with a username and password also works. Put it in the server field.'), message, go));
  Focus.set(saved.server ? go : server);
};

/// Title, facts and description over the picture. The text changes with a short fade.
class Hero {
  constructor(cls) {
    this.el = h('div.hero' + (cls ? '.' + cls : ''));
    this.key = '';
  }
  set(o) {
    const key = JSON.stringify(o);
    if (key === this.key) return;
    this.key = key;
    clearTimeout(this.timer);
    const first = !this.el.firstChild;
    this.el.classList.add('swap');
    this.timer = setTimeout(() => {
      const el = empty(this.el);
      add(el, [o.kicker ? h('p.kicker', null, o.kicker) : null, h('h1', null, o.title), o.meta ? h('p.meta', null, o.meta) : null,
        o.part >= 0 ? h('div.hline', null, h('span', null, o.start), h('div.progress', null, h('div', { style: 'width:' + clamp(o.part, 0, 1) * 100 + '%' })), h('span', null, o.end)) : null,
        o.plot ? h('p.plot', null, o.plot) : null, o.next ? h('p.next', null, o.next) : null]);
      el.classList.remove('swap');
    }, first ? 0 : 110);
  }
}
function factLine(d, item) {
  const rating = d && d.rating || item && item.rating;
  return [d && d.date ? String(d.date).slice(0, 4) : null, d && d.genre, d && d.runtime, rating && Number(rating) !== 0 ? '★ ' + rating : null].filter(t => t).join('  ·  ');
}

/// Follows the focus: the text at once, the picture and the description when the focus rests.
class Follower {
  constructor(hero, alive) {
    this.hero = hero;
    this.alive = alive;
    this.turn = 0;
  }
  rest(action) {
    const mine = ++this.turn;
    clearTimeout(this.timer);
    this.timer = setTimeout(() => { if (this.alive() && !Player.active) action(() => mine === this.turn && this.alive() && !Focus.layers.length); }, Focus.held ? 260 : 60);
  }
  media(kind, item, kicker) {
    const lib = App.library;
    this.rest(still => {
      const known = lib.facts[kind + ':' + item.id], name = item.title || item.name;
      const draw = d => this.hero.set({ kicker: kicker, title: name, meta: factLine(d, item), plot: d && d.plot });
      if (known && known.ready) { draw(known.ready); Scene.show({ image: known.ready.backdrop, poster: item.art }); return; }
      draw(null);
      setTimeout(() => {
        if (!still()) return;
        lib.details(kind, item).then(d => { if (still()) { draw(d); Scene.show({ image: d.backdrop, poster: item.art || d.art }); } },
          () => { if (still()) Scene.show({ poster: item.art }); });
      }, 240);
    });
  }
  channel(c, kicker) {
    const lib = App.library;
    this.rest(still => {
      const p = Names.split(c.name);
      const draw = list => {
        const now = Library.current(list), next = Library.next(list);
        this.hero.set(now ? { kicker: kicker, title: now.title, meta: p.name + (p.tag ? '  ·  ' + p.tag : ''), start: clockText(now.start), end: clockText(now.end), part: (Date.now() - now.start) / (now.end - now.start), plot: now.summary, next: next ? 'Next: ' + next.title : null }
          : { kicker: kicker, title: p.name, meta: p.tag || '', plot: list ? 'No programme information' : '' });
      };
      draw(lib.known(c));
      if (c.art) Logos.load(c.art).then(l => { if (still()) Scene.show({ color: l && l.style && soft(l.style.accent || l.style.tile) || soft(Logos.placeholder(p.name)[0]) }); });
      else Scene.show({ color: soft(Logos.placeholder(p.name)[0]) });
      lib.programmes(c).then(list => { if (list && still()) draw(list); });
    });
  }
}
/// A channel's color as a dim light.
function soft(color) {
  let c = /^rgb\((\d+),\s*(\d+),\s*(\d+)\)/.exec(color);
  if (c) c = c.slice(1).map(Number);
  else {
    const hex = color.slice(1);
    c = hex.length === 3 ? hex.split('').map(x => parseInt(x + x, 16)) : [0, 2, 4].map(i => parseInt(hex.substr(i, 2), 16));
  }
  return 'rgba(' + c.join(',') + ',.36)';
}

function shelf(title, live, options) {
  const list = new VList({
    horizontal: true, pace: 120, size: live ? 252 : 222, side: 8, pad: 8, margin: .5, cls: live ? 'channels' : 'posters', glide: live ? 'ring.wide' : 'ring.tall',
    render: item => live
      ? h('div.hchannel', null, channelTile(Names.split(item.name).name, item.art, 'home'), h('span', null, Names.display(item.name)))
      : poster(item, item.progress ? h('div.progress', null, h('div', { style: 'width:' + item.progress * 100 + '%' })) : null),
    select: options.select, focus: options.focus, leave: options.leave
  });
  const el = h('div.shelf', null, h('h2', null, title), list.el);
  return {
    el: el, list: list,
    update(items) {
      const ids = items.map(i => i.id + (i.progress || '')).join();
      if (ids === this.ids) { list.items = items; return; }
      this.ids = ids;
      const had = Focus.el && Focus.el._list === list, at = clamp(list.index, 0, items.length - 1);
      list.set(items, at);
      if (had) list.go(at);
    }
  };
}

Screens.home = function (root) {
  const lib = App.library, data = App.data;
  const hero = new Hero(), rows = h('div.rows'), page = h('div.homepage', null, hero.el, h('div.rowview', null, rows));
  root.appendChild(page);
  const alive = () => document.body.contains(page);
  const follow = new Follower(hero, alive);
  const saved = Store.get(data.key + 'home', {});
  let current = null;
  const slots = [
    { key: 'recent', title: 'Recently Watched', live: true }, { key: 'continue', title: 'Continue Watching' }, { key: 'favLive', title: 'Favorite Channels', live: true },
    { key: 'addedMovies', title: 'Recently Added Movies' }, { key: 'addedSeries', title: 'Recently Added Series' },
    { key: 'favMovies', title: 'Favorite Movies' }, { key: 'favSeries', title: 'Favorite Series' }
  ];
  const browse = button([icon('tv'), h('span', null, 'Browse Live TV')], () => App.show('live', { focus: true }));
  const start = h('div.shelf.first', null, browse);
  rows.appendChild(start);
  const shown = () => slots.filter(s => s.view);
  function place(jump) {
    const y = current ? current.view.el.offsetTop : 0;
    rows.style.transition = jump ? 'none' : '';
    rows.style.transform = 'translate3d(0,' + -y + 'px,0)';
    shown().forEach(s => s.view.el.classList.toggle('past', !!current && s.view.el.offsetTop < y));
  }
  function step(slot, by) {
    const list = shown(), next = list[list.indexOf(slot) + by];
    if (next) next.view.list.enter();
    return true;
  }
  function put(key, items) {
    const slot = slots.filter(s => s.key === key)[0];
    if (!alive()) return;
    if (!items.length) {
      if (slot.view && !(Focus.el && Focus.el._list === slot.view.list)) { remove(slot.view.el); slot.view = null; if (current === slot) current = null; place(true); }
      return;
    }
    if (!slot.view) {
      slot.view = shelf(slot.title, slot.live, {
        select: (item, i) => open(slot, item, i),
        focus: item => {
          if (current !== slot) { current = slot; place(); }
          if (slot.live) follow.channel(item, slot.title); else follow.media(item.kind, item, item.progress ? 'Continue Watching' : slot.title);
        },
        leave: { up: () => step(slot, -1), down: () => step(slot, 1), left: () => App.toRail() }
      });
      const after = slots.slice(slots.indexOf(slot) + 1).filter(s => s.view)[0];
      rows.insertBefore(slot.view.el, after ? after.view.el : null);
    }
    slot.view.update(items);
    remove(start);
    place(true);
    saved[key] = items;
    clearTimeout(Screens.saving);
    Screens.saving = setTimeout(() => Store.set(data.key + 'home', saved), 1500);
    if (slot !== shown()[0]) return;
    if (App.pendingFocus) App.ready();
    // A better first row has arrived, and the viewer has not touched anything yet.
    else if (current && current !== slot && lastKey <= App.shownAt && !Focus.layers.length) slot.view.list.enter();
  }
  function open(slot, item, i) {
    if (slot.live) App.play(slot.view.list.items, i, { live: true, group: slot.title, onclose: () => load() });
    else details(item.kind, item, !!item.progress, () => load());
  }
  Screens.active = { enter: () => { const s = current && current.view ? current : shown()[0]; if (s) s.view.list.enter(); else Focus.set(browse); } };

  function load() {
    const history = kind => data.history.filter(r => r.kind === kind);
    const continuing = data.history.filter(r => r.kind !== 'live' && r.duration > 0 && r.duration - r.position > 20 && r.position > 10).slice(0, 24);
    const found = {}, titleOf = r => r.kind === 'series' ? r.parent : r.id.slice(7);
    const media = (kind, added, favorite) => lib.added(kind).then(items => { put(added, items); return lib.pick(kind, data.favorites[kind].slice(0, 24)); })
      .then(items => { put(favorite, items); return lib.pick(kind, continuing.filter(r => r.kind === kind).map(titleOf)); })
      .then(items => {
        items.forEach(i => { found[kind + ':' + i.id] = i; });
        if (kind === 'series' || !continuing.some(r => r.kind === 'series')) {
          put('continue', continuing.map(r => {
            const item = found[r.kind + ':' + titleOf(r)];
            return item && Object.assign({}, item, { title: item.name, name: r.title, progress: r.position / r.duration, episode: r.kind === 'series' ? r.id.slice(7) : null });
          }).filter(i => i));
        }
      });
    return lib.pick('live', history('live').slice(0, 24).map(r => r.id.slice(5))).then(items => {
      put('recent', items.filter(i => !Names.isSeparator(i.name)));
      return lib.pick('live', data.favorites.live.slice(0, 24));
    }).then(items => put('favLive', items))
      // One large list after the other, because a TV is slow with two at the same time.
      .catch(() => {}).then(() => alive() && media('movies', 'addedMovies', 'favMovies'))
      .catch(() => {}).then(() => alive() && media('series', 'addedSeries', 'favSeries'))
      .catch(() => {}).then(() => { if (alive() && App.pendingFocus) App.ready(); });
  }
  hero.set({ kicker: '', title: 'StreamNit', plot: 'Live TV, movies and series from your provider.' });
  // What Home showed last time is there at once, and changes when the provider has answered.
  slots.forEach(s => {
    const items = (saved[s.key] || []).filter(i => i && !data.hidden[s.live ? 'live' : i.kind][i.category]);
    if (items.length) put(s.key, items);
  });
  load();
};

function channelRow(item) {
  if (Names.isSeparator(item.name)) return h('div.heading', null, item.name.replace(/#/g, '').trim());
  const p = Names.split(item.name), info = h('div.now', null, ' ');
  const on = Player.behind && Player.kept === item.id;
  const el = h('div.channel' + (on ? '.on' : ''), null, channelTile(p.name, item.art, 'row'),
    h('div.ctext', null, h('div.cname', null, h('strong', null, p.name), tag(p.tag)), info),
    App.data.isFavorite('live', item.id) ? icon('heartFill') : null, on ? icon('bars') : null);
  el._info = info;
  const known = App.library.known(item);
  if (known) drawNow(info, known);
  return el;
}
function drawNow(info, list) {
  const now = Library.current(list);
  info.textContent = now ? now.title : 'No programme information';
}
function groupRow(name, iconName, selected) {
  const p = Names.split(name, true), code = Names.code(name);
  return h('div.cat' + (selected ? '.sel' : ''), null, code ? h('b.code.' + code, null, code) : icon(iconName), h('span', null, p.name), tag(p.tag));
}

/// A page with a drawer of groups at the left. Left opens it, and choosing a group closes it.
/// o: {memory, kind, fixed, load(id), show(items), enter()}
function browser(root, o) {
  const lib = App.library, memory = o.memory;
  let groups = o.fixed, turn = 0, filled = false;
  const main = h('div.bmain'), title = h('div.ctitle');
  const list = new VList({
    size: 70, pad: 10, side: 10, cls: 'cats', glide: 'cream.cat-glide', skip: g => g.heading,
    render: g => g.heading ? h('div.cathead', null, g.name) : groupRow(g.name, g.icon, g.id === memory.group),
    select: g => { memory.group = g.id; memory.item = null; list.refresh(); load(true); },
    leave: { left: () => App.toRail(), right: () => close() }
  });
  const page = h('div.browse' + (o.cls ? '.' + o.cls : ''), null, main, h('div.drawer', null, list.el));
  root.appendChild(page);
  const alive = () => document.body.contains(page);
  const at = () => Math.max(0, groups.map(g => g.id).indexOf(memory.group));
  function open() { page.classList.add('open'); list.go(at(), true); return true; }
  function close() {
    if (!filled) return true;
    page.classList.remove('open');
    o.enter();
    return true;
  }
  function name() { const g = groups[at()]; return g ? Names.display(g.name) : ''; }
  function load(move) {
    const mine = ++turn;
    const p = Names.split(name(), true);
    empty(title);
    add(title, [h('strong', null, p.name), tag(p.tag)]);
    if (!move) o.wait();
    o.load(memory.group).then(items => {
      if (mine !== turn || !alive()) return;
      filled = items.length > 0;
      o.show(items);
      if (!filled && App.pendingFocus) { App.pendingFocus = false; open(); return; }
      if (App.pendingFocus) App.ready();
      else if (move && Focus.el && Focus.el._list === list) close();
    }, e => {
      if (mine !== turn || !alive()) return;
      filled = false;
      o.failed(e, () => load(move));
      App.pendingFocus = false;
      if (move && Focus.el && Focus.el._list === list) return;
      Focus.set(main.querySelector('.btn'));
    });
  }
  list.set(groups, at());
  load();
  lib.categories(o.kind).then(found => {
    if (!alive()) return;
    groups = o.fixed.concat({ heading: true, name: 'My Playlist' }, found.map(c => ({ id: c.id, name: c.name, icon: 'list' })));
    if (!groups.some(g => g.id === memory.group)) { memory.group = '__all__'; load(); }
    const had = Focus.el && Focus.el._list === list, id = had ? list.items[list.index].id : null;
    list.set(groups, at());
    if (had) list.go(Math.max(0, groups.map(g => g.id).indexOf(id)));
    const p = Names.split(name(), true);
    empty(title);
    add(title, [h('strong', null, p.name), tag(p.tag)]);
  }).catch(() => {});
  return { main: main, title: title, open: open, name: name, alive: alive, enter: () => { if (page.classList.contains('open') && !filled) list.enter(); else { page.classList.remove('open'); if (filled) o.enter(); else open(); } } };
}
const FIXED = {
  recent: { id: '__recent__', name: 'Recently Watched', icon: 'clock' }, favorites: { id: '__favorites__', name: 'Favorites', icon: 'heart' }, added: { id: '__added__', name: 'Recently Added', icon: 'clock' }
};
function loadGroup(kind, id) {
  const lib = App.library, data = App.data;
  if (id === '__recent__') return lib.pick('live', data.history.filter(r => r.kind === 'live').map(r => r.id.slice(5)));
  if (id === '__favorites__') return lib.pick(kind, data.favorites[kind]);
  if (id === '__added__') return lib.added(kind, 100);
  return lib.items(kind, id === '__all__' ? null : id);
}

Screens.live = function (root) {
  const lib = App.library, data = App.data, compact = Prefs.get('compact');
  const memory = App.memory.live = App.memory.live || { group: '__all__', item: null };
  let channels = [], query = '', guideTimer = 0;
  const body = h('div.cbody'), hero = new Hero('side');
  const search = field('', '', { hint: 'Search', cls: 'small', input: v => { query = v.toLowerCase().trim(); filter(); } });
  const list = new VList({
    size: compact ? 86 : 104, pad: 12, side: 12, ahead: 4, cls: 'rows' + (compact ? '.compact' : ''), glide: 'cream.row-glide', skip: c => Names.isSeparator(c.name),
    render: channelRow,
    focus: c => { memory.item = c.id; follow.channel(c, Player.behind && Player.kept === c.id ? 'Playing now' : 'On now'); },
    select: (c, i) => App.play(list.items, i, { live: true, behind: true, group: view.name(), onclose: item => {
      memory.item = item.id;
      const k = list.items.map(x => x.id).indexOf(item.id);
      list.refresh();
      if (k >= 0) list.go(k, true); else list.enter();
    } }),
    hold: c => favorite(c),
    shown: () => { clearTimeout(guideTimer); guideTimer = setTimeout(guide, 260); },
    leave: { left: () => view.open() }
  });
  const view = browser(root, {
    kind: 'live', memory: memory, cls: 'livepage',
    fixed: (data.history.some(r => r.kind === 'live') ? [FIXED.recent] : []).concat(FIXED.favorites, { id: '__all__', name: 'All Live Streams', icon: 'all' }, FIXED.added),
    load: id => loadGroup('live', id), enter: () => list.enter(),
    wait: () => { if (!lib.all.live) empty(body).appendChild(spinner('Loading channels…')); },
    failed: (e, again) => { empty(body).appendChild(problem(e, again)); },
    show: items => { channels = items; query = ''; search._input.value = ''; filter(); }
  });
  add(view.main, [h('div.chead', null, icon('back2'), view.title, search), body, hero.el]);
  const follow = new Follower(hero, view.alive);
  function favorite(c) { toast(data.toggleFavorite('live', c.id) ? 'Added to favorites' : 'Removed from favorites'); list.refresh(); }
  function guide() {
    if (!document.body.contains(list.el) || Player.active) return;
    Object.keys(list.nodes).map(Number).sort((a, b) => b - a).forEach(i => {
      const node = list.nodes[i];
      if (!node._info || node._asked) return;
      node._asked = true;
      lib.programmes(list.items[i]).then(p => { if (p) drawNow(node._info, p); else node._asked = false; });
    });
  }
  function filter() {
    const shown = query ? channels.filter(c => !Names.isSeparator(c.name) && c.name.toLowerCase().indexOf(query) >= 0) : channels;
    empty(body);
    if (!shown.length) { body.appendChild(h('div.center', null, h('p', null, query ? 'No channels match your search.' : 'No channels in this group.'))); return; }
    body.appendChild(list.el);
    const at = memory.item ? shown.map(c => c.id).indexOf(memory.item) : -1;
    list.set(shown, at >= 0 ? at : undefined);
  }
  Player.onleave = () => { if (document.body.contains(list.el)) list.refresh(); };
  Screens.active = { enter: view.enter, yellow: () => { const f = Focus.el; if (f && f._list === list) favorite(list.items[f._index]); } };
};

function library(kind) {
  return function (root, options) {
    const data = App.data, word = kind === 'movies' ? 'Movies' : 'Series';
    const memory = App.memory[kind] = App.memory[kind] || { group: '__all__' };
    let items = [], query = '';
    const body = h('div.mbody'), hero = new Hero('low');
    const search = field('', '', { hint: 'Search', cls: 'small', input: v => { query = v.toLowerCase().trim(); filter(); } });
    const grid = new VList({
      size: 396, pace: 200, cross: 278, cols: 6, side: 12, pad: 12, ahead: 2, align: 'start', cls: 'grid', glide: 'ring.tall2',
      render: item => poster(item, data.isFavorite(kind, item.id) ? icon('heartFill') : null),
      focus: item => { memory.item = item.id; follow.media(kind, item, view.name()); },
      select: item => details(kind, item, false, () => grid.refresh()),
      hold: item => { toast(data.toggleFavorite(kind, item.id) ? 'Added to favorites' : 'Removed from favorites'); grid.refresh(); },
      leave: { left: () => view.open() }
    });
    const view = browser(root, {
      kind: kind, memory: memory, cls: 'mediapage', fixed: [FIXED.favorites, { id: '__all__', name: 'All ' + word, icon: 'all' }, FIXED.added],
      load: id => loadGroup(kind, id), enter: () => grid.enter(),
      wait: () => { empty(body).appendChild(spinner('Loading ' + word.toLowerCase() + '…')); },
      failed: (e, again) => { empty(body).appendChild(problem(e, again)); },
      show: result => { items = result; query = ''; search._input.value = ''; filter(); }
    });
    add(view.main, [hero.el, search, body]);
    const follow = new Follower(hero, view.alive);
    function filter() {
      const shown = query ? items.filter(i => i.name.toLowerCase().indexOf(query) >= 0) : items;
      empty(body);
      if (!shown.length) { body.appendChild(h('div.center', null, h('p', null, query ? 'Nothing matches your search.' : 'Nothing in this group.'))); return; }
      body.appendChild(grid.el);
      const at = memory.item ? shown.map(i => i.id).indexOf(memory.item) : -1;
      grid.set(shown, at >= 0 ? at : undefined);
    }
    Screens.active = { enter: view.enter, yellow: () => { const f = Focus.el; if (f && f._list === grid) f._hold(); } };
  };
}
Screens.movies = library('movies');
Screens.series = library('series');

/// The page of a film or a series, on top of the library.
function details(kind, item, resume, onclose) {
  const lib = App.library, data = App.data;
  const page = h('div.details.scroll'), wrap = h('div.layer.full', null, page);
  Scene.push();
  document.body.classList.add('detail');
  const layer = Focus.push(wrap, () => close());
  const alive = () => document.body.contains(wrap);
  function close() {
    remove(wrap);
    document.body.classList.remove('detail');
    Scene.pop();
    if (onclose) onclose();
    Focus.pop(layer);
    if (!Focus.valid()) App.enter();
  }
  const name = item.title || item.name;
  const art = h('div.dart', null, poster({ name: name, art: item.art }));
  const meta = h('p.meta'), plot = h('p.plot'), people = h('p.people'), actions = h('div.buttons.group'), more = h('div.episodes');
  const heart = button('', () => { data.toggleFavorite(kind, item.id); drawHeart(); });
  function drawHeart() { const on = data.isFavorite(kind, item.id); empty(heart); add(heart, [icon(on ? 'heartFill' : 'heart'), h('span', null, on ? 'Remove favorite' : 'Add to favorites')]); }
  drawHeart();
  Scene.show({ poster: item.art });
  add(page, [h('div.dtop', null, art, h('div.dtext', null, h('h1', null, name), meta, plot, people, actions)), more]);
  document.getElementById('layers').appendChild(wrap);

  function describe(d) {
    meta.textContent = [d.genre, d.date, d.rating && Number(d.rating) !== 0 ? '★ ' + d.rating : null, d.runtime].filter(t => t).join('  ·  ');
    plot.textContent = d.plot || '';
    people.textContent = [d.director ? 'Directed by ' + d.director : null, d.cast ? 'With ' + d.cast : null].filter(t => t).join('  ·  ');
    Scene.show({ image: d.backdrop, poster: item.art || d.art });
  }
  function movieButtons() {
    empty(actions);
    const at = data.resumeAt('movies:' + item.id);
    const film = Object.assign({}, item, { name: name });
    const play = start => App.play([film], 0, { startAt: start, onclose: () => { if (alive()) movieButtons(); } });
    const first = button([icon('play'), h('span', null, at ? 'Continue from ' + durationText(at) : 'Play')], () => play(at));
    add(actions, [first, at ? button('Play from the beginning', () => play(0)) : null, heart]);
    Focus.set(first);
  }
  if (kind === 'movies') {
    movieButtons();
    lib.details('movies', item).then(d => { if (alive()) describe(d); }, () => {});
    if (resume) actions.querySelector('.f')._click();
    return;
  }

  actions.appendChild(heart);
  Focus.set(heart);
  more.appendChild(spinner('Loading episodes…'));
  function load() {
    lib.details('series', item).then(d => {
      if (!alive()) return;
      describe(d);
      const seasons = d.seasons.filter(s => s.episodes.length);
      if (!seasons.length) { empty(more).appendChild(h('p.sub', null, 'This series has no episodes yet.')); return; }
      const all = seasons.reduce((list, s) => list.concat(s.episodes), []);
      const watched = e => { const r = data.record('series:' + e.id); return !!r && r.duration > 0 && r.duration - r.position <= 20; };
      const wanted = () => {
        const last = data.history.filter(r => r.kind === 'series' && r.parent === item.id)[0];
        const i = last ? all.map(e => 'series:' + e.id).indexOf(last.id) : -1;
        if (i >= 0) return watched(all[i]) && i + 1 < all.length ? i + 1 : i;
        return 0;
      };
      let season = seasons.filter(s => s.episodes.indexOf(all[wanted()]) >= 0)[0];
      const play = e => App.play(all, all.indexOf(e), { title: name, parent: item.id, onclose: () => { if (alive()) { draw(); head(); } } });
      const label = e => 'S' + e.season + (e.number ? ' E' + e.number : '');
      const start = button('', () => play(all[wanted()]));
      function head() { const e = all[wanted()]; empty(start); add(start, [icon('play'), h('span', null, (data.resumeAt('series:' + e.id) ? 'Continue ' : 'Play ') + label(e))]); }
      head();
      const tabs = h('div.tabs.group'), list = h('div');
      function draw() {
        const key = Focus.el && Focus.el._episode, tab = Focus.el && Focus.el._season;
        empty(tabs);
        seasons.forEach(s => { const b = button(s.name, () => { season = s; draw(); }, s === season ? 'tab.sel' : 'tab'); b._season = s; tabs.appendChild(b); });
        empty(list);
        season.episodes.forEach(e => {
          const r = data.record('series:' + e.id), part = r && r.duration ? r.position / r.duration : 0;
          const row = h('div.episode.f', null, h('b', null, e.number || '–'), h('div.etext', null, h('strong', null, e.title), h('p', null, [e.duration, e.plot].filter(t => t).join('  ·  '))),
            watched(e) ? icon('check') : part > 0.01 ? h('div.progress', null, h('div', { style: 'width:' + part * 100 + '%' })) : null);
          row._episode = e.id;
          row._click = () => play(e);
          list.appendChild(row);
        });
        const same = Array.prototype.filter.call(more.querySelectorAll('.f'), f => (key && f._episode === key) || (tab && f._season === tab))[0];
        if (same) Focus.set(same, { pointer: true });
      }
      empty(more);
      add(more, [seasons.length > 1 ? tabs : h('h2', null, seasons[0].name), list]);
      draw();
      const had = Focus.el === heart;
      actions.insertBefore(start, heart);
      if (had) Focus.set(start);
      if (resume && item.episode) { const e = all.filter(x => x.id === item.episode)[0]; if (e) play(e); }
    }, e => { if (alive()) empty(more).appendChild(problem(e, () => { empty(more).appendChild(spinner('Loading episodes…')); Focus.set(heart); load(); })); });
  }
  load();
}

/// The guide: channels below each other, and their programmes along the time.
Screens.guide = function (root) {
  const lib = App.library, SCALE = 440 / 3600000, WIDTH = 1310;
  const memory = App.memory.guide = App.memory.guide || { group: '__all__', item: null };
  const base = Math.floor(Date.now() / 1800000) * 1800000;
  let shift = 0, focusTime = Date.now(), timer = 0, chosen = null;
  const hero = new Hero('low'), body = h('div.gbody'), times = h('div.gmove');
  for (let i = 0; i < 24; i++) times.appendChild(h('span', { style: 'left:' + i * 220 + 'px' }, clockText(base + i * 1800000)));
  const nowLine = h('div.gnow'), nowBox = h('div.gmove', null, nowLine);
  const programmesOf = c => (lib.known(c) || []).filter(p => p.end > base);
  const picked = c => {
    const all = programmesOf(c);
    return all.filter(p => p.start <= focusTime && focusTime < p.end)[0] || all.filter(p => p.start > focusTime)[0] || all[all.length - 1] || null;
  };
  function fill(node, c) {
    const track = empty(node._track), known = lib.known(c);
    if (!known) return;
    const all = programmesOf(c);
    if (!all.length) { track.appendChild(h('div.gblock.none', { style: 'left:0;width:5200px' }, h('strong', null, 'No programme information'))); return; }
    const now = Date.now();
    all.forEach(p => {
      const left = Math.max(0, (p.start - base) * SCALE), block = h('div.gblock' + (p.start <= now && now < p.end ? '.live' : ''), { style: 'left:' + left + 'px;width:' + Math.max(24, (p.end - base) * SCALE - left - 6) + 'px' },
        h('strong', null, p.title), h('small', null, clockText(p.start) + ' – ' + clockText(p.end)));
      block._programme = p;
      track.appendChild(block);
    });
  }
  function mark(node, on) {
    const p = on ? chosen : null;
    Array.prototype.forEach.call(node._track ? node._track.children : [], b => b.classList.toggle('on', on && (b._programme === p || !b._programme)));
  }
  function move() {
    const to = 'translate3d(' + -shift + 'px,0,0)';
    times.style.transform = nowBox.style.transform = to;
    Object.keys(list.nodes).forEach(k => { if (list.nodes[k]._track) list.nodes[k]._track.style.transform = to; });
  }
  function describe(c) {
    const p = Names.split(c.name), x = chosen;
    follow.rest(() => {
      hero.set(x ? { kicker: p.name, title: x.title, meta: clockText(x.start) + ' – ' + clockText(x.end), plot: x.summary } : { kicker: '', title: p.name, meta: p.tag, plot: lib.known(c) ? 'No programme information' : '' });
      const tint = s => { if (view.alive() && !Player.active) Scene.show({ color: soft(s) }); };
      if (c.art) Logos.load(c.art).then(l => tint(l && l.style && (l.style.accent || l.style.tile) || Logos.placeholder(p.name)[0])); else tint(Logos.placeholder(p.name)[0]);
    });
  }
  const list = new VList({
    size: 96, pad: 6, side: 12, ahead: 4, cls: 'guide', skip: c => Names.isSeparator(c.name),
    render: c => {
      if (Names.isSeparator(c.name)) return h('div.heading', null, c.name.replace(/#/g, '').trim());
      const p = Names.split(c.name), track = h('div.gmove', { style: 'transform:translate3d(' + -shift + 'px,0,0)' });
      const node = h('div.grow', null, h('div.gcell', null, channelTile(p.name, c.art, 'small'), h('span', null, p.name)), h('div.gtrack', null, track));
      node._track = track;
      fill(node, c);
      return node;
    },
    focus: c => {
      memory.item = c.id;
      Object.keys(list.nodes).forEach(k => mark(list.nodes[k], false));
      chosen = picked(c);
      mark(Focus.el, true);
      describe(c);
    },
    move: (dir, c) => {
      if (dir !== 'left' && dir !== 'right') return false;
      const all = programmesOf(c), next = all[all.indexOf(chosen) + (dir === 'right' ? 1 : -1)];
      if (!next) return dir === 'right';
      chosen = next;
      const now = Date.now();
      focusTime = next.start <= now && now < next.end ? now : next.start + 60000;
      const left = Math.max(0, (next.start - base) * SCALE), right = (next.end - base) * SCALE;
      if (left < shift + 20) shift = Math.max(0, left - 110);
      else if (Math.min(right, left + 420) > shift + WIDTH) shift = left - 330;
      move();
      mark(Focus.el, true);
      describe(c);
      return true;
    },
    select: (c, i) => App.play(list.items, i, { live: true, behind: true, group: view.name(), onclose: item => { const k = list.items.map(x => x.id).indexOf(item.id); if (k >= 0) list.go(k, true); else list.enter(); } }),
    shown: () => { clearTimeout(timer); timer = setTimeout(ask, 220); },
    leave: { left: () => view.open() }
  });
  function ask() {
    if (!view.alive() || Player.active) return;
    Object.keys(list.nodes).map(Number).sort((a, b) => b - a).forEach(i => {
      const node = list.nodes[i], c = list.items[i];
      if (!node._track || node._asked) return;
      node._asked = true;
      lib.programmes(c).then(p => {
        if (!p) { node._asked = false; return; }
        if (list.nodes[i] !== node) return;
        fill(node, c);
        if (Focus.el === node) { chosen = picked(c); mark(node, true); describe(c); }
      });
    });
  }
  const view = browser(root, {
    kind: 'live', memory: memory, cls: 'guidepage', fixed: [FIXED.favorites, { id: '__all__', name: 'All Channels', icon: 'all' }],
    load: id => loadGroup('live', id), enter: () => list.enter(),
    wait: () => { empty(body).appendChild(spinner('Loading channels…')); },
    failed: (e, again) => { empty(body).appendChild(problem(e, again)); },
    show: items => {
      empty(body);
      if (!items.length) { body.appendChild(h('div.center', null, h('p', null, 'No channels in this group.'))); return; }
      add(body, [h('div.gtimes', null, times), h('div.gnowbox', null, nowBox), list.el]);
      nowLine.style.left = (Date.now() - base) * SCALE + 'px';
      const at = memory.item ? items.map(c => c.id).indexOf(memory.item) : -1;
      list.set(items, at >= 0 ? at : undefined);
    }
  });
  const follow = new Follower(hero, view.alive);
  add(view.main, [hero.el, body]);
  Screens.active = { enter: view.enter };
};

Screens.search = function (root) {
  const memory = App.memory.search = App.memory.search || { query: '' };
  const results = h('div.results');
  let timer = 0, turn = 0;
  const input = field('', memory.query, { hint: 'Channels, movies and series', cls: 'big', input: v => { clearTimeout(timer); timer = setTimeout(() => run(v), 350); } });
  const page = h('div.search.scroll', null, h('h1', null, 'Search'), input, results);
  root.appendChild(page);
  function run(query) {
    memory.query = query.trim();
    const mine = ++turn;
    empty(results);
    if (memory.query.length < 2) { results.appendChild(h('p.sub', null, 'Enter at least two letters.')); return; }
    const kinds = [['live', 'Channels'], ['movies', 'Movies'], ['series', 'Series']];
    const slots = kinds.map(k => h('div', null, h('p.sub', null, 'Searching ' + k[1].toLowerCase() + '…')));
    add(results, slots);
    let found = 0;
    kinds.reduce((chain, k, i) => chain.then(() => mine === turn && App.library.search(k[0], memory.query)).then(items => {
      if (mine !== turn || !document.body.contains(results)) return;
      empty(slots[i]);
      found += items.length;
      if (items.length) {
        const live = k[0] === 'live';
        const s = shelf(k[1], live, { leave: { left: () => App.toRail() }, select: (item, n) => { if (live) App.play(items, n, { live: true, group: 'Search' }); else details(k[0], item); } });
        slots[i].appendChild(s.el);
        s.update(items);
      }
      if (i === 2 && !found) results.appendChild(h('p.sub', null, 'Nothing found.'));
    }).catch(() => { if (mine === turn) add(empty(slots[i]), h('p.sub', null, k[1] + ' could not be loaded.')); }), Promise.resolve());
  }
  if (memory.query) run(memory.query); else results.appendChild(h('p.sub', null, 'Press OK to type.'));
  Screens.active = { enter: () => Focus.set(input) };
  App.ready();
};

Screens.settings = function (root) {
  const area = h('div.settings.scroll');
  root.appendChild(area);
  const section = (title, children) => area.appendChild(h('div.panel.section', null, h('h3', null, title), children));
  function option(title, name, values, changed) {
    const row = h('div.options.group');
    const draw = () => Array.prototype.forEach.call(row.children, (b, i) => b.classList.toggle('sel', values[i][0] === Prefs.get(name)));
    values.forEach(v => row.appendChild(button(v[1], () => { Prefs.set(name, v[0]); draw(); if (changed) changed(); }, 'tab')));
    draw();
    return h('div.option', null, h('label', null, title), row);
  }
  add(area, h('h1', null, 'Settings'));
  Screens.active = { enter: () => Focus.set(area.querySelector('.f.sel')) };
  section('Appearance', [
    option('Theme', 'theme', [['midnight', 'Midnight'], ['warmdusk', 'Warm Dusk'], ['deepocean', 'Deep Ocean']], App.theme),
    option('Startup screen', 'startup', [['home', 'Home'], ['live', 'Live TV'], ['last', 'Last used']]),
    option('Channel rows', 'compact', [[false, 'Large'], [true, 'Compact']])
  ]);
  section('Playback', [
    option('Player', 'player', [['auto', 'Automatic'], ['tv', 'TV player'], ['web', 'Web player']]),
    h('p.sub', null, 'Automatic tries the next player if one fails, and remembers what worked for each channel.'),
    button('Forget remembered players', () => { App.data.forgetPlayers(); toast('Remembered players cleared'); })
  ]);
  section('Groups', [
    h('p.sub', null, 'Choose which groups StreamNit shows.'),
    h('div.options.group', null, button('Live TV', () => manage('live')), button('Movies', () => manage('movies')), button('Series', () => manage('series')))
  ]);
  section('Account', [
    App.api.expires ? h('p.sub', null, 'Account expires on ' + new Date(App.api.expires).toLocaleDateString()) : null,
    h('div.options.group', null,
      button('Reload library', () => { App.library = new Library(App.api, App.data); App.memory = {}; Player.leave(); toast('The library will be loaded again'); }),
      button('Clear viewing data', () => confirmBox('Clear viewing data?', 'This removes favorites, history and progress for this account.', 'Clear', () => { App.data.clearViewing(); toast('Viewing data cleared'); })),
      button('Sign out', () => confirmBox('Sign out?', 'The saved login is removed from this TV.', 'Sign out', App.signOut)))
  ]);
  section('About', [h('p', null, 'StreamNit for LG TV'), h('p.sub', null, 'Version ' + App.version)]);
  App.ready();
};

function manage(kind) {
  const lib = App.library, data = App.data;
  const box = h('div.manager.panel'), wrap = h('div.layer.full', null, box);
  let changed = false;
  const layer = Focus.push(wrap, () => { remove(wrap); Focus.pop(layer); if (changed) App.memory = {}; });
  document.getElementById('layers').appendChild(wrap);
  add(box, [h('h2', null, { live: 'Live TV groups', movies: 'Movie groups', series: 'Series groups' }[kind]), spinner('Loading groups…')]);
  Focus.drop();
  lib.allCategories(kind).then(groups => {
    if (!document.body.contains(wrap)) return;
    remove(box.lastChild);
    const set = (ids, hidden) => { changed = true; data.setHidden(kind, ids, hidden); list.refresh(); };
    const list = new VList({
      size: 78, side: 10, pad: 10, cls: 'toggles', glide: 'cream.toggle-glide',
      render: g => { const row = groupRow(g.name, 'list'), off = !!data.hidden[kind][g.id]; row.classList.toggle('off', off); row.appendChild(h('span.value', null, off ? 'Hidden' : 'Shown')); return row; },
      select: g => set([g.id], !data.hidden[kind][g.id])
    });
    const ids = groups.map(g => g.id);
    add(box, [h('div.options.group', null, button('Show all', () => set(ids, false)), button('Hide all', () => set(ids, true))), list.el]);
    list.set(groups, 0);
    list.enter();
  }, e => { if (document.body.contains(wrap)) { remove(box.lastChild); const b = problem(e, () => { layer.onBack(); manage(kind); }); box.appendChild(b); Focus.first(); } });
}
