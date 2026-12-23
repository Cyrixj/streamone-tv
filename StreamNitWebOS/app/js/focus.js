'use strict';
/// Remote control focus. Every selectable element has the class `f`. Long lists are `VList`s, and a `.group`
/// is entered at its selected element.
const Focus = {
  el: null,
  layers: [],
  get root() { return Focus.layers.length ? Focus.layers[Focus.layers.length - 1].el : document.getElementById('app'); },

  set(el, options) {
    if (!el) return;
    const o = options || {};
    if (Focus.el !== el) {
      const old = Focus.el;
      if (old) {
        old.classList.remove('focus');
        if (document.activeElement === old) old.blur();
      }
      Focus.el = el;
      el.classList.add('focus');
    }
    const list = el._list;
    if (list) list.focused(el, o.pointer);
    if (!o.pointer) Focus.reveal(el);
    if (el._focus) el._focus();
  },

  /// Scrolls ordinary (not virtual) areas.
  reveal(el) {
    const target = el._list ? (el._list.el.closest('.shelf') || el._list.el) : el;
    const area = target.parentNode && target.parentNode.closest('.scroll');
    if (!area) return;
    const a = area.getBoundingClientRect(), r = target.getBoundingClientRect();
    const margin = 60;
    if (r.top - margin < a.top) area.scrollTop += r.top - margin - a.top;
    else if (r.bottom + margin > a.bottom) area.scrollTop += Math.min(r.bottom + margin - a.bottom, r.top - margin - a.top);
  },

  valid() { return Focus.el && document.body.contains(Focus.el) && Focus.root.contains(Focus.el); },

  /// Used when the focused element has disappeared.
  first() {
    const c = Focus.candidates(Focus.root)[0];
    if (c) Focus.enter(c);
  },

  enter(c) {
    if (c._vlist) { c._vlist.enter(); return; }
    if (c.classList.contains('group')) {
      Focus.set(c.querySelector('.f.sel') || c.querySelector('.f'));
      return;
    }
    Focus.set(c);
  },

  candidates(root, inGroup) {
    return Array.prototype.filter.call(root.querySelectorAll(inGroup ? '.f' : '.f,.vlist,.group'), el => {
      if (!el.offsetWidth || !el.offsetHeight) return false;
      if (el._list) return false;
      if (el._vlist) return el._vlist.hasTargets();
      if (el.classList.contains('group')) return !!el.querySelector('.f');
      return inGroup || !el.closest('.group');
    });
  },

  search(dir, from, candidates) {
    let best = null, bestScore = Infinity;
    const s = from.getBoundingClientRect();
    candidates.forEach(el => {
      if (el === from || el.contains(from)) return;
      const r = el.getBoundingClientRect();
      let ahead, low, high, sLow, sHigh;
      if (dir === 'left' || dir === 'right') {
        ahead = dir === 'right' ? r.left - s.right : s.left - r.right;
        low = r.top; high = r.bottom; sLow = s.top; sHigh = s.bottom;
      } else {
        ahead = dir === 'down' ? r.top - s.bottom : s.top - r.bottom;
        low = r.left; high = r.right; sLow = s.left; sHigh = s.right;
      }
      if (ahead < -34) return;
      const side = Math.max(0, low - sHigh, sLow - high);
      const score = Math.max(0, ahead) + side * 3 + Math.abs(low + high - sLow - sHigh) * 0.03;
      if (score < bestScore) { bestScore = score; best = el; }
    });
    return best;
  },

  move(dir) {
    if (!Focus.valid()) { Focus.first(); return; }
    const el = Focus.el;
    if (el._list && el._list.move(dir)) return;
    const group = el.closest('.group');
    if (group) {
      const inside = Focus.search(dir, el, Focus.candidates(group, true));
      if (inside) { Focus.set(inside); return; }
    }
    const next = Focus.search(dir, el, Focus.candidates(Focus.root));
    if (next) Focus.enter(next);
  },

  /// Opens something on top that takes the focus until it is closed.
  push(el, onBack) {
    const layer = { el: el, onBack: onBack, previous: Focus.el };
    Focus.layers.push(layer);
    return layer;
  },
  pop(layer) {
    const i = Focus.layers.indexOf(layer);
    if (i < 0) return;
    const top = i === Focus.layers.length - 1;
    Focus.layers.splice(i, 1);
    if (top) {
      if (layer.previous && document.body.contains(layer.previous) && Focus.root.contains(layer.previous)) Focus.set(layer.previous, { pointer: true });
      else { if (Focus.el) Focus.el.classList.remove('focus'); Focus.el = null; }
    }
  }
};

/// A list, grid or shelf that keeps only the visible items in the page, so it can hold tens of thousands.
class VList {
  constructor(o) {
    this.o = o;
    this.items = o.items || [];
    this.cols = o.cols || 1;
    this.across = !!o.horizontal;
    this.pad = o.pad || 0;          // before the first and after the last row
    this.side = o.side || 0;        // at both sides
    this.index = -1;
    this.offset = 0;
    this.nodes = {};
    this.inner = h('div.vinner');
    this.el = h('div.vlist' + (o.cls ? '.' + o.cls : ''), null, this.inner);
    this.el._vlist = this;
    this.el.addEventListener('wheel', e => { e.preventDefault(); this.scrollTo(this.offset + (e.deltaY > 0 ? 1 : -1) * this.o.size); });
  }

