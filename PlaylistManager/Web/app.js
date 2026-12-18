"use strict";

const $ = id => document.getElementById(id);
const kinds = ["live", "movies", "series"];
const titles = { live: "Live TV", movies: "Movies", series: "Series" };
const pageSize = 60, itemSize = 80;
const copy = value => JSON.parse(JSON.stringify(value));
const key = (kind, id) => kind + ":" + id;
let session, overview, profile, data, rules, original;
let section = "live", category = null, categoryQuery = "", itemQuery = "";
let categoryPage = 0, itemPage = 0, itemResult = null, selected = new Set(), dirty = false;

function element(tag, text, cls) {
  const node = document.createElement(tag);
  if (text !== undefined) node.textContent = text;
  if (cls) node.className = cls;
  return node;
}
function button(label, action, cls) {
  const node = element("button", label, cls);
  node.type = "button";
  node.onclick = action;
  return node;
}
function guarded(action) {
  return async (...args) => {
    try { await action(...args); } catch (error) { notice(error.message); }
  };
}
function notice(message) { $("notice").textContent = message || ""; }
function changed() {
  dirty = true;
  $("save").textContent = "Save & Sync •";
}
async function api(path, body) {
  const options = body === undefined ? {} : {
    method: "POST",
    headers: { "Content-Type": "application/json", "X-StreamOne-CSRF": session.csrf },
    body: JSON.stringify(body)
  };
  let response = await fetch(path, options);
  if (response.status === 403 && body !== undefined) {
    session = await fetch("/api/session").then(r => r.json());
    options.headers["X-StreamOne-CSRF"] = session.csrf;
    response = await fetch(path, options);
  }
  if (!response.ok) {
    let message = "Request failed (" + response.status + ")";
    try { message = (await response.json()).error || message; } catch {}
    if (response.status === 409) message = "This library changed elsewhere. Reload the library before saving again.";
    throw Error(message);
  }
  const text = await response.text();
  return text ? JSON.parse(text) : null;
}
function panel(title) {
  const node = element("section", undefined, "panel");
  node.append(element("h2", title));
  return node;
}
function check(value, action) {
  const node = element("input");
  node.type = "checkbox";
  node.checked = !!value;
  node.onchange = () => action(node.checked);
  return node;
}
function input(value, action) {
  const node = element("input");
  node.type = "text";
  node.maxLength = 256;
  node.value = value;
  node.onchange = () => { if (node.value.trim()) action(node.value.trim()); };
  return node;
}
function search(value, placeholder, action) {
  const node = element("input");
  node.type = "search";
  node.placeholder = placeholder;
  node.value = value;
  let timer;
  node.oninput = () => {
    clearTimeout(timer);
    timer = setTimeout(guarded(() => action(node.value)), 200);
  };
  return node;
}
function pager(parent, pages, current, go) {
  const row = element("div", undefined, "pager");
  const previous = button("Previous", guarded(() => go(current - 1)));
  const next = button("Next", guarded(() => go(current + 1)));
  previous.disabled = current <= 0;
  next.disabled = current + 1 >= pages;
  row.append(previous, element("small", "Page " + (current + 1) + " of " + Math.max(1, pages)), next);
  parent.append(row);
}
function enableFiltering() {
  if (!rules.fullLibrary) return;
  rules.fullLibrary = false;
  for (const c of data.categories) {
    const k = key(c.kind, c.id);
    if (!rules.categories[k]) rules.categories[k] = { visible: true };
  }
  changed();
}
function categoryRule(c) {
  return rules.categories[key(c.kind, c.id)] ||
    { visible: rules.fullLibrary || rules.newCategoryPolicy === "enable" };
}
function itemRule(kind, id) { return rules.items[key(kind, id)] || {}; }
function changeCategory(c, patch) {
  if ("visible" in patch) enableFiltering();
  rules.categories[key(c.kind, c.id)] = { ...categoryRule(c), ...patch };
  changed();
}
function changeItem(kind, id, patch) {
  if ("visible" in patch) enableFiltering();
  rules.items[key(kind, id)] = { ...itemRule(kind, id), ...patch };
  changed();
}
function isFavorite(kind, id) {
  return itemRule(kind, id).favorite ?? (data.favorites || []).includes(key(kind, id));
}
function categoryList() {
  const q = categoryQuery.toLocaleLowerCase();
  return data.categories.filter(c => c.kind === section &&
    (c.name.toLocaleLowerCase().includes(q) || c.id.includes(q)))
    .sort((a, b) => (categoryRule(a).order ?? 1e9) - (categoryRule(b).order ?? 1e9));
}
function draw() {
  const active = document.activeElement;
  const searchPlaceholder = active?.type === "search" ? active.placeholder : null;
  const caret = searchPlaceholder ? active.selectionStart : null;
  document.querySelectorAll("#nav button").forEach(b => b.classList.toggle("active", b.dataset.section === section));
  const root = $("content");
  root.replaceChildren();
  if (section === "sync" && (!data || !rules)) {
    drawSync(root);
  } else if (!data || !rules) {
    root.append(element("h1", "Connect your Apple TV"),
      element("p", "Open Playlist Manager in StreamNit settings and select this PC. Verify the fingerprint before approving pairing."));
  } else if (kinds.includes(section)) drawKind(root);
  else if (section === "groups") drawGroups(root);
  else if (section === "favorites") drawFavorites(root);
  else if (section === "settings") drawSettings(root);
  else if (section === "sync") drawSync(root);
  if (searchPlaceholder) {
    const replacement = [...root.querySelectorAll("input[type=search]")].find(n => n.placeholder === searchPlaceholder);
    if (replacement) {
      replacement.focus();
      if (caret !== null) { try { replacement.setSelectionRange(caret, caret); } catch {} }
    }
  }
}
function drawKind(root) {
  root.append(element("h1", titles[section]),
    element("p", "Choose categories and open one to edit its contents.", "muted"));
  const all = data.categories.filter(c => c.kind === section);
  const active = all.filter(c => rules.fullLibrary || categoryRule(c).visible).length;
  const stats = element("div", undefined, "stats");
  for (const [value, label] of [[all.length, "Categories"], [active, "Active categories"], [all.length - active, "Hidden categories"]]) {
    const stat = element("div", undefined, "stat");
    stat.append(element("b", value), element("small", label));
    stats.append(stat);
  }
  const extra = element("div", undefined, "stats");
  root.append(stats, extra);
  const currentKind = section;
  guarded(async () => {
    const result = await api("/api/stats/" + profile + "/" + currentKind);
    if (!extra.isConnected) return;
    for (const [value, label] of [[result.items, "Cached items"], [result.active, "Active cached items"],
      [result.items - result.active, "Hidden cached items"], [result.coverage + "/" + result.categories, "Categories cached"]]) {
      const stat = element("div", undefined, "stat");
      stat.append(element("b", typeof value === "number" ? value.toLocaleString() : value), element("small", label));
      extra.append(stat);
    }
  })();
  const p = panel("Provider categories");
  const bar = element("div", undefined, "toolbar");
  bar.append(search(categoryQuery, "Search categories", value => { categoryQuery = value; categoryPage = 0; draw(); }),
    button("Select all matches", () => { enableFiltering(); categoryList().forEach(c => changeCategory(c, { visible: true })); draw(); }),
    button("Deselect all matches", () => { enableFiltering(); categoryList().forEach(c => changeCategory(c, { visible: false })); draw(); }));
  p.append(bar);
  const list = categoryList();
  categoryPage = Math.min(categoryPage, Math.max(0, Math.ceil(list.length / pageSize) - 1));
  const rows = element("div", undefined, "rows");
  for (const [index, c] of list.slice(categoryPage * pageSize, (categoryPage + 1) * pageSize).entries()) {
    const rule = categoryRule(c), row = element("div", undefined, "row");
    row.append(check(rules.fullLibrary || rule.visible, v => { changeCategory(c, { visible: v }); draw(); }),
      element("span", rule.name || c.name, "name"));
    const count = (data.catalogCounts || []).find(x => x.key === key(c.kind, c.id))?.count ?? c.count;
    if (count != null) row.append(element("small", count.toLocaleString() + " items"));
    function move(delta) {
      const at = categoryPage * pageSize + index, to = at + delta;
      if (to < 0 || to >= list.length) return;
      const reordered = list.slice();
      [reordered[at], reordered[to]] = [reordered[to], reordered[at]];
      reordered.forEach((c, i) => changeCategory(c, { order: i }));
      draw();
    }
    row.append(button("Open", guarded(async () => {
      category = c; itemPage = 0; itemQuery = ""; selected.clear(); await openItems(); draw();
    })), button("Rename", () => {
      const value = prompt("Local category name", rule.name || c.name);
      if (value?.trim()) { changeCategory(c, { name: value.trim() }); draw(); }
    }), button("↑", () => move(-1)), button("↓", () => move(1)));
    rows.append(row);
  }
  p.append(rows);
  pager(p, Math.ceil(list.length / pageSize), categoryPage, n => { categoryPage = n; draw(); });
  const actions = element("div", undefined, "actions");
  actions.append(button("Restore names", () => { all.forEach(c => changeCategory(c, { name: null })); draw(); }),
    button("Restore order", () => { all.forEach(c => changeCategory(c, { order: null })); draw(); }),
    button("Restore categories", () => { enableFiltering(); all.forEach(c => changeCategory(c, { visible: true })); draw(); }));
  p.append(actions);
  root.append(p);
  const manage = panel("Search content");
  manage.append(element("p", "Searches cached content across categories. Load more metadata from Apple TV when needed.", "muted"));
  const results = element("div");
  manage.append(search("", "Search loaded " + titles[section].toLowerCase(), guarded(async q => {
    results.replaceChildren();
    if (!q.trim()) return;
    const response = await api("/api/search/" + profile + "/" + section + "?q=" + encodeURIComponent(q));
    for (const item of response.items) {
      const row = element("div", undefined, "row");
      row.append(element("span", itemRule(section, item.id).name || item.name, "name"),
        button("Open category", guarded(async () => {
          const c = data.categories.find(c => c.kind === section && c.id === item.categoryID);
          if (c) { category = c; itemPage = 0; itemQuery = item.name; await openItems(); draw(); }
        })));
      results.append(row);
    }
    if (response.total > response.items.length) results.append(element("small", "Refine your search to see more results."));
  })), results, button("Request all category metadata", guarded(async () => {
    if (!confirm("Request metadata for every " + titles[section] + " category? This may use significant provider bandwidth.")) return;
    await api("/api/request-all/" + profile + "/" + section, {});
    notice("Metadata requested. Keep StreamOne TV open. Requests are processed sequentially.");
  })));
  root.append(manage);
  if (category?.kind === section) drawItems(root);
}
async function openItems() {
  itemResult = await api("/api/items/" + profile + "/" + category.kind + "/" + encodeURIComponent(category.id) +
    "?q=" + encodeURIComponent(itemQuery) + "&offset=" + (itemPage * itemSize) + "&limit=" + itemSize);
}
function chooseLogo(kind, id) {
  const file = element("input");
  file.type = "file";
  file.accept = "image/png,image/jpeg,image/webp";
  file.onchange = guarded(async () => {
    const imageFile = file.files[0];
    if (!imageFile) return;
    if (imageFile.size > 2 * 1024 * 1024) throw Error("Choose an image smaller than 2 MB.");
    const bitmap = await createImageBitmap(imageFile);
    try {
      if (bitmap.width > 8192 || bitmap.height > 8192) throw Error("Image dimensions are too large.");
      const canvas = element("canvas"), scale = Math.min(1, 192 / bitmap.width, 192 / bitmap.height);
      canvas.width = Math.max(1, Math.round(bitmap.width * scale));
      canvas.height = Math.max(1, Math.round(bitmap.height * scale));
      canvas.getContext("2d").drawImage(bitmap, 0, 0, canvas.width, canvas.height);
      const png = canvas.toDataURL("image/png").split(",")[1];
      if (png.length > 270000) throw Error("The resized logo is too large.");
      changeItem(kind, id, { logoPNG: png }); draw();
      notice("Local logo added to the draft.");
    } finally { bitmap.close(); }
  });
  file.click();
}
function drawItems(root) {
  const c = category, p = panel("Contents · " + (categoryRule(c).name || c.name));
  const bar = element("div", undefined, "toolbar");
  bar.append(search(itemQuery, "Search this category", guarded(async value => {
    itemQuery = value; itemPage = 0; await openItems(); draw();
  })), button("Load / refresh from TV", guarded(async () => {
    await api("/api/request/" + profile, { kind: c.kind, categoryID: c.id });
    notice("Requested from Apple TV. Keep StreamOne TV open.");
  })), button("Find duplicates", guarded(async () => {
    const duplicates = await api("/api/duplicates/" + profile + "/" + c.kind + "/" + c.id);
    const box = element("div", undefined, "rows");
    for (const group of duplicates) {
      const row = element("div", undefined, "row");
      row.append(element("span", group.name, "name"));
      for (const id of group.ids) row.append(button("Hide " + id, () => { changeItem(c.kind, id, { visible: false }); draw(); }));
      box.append(row);
    }
    if (!duplicates.length) box.append(element("p", "No duplicate names in this cached category."));
    p.append(box);
  })));
  p.append(bar);
  if (!itemResult?.total) {
    p.append(element("p", "Load this category from Apple TV to manage individual items.", "muted"));
    root.append(p);
    return;
  }
  const actions = element("div", undefined, "actions");
  actions.append(button("Select page", () => { itemResult.items.forEach(i => selected.add(i.id)); draw(); }),
    button("Clear selection", () => { selected.clear(); draw(); }),
    button("Hide selected", () => { selected.forEach(id => changeItem(c.kind, id, { visible: false })); selected.clear(); draw(); }),
    button("Restore selected", () => { selected.forEach(id => changeItem(c.kind, id, { visible: true })); selected.clear(); draw(); }));
  p.append(actions);
  const rows = element("div", undefined, "rows");
  const visible = itemResult.items.slice().sort((a, b) =>
    (itemRule(c.kind, a.id).order ?? 1e9) - (itemRule(c.kind, b.id).order ?? 1e9));
  function move(index, delta) {
    const to = index + delta;
    if (to < 0 || to >= visible.length) return;
    [visible[index], visible[to]] = [visible[to], visible[index]];
    visible.forEach((i, n) => changeItem(c.kind, i.id, { order: itemPage * itemSize + n }));
    itemResult.items = visible;
    draw();
  }
  for (const [index, i] of visible.entries()) {
    const rule = itemRule(c.kind, i.id), row = element("div", undefined, "row"), favorite = isFavorite(c.kind, i.id);
    row.append(check(selected.has(i.id), v => { if (v) selected.add(i.id); else selected.delete(i.id); }),
      check(rules.fullLibrary || rule.visible !== false, v => { changeItem(c.kind, i.id, { visible: v }); draw(); }),
      element("span", rule.name || i.name, "name"),
      button(favorite ? "★" : "☆", () => { changeItem(c.kind, i.id, { favorite: !favorite }); draw(); }),
      button("Rename", () => {
        const value = prompt("Local name", rule.name || i.name);
        if (value?.trim()) { changeItem(c.kind, i.id, { name: value.trim() }); draw(); }
      }), button("↑", () => move(index, -1)), button("↓", () => move(index, 1)));
    if (c.kind === "live" && rules.groups.length) {
      const select = element("select");
      select.append(new Option("Provider group", ""));
      for (const group of rules.groups) select.append(new Option(group.name, group.id));
      select.value = rule.groupID || "";
      select.onchange = () => changeItem(c.kind, i.id, { groupID: select.value || null });
      row.append(select);
    }
    if (c.kind === "live") {
      row.append(button("Logo", () => chooseLogo(c.kind, i.id)));
      if (rule.logoPNG) row.append(button("Restore logo", () => { changeItem(c.kind, i.id, { logoPNG: null }); draw(); }));
    }
    rows.append(row);
  }
  p.append(rows);
  pager(p, Math.ceil(itemResult.total / itemSize), itemPage, async n => { itemPage = n; await openItems(); draw(); });
  root.append(p);
}
function drawGroups(root) {
  root.append(element("h1", "Custom groups"), element("p", "Groups organize live channels locally.", "muted"));
  const p = panel("Groups"), name = input("", () => {});
  name.placeholder = "New group name";
  p.append(name, button("Create group", () => {
    if (!name.value.trim()) return;
    rules.groups.push({ id: crypto.randomUUID(), name: name.value.trim(), order: rules.groups.length });
    changed(); draw();
  }, "primary"));
  for (const group of rules.groups) {
    const row = element("div", undefined, "row");
    row.append(input(group.name, v => { group.name = v; changed(); }), button("Delete", () => {
      if (!confirm("Delete this local group? Channels return to their provider group.")) return;
      rules.groups = rules.groups.filter(g => g.id !== group.id);
      Object.values(rules.items).forEach(r => { if (r.groupID === group.id) r.groupID = null; });
      changed(); draw();
    }, "danger"));
    p.append(row);
  }
  root.append(p);
}
function drawFavorites(root) {
  root.append(element("h1", "Favourites"), element("p", "Favourites are scoped to this provider account.", "muted"));
  const p = panel("Saved favourites");
  const keys = new Set(data.favorites || []);
  for (const [k, rule] of Object.entries(rules.items)) {
    if (rule.favorite === true) keys.add(k);
    if (rule.favorite === false) keys.delete(k);
  }
  for (const k of [...keys].slice(0, 500)) {
    const [kind, id] = k.split(":"), rule = itemRule(kind, id);
    const row = element("div", undefined, "row");
    row.append(element("span", rule.name || k, "name"),
      button("Remove", () => { changeItem(kind, id, { favorite: false }); draw(); }));
    p.append(row);
  }
  if (!keys.size) p.append(element("p", "Mark a channel, movie or series with the star in its category.", "muted"));
  if (keys.size > 500) p.append(element("p", "Showing the first 500 favourites."));
  root.append(p);
}
function drawSettings(root) {
  root.append(element("h1", "Settings"));
  const p = panel("Visibility"), label = element("label");
  label.append(check(rules.fullLibrary, v => {
    if (v) rules.fullLibrary = true; else enableFiltering();
    changed(); draw();
  }), document.createTextNode(" Full library mode"));
  p.append(label, element("p", "Full library mode bypasses hidden categories and items for comparison.", "muted"));
  const select = element("select");
  for (const [v, label] of [["enable", "Enable new categories"], ["hide", "Hide new categories"], ["review", "Review new categories"]])
    select.append(new Option(label, v));
  select.value = rules.newCategoryPolicy;
  select.onchange = () => { rules.newCategoryPolicy = select.value; changed(); };
  p.append(element("p", "New provider categories"), select);
  root.append(p);
  const backup = panel("Backup and restore"), file = element("input");
  file.type = "file"; file.accept = ".json,application/json";
  file.onchange = guarded(async () => {
    const f = file.files[0];
    if (!f) return;
    if (f.size > 32 * 1024 * 1024) throw Error("Backup is too large.");
    const parsed = JSON.parse(await f.text());
    if (parsed.format !== 1 || !parsed.categories || !parsed.items || !Array.isArray(parsed.groups)) throw Error("Unsupported backup.");
    const validated = await api("/api/validate", parsed);
    if (!confirm("Replace the current draft with this backup?")) return;
    validated.version = rules.version; rules = validated; changed(); draw();
    notice("Backup loaded into the draft. Save to synchronize.");
  });
  backup.append(button("Export backup", () => {
    const saved = copy(rules); saved.version = 0;
    for (const k of data.favorites || []) {
      if (saved.items[k]?.favorite === undefined) saved.items[k] = { ...saved.items[k], favorite: true };
    }
    const url = URL.createObjectURL(new Blob([JSON.stringify(saved, null, 2)], { type: "application/json" }));
    const link = element("a"); link.href = url; link.download = "streamone-playlist-v1.json"; link.click();
    setTimeout(() => URL.revokeObjectURL(url), 1000);
  }), file, button("Reset customizations", () => {
    if (!confirm("Reset all local playlist customizations?")) return;
    rules = { format: 1, version: original.version, fullLibrary: true, newCategoryPolicy: "review",
      categories: {}, items: {}, groups: [] };
    changed(); draw();
  }, "danger"));
  root.append(backup);
}
function drawSync(root) {
  root.append(element("h1", "Synchronization"));
  const pairing = panel("Pairing");
  pairing.append(element("p", "Select this PC on Apple TV and compare the fingerprint. Use an address below if local discovery is unavailable."));
  for (const address of session.addresses) pairing.append(element("p", address, "name"));
  pairing.append(element("code", session.fingerprint));
  root.append(pairing);
  const pending = panel("Pending requests");
  for (const request of overview?.pairing || []) {
    const row = element("div", undefined, "row");
    row.append(element("span", request.name + " · " + request.code, "name"),
      button("Approve matching code", guarded(async () => { await api("/api/approve", { pairingID: request.pairingID }); await refreshOverview(); draw(); })));
    pending.append(row);
  }
  if (!overview?.pairing?.length) pending.append(element("p", "No pending requests.", "muted"));
  root.append(pending);
  const devices = panel("Paired devices");
  const saved = data?.savedVersion ?? data?.rules?.version;
  if (saved != null) devices.append(element("p", "Saved configuration · " + saved));
  if (data?.fullLibrary ?? data?.rules?.fullLibrary) {
    devices.append(element("p", "Full Library Mode is on. Saved visibility rules are inactive.", "muted"));
  }
  for (const device of data?.devices || []) {
    const row = element("div", undefined, "row");
    const applied = device.appliedVersion >= 0 ? "Saved on Apple TV · " + device.appliedVersion : "Awaiting Apple TV confirmation";
    const offered = device.offeredVersion == null || device.offeredVersion === device.appliedVersion
      ? "" : " · Offered to Apple TV · " + device.offeredVersion;
    row.append(element("span", device.name + " · " + applied + offered + " · " + (device.lastSeen || "Not yet synced"), "name"),
      button("Revoke", guarded(async () => {
        if (!confirm("Revoke this device?")) return;
        await api("/api/revoke", { deviceID: device.id }); await refreshStatus(); draw();
      })));
    devices.append(row);
  }
  devices.append(button("Reset all pairing sessions", guarded(async () => {
    if (!confirm("Revoke every paired device?")) return;
    await api("/api/reset-pairing", {}); await refreshStatus(); draw();
  }), "danger"));
  root.append(devices);
  const diagnostics = panel("Diagnostic report");
  const report = element("pre", "", "muted");
  diagnostics.append(button("Copy diagnostic report", async () => {
    await refreshStatus();
    const categories = data?.categories || [];
    const visible = categories.filter(c => rules.fullLibrary ||
      (rules.categories?.[c.kind + ":" + c.id]?.visible ?? rules.newCategoryPolicy === "enable")).length;
    const lines = [
      "StreamNit Playlist Manager synchronization",
      "Library: " + (profile?.slice(0, 8) || "none"),
      "Saved version: " + (data?.savedVersion ?? data?.rules?.version ?? "unknown"),
      "Full Library Mode: " + Boolean(data?.fullLibrary ?? rules.fullLibrary),
      "Categories: " + categories.length + " total, " + visible + " active, " + (categories.length - visible) + " hidden",
      "Cached categories: " + (data?.catalogCounts?.length ?? 0),
      "Pending catalog requests: " + (data?.requested?.length ?? 0),
      ...(data?.devices || []).map((device, index) =>
        "Apple TV " + (index + 1) + ": offered " + (device.offeredVersion ?? "none") +
        ", confirmed " + (device.appliedVersion ?? "none") +
        ", last seen " + (device.lastSeen ?? "never"))
    ];
    report.textContent = lines.join("\n");
    try { await navigator.clipboard.writeText(report.textContent); }
    catch { report.textContent += "\nSelect this report to copy it."; }
  }));
  diagnostics.append(report);
  root.append(diagnostics);
}
async function refreshOverview() {
  overview = await api("/api/overview");
  const ids = overview.state.profiles, box = $("profile");
  box.replaceChildren();
  // Several libraries can exist. Show which one the Apple TV uses, and open that one first.
  const recent = overview.state.devices.filter(d => ids.includes(d.accountID))
    .sort((a, b) => (Date.parse(b.lastSeen) || 0) - (Date.parse(a.lastSeen) || 0))[0]?.accountID;
  for (const id of ids) {
    const version = overview.state.libraries?.find(l => l.id === id)?.version ?? 0;
    box.append(new Option("Library " + id.slice(0, 8) + " · version " + version + (id === recent ? " · your Apple TV" : ""), id));
  }
  if (profile && ids.includes(profile)) box.value = profile;
  else if (ids.length) { profile = recent || ids[0]; box.value = profile; }
  const online = overview.state.devices.filter(d => d.lastSeen && Date.now() - Date.parse(d.lastSeen) < 90000).length;
  $("connection").textContent = online ? online + " Apple TV connected" : "No recent Apple TV connection";
}
async function refreshStatus() {
  if (!profile || !data) return;
  const fresh = await api("/api/status/" + profile);
  Object.assign(data, fresh);
}
async function loadProfile(id) {
  if (!id) return;
  profile = id; data = await api("/api/profile/" + id);
  rules = copy(data.rules); original = copy(rules); dirty = false;
  $("save").textContent = "Save & Sync";
  category = null; itemResult = null; draw();
}
$("save").onclick = guarded(async () => {
  if (!rules) return;
  const result = await api("/api/save/" + profile, { expectedVersion: original.version, rules });
  rules.version = result.version; original = copy(rules); dirty = false;
  data.savedVersion = result.version;
  data.fullLibrary = rules.fullLibrary;
  $("save").textContent = "Save & Sync";
  notice("Saved version " + result.version + ". Apple TV will apply it when connected.");
});
$("profile").onchange = guarded(async event => {
  if (dirty && !confirm("Discard unsaved changes?")) { event.target.value = profile; return; }
  await loadProfile(event.target.value);
});
$("nav").onclick = event => {
  const b = event.target.closest("button[data-section]");
  if (!b) return;
  section = b.dataset.section; category = null; categoryQuery = ""; categoryPage = 0; draw();
};
window.addEventListener("beforeunload", event => { if (dirty) { event.preventDefault(); event.returnValue = ""; } });
(async () => {
  try {
    const key = location.hash.slice(1);
    if (key) {
      history.replaceState(null, "", location.pathname);
      const login = await fetch("/api/login", { method: "POST", headers: { "Content-Type": "application/json" },
        body: JSON.stringify({ key }) });
      if (!login.ok) throw Error("The local browser sign-in expired. Open the URL shown in the companion window.");
    }
    session = await api("/api/session"); await refreshOverview();
    if (profile) await loadProfile(profile); else draw();
    setInterval(guarded(async () => {
      const hadData = !!data;
      await refreshOverview();
      if (!hadData && profile) { await loadProfile(profile); return; }
      await refreshStatus();
      if (section === "sync" && !dirty) draw();
    }), 10000);
  } catch (error) { notice(error.message + " Open the URL shown in the companion window to sign in."); }
})();
