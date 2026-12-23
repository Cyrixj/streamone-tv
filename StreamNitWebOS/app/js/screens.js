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
  root.appendChild(h('div.login.panel', null, logo(84), h('p.sub', null, 'Connect your TV provider'), server, user, pass, keep,
    h('p.hint', null, 'An M3U link with a username and password also works. Put it in the server field.'), message, go));
  Focus.set(saved.server ? go : server);
};

function shelf(title, items, options) {
  const live = options.live;
  const list = new VList({
    horizontal: true, items: items, size: live ? 285 : 295, side: 12, cls: live ? 'channels' : 'posters',
    render: item => live
      ? h('div.hchannel', null, channelTile(Names.split(item.name).name, item.art, 'home'), h('span', null, Names.display(item.name)))
      : poster(item, item.progress ? h('div.progress', null, h('div', { style: 'width:' + item.progress * 100 + '%' })) : null),
    select: options.select
  });
  return { el: h('div.shelf' + (options.panel ? '.panel' : ''), null, h('h2', null, title), list.el), list: list, start: () => list.set(items) };
}

Screens.home = function (root) {
  const area = h('div.homepage.scroll');
  root.appendChild(area);
  const names = ['recent', 'addedMovies', 'continue', 'favLive', 'addedSeries', 'favMovies', 'favSeries'];
  const slots = {};
  names.forEach(n => { slots[n] = h('div'); area.appendChild(slots[n]); });
  const alive = () => document.body.contains(area);
  const put = (slot, title, items, options) => {
    if (!alive() || !items.length) return null;
    const s = shelf(title, items, options);
    empty(slots[slot]).appendChild(s.el);
    s.start();
    return s;
  };
  const lib = App.library, data = App.data;
  const openChannel = items => (item, i) => App.play(items, i, { live: true, group: 'Home', onclose: () => { if (App.section === 'home') App.show('home', { focus: true }); } });
  const openMedia = item => App.show(item.kind, { item: item });
  const browse = button([icon('tv'), h('span', null, 'Browse Live TV')], () => App.show('live', { focus: true }));
  const history = kind => data.history.filter(r => r.kind === kind);

  empty(slots.recent).appendChild(h('div.shelf.panel', null, h('h2', null, 'Recently Watched'), browse));
  // Focus moves on its own only if the viewer has not moved it.
  const takeFocus = App.pendingFocus;
  App.pendingFocus = false;
  if (takeFocus) Focus.set(browse);

  const recent = history('live').slice(0, 24).map(r => r.id.slice(5));
  lib.pick('live', recent).then(items => {
    items = items.filter(i => !Names.isSeparator(i.name));
    const had = Focus.el === browse;
    const s = put('recent', 'Recently Watched', items, { live: true, panel: true, select: openChannel(items) });
    if (s && had) s.list.enter();
    return lib.pick('live', data.favorites.live.slice(0, 24));
  }).then(items => { put('favLive', 'Favorite Channels', items, { live: true, select: openChannel(items) }); })
    // One large list after the other, because a TV is slow with two at the same time.
    .catch(() => {}).then(() => alive() && media('movies', 'addedMovies', 'Recently Added Movies', 'favMovies', 'Favorite Movies'))
    .catch(() => {}).then(() => alive() && media('series', 'addedSeries', 'Recently Added Series', 'favSeries', 'Favorite Series'))
    .catch(() => {});

  const continuing = data.history.filter(r => r.kind !== 'live' && r.duration > 0 && r.duration - r.position > 20 && r.position > 10).slice(0, 24);
  const found = {};
  function media(kind, addedSlot, addedTitle, favoriteSlot, favoriteTitle) {
    return lib.added(kind).then(items => {
      put(addedSlot, addedTitle, items, { select: openMedia });
      return lib.pick(kind, data.favorites[kind].slice(0, 24));
    }).then(items => {
      put(favoriteSlot, favoriteTitle, items, { select: openMedia });
      return lib.pick(kind, continuing.filter(r => r.kind === kind).map(r => kind === 'series' ? r.parent : r.id.slice(7)));
    }).then(items => {
      items.forEach(i => { found[kind + ':' + i.id] = i; });
      const shown = continuing.map(r => {
        const item = found[r.kind + ':' + (r.kind === 'series' ? r.parent : r.id.slice(7))];
        return item && Object.assign({}, item, { name: r.title, progress: r.position / r.duration, episode: r.kind === 'series' ? r.id.slice(7) : null });
      }).filter(i => i);
      if (items.length) put('continue', 'Continue Watching', shown, { select: item => App.show(item.kind, { item: item, resume: true }) });
    });
  }
};