  rows() { return Math.ceil(this.items.length / this.cols); }
  view() { return this.viewSize || (this.viewSize = this.across ? this.el.clientWidth : this.el.clientHeight); }
  can(i) { return i >= 0 && i < this.items.length && !(this.o.skip && this.o.skip(this.items[i])); }
  hasTargets() { return this.items.some((x, i) => this.can(i)); }

  set(items, index) {
    this.items = items;
    this.clear();
    this.index = index === undefined ? -1 : index;
    this.offset = 0;
    this.viewSize = 0;
    if (this.index >= 0) this.offset = this.wanted(this.index, true);
    this.apply(true);
    this.draw();
  }
  clear() {
    Object.keys(this.nodes).forEach(k => remove(this.nodes[k]));
    this.nodes = {};
  }
  /// Draws the items again, for example after a favourite changed.
  refresh() {
    const had = Focus.el && Focus.el._list === this;
    this.clear();
    this.draw();
    if (had && this.nodes[this.index]) Focus.set(this.nodes[this.index], { pointer: true });
  }

  limit() { return Math.max(0, this.rows() * this.o.size + this.pad * 2 - this.view()); }
  wanted(i, center) {
    const at = Math.floor(i / this.cols) * this.o.size + this.pad;
    const view = this.view(), size = this.o.size;
    if (center) return clamp(at - (view - size) / 2, 0, this.limit());
    const margin = Math.min(size, (view - size) / 2);
    let to = this.offset;
    if (at - margin < to) to = at - margin;
    else if (at + size + margin > to + view) to = at + size + margin - view;
    return clamp(to, 0, this.limit());
  }
  scrollTo(offset) {
    this.offset = clamp(offset, 0, this.limit());
    this.apply();
    this.draw();
  }
  apply(jump) {
    this.inner.style.transition = jump ? 'none' : '';
    this.inner.style.transform = this.across ? 'translate3d(' + -this.offset + 'px,0,0)' : 'translate3d(0,' + -this.offset + 'px,0)';
  }

  draw() {
    if (!this.view()) return;
    const size = this.o.size;
    const first = Math.max(0, Math.floor((this.offset - this.pad) / size) - 2) * this.cols;
    const last = Math.min(this.items.length, (Math.ceil((this.offset + this.view() - this.pad) / size) + 2) * this.cols);
    Object.keys(this.nodes).forEach(k => {
      if ((k < first || k >= last) && this.nodes[k] !== Focus.el) { remove(this.nodes[k]); delete this.nodes[k]; }
    });
    for (let i = first; i < last; i++) if (!this.nodes[i]) this.make(i);
    if (this.o.shown) this.o.shown(first, last);
  }
  make(i) {
    const item = this.items[i], can = this.can(i);
    const node = this.o.render(item, i);
    const row = Math.floor(i / this.cols), col = i % this.cols;
    node.classList.add('vitem');
    const at = row * this.o.size + this.pad;
    if (this.across) { node.style.left = at + 'px'; node.style.top = this.side + 'px'; }
    else { node.style.top = at + 'px'; node.style.left = this.side + col * (this.o.cross || 0) + 'px'; }
    if (can) {
      node.classList.add('f');
      node._list = this;
      node._index = i;
      node._click = () => { if (this.o.select) this.o.select(item, i); };
      if (this.o.hold) node._hold = () => this.o.hold(item, i);
    }
    this.nodes[i] = node;
    this.inner.appendChild(node);
    return node;
  }

  focused(node, pointer) {
    this.index = node._index;
    if (!pointer) {
      const to = this.wanted(this.index);
      if (to !== this.offset) this.scrollTo(to);
    }
    if (this.o.focus) this.o.focus(this.items[this.index], this.index);
  }
  go(i, center) {
    if (!this.can(i)) return false;
    if (center) { this.offset = this.wanted(i, true); this.apply(true); }
    this.draw();
    Focus.set(this.nodes[i] || this.make(i));
    return true;
  }
  enter() {
    if (this.can(this.index)) {
      this.go(this.index);
      return;
    }
    for (let i = 0; i < this.items.length; i++) if (this.can(i)) { this.go(i); return; }
  }
  /// Page up and page down of the channel button.
  page(step) {
    const rows = Math.max(1, Math.floor(this.view() / this.o.size) - 1);
    let i = clamp(this.index + step * rows * this.cols, 0, this.items.length - 1);
    while (i >= 0 && i < this.items.length && !this.can(i)) i += step;
    this.go(i);
  }

  move(dir) {
    const i = this.index, n = this.items.length;
    if (this.across) {
      if (dir === 'left' || dir === 'right') {
        const step = dir === 'right' ? 1 : -1;
        for (let k = i + step; k >= 0 && k < n; k += step) if (this.can(k)) return this.go(k);
        return true;
      }
      return false;
    }
    if (dir === 'left' || dir === 'right') {
      const col = i % this.cols;
      if (dir === 'left' && col > 0 && this.can(i - 1)) return this.go(i - 1);
      if (dir === 'right' && col < this.cols - 1 && this.can(i + 1)) return this.go(i + 1);
      return false;
    }
    const step = dir === 'down' ? this.cols : -this.cols;
    for (let k = i + step; k >= 0 && k < n; k += step) if (this.can(k)) return this.go(k);
    if (dir === 'down') {
      // A last row that is not full.
      if (Math.floor(i / this.cols) < this.rows() - 1 && this.can(n - 1)) return this.go(n - 1);
      return true;
    }
    if (this.offset) this.scrollTo(0);
    return false;
  }
}
