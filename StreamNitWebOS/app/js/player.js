'use strict';
/// Plays one stream at a time. A provider often allows only one connection, so a stream is always closed before
/// the next one opens. "TV player" is the TV's own hardware player. "Web player" (hls.js) reads the stream itself
/// and gives the picture to the same decoder, which helps when the TV refuses a provider's playlist.
const Engine = {
  video: null, hls: null, token: 0, timers: [], state: 'idle', attempts: [], sources: [], at: 0,
  item: null, live: false, startAt: 0, playedAt: 0, retries: 0, player: '', onchange: null, wantsPause: false,

  open(options) {
    Engine.stop();
    Engine.item = options.item;
    Engine.live = options.live;
    Engine.sources = options.sources;
    Engine.startAt = options.startAt || 0;
    Engine.at = 0;
    Engine.attempts = [];
    Engine.retries = 0;
    Engine.wantsPause = false;
    Engine.change('connecting');
    Engine.begin(80);
  },
  change(state, message) {
    Engine.state = state;
    Engine.message = message || '';
    if (Engine.onchange) Engine.onchange(state);
  },
  later(ms, action) {
    const token = Engine.token;
    Engine.timers.push(setTimeout(() => { if (token === Engine.token) action(); }, ms));
  },
  /// Closes the connection. The video element is replaced, because an LG TV keeps the old stream open otherwise.
  release() {
    Engine.token++;
    Engine.timers.forEach(clearTimeout);
    Engine.timers = [];
    clearInterval(Engine.watch);
    if (Engine.hls) { try { Engine.hls.destroy(); } catch (e) { /* Already gone. */ } Engine.hls = null; }
    const v = Engine.video;
    if (v) {
      Engine.video = null;
      try { v.pause(); } catch (e) { /* Not started. */ }
      while (v.firstChild) v.removeChild(v.firstChild);
      v.removeAttribute('src');
      try { v.load(); } catch (e) { /* Nothing to load. */ }
      remove(v);
    }
  },
  stop() { Engine.release(); Engine.state = 'idle'; Engine.message = ''; },

  library(done) {
    const s = document.createElement('script');
    s.src = 'lib/hls.min.js';
    s.onload = done;
    document.head.appendChild(s);
  },
  begin(delay) { Engine.later(delay, () => Engine.attempt()); },
  attempt() {
    const source = Engine.sources[Engine.at];
    if (!source) { Engine.giveUp(); return; }
    const token = Engine.token;
    const v = Engine.video = document.createElement('video');
    v.autoplay = true;
    v.preload = 'auto';
    document.getElementById('videoBox').appendChild(v);
    Engine.player = source.label;
    const mine = action => () => { if (token === Engine.token) action(); };
    const lost = reason => mine(() => Engine.lost(reason));

    v.addEventListener('error', lost('The stream could not be played'));
    v.addEventListener('ended', mine(() => { if (Engine.live) Engine.lost('The stream ended'); else Engine.change('finished'); }));
    v.addEventListener('loadedmetadata', mine(() => {
      if (!Engine.live && Engine.startAt > 0 && (!v.duration || Engine.startAt < v.duration - 5)) { try { v.currentTime = Engine.startAt; } catch (e) { /* Starts at the beginning. */ } }
    }));
    v.addEventListener('pause', mine(() => { if (Engine.state === 'playing' && Engine.wantsPause) Engine.change('paused'); }));

    if (source.web) {
      if (!window.Hls) {
        // Large, so it is read only when it is needed.
        Engine.release();
        const now = Engine.token;
        Engine.library(() => { if (now === Engine.token) Engine.begin(50); });
        return;
      }
      const hls = Engine.hls = new Hls({ lowLatencyMode: false, maxBufferLength: 20, maxMaxBufferLength: 40, backBufferLength: 10, manifestLoadingMaxRetry: 1 });
      let repaired = false;
      hls.on(Hls.Events.ERROR, (event, data) => {
        if (token !== Engine.token || !data.fatal) return;
        if (data.type === Hls.ErrorTypes.MEDIA_ERROR && !repaired) { repaired = true; hls.recoverMediaError(); return; }
        Engine.lost(data.type === Hls.ErrorTypes.NETWORK_ERROR ? 'No answer from the stream' : 'The format could not be played');
      });
      hls.loadSource(source.url);
      hls.attachMedia(v);
    } else if (source.type) {
      const s = document.createElement('source');
      s.src = source.url;
      s.type = source.type;
      s.addEventListener('error', lost('The TV did not accept the stream'));
      v.appendChild(s);
    } else v.src = source.url;
    const started = v.play();
    if (started && started.catch) started.catch(() => { /* The error event tells the reason. */ });

    // A running clock is not enough: the size of the picture must be known too, unless it is a radio channel.
    let last = -1, moving = 0, still = 0, waited = 0;
    clearInterval(Engine.watch);
    Engine.watch = setInterval(() => {
      if (token !== Engine.token) return;
      const now = v.currentTime, moved = last >= 0 && now > last + 0.05;
      last = now;
      if (Engine.state === 'paused' || App.hidden()) { still = 0; return; }
      if (moved) { moving++; still = 0; } else still++;
      if (Engine.state === 'connecting' || Engine.state === 'reconnecting') {
        waited++;
        if (moving && (v.videoWidth > 0 || moving > 8)) {
          Engine.playedAt = Date.now();
          Engine.attempts.push(source.label + ': playing');
          Engine.change('playing');
        } else if (waited > (Engine.live ? 30 : 60)) Engine.lost('No picture after ' + (Engine.live ? 15 : 30) + ' seconds');
        return;
      }
      if (Engine.state === 'playing' && still === 3) Engine.change('buffering');
      if (Engine.state === 'buffering' && moved) Engine.change('playing');
      if (still > 28) Engine.lost('The stream stopped');
      if (Engine.retries && Date.now() - Engine.playedAt > 30000) Engine.retries = 0;
    }, 500);
  },

  lost(reason) {
    if (Engine.state === 'finished' || Engine.state === 'failed') return;
    const source = Engine.sources[Engine.at], v = Engine.video;
    const played = Engine.state !== 'connecting' && Engine.state !== 'reconnecting';
    if (played || Engine.state === 'reconnecting') {
      if (!Engine.live && played && v && v.currentTime > 1) Engine.startAt = v.currentTime;
      Engine.attempts.push(source.label + ': ' + reason);
      Engine.release();
      if (Engine.retries >= 5) { Engine.giveUp(); return; }
      const wait = [400, 1500, 3000, 5000, 8000][Engine.retries++];
      Engine.change('reconnecting');
      Engine.begin(wait);
      return;
    }
    Engine.attempts.push(source.label + ': ' + reason);
    Engine.release();
    Engine.at++;
    Engine.begin(300);
  },
  giveUp() {
    Engine.release();
    Engine.change('failed', Engine.retries ? 'The connection to this stream was lost.' : 'This stream cannot be played right now.');
  },
  retry() {
    Engine.release();
    Engine.at = 0;
    Engine.retries = 0;
    Engine.change('connecting');
    Engine.begin(80);
  },

  toggle(play) {
    const v = Engine.video;
    if (!v || ['playing', 'paused', 'buffering'].indexOf(Engine.state) < 0) return;
    const wantsPlay = play === undefined ? Engine.state === 'paused' : play;
    if (wantsPlay === (Engine.state !== 'paused')) return;
    Engine.wantsPause = !wantsPlay;
    if (wantsPlay) { v.play(); Engine.change('playing'); } else { v.pause(); Engine.change('paused'); }
  },
  position() { return Engine.video ? Engine.video.currentTime || 0 : 0; },
  duration() { const d = Engine.video ? Engine.video.duration : 0; return isFinite(d) && d > 0 ? d : 0; },
  seek(to) { const v = Engine.video; if (v) { try { v.currentTime = clamp(to, 0, Math.max(0, Engine.duration() - 2)); } catch (e) { /* This file cannot be moved. */ } } },

  resolution() {
    const v = Engine.video;
    if (!v || !v.videoWidth) return '';
    const w = v.videoWidth, t = v.videoHeight;
    return w >= 3200 || t >= 1800 ? '4K' : w >= 1800 || t >= 1000 ? '1080p' : w >= 1200 || t >= 700 ? '720p' : t + 'p';
  },
  audioTracks() {
    if (Engine.hls && Engine.hls.audioTracks.length > 1) return Engine.hls.audioTracks.map((t, i) => ({ name: t.name || t.lang || 'Track ' + (i + 1), on: Engine.hls.audioTrack === i, choose: () => { Engine.hls.audioTrack = i; } }));
    const list = Engine.video && Engine.video.audioTracks;
    if (!list || list.length < 2) return [];
    return Array.prototype.map.call(list, (t, i) => ({
      name: t.label || languageName(t.language) || 'Track ' + (i + 1), on: t.enabled,
      choose: () => { for (let k = 0; k < list.length; k++) list[k].enabled = k === i; }
    }));
  },
  subtitleTracks() {
    const list = Engine.video && Engine.video.textTracks, found = [];
    for (let i = 0; list && i < list.length; i++) if (list[i].kind === 'subtitles' || list[i].kind === 'captions') found.push(list[i]);
    if (!found.length) return [];
    const show = track => found.forEach(t => { t.mode = t === track ? 'showing' : 'disabled'; });
    return [{ name: 'Off', on: !found.some(t => t.mode === 'showing'), choose: () => show(null) }]
      .concat(found.map((t, i) => ({ name: t.label || languageName(t.language) || 'Subtitle ' + (i + 1), on: t.mode === 'showing', choose: () => show(t) })));
  }
};
function languageName(code) {
  const names = { en: 'English', eng: 'English', de: 'German', ger: 'German', deu: 'German', fr: 'French', fre: 'French', fra: 'French', it: 'Italian', ita: 'Italian',
    es: 'Spanish', spa: 'Spanish', tr: 'Turkish', tur: 'Turkish', sq: 'Albanian', alb: 'Albanian', sqi: 'Albanian', sr: 'Serbian', srp: 'Serbian', hr: 'Croatian', hrv: 'Croatian' };
  return code && code !== 'und' ? names[code.toLowerCase()] || code.toUpperCase() : '';
}