function channelRow(item) {
  if (Names.isSeparator(item.name)) return h('div.heading', null, item.name.replace(/#/g, '').trim());
  const p = Names.split(item.name), info = h('div.now', null, ' ');
  const el = h('div.channel', null, channelTile(p.name, item.art, 'row'),
    h('div.ctext', null, h('div.cname', null, h('strong', null, p.name), tag(p.tag)), info),
    App.data.isFavorite('live', item.id) ? icon('heartFill') : null);
  el._info = info;
  const known = App.library.known(item);
  if (known) drawNow(info, known);
  return el;
}
function drawNow(info, list) {
  const now = Library.current(list), next = Library.next(list);
  empty(info);
  add(info, [h('span', null, now ? now.title : 'No programme information'), now && next ? h('i', null, 'Next ' + next.title) : null]);
}
function groupRow(name, iconName, selected) {
  const p = Names.split(name, true), code = Names.code(name);
  return h('div.cat' + (selected ? '.sel' : ''), null, code ? h('b.code.' + code, null, code) : icon(iconName), h('span', null, p.name), tag(p.tag));
}

Screens.live = function (root, options) {
  const lib = App.library, data = App.data, compact = Prefs.get('compact');
  const memory = App.memory.live = App.memory.live || { group: '__all__', channel: null };
  let groups = [], channels = [], query = '', loading = 0, guideTimer = 0;
  const title = h('div.ctitle');
  const body = h('div.cbody');
  const search = field('', '', { hint: 'Search', cls: 'small', input: v => { query = v.toLowerCase().trim(); filter(); } });
  const catList = new VList({
    size: 70, cls: 'cats', skip: g => g.heading,
    render: g => g.heading ? h('div.cathead', null, g.name) : groupRow(g.name, g.icon, g.id === memory.group),
    select: g => { memory.group = g.id; memory.channel = null; catList.refresh(); open(); }
  });
  const list = new VList({
    size: compact ? 88 : 106, pad: 12, side: 40, cls: 'rows' + (compact ? '.compact' : ''), skip: c => Names.isSeparator(c.name),
    render: channelRow,
    focus: c => { memory.channel = c.id; },
    select: (c, i) => App.play(list.items, i, { live: true, group: groupName(), onclose: item => {
      memory.channel = item.id;
      const k = list.items.indexOf(item);
      list.refresh();
      if (k >= 0) list.go(k, true); else list.enter();
    } }),
    hold: c => favorite(c),
    shown: () => { clearTimeout(guideTimer); guideTimer = setTimeout(guide, 300); }
  });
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
  function groupName() { const g = groups.filter(x => x.id === memory.group)[0]; return g ? Names.display(g.name) : 'All Live Streams'; }
  function filter() {
    const shown = query ? channels.filter(c => !Names.isSeparator(c.name) && c.name.toLowerCase().indexOf(query) >= 0) : channels;
    empty(body);
    if (!shown.length) { body.appendChild(h('div.center', null, h('p', null, query ? 'No channels match your search.' : 'No channels in this group.'))); return; }
    body.appendChild(list.el);
    const at = memory.channel ? shown.map(c => c.id).indexOf(memory.channel) : -1;
    list.set(shown, at >= 0 ? at : undefined);
  }
  function open() {
    const mine = ++loading, g = memory.group;
    const p = Names.split(groupName(), true);
    empty(title);
    add(title, [h('strong', null, p.name), tag(p.tag)]);
    if (!lib.all.live) empty(body).appendChild(spinner('Loading channels…'));
    const history = data.history.filter(r => r.kind === 'live').map(r => r.id.slice(5));
    const load = g === '__recent__' ? lib.pick('live', history) : g === '__favorites__' ? lib.pick('live', data.favorites.live)
      : g === '__added__' ? lib.added('live', 100) : lib.items('live', g === '__all__' ? null : g);
    return load.then(items => { if (mine === loading) { channels = items; query = ''; search._input.value = ''; filter(); } },
      e => { if (mine === loading) empty(body).appendChild(problem(e, open)); });
  }
  add(root, h('div.live', null, catList.el, h('div.divider'), h('div.cright', null, h('div.chead', null, title, search), body), h('div.fade')));

  const fixed = [];
  if (data.history.some(r => r.kind === 'live')) fixed.push({ id: '__recent__', name: 'Recently Watched', icon: 'clock' });
  fixed.push({ id: '__favorites__', name: 'Favorites', icon: 'heart' }, { id: '__all__', name: 'All Live Streams', icon: 'all' }, { heading: true, name: 'My Playlist' });
  const place = () => catList.set(groups, Math.max(0, groups.map(g => g.id).indexOf(memory.group)));
  groups = fixed;
  place();
  const takeFocus = App.pendingFocus;
  App.pendingFocus = false;
  if (takeFocus) catList.enter();
  lib.categories('live').then(found => {
    groups = fixed.concat({ id: '__added__', name: 'Recently Added', icon: 'clock' }, found.map(c => ({ id: c.id, name: c.name, icon: 'list' })));
    if (!groups.some(g => g.id === memory.group)) memory.group = '__all__';
    const had = Focus.el && Focus.el._list === catList, key = had ? catList.items[catList.index].id : null;
    place();
    if (had) { const i = groups.map(g => g.id).indexOf(key); catList.go(i < 0 ? 0 : i); }
  }).catch(() => {}).then(open);
  Screens.active = { yellow: () => { const f = Focus.el; if (f && f._list === list) favorite(list.items[f._index]); } };
};

function library(kind) {
  return function (root, options) {
    const lib = App.library, data = App.data;
    const memory = App.memory[kind] = App.memory[kind] || { group: '__all__' };
    let groups = [], loading = 0, items = [], query = '';
    const body = h('div.mbody'), title = h('div.ctitle');
    const search = field('', '', { hint: 'Search', cls: 'small', input: v => { query = v.toLowerCase().trim(); filter(); } });
    const catList = new VList({
      size: 70, cls: 'cats', skip: g => g.heading,
      render: g => g.heading ? h('div.cathead', null, g.name) : groupRow(g.name, g.icon, g.id === memory.group),
      select: g => { memory.group = g.id; memory.item = null; catList.refresh(); open(); }
    });
    const grid = new VList({
      size: 404, cross: 254, cols: 5, side: 40, pad: 12, cls: 'grid',
      render: item => poster(item, data.isFavorite(kind, item.id) ? icon('heartFill') : null),
      focus: item => { memory.item = item.id; },
      select: item => details(kind, item),
      hold: item => { toast(data.toggleFavorite(kind, item.id) ? 'Added to favorites' : 'Removed from favorites'); grid.refresh(); }
    });
    function filter() {
      const shown = query ? items.filter(i => i.name.toLowerCase().indexOf(query) >= 0) : items;
      empty(body);
      if (!shown.length) { body.appendChild(h('div.center', null, h('p', null, query ? 'Nothing matches your search.' : 'Nothing in this group.'))); return; }
      body.appendChild(grid.el);
      const at = memory.item ? shown.map(i => i.id).indexOf(memory.item) : -1;
      grid.set(shown, at >= 0 ? at : undefined);
    }
    function open() {
      const mine = ++loading, g = memory.group, found = groups.filter(x => x.id === g)[0];
      const p = Names.split(found ? found.name : '', true);
      empty(title);
      add(title, [h('strong', null, p.name), tag(p.tag)]);
      empty(body).appendChild(spinner(kind === 'movies' ? 'Loading movies…' : 'Loading series…'));
      const load = g === '__favorites__' ? lib.pick(kind, data.favorites[kind]) : g === '__added__' ? lib.added(kind, 100) : lib.items(kind, g === '__all__' ? null : g);
      load.then(result => { if (mine === loading) { items = result; query = ''; search._input.value = ''; filter(); } }, e => { if (mine === loading) empty(body).appendChild(problem(e, open)); });
    }
    add(root, h('div.live', null, catList.el, h('div.divider'), h('div.cright', null, h('div.chead', null, title, search), body), h('div.fade')));
    groups = [{ id: '__favorites__', name: 'Favorites', icon: 'heart' }, { id: '__all__', name: kind === 'movies' ? 'All Movies' : 'All Series', icon: 'all' }, { id: '__added__', name: 'Recently Added', icon: 'clock' }, { heading: true, name: 'My Playlist' }];
    const place = () => catList.set(groups, Math.max(0, groups.map(g => g.id).indexOf(memory.group)));
    place();
    const takeFocus = App.pendingFocus;
    App.pendingFocus = false;
    if (takeFocus) catList.enter();
    lib.categories(kind).then(found => {
      groups = groups.concat(found.map(c => ({ id: c.id, name: c.name, icon: 'list' })));
      if (!groups.some(g => g.id === memory.group)) memory.group = '__all__';
      const had = Focus.el && Focus.el._list === catList, at = catList.index;
      place();
      if (had) catList.go(at);
    }).catch(() => {}).then(open);
    Screens.active = { yellow: () => { const f = Focus.el; if (f && f._list === grid) f._hold(); } };
    if (options && options.item) details(kind, options.item, options.resume);
  };
}
Screens.movies = library('movies');
Screens.series = library('series');

/// The page of a film or a series, on top of the library.
function details(kind, item, resume) {
  const lib = App.library, data = App.data;
  const page = h('div.details.scroll'), wrap = h('div.layer.full', null, page);
  const layer = Focus.push(wrap, () => close());
  const alive = () => document.body.contains(wrap);
  function close() {
    remove(wrap);
    Focus.pop(layer);
    if (App.section === 'home') App.show('home', { focus: true });
    else if (!Focus.el) Focus.first();
  }
  const name = item.episode !== undefined && item.progress ? (kind === 'series' ? item.name.split(' · ')[0] : item.name) : item.name;
  const art = h('div.dart', null, poster({ name: name, art: item.art }));
  const meta = h('p.meta'), plot = h('p.plot'), people = h('p.people'), actions = h('div.buttons.group'), more = h('div.episodes');
  const heart = button('', () => { data.toggleFavorite(kind, item.id); drawHeart(); });
  function drawHeart() { const on = data.isFavorite(kind, item.id); empty(heart); add(heart, [icon(on ? 'heartFill' : 'heart'), h('span', null, on ? 'Remove favorite' : 'Add to favorites')]); }
  drawHeart();
  add(page, [h('div.dtop', null, art, h('div.dtext', null, h('h1', null, name), meta, plot, people, actions)), more]);
  document.getElementById('layers').appendChild(wrap);

  function describe(d) {
    meta.textContent = [d.genre, d.date, d.rating && Number(d.rating) !== 0 ? '★ ' + d.rating : null, d.runtime].filter(t => t).join('  ·  ');
    plot.textContent = d.plot || '';
    people.textContent = [d.director ? 'Directed by ' + d.director : null, d.cast ? 'With ' + d.cast : null].filter(t => t).join('  ·  ');
    if (d.backdrop) wrap.style.backgroundImage = 'linear-gradient(rgba(8,8,14,.74),rgba(8,8,14,.93)),url("' + d.backdrop.replace(/["\\\n]/g, encodeURIComponent) + '")';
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
    lib.api.movieDetails(item).then(d => { if (alive()) describe(d); }, () => {});
    if (resume) actions.querySelector('.f')._click();
    return;
  }

  actions.appendChild(heart);
  Focus.set(heart);
  more.appendChild(spinner('Loading episodes…'));
  function load() {
    lib.api.seriesDetails(item).then(d => {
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

Screens.guide = function (root) {
  const lib = App.library;
  const memory = App.memory.guide = App.memory.guide || { group: '__all__', channel: null };
  let timer = 0, shown = null;
  const side = h('div.gside.panel');
  const strip = new VList({
    horizontal: true, size: 300, side: 10, cls: 'strip', items: [],
    render: g => h('div.btn.chip' + (g.id === memory.group ? '.sel' : ''), null, Names.display(g.name)),
    select: g => { memory.group = g.id; memory.channel = null; strip.refresh(); open(); }
  });
  const list = new VList({
    size: 92, side: 10, pad: 10, cls: 'guide', skip: c => Names.isSeparator(c.name),
    render: c => Names.isSeparator(c.name) ? h('div.heading', null, c.name.replace(/#/g, '').trim())
      : h('div.gchannel', null, channelTile(Names.split(c.name).name, c.art, 'small'), h('span', null, Names.display(c.name))),
    focus: c => { memory.channel = c.id; clearTimeout(timer); timer = setTimeout(() => show(c), 200); },
    select: (c, i) => App.play(list.items, i, { live: true, group: 'Guide', onclose: item => { const k = list.items.indexOf(item); if (k >= 0) list.go(k, true); } })
  });
  function show(c) {
    shown = c;
    const known = lib.known(c);
    draw(c, known);
    lib.programmes(c).then(p => { if (shown === c && document.body.contains(side)) draw(c, p || []); });
  }
  function draw(c, programmes) {
    empty(side);
    const p = Names.split(c.name);
    side.appendChild(h('div.gtitle', null, channelTile(p.name, c.art, 'small'), h('strong', null, p.name), tag(p.tag)));
    if (!programmes) { side.appendChild(spinner('Loading the guide…')); return; }
    const current = Library.current(programmes), rest = programmes.filter(x => x.end > Date.now()).slice(0, 6);
    if (!rest.length) side.appendChild(h('p.sub', null, 'No programme information is available for this channel.'));
    rest.forEach(x => {
      const now = x === current;
      side.appendChild(h('div.programme' + (now ? '.on' : ''), null, h('small', null, (now ? 'NOW   ' : '') + clockText(x.start) + ' – ' + clockText(x.end)), h('strong', null, x.title),
        now ? h('div.progress', null, h('div', { style: 'width:' + clamp((Date.now() - x.start) / (x.end - x.start), 0, 1) * 100 + '%' })) : null,
        now && x.summary ? h('p', null, x.summary) : null));
    });
  }
  const left = h('div.gleft.panel');
  add(root, h('div.guidepage', null, strip.el, h('div.gbody', null, left, side)));
  function open() {
    empty(left).appendChild(spinner('Loading channels…'));
    const group = memory.group;
    lib.items('live', group === '__all__' ? null : group).then(items => {
      if (group !== memory.group || !document.body.contains(left)) return;
      empty(left).appendChild(list.el);
      let at = memory.channel ? items.map(c => c.id).indexOf(memory.channel) : -1;
      if (at < 0) for (at = 0; at < items.length && Names.isSeparator(items[at].name);) at++;
      list.set(items, at);
      if (items[at]) show(items[at]);
    }, e => { empty(left).appendChild(problem(e, open)); });
  }
  const takeFocus = App.pendingFocus;
  App.pendingFocus = false;
  const all = { id: '__all__', name: 'All Channels' };
  strip.set([all], 0);
  if (takeFocus) strip.enter();
  lib.categories('live').then(c => {
    const groups = [all].concat(c), had = Focus.el && Focus.el._list === strip;
    strip.set(groups, Math.max(0, groups.map(g => g.id).indexOf(memory.group)));
    if (had) strip.enter();
  }).catch(() => {}).then(open);
};

Screens.search = function (root) {
  const memory = App.memory.search = App.memory.search || { query: '' };
  const results = h('div.results');
  let timer = 0, turn = 0;
  const input = field('', memory.query, { hint: 'Channels, movies and series', cls: 'big', input: v => { clearTimeout(timer); timer = setTimeout(() => run(v), 350); } });
  add(root, h('div.search.scroll', null, input, results));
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
        const s = shelf(k[1], items, { live: live, select: (item, n) => { if (live) App.play(items, n, { live: true, group: 'Search' }); else details(k[0], item); } });
        slots[i].appendChild(s.el);
        s.start();
      }
      if (i === 2 && !found) results.appendChild(h('p.sub', null, 'Nothing found.'));
    }).catch(() => { if (mine === turn) add(empty(slots[i]), h('p.sub', null, k[1] + ' could not be loaded.')); }), Promise.resolve());
  }
  const takeFocus = App.pendingFocus;
  App.pendingFocus = false;
  if (takeFocus) Focus.set(input);
  if (memory.query) run(memory.query); else results.appendChild(h('p.sub', null, 'Press OK to type.'));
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
      button('Reload library', () => { App.library = new Library(App.api, App.data); App.memory = {}; toast('The library will be loaded again'); }),
      button('Clear viewing data', () => confirmBox('Clear viewing data?', 'This removes favorites, history and progress for this account.', 'Clear', () => { App.data.clearViewing(); toast('Viewing data cleared'); })),
      button('Sign out', () => confirmBox('Sign out?', 'The saved login is removed from this TV.', 'Sign out', App.signOut)))
  ]);
  section('About', [h('p', null, 'StreamNit for LG TV'), h('p.sub', null, 'Version ' + App.version)]);
};

function manage(kind) {
  const lib = App.library, data = App.data;
  const box = h('div.manager.panel'), wrap = h('div.layer.full', null, box);
  let changed = false;
  const layer = Focus.push(wrap, () => { remove(wrap); Focus.pop(layer); if (changed) App.memory = {}; });
  document.getElementById('layers').appendChild(wrap);
  add(box, [h('h2', null, { live: 'Live TV groups', movies: 'Movie groups', series: 'Series groups' }[kind]), spinner('Loading groups…')]);
  if (Focus.el) { Focus.el.classList.remove('focus'); Focus.el = null; }
  lib.allCategories(kind).then(groups => {
    if (!document.body.contains(wrap)) return;
    remove(box.lastChild);
    const set = (ids, hidden) => { changed = true; data.setHidden(kind, ids, hidden); list.refresh(); };
    const list = new VList({
      size: 78, side: 10, pad: 10, cls: 'toggles',
      render: g => { const row = groupRow(g.name, 'list'), off = !!data.hidden[kind][g.id]; row.classList.toggle('off', off); row.appendChild(h('span.value', null, off ? 'Hidden' : 'Shown')); return row; },
      select: g => set([g.id], !data.hidden[kind][g.id])
    });
    const ids = groups.map(g => g.id);
    add(box, [h('div.options.group', null, button('Show all', () => set(ids, false)), button('Hide all', () => set(ids, true))), list.el]);
    list.set(groups, 0);
    list.enter();
  }, e => { if (document.body.contains(wrap)) { remove(box.lastChild); const b = problem(e, () => { layer.onBack(); manage(kind); }); box.appendChild(b); Focus.first(); } });
}