/// The fullscreen player with its bar, channel list and messages.
const Player = {
  active: false, mode: 'none', queue: [], index: 0,

  /// queue: channels, one film, or episodes. Options: live, parent (series), title, startAt, onclose.
  open(queue, index, options) {
    Player.queue = queue;
    Player.index = index;
    Player.options = options;
    Player.live = !!options.live;
    const same = Player.behind && options.live && Player.kept === queue[index].id && Engine.state !== 'failed' && Engine.state !== 'idle';
    Player.behind = false;
    document.body.classList.remove('behind');
    Player.active = true;
    Player.el = document.getElementById('player');
    empty(Player.el);
    Player.shade = h('div.pshade');
    Player.bar = h('div.pbar');
    Player.side = h('div.pside');
    Player.status = h('div.pstatus');
    Player.digits = h('div.pdigits');
    add(Player.el, [Player.shade, Player.bar, Player.side, Player.status, Player.digits]);
    document.body.classList.add('playing');
    Player.layer = Focus.push(Player.el, () => Player.back());
    Focus.drop();
    Player.el.onclick = e => { if (!e.target.closest('.f') && !e.target.closest('.pside,.pbar,.pstatus')) Player.show(Player.mode === 'none' ? 'controls' : 'none'); };
    Engine.onchange = state => Player.changed(state);
    Player.clock = setInterval(() => Player.tick(), 1000);
    // The channel behind the lists only comes to the front again.
    if (same) { Player.saved = 0; Player.save(); Player.show('banner'); Player.changed(Engine.state); } else Player.load(options.startAt);
  },
  item() { return Player.queue[Player.index]; },
  mediaID() { return (Player.live ? 'live:' : Player.item().kind + ':') + Player.item().id; },

  load(startAt) {
    const item = Player.item(), api = App.api, id = Player.mediaID();
    Player.accent = null;
    Player.announced = false;
    Player.summary = '';
    Player.pendingSeek = null;
    const mode = Prefs.get('player');
    let sources;
    if (Player.live) {
      const a = api.liveAddresses(item);
      sources = [
        a.hls && { key: 'tv-hls', label: 'TV player', url: a.hls, type: 'application/vnd.apple.mpegurl' },
        a.ts && { key: 'tv-ts', label: 'TV player (TS)', url: a.ts, type: 'video/mp2t' },
        a.hls && window.MediaSource && { key: 'web', label: 'Web player', url: a.hls, web: true }
      ];
    } else {
      const url = api.fileAddress(item), hls = /\.m3u8(\?|$)/i.test(url);
      sources = [{ key: 'tv-file', label: 'TV player', url: url, type: hls ? 'application/vnd.apple.mpegurl' : '' }, hls && window.MediaSource && { key: 'web', label: 'Web player', url: url, web: true }];
    }
    sources = sources.filter(s => s);
    if (mode === 'web') sources.sort((a, b) => (b.web ? 1 : 0) - (a.web ? 1 : 0));
    else if (mode === 'tv' && sources.some(s => !s.web)) sources = sources.filter(s => !s.web);
    else {
      const known = App.data.players[id];
      sources.sort((a, b) => (b.key === known ? 1 : 0) - (a.key === known ? 1 : 0));
    }
    Player.startAt = startAt === undefined ? App.data.resumeAt(id) : startAt;
    const open = () => Engine.open({ item: item, live: Player.live, sources: sources, startAt: Player.live ? 0 : Player.startAt });
    // Several quick channel changes open only the last stream.
    clearTimeout(Player.loading);
    Engine.stop();
    Player.status.className = 'pstatus';
    if (Player.live && Player.switched) Player.loading = setTimeout(open, 350); else open();
    Player.switched = true;
    if (Player.live) {
      App.library.programmes(item).then(() => { if (Player.active && Player.item() === item) Player.draw(); });
    }
    Player.show('banner');
  },

  changed(state) {
    if (state === 'playing' && !Player.announced) {
      Player.announced = true;
      const source = Engine.sources[Engine.at];
      App.data.rememberPlayer(Player.mediaID(), source.key);
      Player.save();
      Player.summary = [source.label, Engine.resolution()].filter(t => t).join(' · ');
      if (Player.mode === 'none' || Player.mode === 'banner') Player.show('banner');
      else Player.draw();
    }
    if (state === 'finished') { Player.save(true); if (Player.index + 1 < Player.queue.length) Player.go(Player.index + 1); else Player.close(); return; }
    const s = Player.status;
    empty(s);
    s.className = 'pstatus';
    if (state === 'connecting' || state === 'buffering' || state === 'reconnecting') {
      s.className = 'pstatus wait';
      add(s, [h('div.spinner'), state === 'reconnecting' ? h('p', null, 'Reconnecting…') : null]);
    } else if (state === 'failed') {
      Player.show('failed');
      s.className = 'pstatus message';
      const retry = button('Try again', () => { Player.show('none'); Engine.retry(); });
      add(s, [h('p', null, Engine.message), h('div.buttons', null, retry, button('Details', () => Player.details()), button('Close', () => Player.close()))]);
      Focus.set(retry);
    }
    if (Player.mode === 'controls' && Player.playButton) Player.drawPlayButton();
  },

  /// none, banner, controls, channels, programme, details or failed.
  show(mode) {
    clearTimeout(Player.hiding);
    Player.mode = mode;
    if (mode === 'none') Focus.drop();
    if (mode !== 'channels' && mode !== 'programme' && mode !== 'details') { empty(Player.side); Player.side.className = 'pside'; }
    const bar = mode === 'banner' || mode === 'controls' || mode === 'seek';
    Player.bar.className = 'pbar' + (bar ? ' show' : '') + (Player.live ? '' : ' film');
    Player.shade.className = 'pshade' + (bar ? ' show' : '');
    if (bar) Player.draw(mode === 'controls');
    if (mode === 'banner') Player.hiding = setTimeout(() => Player.show('none'), 4000);
    if (mode === 'controls') Player.rest();
  },
  /// Hides the controls some time after the last key.
  rest() {
    clearTimeout(Player.hiding);
    if (Player.mode === 'controls') Player.hiding = setTimeout(() => { if (Engine.state === 'paused') Player.rest(); else Player.show('none'); }, 8000);
  },

  draw(focusFirst) {
    const bar = Player.bar, item = Player.item(), controls = Player.mode === 'controls';
    if (!bar.classList.contains('show')) return;
    const at = controls && Focus.el && bar.contains(Focus.el) ? Focus.el._key : null;
    empty(bar);
    Player.playButton = null;
    const row = h('div.prow');
    const title = Player.live ? Names.split(item.name) : { name: Player.options.title ? Player.options.title + ' · ' + item.title : item.name, tag: '' };
    if (Player.live) row.appendChild(channelTile(title.name, item.art, 'bar', accent => { if (Player.item() === item) { Player.accent = accent; Player.tick(); } }));
    const textBox = h('div.ptext', null, h('div.pname', null, h('strong', null, title.name), tag(title.tag), Player.summary ? h('span.pill', null, Player.summary) : null));
    if (Player.live) {
      const list = App.library.known(item), now = Library.current(list), next = Library.next(list);
      textBox.appendChild(h('div.pprog', null, now ? now.title : list ? 'No programme information' : ' ', now && next ? h('i', null, 'Next ' + next.title) : null));
    }
    row.appendChild(textBox);
    if (controls) row.appendChild(Player.buttons());
    row.appendChild(h('span.pline'));
    row.appendChild(h('span.pclock', null, clockText(Date.now())));
    bar.appendChild(row);
    Player.timeline = h('div.ptime', null, h('span'), h('div.track', null, h('div.fill'), h('div.knob')), h('span'));
    bar.appendChild(Player.timeline);
    Player.tick();
    if (controls) {
      const all = bar.querySelectorAll('.f');
      const same = Array.prototype.filter.call(all, b => b._key === at)[0];
      if (focusFirst || at) Focus.set(same || all[0]);
    }
  },
  buttons() {
    const b = (key, name, title, action) => {
      const el = h('div.round.f', null, icon(name), h('span', null, title));
      el._key = key;
      el._click = action;
      return el;
    };
    const list = [];
    if (Player.live) {
      const kept = App.data.isFavorite('live', Player.item().id);
      list.push(b('channels', 'list', 'Channels', () => Player.channels()));
      list.push(b('favorite', kept ? 'heartFill' : 'heart', kept ? 'Remove favorite' : 'Favorite', () => { App.data.toggleFavorite('live', Player.item().id); Player.draw(); }));
    } else {
      Player.playButton = b('play', 'pause', 'Pause', () => Engine.toggle());
      list.push(Player.playButton);
      list.push(b('back', 'back', 'Back 10s', () => Player.skip(-10)));
      list.push(b('forward', 'forward', 'Forward 10s', () => Player.skip(10)));
      if (Player.index + 1 < Player.queue.length) list.push(b('next', 'next', 'Next episode', () => Player.go(Player.index + 1)));
      Player.drawPlayButton();
    }
    if (Engine.subtitleTracks().length) list.push(b('subtitles', 'subtitles', 'Subtitles', () => choose('Subtitles', Engine.subtitleTracks())));
    if (Engine.audioTracks().length) list.push(b('audio', 'audio', 'Audio', () => choose('Audio', Engine.audioTracks())));
    list.push(b('more', 'more', 'More', () => Player.details()));
    return h('div.pbuttons.group', null, list);
  },
  drawPlayButton() {
    const paused = Engine.state === 'paused', el = Player.playButton;
    empty(el);
    add(el, [icon(paused ? 'play' : 'pause'), h('span', null, paused ? 'Play' : 'Pause')]);
  },
  tick() {
    if (!Player.active) return;
    if (!Player.live && Engine.state === 'playing' && Date.now() - (Player.saved || 0) > 10000) Player.save();
    const line = Player.timeline;
    if (!line || !Player.bar.classList.contains('show')) return;
    const clock = Player.bar.querySelector('.pclock');
    if (clock) clock.textContent = clockText(Date.now());
    let start = '', end = '', part = -1;
    if (Player.live) {
      const now = Library.current(App.library.known(Player.item()));
      if (now) { start = clockText(now.start); end = clockText(now.end); part = (Date.now() - now.start) / (now.end - now.start); }
    } else if (Engine.duration()) {
      const at = Player.pendingSeek === null ? Engine.position() : Player.pendingSeek;
      start = durationText(at);
      end = durationText(Engine.duration());
      part = at / Engine.duration();
    }
    line.style.display = part < 0 ? 'none' : '';
    Player.bar.classList.toggle('timed', part >= 0);
    if (part < 0) return;
    const color = Player.accent || '';
    line.children[0].textContent = start;
    line.children[2].textContent = end;
    const track = line.children[1];
    track.children[0].style.width = track.children[1].style.left = clamp(part, 0, 1) * 100 + '%';
    track.children[0].style.backgroundColor = color;
  },

  go(index) {
    if (index < 0 || index >= Player.queue.length || !Player.queue[index]) return;
    Player.save();
    Player.index = index;
    Player.load(Player.live ? 0 : undefined);
    if (Player.options.onchange) Player.options.onchange(Player.item());
  },
  step(by) {
    const n = Player.queue.length;
    for (let k = 1; k <= n; k++) {
      const i = ((Player.index + by * k) % n + n) % n;
      if (!Names.isSeparator(Player.queue[i].name)) { if (i !== Player.index) Player.go(i); return; }
    }
  },
  /// Several presses add up, and the film moves once.
  skip(by) {
    if (!Engine.duration()) return;
    const from = Player.pendingSeek === null ? Engine.position() : Player.pendingSeek;
    Player.pendingSeek = clamp(from + by, 0, Engine.duration() - 2);
    if (Player.mode === 'none' || Player.mode === 'banner') Player.show('seek');
    Player.tick();
    clearTimeout(Player.seeking);
    Player.seeking = setTimeout(() => {
      if (Player.pendingSeek !== null) Engine.seek(Player.pendingSeek);
      Player.pendingSeek = null;
      if (Player.mode === 'seek') { clearTimeout(Player.hiding); Player.hiding = setTimeout(() => Player.show('none'), 1800); }
    }, 450);
  },

  channels() {
    Player.show('channels');
    const side = Player.side;
    side.className = 'pside show channels';
    empty(side);
    const list = new VList({
      items: Player.queue, size: 114, skip: c => Names.isSeparator(c.name),
      render: (c, i) => {
        if (Names.isSeparator(c.name)) return h('div.heading', null, c.name.replace(/#/g, '').trim());
        return h('div.quick' + (i === Player.index ? '.sel' : ''), null, channelTile(Names.split(c.name).name, c.art, 'quick'), h('span', null, Names.display(c.name)), i === Player.index ? icon('bars') : null);
      },
      select: (c, i) => { Player.show('none'); if (i !== Player.index) Player.go(i); }
    });
    add(side, [h('h2', null, 'Channels'), h('p.sub', null, Player.options.group || ''), list.el, h('p.sub', null, 'Press Back to close')]);
    list.set(Player.queue, Player.index);
    list.go(Player.index, true);
  },
  programme() {
    Player.show('programme');
    const item = Player.item(), side = Player.side, close = button('Close', () => Player.show('none'));
    side.className = 'pside show programme';
    empty(side);
    const list = (App.library.known(item) || []).filter(p => p.end > Date.now()).slice(0, 5);
    add(side, [h('h2', null, Names.display(item.name)), list.length ? list.map((p, i) => h('div.entry', null, h('small', null, clockText(p.start) + ' – ' + clockText(p.end)), h('strong', null, p.title), !i && p.summary ? h('p', null, p.summary) : null)) : h('p.sub', null, 'No programme information'), close]);
    Focus.set(close);
  },
  details() {
    Player.show('details');
    const side = Player.side, v = Engine.video, close = button('Close', () => { if (Engine.state === 'failed') Player.changed('failed'); else Player.show('none'); });
    side.className = 'pside show details';
    empty(side);
    const buffered = v && v.buffered && v.buffered.length ? v.buffered.end(v.buffered.length - 1) - v.currentTime : null;
    const quality = v && v.getVideoPlaybackQuality ? v.getVideoPlaybackQuality() : null;
    const line = (name, value) => value ? h('div.info', null, h('span', null, name), h('b', null, value)) : null;
    add(side, [h('h2', null, 'Playback'),
      line('Player', Engine.player), line('Status', Engine.state), line('Picture', v && v.videoWidth ? v.videoWidth + ' × ' + v.videoHeight : ''),
      line('Buffered', buffered !== null && isFinite(buffered) ? Math.max(0, buffered).toFixed(1) + ' s' : ''),
      line('Lost pictures', quality && quality.totalVideoFrames ? quality.droppedVideoFrames + ' of ' + quality.totalVideoFrames : ''),
      h('h3', null, 'Attempts'), Engine.attempts.slice(-6).map(a => h('p.sub', null, a)), close]);
    Focus.set(close);
  },

  save(finished) {
    const item = Player.item();
    if (!item || !Player.announced) return;
    Player.saved = Date.now();
    const d = Engine.duration(), title = Player.live ? item.name : Player.options.title ? Player.options.title + ' · ' + item.title : item.name;
    App.data.watched({ id: Player.mediaID(), kind: Player.live ? 'live' : item.kind, title: title, parent: Player.options.parent || null,
      position: Player.live ? 0 : finished ? d : Engine.position(), duration: Player.live ? 0 : d });
  },
  back() {
    if (Player.mode === 'none' || Player.mode === 'banner' || Player.mode === 'seek' || Player.mode === 'failed') Player.close();
    else if (Player.mode === 'details' && Engine.state === 'failed') Player.changed('failed');
    else Player.show('none');
  },
  /// Ends the channel behind the lists.
  leave() {
    if (!Player.behind) return;
    Player.behind = false;
    Player.kept = null;
    Player.switched = false;
    document.body.classList.remove('behind');
    Engine.onchange = null;
    Engine.stop();
    if (Player.onleave) Player.onleave();
  },
  close(stop) {
    if (!Player.active) return;
    Player.save();
    Player.active = false;
    Player.switched = false;
    clearInterval(Player.clock);
    [Player.hiding, Player.loading, Player.seeking, Player.dialing].forEach(clearTimeout);
    Player.behind = Player.options.behind === true && !stop && ['playing', 'buffering', 'reconnecting', 'connecting'].indexOf(Engine.state) >= 0;
    if (Player.behind) {
      Player.kept = Player.item().id;
      document.body.classList.add('behind');
      Engine.onchange = state => { if (state === 'failed') Player.leave(); };
    } else {
      Engine.onchange = null;
      Engine.stop();
    }
    empty(Player.el);
    document.body.classList.remove('playing');
    Focus.pop(Player.layer);
    if (Player.options.onclose) Player.options.onclose(Player.item());
  },

  digit(n) {
    if (!Player.live) return;
    Player.typed = (Player.typed || '') + n;
    if (Player.typed.length > 5) Player.typed = Player.typed.slice(-5);
    Player.digits.textContent = Player.typed;
    Player.digits.className = 'pdigits show';
    clearTimeout(Player.dialing);
    Player.dialing = setTimeout(() => {
      const number = String(Number(Player.typed));
      Player.typed = '';
      Player.digits.className = 'pdigits';
      const i = Player.queue.map(c => c.number).indexOf(number);
      if (i >= 0) { if (i !== Player.index) Player.go(i); return; }
      App.library.items('live').then(all => {
        const k = all.map(c => c.number).indexOf(number);
        if (!Player.active) return;
        if (k < 0) { toast('There is no channel ' + number); return; }
        Player.save();
        Player.queue = all;
        Player.options.group = 'All Live Streams';
        Player.index = k;
        Player.load(0);
      });
    }, 1400);
  },

  /// Returns true if the key was used. Everything else goes to the focused button.
  key(name) {
    const open = Player.mode === 'none' || Player.mode === 'banner' || Player.mode === 'seek';
    if (Player.mode === 'controls') Player.rest();
    switch (name) {
      case 'play': if (Engine.state === 'failed') Engine.retry(); else Engine.toggle(true); return true;
      case 'pause': Engine.toggle(false); if (Engine.state === 'paused' && open) Player.show('controls'); return true;
      case 'playpause': Engine.toggle(); if (Engine.state === 'paused' && open) Player.show('controls'); return true;
      case 'stop': Player.close(true); return true;
      case 'rewind': if (!Player.live) Player.skip(-30); return true;
      case 'fastforward': if (!Player.live) Player.skip(30); return true;
      case 'channelup': if (Player.live) Player.step(1); else if (Player.index + 1 < Player.queue.length) Player.go(Player.index + 1); return true;
      case 'channeldown': if (Player.live) Player.step(-1); else if (Player.index > 0) Player.go(Player.index - 1); return true;
      case 'yellow': if (Player.live) toast(App.data.toggleFavorite('live', Player.item().id) ? 'Added to favorites' : 'Removed from favorites'); return true;
    }
    if (!open) return false;
    switch (name) {
      case 'ok': Player.show('controls'); return true;
      case 'up': if (Player.live) Player.step(-1); else Player.show('controls'); return true;
      case 'down': if (Player.live) Player.step(1); else Player.show('controls'); return true;
      case 'left': if (Player.live) Player.channels(); else Player.skip(-10); return true;
      case 'right': if (Player.live) Player.programme(); else Player.skip(10); return true;
    }
    return false;
  }
};
