// Dependency-free checks of the console page's own logic (assets/console.html),
// run on a minimal stand-in for the DOM and fetch. Not a browser or layout
// test (test_console_browser.mjs is): it drives the page's real script through
// its event handlers, the events and the status responses the test hands it.
//
//   node KairosChain_mcp_server/templates/skillsets/kairomone/assets/test_console_logic.mjs
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import vm from 'node:vm';
import { fileURLToPath } from 'node:url';

const root = path.dirname(fileURLToPath(import.meta.url));
const script = fs.readFileSync(path.join(root, 'console.html'), 'utf8').match(/<script>([\s\S]*)<\/script>/)[1];
const TOKEN = 'a'.repeat(64);
const SESSION = 'b'.repeat(64);
const MOMO_ART = 'data:image/svg+xml;base64,PHN2Zz5tb21vPC9zdmc+';
const PIP_ART = 'data:image/svg+xml;base64,PHN2Zz5waXA8L3N2Zz4=';
const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms));

class Node {
  constructor(doc, tag, text = '') {
    Object.assign(this, { doc, tagName: tag.toUpperCase(), children: [], parentNode: null, attrs: {}, listeners: {}, own: text,
                          hidden: false, disabled: false, checked: false, type: '', name: '', id: '', className: '' });
    this.fieldValue = '';
  }
  get value() {
    if (this.tagName !== 'SELECT') return this.fieldValue;
    const o = this.options[this.selectedIndex || 0];
    return o ? o.value : '';
  }
  set value(v) {
    if (this.tagName !== 'SELECT') { this.fieldValue = String(v); return; }
    const i = this.options.findIndex((o) => o.value === v);
    if (i >= 0) this.selectedIndex = i;
  }
  get options() { return this.children.filter((c) => c.tagName === 'OPTION'); }
  get firstChild() { return this.children[0] || null; }
  get lastElementChild() { return this.children.filter((c) => c.tagName !== '#TEXT').slice(-1)[0] || null; }
  appendChild(c) { c.parentNode = this; this.children.push(c); return c; }
  removeChild(c) { this.children = this.children.filter((x) => x !== c); if (this.tagName === 'SELECT') this.selectedIndex = 0; return c; }
  get textContent() { return this.own + this.children.map((c) => c.textContent).join(''); }
  set textContent(v) { this.own = String(v); this.children = []; }
  setAttribute(k, v) { this.attrs[k] = String(v); }
  getAttribute(k) { return k in this.attrs ? this.attrs[k] : null; }
  addEventListener(type, fn) { (this.listeners[type] ||= []).push(fn); }
  fire(type) { (this.listeners[type] || []).forEach((fn) => fn({ preventDefault() {}, target: this, detail: 1 })); }
  focus() { this.doc.activeElement = this; }
  setSelectionRange(a, b) { this.selectionStart = a; this.selectionEnd = b; }
  all() { return this.children.flatMap((c) => [c, ...c.all()]); }
  querySelectorAll(sel) { return this.all().filter((n) => matches(n, sel)); }
  querySelector(sel) { return this.querySelectorAll(sel)[0] || null; }
}
function matches(n, sel) {
  let m;
  if ((m = /^(\w+)\.([\w-]+)$/.exec(sel))) return n.tagName === m[1].toUpperCase() && n.className.split(/\s+/).includes(m[2]);
  if ((m = /^input\[type=(\w+)\](:checked)?$/.exec(sel))) return n.tagName === 'INPUT' && n.type === m[1] && (!m[2] || n.checked);
  if ((m = /^(\w+)$/.exec(sel))) return n.tagName === m[1].toUpperCase();
  throw new Error(`selector not supported here: ${sel}`);
}

// The garden page's markup (design log/kairomone_garden_20261123/garden_page_design_20261125.md §3.2, §6):
// the stand-in takes the parts the new script finds by id or class straight from console.html, so the
// test follows the markup as it is written rather than a guess of it. A small parser: tags, attributes,
// text; void elements close themselves.
const markupOf = (html) => html.replace(/<script>[\s\S]*<\/script>/, '').replace(/<style>[\s\S]*?<\/style>/, '');
const ENTITIES = { amp: '&', lt: '<', gt: '>', quot: '"', '#39': "'", nbsp: ' ' };
const decode = (s) => s.replace(/&(amp|lt|gt|quot|#39|nbsp);/g, (_, e) => ENTITIES[e]);
function parseMarkup(html) {
  const root = { tag: '#root', attrs: {}, children: [] };
  const stack = [root];
  const VOID = new Set(['img', 'input', 'br', 'hr', 'meta', 'link', 'source', 'wbr', 'path', 'circle', 'ellipse', 'rect', 'line', 'polygon', 'polyline']);
  const re = /<!--[\s\S]*?-->|<(\/?)([a-zA-Z][\w-]*)((?:\s+[^\s=>/]+(?:\s*=\s*(?:"[^"]*"|'[^']*'|[^\s>]+))?)*)\s*(\/?)>|([^<]+)/g;
  let m;
  while ((m = re.exec(html))) {
    if (m[0].startsWith('<!--')) continue;
    if (m[5] !== undefined) { stack[stack.length - 1].children.push({ text: decode(m[5]) }); continue; }
    const [, close, name, raw, selfClose] = m;
    const tag = name.toLowerCase();
    if (close) {
      for (let i = stack.length - 1; i > 0; i -= 1) if (stack[i].tag === tag) { stack.length = i; break; }
      continue;
    }
    const attrs = {};
    for (const a of raw.matchAll(/([^\s=>/]+)(?:\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s>]+)))?/g)) attrs[a[1].toLowerCase()] = decode(a[2] ?? a[3] ?? a[4] ?? '');
    const node = { tag, attrs, children: [] };
    stack[stack.length - 1].children.push(node);
    if (!VOID.has(tag) && !selfClose) stack.push(node);
  }
  return root;
}
const MARKUP = parseMarkup(markupOf(fs.readFileSync(path.join(root, 'console.html'), 'utf8')));
const walkMarkup = (n) => (n.children || []).flatMap((c) => (c.tag ? [c, ...walkMarkup(c)] : []));
// The new elements the script finds: by id, and the jump buttons by class. The L0 hint's words are the markup's
// (R11), so the stand-in takes that element from the markup too.
const GRAFTED_IDS = ['figure', 'st-stages', 'st-now', 'wait-note', 'wardrobe', 'st-l0-hint'];
// extra: more ids a case takes from the markup (R12: the wait card's first words are the markup's).
function graftMarkup(doc, body, extra = []) {
  const all = walkMarkup(MARKUP);
  const make = (src) => {
    const n = new Node(doc, src.tag);
    for (const [k, v] of Object.entries(src.attrs)) {
      if (k === 'id') n.id = v;
      else if (k === 'class') n.className = v;
      else if (k === 'hidden') n.hidden = true;
      else if (k === 'disabled') n.disabled = true;
      else if (k === 'checked') n.checked = true;
      else if (k === 'type') n.type = v;
      else if (k === 'name') n.name = v;
      else if (k === 'value') n.value = v;
      n.setAttribute(k, v);
    }
    if (n.id) doc.byId[n.id] = n;
    for (const c of src.children) {
      if (c.tag) n.appendChild(make(c));
      else if (c.text.trim()) n.appendChild(new Node(doc, '#text', c.text));
    }
    return n;
  };
  const taken = new Set();
  const mark = (src) => { taken.add(src); walkMarkup(src).forEach((c) => taken.add(c)); };
  for (const id of [...GRAFTED_IDS, ...extra]) {
    const src = all.find((n) => n.attrs.id === id);
    if (src) { mark(src); body.appendChild(make(src)); }
  }
  for (const src of all.filter((n) => n.tag === 'button' && (n.attrs.class || '').split(/\s+/).includes('jump') && !taken.has(n))) {
    mark(src);
    body.appendChild(make(src));
  }
}
// The tab's storage: a stub that keeps nothing, or (options.storage) one that keeps what it is given and logs each
// call. Both can be walked as a browser's can (length, key), so the page can find every key it kept (design R7).
function storageFor(seed) {
  if (!seed) return { length: 0, key: () => null, getItem: () => null, setItem() {}, removeItem() {} };
  const kept = new Map(Object.entries(seed));
  const calls = [];
  return { kept, calls, get length() { return kept.size; }, key: (i) => (Number.isInteger(i) && i >= 0 && i < kept.size ? [...kept.keys()][i] : null),
           getItem: (k) => (kept.has(k) ? kept.get(k) : null),
           setItem: (k, v) => { calls.push(['set', k, String(v)]); kept.set(k, String(v)); },
           removeItem: (k) => { calls.push(['remove', k]); kept.delete(k); } };
}

// options.reload: the tab is reloaded, so the address has no bootstrap and the tab's storage holds the session the
// page kept; options.bootstrap 'spent': the console refuses the address's bootstrap, 'unreachable': the exchange gets
// no answer (its fetch rejects), 'none': the address carries no bootstrap; options.confirm: the answer window.confirm
// gives; options.graft: more ids the stand-in takes from the markup.
// Added for the control-state block at the end of this file (nothing changes for a case that does not use them): a
// poll can also be answered with a status (polls[i].answer), a request's fetch rejects when the page aborts it, and
// with options.timers the page's timers are listed, so a case can run every one of them before its time (runTimers)
// or drop them (dropTimers).
// Added for U3's hold (design 2026-11-30): with options.observer the page finds a stand-in for MutationObserver
// and a window that keeps its listeners. A browser calls the observer after every task that changed the
// document; here a case does that itself (changed), after the events or answers it let the page read, and fires
// a window event itself (windowFire). The two stand-ins keep their listeners apart, as a browser does: an image's
// load or error event passes the document on its way down and never reaches the window (the DOM gives a document
// no parent for a load event), so a case fires it at the document (elementEvent), and only a listener set there
// with capture hears it.
function page(options = {}) {
  const doc = { byId: {}, title: '', activeElement: null };
  const body = new Node(doc, 'body');
  const tags = { message: 'textarea', 'kairomone-select': 'select', 'create-id': 'input', 'create-free': 'textarea', 'learn-cycles': 'input',
                 'skill-source': 'select', art: 'img' };
  doc.getElementById = (id) => (doc.byId[id] ||= Object.assign(body.appendChild(new Node(doc, tags[id] || 'div')), { id }));
  doc.createElement = (tag) => new Node(doc, tag);
  doc.createTextNode = (text) => new Node(doc, '#text', text);
  doc.querySelectorAll = (sel) => body.querySelectorAll(sel);
  const docListeners = {};
  doc.addEventListener = (type, fn, capture) => { (docListeners[type] ||= []).push({ fn, capture: capture === true }); };
  graftMarkup(doc, body, options.graft || []);
  // The markup the script finds by class or inside fieldsets: every request button (button.q) as the markup holds
  // it, with its id, its request and whether it starts out of sight (design 2026-11-30 §7).
  for (const src of walkMarkup(MARKUP).filter((n) => n.tag === 'button' && (n.attrs.class || '').split(/\s+/).includes('q'))) {
    const b = body.appendChild(new Node(doc, 'button'));
    Object.assign(b, { className: src.attrs.class, hidden: 'hidden' in src.attrs, disabled: 'disabled' in src.attrs });
    b.textContent = src.children.filter((c) => !c.tag).map((c) => c.text).join('').trim();
    if (src.attrs.id) { b.id = src.attrs.id; doc.byId[b.id] = b; }
    b.setAttribute('data-place', src.attrs['data-place']);
  }
  for (const [value, on] of [['learned', true], ['owner_written', true], ['received', false], ['inherited', false]]) {
    doc.getElementById('export-kinds').appendChild(Object.assign(new Node(doc, 'input'), { type: 'checkbox', value, checked: on }));
  }
  doc.getElementById('learn-cycles').value = '3';

  const requests = [];
  const polls = [];
  const answer = (status, data) => ({ ok: status < 400, status, text: async () => JSON.stringify(data), json: async () => data });
  const fetch = (url, init = {}) => {
    if (url === '/session' && options.bootstrap === 'unreachable') return Promise.reject(new TypeError('Failed to fetch'));
    if (url === '/session') return Promise.resolve(options.bootstrap === 'spent' ? answer(403, { error: 'forbidden' }) : answer(200, { session: SESSION }));
    // A poll is answered with events (emit) or fails (failPoll): its fetch rejects, as a browser's does when the
    // console is gone (R11).
    if (url.startsWith('/events')) {
      return new Promise((resolve, reject) => polls.push(Object.assign((events) => resolve(answer(200, { events, last: 0 })),
                                                                     { reject: () => reject(new TypeError('Failed to fetch')),
                                                                       answer: (status, data) => resolve(answer(status, data)) })));
    }
    // reject: no answer at all, the fetch itself rejects, as a browser's does when the console's reply never arrives (R10).
    return new Promise((resolve, reject) => {
      // A request the page gives up by aborting it rejects, as a browser's fetch does.
      if (init.signal && typeof init.signal.addEventListener === 'function') {
        init.signal.addEventListener('abort', () => reject(Object.assign(new Error('The operation was aborted.'), { name: 'AbortError' })));
      }
      requests.push({ url, method: init.method, body: init.body ? JSON.parse(init.body) : null,
                      resolve: (data, status = 200) => resolve(answer(status, data)),
                      fail: () => resolve(answer(500, { error: 'stand-in failure' })),
                      reject: () => reject(new TypeError('Failed to fetch')) });
    });
  };
  // options.timers: each timer the page sets is listed and still runs at its time, unless a case runs or drops it first.
  const timers = [];
  const pageSetTimeout = !options.timers ? setTimeout : (fn, ms, ...rest) => {
    const t = { ms: Number(ms) || 0, done: false, run: () => { if (!t.done) { t.done = true; fn(...rest); } } };
    t.id = setTimeout(t.run, ms);
    timers.push(t);
    return t.id;
  };
  const pageClearTimeout = !options.timers ? clearTimeout : (id) => {
    const t = timers.find((x) => x.id === id);
    if (t) t.done = true;
    clearTimeout(id);
  };
  // Every timer the page has set and not yet run or cleared runs now, shortest first, and so does each one they set.
  // upTo: only the timers set for that many milliseconds or fewer (a status read's, not a time limit's).
  const runTimers = (upTo = Infinity) => {
    for (let round = 0; round < 20; round += 1) {
      const due = timers.filter((t) => !t.done && t.ms <= upTo).sort((a, b) => a.ms - b.ms);
      if (!due.length) return;
      for (const t of due) { clearTimeout(t.id); t.run(); }
    }
  };
  const dropTimers = () => { for (const t of timers) { if (!t.done) { t.done = true; clearTimeout(t.id); } } };
  let seq = 0;
  const emit = async (...events) => {
    for (let i = 0; i < 50 && !polls.length; i += 1) await sleep(5);
    const poll = polls.shift();
    assert.ok(poll, 'the page is polling for events');
    poll(events.map((e) => ({ seq: ++seq, at: '2026-11-02T10:00:00Z', ...e })));
    await sleep(10);
  };
  // The poll the page is waiting on fails. A page that has not ended polls again a second later.
  const failPoll = async () => {
    for (let i = 0; i < 50 && !polls.length; i += 1) await sleep(5);
    const poll = polls.shift();
    assert.ok(poll, 'the page is polling for events');
    poll.reject();
    await sleep(10);
  };
  const storage = storageFor(options.reload ? { 'kairomone-console-session': SESSION, ...(options.storage || {}) } : options.storage);
  const watch = { fn: null, observed: null, listeners: {} };
  class Watch { constructor(fn) { watch.fn = fn; } observe(node, what) { watch.observed = what; } takeRecords() { return []; } disconnect() {} }
  const context = {
    document: doc, fetch, setTimeout: pageSetTimeout, clearTimeout: pageClearTimeout, TextEncoder, AbortController, console, performance,
    location: { hash: options.reload || options.bootstrap === 'none' ? '' : `#${TOKEN}`, pathname: '/', search: '', reload() {} },
    history: { replaceState() {} },
    sessionStorage: storage,
    window: { addEventListener(type, fn) { if (options.observer) (watch.listeners[type] ||= []).push(fn); }, confirm: () => options.confirm === true },
    ...(options.observer ? { MutationObserver: Watch } : {})
  };
  vm.createContext(context);
  vm.runInContext(script, context, { filename: 'console.js' });
  return { doc, requests, polls, emit, failPoll, storage, runTimers, dropTimers, $: (id) => doc.getElementById(id), watch, docListeners,
           changed: () => { assert.ok(watch.fn, 'the page set an observer up'); watch.fn([], null); },
           windowFire: (type) => (watch.listeners[type] || []).forEach((fn) => fn({ type })),
           // An event of an element that does not bubble (an image's load or error): heard on the document by a
           // capturing listener only, and never on the window.
           elementEvent: (type) => (docListeners[type] || []).filter((l) => l.capture).forEach((l) => l.fn({ type })) };
}

const own = (id, title, hex) => ({ entry_id: id, sha256: hex.repeat(64), title });
const fixture = (shown, name, proposal, identity = shown, extra = {}) => ({
  data_dir: '/fixture', shown,
  kairomones: [{ listing_id: 'momo', name: 'Momo' }, { listing_id: 'pip', name: 'Pip' }, { listing_id: 'twin', name: 'Momo' }],
  kinds: [{ kind: 'animal', label: '動物', traits: ['curious'] }],
  status: { schema_version: 1, initialized: true, profile: { display_name: name }, kairomone: { listing_id: shown, identity },
            progression: { level: 7, level_cap: 999, total_xp: 70, stage: { id: 'hatchling', ja: '幼体' } },
            profession: { current: null, tier: 0, branch: { due: false, offer: null } },
            integrity: { state: 'readable', valid: true, block_count: 12, pending_count: 0, host_l0: { state: 'unchanged' } },
            autonomy: { live: true, used_cycles: 2, max_cycles: 5, remaining_cycles: 3, policy: { declared: false, limit: null } } },
  waiting: { art: { shown: 'egg', data_uri: shown === 'pip' ? PIP_ART : MOMO_ART, waiting: [] },
             proposals: [{ proposal: proposal, kind: 'profile', name, sha256: 'c'.repeat(64) }] },
  lean: { subjects: [{ id: 'botany', en: 'Botany', ja: '植物学' }], owner_words: 'もっと苔のことを知ってほしい', request_id: 'lean_1' },
  skills: [{ sha256: 'f'.repeat(64), name: 'Count the moss', description: 'Measure before believing',
             methods: [{ id: 'quantify', en: 'Quantify', ja: '数で確かめる' }], focus: [{ id: 'botany', en: 'Botany', ja: '植物学' }] }],
  own_growth: [own('growth_moss', 'Moss on north faces', 'd'), own('growth_fern', 'Ferns', 'e')], own_growth_total: 2,
  lifetime_cycles: 4, lifetime_unknown: null, learned_subjects: [{ id: 'botany', en: 'Botany', ja: '植物学', count: 3 }],
  art_history: { digest: '1'.repeat(64), count: 2 },
  ...extra
});
// The request button that sends one PLACE text (button.q, by its data-place).
const quick = (p, key) => p.doc.querySelectorAll('button.q').find((b) => b.getAttribute('data-place') === key);
const statusRequests = (p) => p.requests.filter((r) => r.url.startsWith('/status'));
const historyRequests = (p) => p.requests.filter((r) => r.url.startsWith('/art-history'));
const messages = (p) => p.requests.filter((r) => r.url === '/message');
const drawings = (shown) => ({ shown, digest: '1'.repeat(64), drawings: [
  { sha256: '2'.repeat(64), stage: 'hatchling', stage_name: { en: 'Hatchling', ja: '幼体' }, form: null, present: true, valid: true, missing: false, data_uri: MOMO_ART },
  { sha256: '3'.repeat(64), stage: 'young', form: 'A fern spirit', present: false, valid: false, missing: true, level: 30, milestone: 30 }
] });

async function booted(answerWith = fixture('momo', 'Momo', '1'.repeat(64)), options = {}) {
  const p = page(options);
  await sleep(20);
  const first = statusRequests(p)[0];
  assert.equal(first.url, '/status', 'the first status names nobody: the server shows the first listed');
  first.resolve(answerWith);
  await sleep(20);
  return p;
}
// The box opens on the CLI's asking echo, as the console reports it. options.server: child_started comes first,
// naming that MCP server (null: naming none), and the status read it asks for is answered as the first was.
async function opened(answerWith, options = {}) {
  const p = await booted(answerWith, options);
  const started = options.server === undefined ? [] :
    [{ kind: 'child_started', session_id: 'session-fixture', resumed: false, ...(options.server === null ? {} : { mcp_server: options.server }) }];
  await p.emit(...started, { kind: 'mode', word: 'default', asking: true, source: 'echo' }, { kind: 'accepting', value: true, reason: null });
  if (started.length) await refreshTo(p, answerWith || fixture('momo', 'Momo', '1'.repeat(64)));
  assert.equal(p.$('message').disabled, false, 'the box is open');
  return p;
}

// A switch made while a status request is in flight is not undone by it.
{
  const p = await booted();
  p.$('status-refresh').fire('click');
  await sleep(20);
  const inFlight = statusRequests(p)[1];
  assert.equal(inFlight.url, '/status?kairomone=momo');
  p.$('kairomone-select').value = 'pip';
  p.$('kairomone-select').fire('change');
  assert.equal(p.$('kairomone-name').textContent, 'Pip', 'the name follows the switch at once');
  assert.equal(p.$('wait-list').textContent, '読み込んでいます…', 'what waited for the one left is not offered');
  inFlight.resolve(fixture('momo', 'Momo', '1'.repeat(64)));
  await sleep(30);
  assert.equal(p.$('kairomone-select').value, 'pip', 'the late answer about momo does not switch back');
  const next = statusRequests(p)[2];
  assert.equal(next.url, '/status?kairomone=pip', 'the one now chosen is asked for');
  next.resolve(fixture('pip', 'Pip', '2'.repeat(64)));
  await sleep(20);
  quick(p, 'status').fire('click');
  assert.equal(p.$('message').value, 'Kairomone「Pip」（識別子: pip）のいまの状態を教えて');
  console.log('PASS: a switch survives a status answer already in flight');
}

// What the owner typed stays when one placed text replaces another.
{
  const p = await booted();
  const [status, recent] = [quick(p, 'status'), quick(p, 'recent')];
  p.$('message').value = 'こんにちは';
  status.fire('click');
  recent.fire('click');
  assert.equal(p.$('message').value, 'こんにちは\nKairomone「Momo」（識別子: momo）が最近覚えたことを見せて');
  p.$('message').value += ' — 追記';
  status.fire('click');
  assert.equal(p.$('message').value.split('\n').length, 3, 'an edited box is kept whole and the new text goes after it');
  console.log('PASS: placed text keeps what the owner typed');
}

// Placed text carries the IDs: kind, export kinds; a malformed ID is not placed;
// a new Kairomone is asked for without a profession (0.9 N4).
{
  const p = await booted();
  const kind = p.$('create-kinds').querySelector('input[type=radio]');
  kind.checked = true;
  p.$('create-id').value = 'Momo';
  p.$('message').value = '';
  p.$('create-place').fire('click');
  assert.equal(p.$('message').value, '', 'a malformed ID is not placed');
  assert.equal(p.$('create-msg').hidden, false, 'and the owner is told why');
  p.$('create-id').value = 'momo2';
  p.$('create-place').fire('click');
  assert.equal(p.$('message').value, '新しい Kairomone の案を作って。種類: 動物（animal）。性格・好きなこと: おまかせ。識別子: momo2。ほかに: なし。プロフィールの案を全部見せて');
  assert.doesNotMatch(p.$('message').value, /職業|雛形/, 'no profession template is offered');
  p.$('message').value = '';
  p.$('export-place').fire('click');
  assert.equal(p.$('message').value, 'Kairomone「Momo」（識別子: momo）を書き出す前の下見を見せて。入れる知識の種類: 学んだもの（learned）、あなたが書いたもの（owner_written）');
  console.log('PASS: placed text names the IDs the tools take');
}

// The facts belong to the Kairomone named above them: a switch empties
// them, a failed read leaves them empty, and one the host cannot read stays chosen.
{
  const p = await booted();
  assert.deepEqual(['st-level', 'st-integrity', 'st-used', 'st-lifetime'].map((id) => p.$(id).textContent), ['7', 'ローカルチェーンの検証に合格', '2', '4 回']);
  p.$('kairomone-select').value = 'pip';
  p.$('kairomone-select').fire('change');
  const cleared = ['st-level', 'st-xp', 'st-integrity', 'st-blocks', 'st-l0', 'st-used', 'st-max', 'st-remaining', 'st-profession', 'st-lifetime', 'kairomone-id']
    .map((id) => p.$(id).textContent);
  assert.deepEqual(cleared, ['—', '—', '未確認', '—', '未確認', '—', '—', '—', '未確認', '—', 'pip'], 'nothing about momo stays under the name Pip');
  assert.equal(p.$('lean-words').hidden, true, 'momo\'s lean is not shown under Pip');
  assert.equal(p.$('skill-list').textContent, '読み込んでいます…');
  await sleep(20);
  const asked = statusRequests(p)[1];
  assert.equal(asked.url, '/status?kairomone=pip');
  asked.fail();
  await sleep(20);
  assert.equal(p.$('st-level').textContent, '—', 'a failed read leaves the facts empty');
  assert.equal(p.$('st-at').textContent, '状態を読み込めませんでした。「更新」で読み直せます。');
  assert.equal(p.$('wait-list').textContent, '待っている案を確かめられませんでした', 'what waits for one not read is unknown');
  // The console answers for a Kairomone it cannot read with the listing and no one shown.
  p.$('status-refresh').fire('click');
  await sleep(20);
  statusRequests(p)[2].resolve({ data_dir: '/fixture', kairomones: fixture('momo').kairomones, shown: null, status: null, error: 'pip: unreadable' });
  await sleep(20);
  assert.equal(p.$('kairomone-select').value, 'pip', 'the one chosen stays chosen');
  assert.equal(p.$('kairomone-name').textContent, 'Pip');
  assert.equal(p.$('st-integrity').textContent, '未確認');
  assert.equal(p.$('wait-list').textContent, '待っている案を確かめられませんでした', 'not "nothing waits"');
  assert.equal(p.$('st-warn').textContent, '状態を読み取れませんでした: pip: unreadable', 'the real cause, and no second, false one');
  assert.equal(p.$('lean-subjects').textContent, '傾きを確かめられませんでした', 'a lean not read is unknown, not none');
  p.$('status-refresh').fire('click');
  await sleep(20);
  assert.equal(statusRequests(p)[3].url, '/status?kairomone=pip', 'and is asked for again, not the first listed');
  console.log('PASS: the facts shown belong to the Kairomone named');
}

// A failed refresh of the one already shown keeps its facts and says when they were read.
{
  const p = await booted();
  const read = p.$('st-at').textContent;
  assert.match(read, /^取得: /);
  p.$('status-refresh').fire('click');
  await sleep(20);
  statusRequests(p)[1].fail();
  await sleep(20);
  assert.equal(p.$('st-level').textContent, '7', 'the facts are still momo\'s own');
  assert.equal(p.$('st-at').textContent, `状態を読み込めませんでした。表示は ${read.slice('取得: '.length)} に取得したものです。`);
  console.log('PASS: a failed refresh says the facts are from the earlier read');
}

// 識別子 is the listing ID the placed text names; a twin's identity is shown beside it.
{
  const p = await booted();
  p.$('kairomone-select').value = 'twin';
  p.$('kairomone-select').fire('change');
  await sleep(20);
  statusRequests(p)[1].resolve(fixture('twin', 'Momo', '3'.repeat(64), 'momo'));
  await sleep(20);
  assert.equal(p.$('kairomone-id').textContent, 'twin');
  assert.equal(p.$('st-kairomone-id').textContent, 'twin（控えから戻した個体で、もとの個体の識別子 momo を受け継いでいます）');
  quick(p, 'status').fire('click');
  assert.equal(p.$('message').value, 'Kairomone「Momo」（識別子: twin）のいまの状態を教えて', 'the header and the placed text name the same ID');
  console.log('PASS: the header names the ID the placed text names');
}

// Every message the page sends begins with a line naming the listing ID of
// the Kairomone shown (0.9 Inv 10, N7); switching changes that ID only; the
// box stays closed until the one shown is known.
{
  const p = page();
  await sleep(20);
  await p.emit({ kind: 'mode', word: 'default', asking: true, source: 'echo' }, { kind: 'accepting', value: true, reason: null });
  assert.equal(p.$('message').disabled, true, 'closed while the Kairomone shown is still unknown');
  assert.match(p.$('reason').textContent, /表示する Kairomone を読み込むまで/);
  statusRequests(p)[0].resolve(fixture('momo', 'Momo', '1'.repeat(64)));
  await sleep(20);
  assert.equal(p.$('message').disabled, false);
  assert.equal(p.$('send-to').textContent, '送る会話の先頭に「[Kairomone: momo]」の 1 行が付き、Momo（momo）への会話になります。');
  p.$('message').value = 'こんにちは、元気？';
  p.$('send').fire('click');
  await sleep(10);
  assert.equal(messages(p)[0].body.text, '[Kairomone: momo]\nこんにちは、元気？', 'the ID line, then the box as typed');
  messages(p)[0].resolve({ accepted: true }, 202);
  await sleep(10);
  assert.equal(p.$('message').value, '', 'a sent message leaves the box');
  // A placed text untouched since it was placed goes with the switch; the ID line follows.
  p.$('message').value = '私の言葉';
  quick(p, 'recent').fire('click');
  assert.equal(messages(p).length, 1, 'a press with the owner\'s words in the box sends nothing (U3)');
  p.$('kairomone-select').value = 'pip';
  p.$('kairomone-select').fire('change');
  assert.equal(p.$('message').value, '私の言葉', 'the text placed about momo leaves; the owner\'s words stay');
  await sleep(20);
  statusRequests(p)[1].resolve(fixture('pip', 'Pip', '2'.repeat(64)));
  await sleep(20);
  p.$('send').fire('click');
  await sleep(10);
  assert.equal(messages(p)[1].body.text, '[Kairomone: pip]\n私の言葉');
  messages(p)[1].resolve({ accepted: true }, 202);
  await sleep(10);
  // Every control's text goes out the same way.
  p.$('learn-cycles').value = '2';
  p.$('learn-stop').fire('click');
  p.$('send').fire('click');
  await sleep(10);
  assert.equal(messages(p)[2].body.text, '[Kairomone: pip]\nKairomone「Pip」（識別子: pip）の学習を止めて');
  messages(p)[2].resolve({ accepted: true }, 202);
  // With no individual on the host, the line says none is shown.
  const none = page();
  await sleep(20);
  statusRequests(none)[0].resolve({ data_dir: '/fixture', kairomones: [], shown: null, kinds: [], status: { schema_version: 1, initialized: false } });
  await none.emit({ kind: 'accepting', value: true, reason: null });
  none.$('message').value = '新しい子を作りたい';
  none.$('send').fire('click');
  await sleep(10);
  assert.equal(messages(none)[0].body.text, '[Kairomone: (none shown)]\n新しい子を作りたい');
  console.log('PASS: every sent message starts with the line naming the Kairomone shown');
}

// The left column: profession (none yet, or its name), the lean with the
// owner's quoted words and a control placing the request to clear it, and
// the skills in force.
{
  const p = await opened();
  assert.equal(p.$('st-profession').textContent, 'まだ職業はない', 'current null is no profession yet');
  assert.equal(p.$('st-stage').textContent, '幼体');
  assert.equal(p.$('lean-subjects').textContent, '植物学');
  assert.equal(p.$('lean-words').textContent, '「もっと苔のことを知ってほしい」');
  assert.equal(p.$('lean-words').hidden, false);
  assert.equal(p.$('lean-clear').disabled, false);
  p.$('lean-clear').fire('click');
  assert.equal(p.$('message').value, 'Kairomone「Momo」（識別子: momo）の傾きを消して');
  await sleep(10);
  assert.equal(messages(p)[0].body.text, '[Kairomone: momo]\nKairomone「Momo」（識別子: momo）の傾きを消して', 'the press sends the request at once (U3)');
  assert.equal(p.$('lean-clear').disabled, true, 'no second request while the first is on its way');
  messages(p)[0].resolve({ accepted: true }, 202);
  await sleep(10);
  assert.equal(p.$('message').value, '', 'a sent request leaves the box');
  assert.match(p.$('skill-list').textContent, /Count the moss.*学び方: 数で確かめる.*分野: 植物学/);
  p.$('status-refresh').fire('click');
  await sleep(20);
  statusRequests(p)[1].resolve(fixture('momo', 'Momo', '1'.repeat(64), 'momo', {
    lean: { subjects: [], owner_words: '傾きを消して', request_id: 'lean_2' }, skills: [],
    status: { ...fixture('momo').status, profession: { current: { name: 'Moss Keeper', tier: 1 }, tier: 1, branch: { due: false, offer: null } } }
  }));
  await sleep(20);
  assert.equal(p.$('st-profession').textContent, 'Moss Keeper');
  assert.equal(p.$('lean-subjects').textContent, '傾きはありません');
  assert.equal(p.$('lean-words').hidden, true, 'the words of a clearing are not shown as a lean');
  assert.equal(p.$('lean-clear').disabled, true, 'nothing to clear');
  assert.equal(p.$('skill-list').textContent, 'まだスキルはありません');
  console.log('PASS: the left column shows profession, lean and skills, and clearing the lean is sent at a press');
}

// The learn panel: N cycles sent as the owner chose them, with the topic the
// owner wrote when there is one, a stop request, the live run's counts,
// lifetime cycles (unknown is not zero), the operator limit only when
// declared, and the learned subjects.
{
  const p = await opened(fixture('momo', 'Momo', '1'.repeat(64), 'momo', {
    status: { ...fixture('momo').status, autonomy: { live: false, used_cycles: 0, max_cycles: null, remaining_cycles: null, policy: { declared: false } } }
  }));
  assert.equal(p.$('learn-start').disabled, false);
  assert.equal(p.$('learn-stop').disabled, true, 'no live run to stop');
  assert.equal(p.$('st-policy').hidden, true, 'no operator limit is declared');
  p.$('learn-cycles').value = '5';
  p.$('learn-start').fire('click');
  assert.equal(p.$('message').value, 'Kairomone「Momo」（識別子: momo）、5回学習して');
  await sleep(10);
  assert.equal(messages(p)[0].body.text, '[Kairomone: momo]\nKairomone「Momo」（識別子: momo）、5回学習して', 'the press sends the request at once (U3)');
  assert.equal(p.$('learn-start').disabled, true, 'no second request while the first is on its way');
  p.$('learn-start').fire('click');
  await sleep(10);
  assert.equal(messages(p).length, 1, 'a second press while the first is on its way sends nothing');
  messages(p)[0].resolve({ accepted: true }, 202);
  await sleep(10);
  assert.equal(p.$('message').value, '', 'a sent request leaves the box');
  for (const bad of ['0', '1000', '2.5', '-1', 'abc', '']) {
    p.$('message').value = '';
    p.$('learn-cycles').value = bad;
    p.$('learn-start').fire('click');
    assert.equal(p.$('message').value, '', `${JSON.stringify(bad)} is not placed`);
    assert.equal(p.$('learn-msg').hidden, false);
  }
  assert.equal(messages(p).length, 1, 'and a count that is no whole number from 1 to 999 sends nothing');
  // A topic is the owner's own line: control characters and the marks that would close its quotation become spaces.
  p.$('learn-cycles').value = '2';
  p.$('learn-topic').value = '  庭の土\tと「苔」\n ';
  p.$('learn-start').fire('click');
  await sleep(10);
  assert.equal(messages(p)[1].body.text, '[Kairomone: momo]\nKairomone「Momo」（識別子: momo）に「庭の土 と 苔」について 2回学習させて');
  assert.equal(p.$('learn-msg').hidden, true);
  messages(p)[1].resolve({ accepted: true }, 202);
  await sleep(10);
  p.$('learn-topic').value = 'あ'.repeat(121);
  p.$('learn-start').fire('click');
  await sleep(10);
  assert.deepEqual([messages(p).length, p.$('learn-msg').hidden, p.$('learn-msg').textContent], [2, false, '話題は 120 文字までで書いてください。'],
                   'a topic over 120 characters is not sent');
  p.$('learn-topic').value = '';
  assert.equal(p.$('st-learned').textContent, '植物学 × 3');
  p.$('status-refresh').fire('click');
  await sleep(20);
  statusRequests(p)[1].resolve(fixture('momo', 'Momo', '1'.repeat(64), 'momo', {
    lifetime_cycles: null, lifetime_unknown: { reason: 'the 0.6 growth state cannot be read', at_least: 2 }, learned_subjects: [],
    status: { ...fixture('momo').status, autonomy: { live: true, used_cycles: 1, max_cycles: 3, remaining_cycles: 2,
              policy: { declared: true, readable: true, max_claims: 40, window: 'month', used: 12, remaining: 28 } } }
  }));
  await sleep(20);
  assert.equal(p.$('st-lifetime').textContent, '不明');
  assert.equal(p.$('st-lifetime-note').textContent, '少なくとも 2 回。数えられない理由: the 0.6 growth state cannot be read');
  assert.equal(p.$('st-policy').textContent, 'このホストの運用上限: 月ごとに40 回まで（ホスト全体で使った 12 回、残り 28 回）。');
  assert.equal(p.$('st-policy').hidden, false);
  assert.deepEqual(['st-used', 'st-max', 'st-remaining'].map((id) => p.$(id).textContent), ['1', '3', '2']);
  assert.equal(p.$('learn-start').disabled, true, 'a run is live: stop it or let it end first');
  assert.equal(p.$('learn-stop').disabled, false);
  assert.equal(p.$('st-learned').textContent, 'まだありません');
  console.log('PASS: the learn panel sends N cycles, with the owner\'s topic when there is one, and shows the counts and the limit');
}

// The drawing history comes by a separate read, once per digest: not again
// while the digest holds, again when it changes; a missing drawing is shown
// as missing, a drawing before 0.9 by its stage, never an invented level.
{
  const p = await opened();
  assert.equal(historyRequests(p).length, 1, 'asked for once on load');
  assert.equal(historyRequests(p)[0].url, '/art-history?kairomone=momo');
  historyRequests(p)[0].resolve(drawings('momo'));
  await sleep(20);
  const items = p.$('history-list').children;
  assert.equal(items.length, 2);
  assert.equal(items[0].children[0].src, MOMO_ART, 'a present drawing as its data: image');
  assert.equal(items[0].textContent, '段階: 幼体', 'a drawing accepted before 0.9 shows its stage');
  assert.equal(items[1].textContent, '見つからない絵Lv 30A fern spirit', 'a missing one is missing, at its level, with its form');
  for (let i = 0; i < 2; i += 1) {
    p.$('status-refresh').fire('click');
    await sleep(20);
    statusRequests(p)[1 + i].resolve(fixture('momo', 'Momo', '1'.repeat(64)));
    await sleep(20);
  }
  assert.equal(historyRequests(p).length, 1, 'the same digest is not read again');
  p.$('status-refresh').fire('click');
  await sleep(20);
  statusRequests(p)[3].resolve(fixture('momo', 'Momo', '1'.repeat(64), 'momo', { art_history: { digest: '4'.repeat(64), count: 3 } }));
  await sleep(20);
  assert.equal(historyRequests(p).length, 2, 'a changed digest is read');
  historyRequests(p)[1].resolve({ ...drawings('momo'), digest: '4'.repeat(64) });
  await sleep(20);
  p.$('kairomone-select').value = 'pip';
  p.$('kairomone-select').fire('change');
  assert.equal(p.$('history-list').textContent, '読み込んでいます…', 'momo\'s history is not shown under Pip');
  await sleep(20);
  statusRequests(p)[4].resolve(fixture('pip', 'Pip', '2'.repeat(64)));
  await sleep(20);
  assert.equal(historyRequests(p)[2].url, '/art-history?kairomone=pip', 'switching reads the history of the one chosen');
  console.log('PASS: the drawing history is read once per digest and shows what is missing as missing');
}

// The skills panel names an own growth entry and its hash; the waiting list
// holds skill proposals too; a reply is shown with the drawing of the
// individual its message named.
{
  const p = await opened(fixture('momo', 'Momo', '1'.repeat(64), 'momo', {
    waiting: { art: { shown: 'egg', data_uri: MOMO_ART, waiting: [] },
               proposals: [{ proposal: '5'.repeat(64), kind: 'skill', name: 'Trace the fern', sha256: '6'.repeat(64) }] }
  }));
  assert.deepEqual(p.$('skill-source').options.map((o) => o.textContent), ['Moss on north faces（growth_moss）', 'Ferns（growth_fern）']);
  p.$('skill-source').value = 'growth_fern';
  p.$('skill-place').fire('click');
  // The entry is named by its ID and hash, never by its title: a title is stored text, and a press sends at once.
  assert.equal(p.$('message').value, `Kairomone「Momo」（識別子: momo）の学んだ知識（growth_fern、sha256: ${'e'.repeat(64)}）から、スキルの案を作って全部見せて`);
  await sleep(10);
  assert.equal(messages(p)[0].body.text, `[Kairomone: momo]\n${p.$('message').value}`, 'the press sends the request at once (U3)');
  // While that request is on its way, a press on another button neither sends nor changes the box.
  p.doc.querySelectorAll('button.place')[0].fire('click');
  assert.match(p.$('message').value, /スキルの案を作って全部見せて$/);
  messages(p)[0].resolve({ accepted: true }, 202);
  await sleep(10);
  p.doc.querySelectorAll('button.place')[0].fire('click');
  assert.equal(p.$('message').value, `Kairomone「Momo」（識別子: momo）のスキルの案 ${'5'.repeat(64)}（中身の sha256: ${'6'.repeat(64)}）を全部見せて`);
  await sleep(10);
  assert.equal(messages(p)[1].body.text, `[Kairomone: momo]\n${p.$('message').value}`);
  messages(p)[1].resolve({ accepted: true }, 202);
  await sleep(10);
  await p.emit({ kind: 'owner_message', text: '[Kairomone: momo]\nおはよう' }, { kind: 'assistant_text', text: 'おはよう！' });
  const replies = p.$('log').children.filter((li) => li.className === 'msg assistant');
  assert.equal(replies.length, 1);
  const [avatar] = replies[0].children;
  assert.equal(avatar.tagName, 'IMG');
  assert.equal(avatar.src, MOMO_ART, 'the reply carries momo\'s drawing');
  assert.equal(avatar.hidden, false);
  assert.match(replies[0].textContent, /^Momo（Claude Code）/);
  const owner = p.$('log').children.find((li) => li.className === 'msg owner');
  assert.match(owner.textContent, /宛先: Momo（momo）おはよう$/, 'the ID line is shown apart from the words');
  await p.emit({ kind: 'owner_message', text: '[Kairomone: pip]\nやあ' }, { kind: 'assistant_text', text: 'やあ' });
  const pipReply = p.$('log').children.filter((li) => li.className === 'msg assistant')[1];
  assert.equal(pipReply.children[0].hidden, true, 'a drawing not yet read is not shown');
  p.$('kairomone-select').value = 'pip';
  p.$('kairomone-select').fire('change');
  await sleep(20);
  statusRequests(p)[1].resolve(fixture('pip', 'Pip', '2'.repeat(64)));
  await sleep(20);
  assert.equal(pipReply.children[0].src, PIP_ART, 'and arrives once it is read');
  console.log('PASS: skills, skill proposals and replies with the drawing of the one they answer as');
}

// A reload replays the session before the listing is read: a header names
// the ID until the listing arrives, and the name from then on.
{
  const p = page();
  await sleep(20);
  await p.emit({ kind: 'owner_message', text: '[Kairomone: momo]\nおはよう' }, { kind: 'assistant_text', text: 'おはよう！' },
               { kind: 'owner_message', text: '[Kairomone: (none shown)]\nだれか' }, { kind: 'assistant_text', text: 'はい' });
  const shown = () => p.$('log').children.filter((li) => li.className.startsWith('msg')).map((li) => li.textContent.replace(/\d{1,2}:\d{2}:\d{2}/g, ''));
  assert.deepEqual(shown(), ['あなた宛先: momo（momo）おはよう', 'momo（Claude Code）おはよう！', 'あなた宛先: 表示している Kairomone なしだれか', '相棒（Claude Code）はい'],
    'before the listing is read, a header names the ID');
  statusRequests(p)[0].resolve(fixture('momo', 'Momo', '1'.repeat(64)));
  await sleep(20);
  assert.deepEqual(shown(), ['あなた宛先: Momo（momo）おはよう', 'Momo（Claude Code）おはよう！', 'あなた宛先: 表示している Kairomone なしだれか', '相棒（Claude Code）はい'],
    'once it is read, the same headers name the Kairomone');
  // A later status that brings no listing does not write a named header back to the ID.
  const named = shown();
  p.$('status-refresh').fire('click');
  await sleep(20);
  const { kairomones: _listing, ...unlisted } = fixture('momo', 'Momo', '1'.repeat(64));
  statusRequests(p)[1].resolve(unlisted);
  await sleep(20);
  assert.deepEqual(shown(), named, 'a status without the listing leaves the named headers as they are');
  console.log('PASS: headers written before the listing is read name the Kairomone once it is, and keep the name');
}

// A waiting request marks the page, so the layout gives it room, and the
// last row of its card is the one the page keeps in view: what became of an
// answer, then Allow and Deny.
{
  const p = await opened();
  assert.equal(p.$('app').className, 'app');
  await p.emit({ kind: 'permission_request', request_id: 'r1', tool_name: 'Bash', tool_use_id: 't1', input: { command: 'date' }, exact: true });
  assert.equal(p.$('app').className, 'app asking');
  assert.equal(p.$('pending').hidden, false);
  const [card] = p.$('pending-list').children;
  const last = card.children[card.children.length - 1];
  assert.equal(last.className, 'actions');
  assert.deepEqual(last.children.map((n) => n.className), ['request-msg', 'allow', 'deny']);
  const [said, allow, deny] = last.children;
  assert.deepEqual([allow.textContent, deny.textContent], ['許可する', '拒否する']);
  assert.equal(said.hidden, true, 'nothing is said before an answer');
  // An answer the console could not take is said in that row, and the request can be answered again.
  await sleep(450); // a card takes no click for its first 400 ms
  allow.fire('click');
  await sleep(20);
  const post = p.requests.find((r) => r.url === '/permission/r1');
  assert.deepEqual([post.method, post.body], ['POST', { decision: 'allow' }]);
  post.fail();
  await sleep(20);
  assert.deepEqual([said.hidden, said.textContent], [false, '送れませんでした（500）。もう一度試せます。']);
  assert.deepEqual([allow.disabled, deny.disabled], [false, false], 'the request can be answered again');
  await p.emit({ kind: 'permission_answered', request_id: 'r1', decision: 'deny', by: 'owner' });
  assert.equal(p.$('app').className, 'app');
  assert.equal(p.$('pending').hidden, true);
  console.log('PASS: a waiting request marks the page, ends its card with the row of its answer, and a failed answer is said there');
}

// The tool cards of one stretch of work sit under one closed line that says
// how many calls, which tools, how many wait for the owner, and how many did
// not end as a plain result (a refusal, an error, a Kairomone tool answering
// success: false, a call left without a result) without saying which. A strip
// says a reply is being made while one is. No card is left out of the page.
{
  const p = await opened();
  const works = () => p.$('log').children.filter((n) => n.className === 'work');
  const part = (group, cls) => group.querySelectorAll('span.' + cls)[0].textContent;
  const flags = (group) => group.querySelectorAll('span.work-flag').map((n) => n.textContent);
  const K = 'mcp__kairos-chain__';
  assert.equal(p.$('thinking').hidden, true, 'no strip while no reply is being made');
  await p.emit({ kind: 'accepting', value: false, reason: 'turn_in_progress' },
               { kind: 'owner_message', text: '[Kairomone: momo]\nいまの状態を教えて' });
  assert.deepEqual([p.$('thinking').hidden, p.$('thinking-text').textContent, p.$('art').className], [false, '考えています', 'creature busy']);
  await p.emit({ kind: 'tool_use', tool_use_id: 'a1', name: K + 'kairomone_status', input: { kairomone: 'momo' } },
               { kind: 'tool_use', tool_use_id: 'a2', name: 'Bash', input: { command: 'date' } });
  assert.equal(works().length, 1, 'tool uses in a row share one group');
  assert.equal(p.$('log').children.filter((n) => n.className === 'tool').length, 0, 'no card stands in the log on its own');
  assert.equal(works()[0].querySelectorAll('li.tool').length, 2, 'both cards are in the group');
  assert.equal(part(works()[0], 'work-label'), '道具を使っています（呼び出し 2 回）');
  assert.equal(p.$('thinking-text').textContent, '道具を使っています');
  // A mode switch in the middle of the turn changes why a new message is refused, not that a reply is being made.
  await p.emit({ kind: 'accepting', value: false, reason: 'mode_unconfirmed' });
  assert.equal(p.$('thinking').hidden, false, 'the strip stays through a mode switch');
  await p.emit({ kind: 'tool_result', tool_use_id: 'a1', decision: 'allow', decision_source: 'user_temporary', decided_by_page: true, content: 'ok' },
               { kind: 'tool_result', tool_use_id: 'a2', decision: 'allow', decision_source: 'config', is_error: true, content: 'no' },
               { kind: 'assistant_text', text: 'こんにちは' },
               { kind: 'tool_use', tool_use_id: 'a3', name: 'Read', input: { file_path: '/x' } });
  assert.equal(works().length, 2, 'a reply between tool uses starts a new group');
  // No assistant text is ever moved out of the log (design 2026-11-30 U2): what the companion says between tool calls
  // can be a draft, a page or a notice the owner must see, and the page cannot tell which.
  assert.deepEqual(p.$('log').children.filter((n) => n.className === 'msg assistant').map((li) => li.querySelectorAll('p.body')[0].textContent), ['こんにちは'],
                   'the reply stands in the log, between the two groups');
  await p.emit({ kind: 'permission_request', request_id: 'r9', tool_name: 'Read', tool_use_id: 'a3', input: { file_path: '/x' }, exact: true });
  assert.equal(p.$('thinking-text').textContent, 'あなたの確認を待っています（下の「確認待ち」）');
  assert.deepEqual(flags(works()[1]), ['確認待ち 1']);
  const plain = p.$('pending-list').children[0].querySelectorAll('p.request-plain')[0];
  assert.equal(plain.textContent, '相棒が、道具「Read」を使おうとしています。');
  // A refusal with no result after it, a Kairomone tool that says no in its own text, and a call left without a result.
  await p.emit({ kind: 'permission_answered', request_id: 'r9', decision: 'deny', by: 'owner' });
  assert.deepEqual(flags(works()[1]), ['要確認 1'], 'the refusal shows before, and without, a result');
  // A result that says nothing of the decision does not undo the owner's refusal.
  await p.emit({ kind: 'tool_result', tool_use_id: 'a3', is_error: true, content: 'cancelled' });
  assert.equal(works()[1].querySelectorAll('span.badge')[0].textContent, '拒否');
  await p.emit({ kind: 'tool_use', tool_use_id: 'a4', name: K + 'kairomone_growth', input: { command: 'commit' } },
               { kind: 'tool_result', tool_use_id: 'a4', decision: 'allow', decision_source: 'user_temporary', decided_by_page: true,
                 content: [{ type: 'text', text: JSON.stringify({ success: false, error: 'The evidence was refused' }, null, 2) }] },
               { kind: 'tool_use', tool_use_id: 'a5', name: K + 'kairomone_backup', input: { command: 'create' } },
               { kind: 'turn_end', subtype: 'success' }, { kind: 'accepting', value: true });
  assert.deepEqual([part(works()[0], 'work-label'), part(works()[0], 'work-more'), flags(works()[0])],
                   ['道具の呼び出し（2 回）', '状態・コマンド ／ くわしく', ['要確認 1']]);
  assert.deepEqual([part(works()[1], 'work-label'), flags(works()[1])],
                   ['道具の呼び出し（3 回）', ['要確認 3']]);
  assert.deepEqual(works()[1].querySelectorAll('span.badge').map((n) => n.textContent), ['拒否', '要確認', '提案']);
  assert.deepEqual([p.$('thinking').hidden, p.$('art').className, p.$('app').className], [true, 'creature', 'app']);
  // A reply made as another Kairomone than the one shown does not move the drawing shown.
  await p.emit({ kind: 'accepting', value: false, reason: 'turn_in_progress' }, { kind: 'owner_message', text: '[Kairomone: pip]\nこんにちは' });
  assert.deepEqual([p.$('thinking').hidden, p.$('art').className], [false, 'creature']);
  console.log('PASS: tool cards sit in one group per stretch of work whose line says what became of each, and a strip says a reply is being made');
}

// ---------------------------------------------------------------------------
// The garden page (design log/kairomone_garden_20261123/garden_page_design_20261125.md §5.6, §6, §7, §8,
// §9.3, and its last section, "Implementation review round 1 (2026-11-26): the rules now in force", R1-R9,
// which overrides the earlier sections where they disagree). Written from the design memo, not from the page.
// The plain-Japanese table is read from the page and judged against fixtures/plain_samples.json, whose
// messages were written from the package's source.

const SAMPLES = JSON.parse(fs.readFileSync(path.join(root, 'fixtures', 'plain_samples.json'), 'utf8')).samples;
const KC = 'mcp__kairos-chain__';
const svgUri = (title) => 'data:image/svg+xml;base64,' +
  Buffer.from(`<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 200 200"><title>${title}</title></svg>`).toString('base64');
const DATA_URI = /^data:image\/svg\+xml;base64,[A-Za-z0-9+/]+={0,2}$/;
// R7: the written_pending tag's class is check, never pending (the held permission box's class).
const TAGS = { refusal: ['断られました', 'refusal'], fault: ['エラー', 'fault'], written_pending: ['記録を確かめてください', 'check'], other: ['お知らせ', 'other'] };
// R4: the console's own notices (N1-N24) are the notice channel, and only the notice subject consults it.
const SUBJECT_CHANNELS = { tool_error: ['text', 'tool'], refused: ['refused'], failed: [], notice: ['notice'], status_field: ['text'], reason: ['reason'], turn: ['turn'], exit: ['exit'] };
const LAST = { tool_error: 'Z9', refused: 'D0', failed: 'Z8', notice: 'N0' };
// R1: the refusal rows that name who denied the call, and the permission_answered by each names.
const DENIERS = { D1: 'owner', D2: 'console_stop', D3: 'console' };
const WORDS = { S: { absent: '見つかりません', corrupt: '壊れています', unreadable: '読めません', empty: '空です' },
                W: { month: '月ごとに', lifetime: '通算で' },
                L: { unchanged: '変わっていません', changed: '変わっています', unavailable: '確かめられません' } };
const occurrences = (hay, needle) => hay.split(needle).length - 1;
const bubble = (node, type) => {
  for (let n = node; n; n = n.parentNode) (n.listeners[type] || []).forEach((fn) => fn({ preventDefault() {}, target: node, currentTarget: n, detail: 1 }));
};

// The JSON value after "var <name> =", read by bracket depth outside strings.
function jsonAfter(text, name) {
  const m = new RegExp(`\\bvar ${name}\\s*=\\s*`).exec(text);
  assert.ok(m, `the page has var ${name}`);
  const start = m.index + m[0].length;
  assert.ok('[{'.includes(text[start]), `var ${name} is a JSON array or object`);
  let depth = 0;
  let quoted = false;
  let escaped = false;
  for (let i = start; i < text.length; i += 1) {
    const c = text[i];
    if (quoted) {
      if (escaped) escaped = false;
      else if (c === '\\') escaped = true;
      else if (c === '"') quoted = false;
    } else if (c === '"') quoted = true;
    else if (c === '[' || c === '{') depth += 1;
    else if (c === ']' || c === '}') {
      depth -= 1;
      if (depth === 0) return JSON.parse(text.slice(start, i + 1));
    }
  }
  throw new Error(`var ${name} does not close`);
}
let plainTable = null;
function table() {
  if (plainTable) return plainTable;
  const found = script.match(/\/\/ plain-table:begin([\s\S]*?)\/\/ plain-table:end/);
  assert.ok(found, 'the page has the plain table between its markers');
  plainTable = { rows: jsonAfter(found[1], 'PLAIN'), fallback: jsonAfter(found[1], 'PLAIN_FALLBACK') };
  return plainTable;
}
const render = (japanese, m) => japanese.replace(/\{([SWL]?)(\d)\}/g, (_, kind, n) => {
  const v = m && m[Number(n)] !== undefined ? m[Number(n)] : '';
  return kind && Object.hasOwn(WORDS[kind], v) ? WORDS[kind][v] : v;
});
// The design's one rule (§8 Matching): the subject's rows in the table's order, the first whose pattern
// RegExp finds anywhere in the whole subject; nothing over 4,096 characters is matched; for a tool error
// the body's pending flags decide the class before any text, and only a P row's sentence is taken then.
// For a refused body (R1), body is what the page saw of the refusal: body.answered is the permission_answered
// it received for the card ({ decision, by }, absent when it received none) and body.decided_by_page the
// tool_result's flag; a row that names a denier is taken only when that one denied and the page's answer
// decided it, and D0 otherwise. => { id, cls, japanese, jump } or null (shown exactly as today).
function outcome(subject, text, body = {}) {
  const { rows, fallback } = table();
  let row = null;
  let m = null;
  if (text.length <= 4096) {
    for (const r of rows) {
      if (!SUBJECT_CHANNELS[subject].includes(r[1])) continue;
      let re;
      try { re = new RegExp(r[2]); } catch { continue; }
      const got = re.exec(text);
      if (got) { row = r; m = got; break; }
    }
  }
  const line = (id) => { const [cls, japanese, jump] = fallback[id]; return { id, cls, japanese, jump: jump || null }; };
  const pending = subject === 'tool_error' && (body.pending === true || (body.data_written === true && body.recorded_on_chain === false));
  if (pending) return row && /^P\d+$/.test(row[0]) ? { id: row[0], cls: 'written_pending', japanese: render(row[4], m), jump: row[5] || null } : line('P0');
  if (subject === 'refused' && row && Object.hasOwn(DENIERS, row[0])) {
    const answered = body.answered || {};
    if (!(answered.decision === 'deny' && answered.by === DENIERS[row[0]] && body.decided_by_page === true)) return line('D0');
  }
  if (row) return { id: row[0], cls: row[3], japanese: render(row[4], m), jump: row[5] || null };
  return LAST[subject] ? line(LAST[subject]) : null;
}
// A refused card as the console reports it: the tool use, the page's request and answer when there was one
// (body.answered), then the result with the decided_by_page flag (body as outcome() takes it for a refused body).
function refusedEvents(id, text, body = {}, name = 'Bash') {
  const events = [{ kind: 'tool_use', tool_use_id: id, name, input: { card: id } }];
  if (body.answered) {
    events.push({ kind: 'permission_request', request_id: `r-${id}`, tool_use_id: id, tool_name: name, input: { card: id }, exact: true },
                { kind: 'permission_answered', request_id: `r-${id}`, ...body.answered });
  }
  events.push({ kind: 'tool_result', tool_use_id: id, is_error: true, decision: 'deny',
                decision_source: body.decision_source || (body.decided_by_page === true ? 'user_reject' : 'hook'),
                decided_by_page: body.decided_by_page === true, content: text });
  return events;
}
// A Kairomone tool's success:false body, as Claude Code returns it after the owner allowed the call.
const errorBody = (error, extra = {}) => JSON.stringify({ success: false, ...extra, error }, null, 2);
function toolErrorEvents(id, error, extra = {}, name = KC + 'kairomone_growth') {
  return [{ kind: 'tool_use', tool_use_id: id, name, input: { card: id } },
          { kind: 'tool_result', tool_use_id: id, decision: 'allow', decision_source: 'user_temporary', decided_by_page: true,
            content: [{ type: 'text', text: errorBody(error, extra) }] }];
}
const plainBlocks = (node) => node.querySelectorAll('div.plain');
function shownBlock(node, what) {
  const all = plainBlocks(node);
  assert.equal(all.length, 1, `${what}: one plain block`);
  const inside = all[0].all();
  assert.ok(!inside.some((n) => n.tagName === 'DETAILS' || n.tagName === 'PRE'), `${what}: the block adds no details and no pre`);
  assert.ok(!inside.some((n) => ['B', 'I', 'A'].includes(n.tagName)), `${what}: the block holds no b, i or a`);
  const sentence = inside.find((n) => n.tagName === 'P');
  return { tag: all[0].querySelectorAll('span.plain-tag')[0], sentence: sentence ? sentence.textContent : null, jumps: all[0].querySelectorAll('button.jump') };
}
// A translated subject in the log: its tag, its sentence and its jump, then the original, once, after it.
function assertTranslated(node, want, original, what) {
  assert.ok(want, `${what}: the design translates it`);
  const got = shownBlock(node, what);
  assert.ok(got.tag, `${what}: a tag`);
  assert.equal(got.tag.textContent, TAGS[want.cls][0], `${what}: the tag says ${want.cls}`);
  assert.ok(got.tag.className.split(/\s+/).includes(TAGS[want.cls][1]), `${what}: the tag's class names ${want.cls}`);
  assert.equal(got.sentence, want.japanese, `${what}: the sentence of ${want.id}`);
  assert.deepEqual(got.jumps.map((b) => b.getAttribute('data-jump')), want.jump ? [want.jump] : [], `${what}: the jump of ${want.id}`);
  const text = node.textContent;
  assert.equal(occurrences(text, original), 1, `${what}: the original is in view, once`);
  assert.ok(text.indexOf(want.japanese) < text.indexOf(original), `${what}: the sentence comes before the original`);
}
// A translated subject outside the log: the sentence, then the original, once, and no tag.
function assertSaid(node, want, original, what, lead = '') {
  assert.ok(want, `${what}: the design translates it`);
  const text = node.textContent;
  assert.ok(text.includes(want.japanese), `${what}: the sentence of ${want.id} (${text})`);
  assert.equal(occurrences(text, original), 1, `${what}: the original is in view, once (${text})`);
  assert.ok(text.indexOf(want.japanese) < text.lastIndexOf(original), `${what}: the sentence comes before the original`);
  if (lead) assert.ok(text.indexOf(lead) >= 0 && text.indexOf(lead) < text.indexOf(want.japanese), `${what}: the page's own lead stays first`);
  assert.equal(node.querySelectorAll('span.plain-tag').length, 0, `${what}: no tag outside the log`);
}

// Every real message is matched first by its own row; every placeholder names a group; P rows come first.
{
  const { rows, fallback } = table();
  for (const s of SAMPLES) {
    const got = outcome(s.subject, s.text, s.body);
    assert.equal(got ? got.id : null, s.row, `${s.subject} ${JSON.stringify(s.text).slice(0, 100)} is ${s.row}`);
    if (got) assert.doesNotMatch(got.japanese, /[{}]/, `${s.row}: no placeholder survives rendering`);
  }
  const winners = new Set(SAMPLES.map((s) => outcome(s.subject, s.text, s.body)).filter(Boolean).map((o) => o.id));
  for (const r of rows) assert.ok(winners.has(r[0]), `${r[0]} wins for at least one real message: no row shadows it`);
  for (const r of rows) {
    const groups = new RegExp(r[2] + '|').exec('').length - 1;
    for (const [, , n] of r[4].matchAll(/\{([SWL]?)(\d)\}/g)) assert.ok(Number(n) >= 1 && Number(n) <= groups, `${r[0]}: {${n}} names a group of its pattern (${groups})`);
    assert.doesNotMatch(r[4].replace(/\{[SWL]?\d\}/g, ''), /[{}]/, `${r[0]}: no other brace`);
  }
  for (const [id, line] of Object.entries(fallback)) assert.doesNotMatch(line[1], /[{}]/, `${id}: a fallback line has no placeholder`);
  for (const s of SAMPLES.filter((x) => ['G23', 'L6'].includes(x.row))) {
    assert.doesNotMatch(outcome(s.subject, s.text).japanese, /month|lifetime|unchanged|changed|unavailable/, `${s.row}: the mapped word is Japanese`);
  }
  // P rows come first in the one order. R4 left no generic row that a P row's text also matches (G15 now needs the
  // operator policy's own openings), so the order is pinned twice: every P row precedes every other row, and where one
  // real message matches two rows of its subject, the earlier is its row. R10 anchored G24 at its end, so a policy
  // refusal that ended a run is no longer such a message: it matches G15 alone, and the policy file's plain refusal
  // (as the status says it, with no run ended) G24 alone.
  const row = (id) => rows.find((r) => r[0] === id);
  const isP = (id) => /^P\d+$/.test(id);
  const ids = rows.map((r) => r[0]);
  assert.ok(ids.findIndex((id) => !isP(id)) > ids.findLastIndex(isP), 'every P row comes before every other row');
  const overlaps = SAMPLES.filter((s) => ids.includes(s.row))
    .map((s) => ({ s, hits: rows.filter((r) => SUBJECT_CHANNELS[s.subject].includes(r[1]) && new RegExp(r[2]).test(s.text)).map((r) => r[0]) }))
    .filter(({ hits }) => hits.length > 1);
  assert.ok(overlaps.length > 0, 'fixture: some real message matches two rows of its subject');
  for (const { s, hits } of overlaps) assert.equal(hits[0], s.row, `${JSON.stringify(s.text).slice(0, 60)}: of ${hits.join(', ')}, the earlier row wins`);
  const policy = SAMPLES.filter((s) => s.subject === 'tool_error' && s.text.startsWith('The operator policy file is present but '));
  const ended = policy.filter((s) => / Run \S+ has ended\.$/.test(s.text));
  assert.ok(ended.length >= 1 && policy.length - ended.length >= 2, 'fixture: the policy file\'s two plain refusals, and one that ended a run');
  for (const s of policy) {
    assert.deepEqual(['G24', 'G15'].filter((id) => new RegExp(row(id)[2]).test(s.text)), ended.includes(s) ? ['G15'] : ['G24'],
                     `${JSON.stringify(s.text).slice(0, 90)}: matched by ${ended.includes(s) ? 'G15' : 'G24'} alone (R10)`);
  }
  const notice = (n) => 'Claude Code: ' + 'x'.repeat(n - 'Claude Code: '.length);
  assert.deepEqual([outcome('notice', notice(4096)).id, outcome('notice', notice(4097)).id], ['N24', 'N0'], 'over 4,096 characters a subject is not matched');
  console.log('PASS: every real message is matched first by its own row by the one rule of the design, and every placeholder names a group');
}

// A Kairomone tool's success:false body: the sentence of its row (or P0, Z9) before the original, its tag,
// its jump; the pending flags decide the class first; captured parts are inserted as text. The tools are of the
// one server child_started names (R8).
{
  const p = await opened(undefined, { server: 'kairos-chain' });
  const errors = SAMPLES.filter((s) => s.subject === 'tool_error');
  errors.push({ row: 'K2', subject: 'tool_error', text: 'No Kairomone is listed as <b>bold</b><script>x</script> on this host' });
  const bodyOf = (s) => JSON.stringify({ success: false, ...(s.body || {}), error: s.text }, null, 2);
  await p.emit(...errors.flatMap((s, i) => [
    { kind: 'tool_use', tool_use_id: `e${i}`, name: KC + 'kairomone_growth', input: { sample: i } },
    { kind: 'tool_result', tool_use_id: `e${i}`, decision: 'allow', decision_source: 'user_temporary', decided_by_page: true,
      content: [{ type: 'text', text: bodyOf(s) }] }
  ]));
  const cards = p.$('log').querySelectorAll('li.tool');
  assert.equal(cards.length, errors.length);
  errors.forEach((s, i) => {
    const want = outcome('tool_error', s.text, s.body);
    assert.equal(want.id, s.row, s.text);
    assertTranslated(cards[i], want, bodyOf(s), `tool error ${s.row} «${s.text.slice(0, 50)}»`);
    assert.deepEqual(cards[i].querySelectorAll('span.badge').map((n) => n.textContent), ['要確認'], `${s.row}: the card's badge is unchanged`);
  });
  const marked = cards[cards.length - 1];
  assert.match(shownBlock(marked, 'markup').sentence, /<b>bold<\/b><script>x<\/script>/, 'a capture is inserted verbatim');
  assert.ok(!marked.all().some((n) => ['B', 'SCRIPT'].includes(n.tagName)), 'and stays text');
  console.log('PASS: a Kairomone tool\'s success:false body shows its row\'s sentence before the original, and the pending flags decide the class first');
}

// Inv 10: only text Kairomone or the console wrote, or a refusal, can reach a sentence about what ran. The console
// runs the server kc here (R8), so each counter-case fails only on what it names.
{
  const p = await opened(undefined, { server: 'kc' });
  const shaped = JSON.stringify({ success: false, error: 'Unknown growth command' });
  const cases = [
    ['a failed Bash whose output holds the D1 sentence', 'Bash', { is_error: true, decision: 'allow', decision_source: 'config' }, 'The owner denied this in the Kairomone console.'],
    ['a successful Bash that prints a Kairomone-shaped body', 'Bash', {}, shaped],
    ['a success:false card whose tool the page does not know', 'mcp__kc__kairomone_nosuch', {}, shaped],
    ['a tool name without the server part', 'kairomone_status', {}, shaped],
    ['a server name the gate does not admit', 'mcp__k c__kairomone_status', {}, shaped],
    ['success as the word false', 'mcp__kc__kairomone_status', {}, JSON.stringify({ success: 'false', error: 'Unknown growth command' })],
    ['an error that is no text, with no pending flag', 'mcp__kc__kairomone_status', {}, JSON.stringify({ success: false, error: 42 })],
    ['a body that is more than one JSON object', 'mcp__kc__kairomone_status', {}, `${shaped}\nmore`],
    ['a refused card whose body is a Kairomone message', 'Read', { is_error: true, decision: 'deny', decision_source: 'hook' }, JSON.stringify({ success: false, error: 'Run kairomone_init first' })],
    ['a Kairomone tool on another server name, for contrast', 'mcp__kc__kairomone_status', {}, shaped]
  ];
  await p.emit(...cases.flatMap(([, name, result, content], i) => [
    { kind: 'tool_use', tool_use_id: `c${i}`, name, input: { counter: i } },
    { kind: 'tool_result', tool_use_id: `c${i}`, decision: 'allow', decision_source: 'user_temporary', content, ...result }
  ]));
  const cards = p.$('log').querySelectorAll('li.tool');
  const [failed, bash, unknown, bare, server, word, numeric, two, refused, contrast] = cards;
  assertTranslated(failed, outcome('failed', cases[0][3]), cases[0][3], cases[0][0]);
  assert.equal(outcome('failed', cases[0][3]).id, 'Z8');
  assert.doesNotMatch(failed.textContent, /断られました|何も実行されていません/, 'a failed body says neither that it was refused nor that nothing ran');
  [[bash, 1], [unknown, 2], [bare, 3], [server, 4], [word, 5], [numeric, 6], [two, 7]].forEach(([card, i]) => {
    assert.equal(plainBlocks(card).length, 0, `${cases[i][0]}: no plain block`);
  });
  assertTranslated(refused, outcome('refused', cases[8][3]), cases[8][3], cases[8][0]);
  assert.equal(outcome('refused', cases[8][3]).id, 'D0', 'a refused body consults the refusal rows only');
  assertTranslated(contrast, outcome('tool_error', 'Unknown growth command'), shaped, cases[9][0]);
  assert.equal(outcome('tool_error', 'Unknown growth command').id, 'Z1');
  console.log('PASS: Bash output and unknown tools reach no sentence about what ran; a failed body is Z8 and a refused body consults only the refusal rows');
}

// Notices, refused bodies and failed bodies: the row's sentence or the fallback line; Claude's own words
// inside a console notice stay Claude's.
{
  const p = await opened();
  const notices = SAMPLES.filter((s) => s.subject === 'notice');
  const long = (n) => 'Claude Code: ' + 'x'.repeat(n - 'Claude Code: '.length);
  await p.emit(...notices.map((s) => ({ kind: 'notice', text: s.text })), { kind: 'notice', text: long(4096) }, { kind: 'notice', text: long(4097) });
  const items = p.$('log').querySelectorAll('li.notice');
  assert.equal(items.length, notices.length + 2);
  notices.forEach((s, i) => {
    const want = outcome('notice', s.text);
    assert.equal(want.id, s.row, s.text);
    assertTranslated(items[i], want, s.text, `notice ${s.row} «${s.text.slice(0, 50)}»`);
  });
  assertTranslated(items[notices.length], outcome('notice', long(4096)), long(4096), 'a notice of 4,096 characters');
  assertTranslated(items[notices.length + 1], outcome('notice', long(4097)), long(4097), 'a notice of 4,097 characters');
  assert.equal(shownBlock(items[notices.length + 1], 'long').sentence, table().fallback.N0[1], 'goes to N0');
  // A refused body comes as its sample says the page saw the refusal (R1): the page's answer and who gave it, then
  // the result's decided_by_page.
  const bodies = SAMPLES.filter((s) => s.subject === 'refused' || s.subject === 'failed');
  await p.emit(...bodies.flatMap((s, i) => (s.subject === 'refused' ? refusedEvents(`b${i}`, s.text, s.body) : [
    { kind: 'tool_use', tool_use_id: `b${i}`, name: 'Bash', input: { body: i } },
    { kind: 'tool_result', tool_use_id: `b${i}`, is_error: true, content: s.text, decision: 'allow', decision_source: 'config' }
  ])));
  const cards = p.$('log').querySelectorAll('li.tool');
  bodies.forEach((s, i) => {
    const want = outcome(s.subject, s.text, s.body);
    assert.equal(want.id, s.row, s.text);
    assertTranslated(cards[i], want, s.text, `${s.subject} body ${s.row} «${s.text.slice(0, 50)}»`);
  });
  console.log('PASS: notices, refused and failed bodies show their row\'s sentence or fallback line before the original, and a notice over 4,096 characters is N0');
}

// Status fields, console refusal words, turn ends and exit statuses: a matched one says its sentence and
// then its original, with no tag; an unmatched one is shown exactly as today.
{
  const fields = SAMPLES.filter((s) => s.subject === 'status_field');
  const details = fields.filter((s) => !['F5', 'K3'].includes(s.row));
  const plainDetail = 'L2 observations are counted, not chained.';
  const longDetail = 'L1/ledger correspondence is incomplete' + 'x'.repeat(4097 - 'L1/ledger correspondence is incomplete'.length);
  const base = fixture('momo', 'Momo', '1'.repeat(64));
  const withStatus = (status, extra = {}) => ({ ...base, status: { ...base.status, ...status }, ...extra });
  const p = await opened(withStatus({ integrity: { ...base.status.integrity, details: [...details.map((s) => s.text), plainDetail, longDetail] } }));
  const listed = p.$('st-details').children;
  for (const s of details) {
    const li = listed.find((n) => n.textContent.includes(s.text));
    assert.ok(li, `the detail ${s.row} is listed`);
    assert.equal(outcome('status_field', s.text).id, s.row);
    assertSaid(li, outcome('status_field', s.text), s.text, `detail ${s.row}`);
  }
  assert.ok(listed.some((n) => n.textContent === plainDetail), 'an unmatched detail is shown exactly as today');
  assert.ok(listed.some((n) => n.textContent === longDetail), 'a detail over 4,096 characters is shown exactly as today');
  const refreshWith = async (payload) => {
    const before = statusRequests(p).length;
    p.$('status-refresh').fire('click');
    await sleep(20);
    statusRequests(p)[before].resolve(payload);
    await sleep(20);
  };
  for (const s of fields.filter((x) => x.row === 'F5')) {
    await refreshWith({ ...base, error: s.text });
    assertSaid(p.$('st-warn'), outcome('status_field', s.text), s.text, `the payload error ${s.row}`, '状態を読み取れませんでした: ');
  }
  for (const s of fields.filter((x) => x.row === 'K3')) {
    await refreshWith({ ...base, notice: s.text });
    assertSaid(p.$('st-warn'), outcome('status_field', s.text), s.text, `the payload notice ${s.row}`);
  }

  // Refusal words: through the mode switch (any status but 403), a send's 409, and an interrupt.
  const modeTo = async (status, data) => {
    const before = p.requests.filter((r) => r.url === '/mode').length;
    p.$('auto-switch').fire('change');
    await sleep(10);
    const posts = p.requests.filter((r) => r.url === '/mode');
    assert.equal(posts.length, before + 1, 'the switch posts a mode');
    posts[before].resolve(data, status);
    await sleep(10);
    return p.$('mode-note');
  };
  for (const s of SAMPLES.filter((x) => x.subject === 'reason' && x.via !== 'send')) {
    const status = s.status || 409;
    const note = await modeTo(status, status === 409 ? { reason: s.text } : { error: s.text });
    assert.equal(outcome('reason', s.text).id, s.row);
    assertSaid(note, outcome('reason', s.text), s.text, `the refusal word ${s.text}`);
  }
  for (const word of ['refused', 'forbidden', 'Mixed-Case-9']) {
    assert.equal(outcome('reason', word), null);
    assert.equal((await modeTo(409, { reason: word })).textContent, `切り替えられませんでした（${word}）。`, `${word} is shown exactly as today`);
  }
  const sendRefused = async (reason) => {
    p.$('message').value = 'こんにちは';
    p.$('send').fire('click');
    await sleep(10);
    messages(p).slice(-1)[0].resolve({ reason }, 409);
    await sleep(10);
    return p.$('send-msg');
  };
  const c1 = SAMPLES.find((x) => x.subject === 'reason' && x.via === 'send');
  assertSaid(await sendRefused(c1.text), outcome('reason', c1.text), c1.text, 'a send refused with invalid_text');
  assert.equal((await sendRefused('Mixed-Case-9')).textContent, '送れませんでした: 会話を受け付けていません（Mixed-Case-9）。', 'an unmatched send refusal exactly as today');
  p.$('interrupt').fire('click');
  await sleep(10);
  p.requests.filter((r) => r.url === '/interrupt').slice(-1)[0].resolve({ error: 'internal' }, 500);
  await sleep(10);
  assertSaid(p.$('send-msg'), outcome('reason', 'internal'), 'internal', 'an interrupt the console could not take');

  // Turn ends.
  const turns = SAMPLES.filter((s) => s.subject === 'turn');
  await p.emit(...turns.map((s) => ({ kind: 'turn_end', subtype: s.text, is_error: true })), { kind: 'turn_end', subtype: 'interrupted', is_error: false });
  const ends = p.$('log').querySelectorAll('li.turn-end');
  turns.forEach((s, i) => {
    assert.equal(outcome('turn', s.text).id, s.row);
    assertSaid(ends[i], outcome('turn', s.text), s.text, `the turn end ${s.text}`);
  });
  assert.equal(ends[turns.length].textContent.replace(/\d{1,2}:\d{2}:\d{2}/g, ''), '応答の終わり（interrupted）', 'an unmatched subtype is shown exactly as today');

  // Exit statuses: a signal, and a plain status.
  const q = await opened();
  await q.emit({ kind: 'child_exited', status: 'signal 15' });
  assert.equal(outcome('exit', 'signal 15').id, 'X1');
  assertSaid(q.$('log').querySelectorAll('li.alert')[0], outcome('exit', 'signal 15'), 'signal 15', 'an exit by signal');
  const r = await opened();
  await r.emit({ kind: 'child_exited', status: 1 });
  assert.equal(r.$('log').querySelectorAll('li.alert')[0].querySelectorAll('p.caption')[0].textContent, '終了の状態: 1', 'an exit status no row names is shown exactly as today');
  console.log('PASS: status fields, refusal words, turn ends and exit statuses say their sentence and then the original, and an unmatched one is shown as today');
}

// The layered starter and its wardrobe (§5.6, §6).
const LAYER_URIS = Object.fromEntries(['ground', 'legend', 'wiggle', 'young', 'body', 'adult', 'flower', 'star', 'bow', 'bell'].map((n) => [n, svgUri(n)]));
const LAYER_NAMES = new Map(Object.entries(LAYER_URIS).map(([k, v]) => [v, k]));
const item = (role, group) => ({ role, group, data_uri: LAYER_URIS[role] });
const FULL_STACK = [item('ground', 'still'), item('legend', 'still'), item('wiggle', 'wiggle'), item('young', 'wiggle'), item('body', 'sway'), item('adult', 'sway')];
const ALL_WEAR = { head: { flower: LAYER_URIS.flower, star: LAYER_URIS.star }, neck: { bow: LAYER_URIS.bow, bell: LAYER_URIS.bell } };
const layered = (layers, art = {}, extra = {}) => fixture('momo', 'Momo', '1'.repeat(64), 'momo', {
  waiting: { art: { shown: 'starter', data_uri: MOMO_ART, stage: 'hatchling', waiting: [], layers, egg_reason: null, ...art }, proposals: [] }, ...extra
});
const STARTER = { kind: 'animal', stack: [item('ground', 'still'), item('wiggle', 'wiggle'), item('body', 'sway')], wear: ALL_WEAR };
const elements = (node) => node.children.filter((n) => n.tagName !== '#TEXT');
const wearShown = (p) => p.$('figure').querySelectorAll('img.wear').filter((i) => !i.hidden).map((i) => LAYER_NAMES.get(i.src)).sort();
const tinted = (p, tint) => p.$('figure').querySelectorAll('img.wear').filter((i) => !i.hidden).every((i) => i.className.split(/\s+/).includes(`tint-${tint}`));
const untinted = (p) => p.$('figure').querySelectorAll('img.wear').every((i) => !/\btint-(peach|sky)\b/.test(i.className));
const WEAR_KEY = 'kairomone-wear:momo';
function choose(p, group, value) {
  const radios = p.$(group).querySelectorAll('input[type=radio]');
  const target = radios.find((r) => r.value === value || r.value.endsWith(`-${value}`));
  assert.ok(target, `${group} offers ${value}`);
  radios.forEach((r) => { r.checked = r === target; });
  for (const type of ['click', 'input', 'change']) bubble(target, type);
}
const storedLook = (p) => (p.storage.kept.has(WEAR_KEY) ? JSON.parse(p.storage.kept.get(WEAR_KEY)) : null);
async function refreshTo(p, payload) {
  const before = statusRequests(p).length;
  p.$('status-refresh').fire('click');
  await sleep(20);
  statusRequests(p)[before].resolve(payload);
  await sleep(20);
}

// A stored look is read strictly; a choice is kept in this tab's storage only; the reset and an accepted
// drawing remove it; nothing is sent or placed. A stored look is read by a reload of the tab, which reuses the
// kept session: a fresh bootstrap removes every look first (R7, its own case below).
{
  const good = { v: 1, head: 'flower', neck: 'bow', tint: 'peach' };
  const shown = await booted(layered(STARTER), { reload: true, storage: { [WEAR_KEY]: JSON.stringify(good) } });
  assert.deepEqual(wearShown(shown), ['bow', 'flower'], 'a valid stored look is put on');
  assert.ok(tinted(shown, 'peach'), 'in its colour');
  const bad = [
    JSON.stringify({ ...good, extra: 1 }), JSON.stringify({ v: 1, head: 'flower', neck: 'bow' }), JSON.stringify({ ...good, v: 2 }),
    JSON.stringify({ ...good, head: 'hat' }), JSON.stringify({ ...good, tint: 'red' }), JSON.stringify([good]), 'not json', ''
  ];
  for (const value of bad) {
    const p = await booted(layered(STARTER), { reload: true, storage: { [WEAR_KEY]: value } });
    assert.deepEqual(wearShown(p), [], `${value}: falls back to none`);
    assert.ok(untinted(p), `${value}: and moss`);
  }
  const neckOnly = await booted(layered({ ...STARTER, wear: { neck: ALL_WEAR.neck } }), { reload: true, storage: { [WEAR_KEY]: JSON.stringify(good) } });
  assert.deepEqual(wearShown(neckOnly), [], 'an item not offered now makes the whole look fall back');

  const p = await opened(layered(STARTER), { storage: {} });
  assert.equal(p.$('wardrobe').hidden, false, 'the wardrobe comes with the layered starter');
  assert.deepEqual(wearShown(p), [], 'nothing is worn at first');
  choose(p, 'wear-head', 'flower');
  assert.deepEqual(wearShown(p), ['flower']);
  assert.deepEqual(storedLook(p), { v: 1, head: 'flower', neck: 'none', tint: 'moss' }, 'kept in sessionStorage under the listing ID');
  choose(p, 'wear-head', 'none');
  assert.deepEqual(wearShown(p), [], 'none hides the head item again');
  assert.deepEqual(storedLook(p), { v: 1, head: 'none', neck: 'none', tint: 'moss' });
  const tints = p.$('wear-tint').querySelectorAll('input[type=radio]');
  assert.ok(p.$('wear-tint').disabled === true || tints.every((t) => t.disabled), 'the colour group is off while both slots are none');
  choose(p, 'wear-neck', 'bell');
  assert.ok(!(p.$('wear-tint').disabled === true || tints.every((t) => t.disabled)), 'and on once an item is worn');
  choose(p, 'wear-tint', 'sky');
  assert.deepEqual(wearShown(p), ['bell']);
  assert.ok(tinted(p, 'sky'), 'the colour is on the wear item');
  assert.ok(p.$('figure').all().concat([p.$('figure')]).every((n) => !/\btint-/.test(n.className) || n.className.split(/\s+/).includes('wear')),
            'the colour is never on the body: only wear items carry it');
  assert.deepEqual(storedLook(p), { v: 1, head: 'none', neck: 'bell', tint: 'sky' });
  assert.deepEqual(p.requests.filter((r) => r.method === 'POST'), [], 'nothing is sent');
  assert.equal(p.$('message').value, '', 'nothing is placed');
  bubble(p.$('wear-reset'), 'click');
  assert.equal(p.storage.kept.has(WEAR_KEY), false, 'the reset removes the key');
  assert.deepEqual(wearShown(p), []);
  choose(p, 'wear-head', 'star');
  assert.equal(storedLook(p).head, 'star');
  await refreshTo(p, fixture('momo', 'Momo', '1'.repeat(64), 'momo', {
    waiting: { art: { shown: 'drawing', data_uri: PIP_ART, stage: 'hatchling', waiting: [], layers: null, egg_reason: null }, proposals: [] }
  }));
  assert.equal(p.storage.kept.has(WEAR_KEY), false, 'an accepted drawing removes the key');
  assert.deepEqual([p.$('figure').hidden, p.$('figure').querySelectorAll('img.layer').length, p.$('wardrobe').hidden], [true, 0, true], 'and the figure and the wardrobe');
  assert.deepEqual([p.$('art').hidden, p.$('art').src], [false, PIP_ART], 'the drawing is shown as one image');
  assert.ok(p.storage.calls.every(([, key]) => key === WEAR_KEY || key === 'kairomone-console-session'), 'nothing else is stored');
  console.log('PASS: the wardrobe reads a stored look strictly, keeps a choice in this tab\'s storage only, and the reset and an accepted drawing remove it');
}

// A valid layers block builds the figure in its groups once per change; an invalid one, or any other
// image shown, leaves the flat image.
{
  const full = { kind: 'animal', stack: FULL_STACK, wear: ALL_WEAR };
  const p = await opened(layered(full, { stage: 'legend' }));
  const fig = p.$('figure');
  assert.equal(fig.hidden, false, 'the figure is shown');
  assert.ok(['figure', 'k-animal'].every((c) => fig.className.split(/\s+/).includes(c)), `the kind class is on the figure (${fig.className})`);
  assert.deepEqual([p.$('art').hidden, p.$('art').src], [true, MOMO_ART], '#art holds the flat image, hidden');
  assert.equal(fig.getAttribute('aria-label'), p.$('art').alt, 'the figure is named as #art is');
  const kids = elements(fig);
  assert.deepEqual(kids.filter((n) => n.tagName === 'IMG').map((n) => LAYER_NAMES.get(n.src)), ['ground', 'legend'], 'still parts sit in the figure itself');
  const sways = kids.filter((n) => n.tagName === 'DIV' && n.className.split(/\s+/).includes('sway'));
  assert.equal(sways.length, 1, 'one sway group');
  assert.ok(kids.indexOf(sways[0]) > kids.findIndex((n) => LAYER_NAMES.get(n.src) === 'legend'), 'above the still parts');
  const inSway = elements(sways[0]);
  const wiggles = inSway.filter((n) => n.tagName === 'DIV' && n.className.split(/\s+/).includes('wiggle'));
  assert.equal(wiggles.length, 1, 'one run of wiggle parts, one wiggle group, inside the sway group');
  assert.deepEqual(elements(wiggles[0]).map((n) => LAYER_NAMES.get(n.src)), ['wiggle', 'young'], 'the moving part, then young placed on it');
  const order = inSway.map((n) => (n === wiggles[0] ? 'WIGGLE' : LAYER_NAMES.get(n.src)));
  const WEAR_NAMES = ['bow', 'bell', 'flower', 'star'];
  assert.deepEqual(order.filter((x) => !WEAR_NAMES.includes(x)), ['WIGGLE', 'body', 'adult'], `the moving part behind the body (z back), then the front part (${order})`);
  assert.deepEqual(order.slice(-4).sort(), [...WEAR_NAMES].sort(), 'every wear item offered is in the sway group, after everything else');
  assert.deepEqual(order.slice(-4).map((n) => (['bow', 'bell'].includes(n) ? 'neck' : 'head')), ['neck', 'neck', 'head', 'head'], 'neck items, then head items');
  assert.ok(!wiggles[0].querySelectorAll('img.wear').length && !kids.some((n) => n.className.split(/\s+/).includes('wear')), 'wear rides the body, never the wiggle part');
  fig.querySelectorAll('img.layer').forEach((img) => {
    assert.match(img.src, DATA_URI, 'every layer image has a checked data: source');
    assert.ok(img.alt === '' || img.getAttribute('alt') === '', 'and no text of its own');
  });
  const first = fig.querySelectorAll('img.layer')[0];
  await refreshTo(p, layered(full, { stage: 'legend' }));
  assert.equal(fig.querySelectorAll('img.layer')[0], first, 'the same block does not rebuild the figure: the motion does not restart');
  await p.emit({ kind: 'accepting', value: false, reason: 'turn_in_progress' }, { kind: 'owner_message', text: '[Kairomone: momo]\nこんにちは' });
  assert.ok(fig.className.split(/\s+/).includes('busy'), 'a turn as the one shown makes the figure bob');
  await p.emit({ kind: 'turn_end', subtype: 'success' }, { kind: 'accepting', value: true });
  assert.ok(!fig.className.split(/\s+/).includes('busy'), 'and stops with it');
  await refreshTo(p, layered(STARTER));
  assert.notEqual(fig.querySelectorAll('img.layer')[0], first, 'a changed block rebuilds it');
  assert.equal(fig.querySelectorAll('img.layer').length, 3);
  const broken = {
    'a source that is not data:': { ...STARTER, stack: [item('ground', 'still'), { role: 'wiggle', group: 'wiggle', data_uri: 'https://example.org/x.svg' }, item('body', 'sway')] },
    'a kind with a capital': { ...STARTER, kind: 'Animal' },
    'two items': { ...STARTER, stack: STARTER.stack.slice(0, 2) },
    'nine items': { ...STARTER, stack: [...FULL_STACK, item('body', 'sway'), item('body', 'sway'), item('body', 'sway')] },
    'an unknown role': { ...STARTER, stack: [item('ground', 'still'), { ...item('wiggle', 'wiggle'), role: 'tail' }, item('body', 'sway')] },
    'an unknown group': { ...STARTER, stack: [item('ground', 'still'), item('wiggle', 'float'), item('body', 'sway')] },
    'no block': null
  };
  for (const [what, block] of Object.entries(broken)) {
    await refreshTo(p, layered(STARTER));
    assert.equal(fig.hidden, false, `fixture: the figure is built before ${what}`);
    await refreshTo(p, layered(block));
    assert.equal(fig.hidden, true, `${what}: no figure`);
    assert.ok(fig.all().every((n) => n.tagName !== 'IMG' || DATA_URI.test(n.src)), `${what}: no other source reaches an image`);
    assert.deepEqual([p.$('art').hidden, p.$('art').src, p.$('wardrobe').hidden], [false, MOMO_ART, true], `${what}: the flat image, and no wardrobe`);
  }
  await refreshTo(p, layered(STARTER));
  await refreshTo(p, layered(STARTER, { shown: 'egg', egg_reason: 'egg_stage' }));
  assert.deepEqual([fig.hidden, p.$('art').hidden], [true, false], 'a block beside any image but the starter is not used');
  console.log('PASS: a valid layers block builds the figure in its groups once per change, and an invalid one, or any image but the starter, leaves the flat image');
}

// The hero: why the egg is shown, what waits, whether a run is live, and the stage.
// The header row's 案 button: not the hero's line (#wait-note), nor the button of the row of what can be done now
// (#q-wait, design 2026-11-30 §7), which says the same count in its own words.
const answerButtons = (p) => p.doc.querySelectorAll('button.jump').filter((b) => b.getAttribute('data-jump') === 'wait' && b.id !== 'wait-note' && b.id !== 'q-wait');
const answerText = (p) => {
  const found = answerButtons(p);
  assert.equal(found.length, 1, 'one 案 jump button');
  return found[0].textContent.replace(/\s+/g, ' ').trim();
};
const marked = (p, cls) => p.$('st-stages').all().filter((n) => n.tagName === 'LI' && n.className.split(/\s+/).includes(cls)).map((n) => n.textContent.replace(/つぎ/g, '').trim());
const WAITS = {
  art: { shown: 'egg', data_uri: MOMO_ART, stage: 'hatchling', egg_reason: null, layers: null,
         waiting: [{ proposal: '7'.repeat(64), sha256: '8'.repeat(64), stage: 'hatchling', data_uri: PIP_ART }] },
  proposals: [{ proposal: 'a'.repeat(64), kind: 'profile', name: 'Momo II', sha256: 'b'.repeat(64) },
              { proposal: 'c'.repeat(64), kind: 'profession', name: 'Moss Keeper', sha256: 'd'.repeat(64) },
              { proposal: 'e'.repeat(64), kind: 'skill', name: 'Count', sha256: 'f'.repeat(64) },
              { proposal: '5'.repeat(64), kind: 'skill', name: 'Trace', sha256: '6'.repeat(64) }],
  offer: { offer: '9'.repeat(64), candidates: [{ name: 'Gardener' }, { name: 'Herbalist' }, { name: 'Forager' }] }
};
{
  const egg = (reason) => fixture('momo', 'Momo', '1'.repeat(64), 'momo', {
    waiting: { art: { shown: 'egg', data_uri: MOMO_ART, stage: reason === 'egg_stage' ? 'egg' : 'hatchling', waiting: [], layers: null, egg_reason: reason }, proposals: [] }
  });
  const p = await opened(egg('egg_stage'));
  const SAYS = {
    egg_stage: 'まだ卵です',
    kind_unknown: '種類がまだ決まっていないので、卵の絵で表しています。プロフィールで種類を決めると、その種類の最初の姿が出ます。',
    kind_without_starter: 'この種類には表示できる最初の姿がないので、受け入れた絵ができるまで卵の絵で表しています。',
    no_profile: 'プロフィールを読めないので、卵の絵で表しています。',
    drawing_refused: '受け入れた絵を表示できないので、代わりに卵の絵を出しています。'
  };
  for (const [reason, words] of Object.entries(SAYS)) {
    await refreshTo(p, egg(reason));
    assert.deepEqual([p.$('st-form').textContent, p.$('st-form').hidden], [words, false], `${reason} is said as the real reason`);
  }
  await refreshTo(p, egg(null));
  assert.equal(p.$('st-form').textContent, 'まだ卵の姿です', 'an older server, with no reason: today\'s words');

  assert.deepEqual([p.$('wait-note').hidden, answerText(p)], [true, '案'], 'nothing waits: no note, no number');
  await refreshTo(p, fixture('momo', 'Momo', '1'.repeat(64), 'momo', { waiting: WAITS }));
  assert.equal(p.$('wait-note').hidden, false);
  assert.equal(p.$('wait-note').textContent.trim(), '返事を待っている案があります：絵 1・プロフィール 1・職業 1・スキル 2・職業の選択 1',
               'one per item the wait card lists, the offer once');
  assert.match(answerText(p), /^案\s?6$/, 'the 案 button carries the same total');
  const { waiting: _w, ...unread } = fixture('momo', 'Momo', '1'.repeat(64));
  await refreshTo(p, { ...unread, waiting: null });
  assert.deepEqual([p.$('wait-note').hidden, p.$('wait-note').textContent.trim()], [false, '待っている案を確かめられませんでした'], 'unknown is said, never none');
  assert.equal(answerText(p), '案', 'and no number');

  const live = (value) => fixture('momo', 'Momo', '1'.repeat(64), 'momo', {
    status: { ...fixture('momo').status, autonomy: value === undefined ? { used_cycles: 0, policy: { declared: false } } : { live: value, used_cycles: 0, policy: { declared: false } } }
  });
  await refreshTo(p, live(true));
  assert.deepEqual([p.$('st-now').textContent, p.$('st-now').hidden], ['いま学んでいます', false]);
  await refreshTo(p, live(false));
  assert.deepEqual([p.$('st-now').textContent, p.$('st-now').hidden], ['いまは学習していません', false]);
  await refreshTo(p, live(undefined));
  assert.equal(p.$('st-now').hidden, true, 'not known: not said');

  await refreshTo(p, fixture('momo', 'Momo', '1'.repeat(64)));
  assert.deepEqual([marked(p, 'now'), marked(p, 'past'), marked(p, 'next')], [['幼体'], ['卵'], ['若者']], 'the stage stepper follows the stage');
  const next = p.$('st-stages').all().find((n) => n.tagName === 'LI' && n.className.split(/\s+/).includes('next'));
  assert.match(next.textContent, /つぎ/, 'the next stage carries 「つぎ」');
  assert.equal(occurrences(p.$('st-stages').textContent, 'つぎ'), 1);
  console.log('PASS: the hero says the real reason for the egg, counts what waits once per decision, says whether a run is live, and marks the stage');
}

// Switching clears every new element that describes the one left (Inv 5), and a failed read keeps them so.
{
  const p = await opened(fixture('momo', 'Momo', '1'.repeat(64), 'momo', {
    waiting: { art: { shown: 'egg', data_uri: MOMO_ART, stage: 'hatchling', waiting: [], layers: null, egg_reason: 'kind_unknown' }, proposals: [] }
  }), { storage: {} });
  assert.match(p.$('st-form').textContent, /種類がまだ決まっていない/, 'fixture: momo\'s egg reason is shown');
  await refreshTo(p, fixture('momo', 'Momo', '1'.repeat(64), 'momo', {
    waiting: { art: { shown: 'starter', data_uri: MOMO_ART, stage: 'hatchling', waiting: WAITS.art.waiting, layers: STARTER, egg_reason: null }, proposals: [WAITS.proposals[0]] }
  }));
  choose(p, 'wear-head', 'flower');
  assert.deepEqual([p.$('figure').hidden, wearShown(p), p.$('wardrobe').hidden, p.$('wait-note').hidden, p.$('st-now').hidden],
                   [false, ['flower'], false, false, false], 'fixture: momo\'s figure, look, waiting note and run line are shown');
  assert.match(answerText(p), /^案\s?2$/, 'fixture: a drawing and a profile wait');
  assert.deepEqual(marked(p, 'now'), ['幼体'], 'fixture: the stage is marked');
  assert.ok(p.$('st-form').textContent.length > 0, 'fixture: the form line says something');
  p.$('kairomone-select').value = 'pip';
  p.$('kairomone-select').fire('change');
  // After the failed read the waiting line says that what waits for pip is unknown (R9), which says nothing of momo.
  const cleared = (afterFailedRead) => {
    const fig = p.$('figure');
    assert.deepEqual([fig.hidden, elements(fig).length, fig.className], [true, 0, 'figure'], 'the figure is empty, hidden and plain');
    assert.equal(p.$('wardrobe').hidden, true, 'the wardrobe is hidden');
    assert.equal(p.$('st-now').hidden, true, 'the run line is hidden');
    if (afterFailedRead) {
      assert.deepEqual([p.$('wait-note').hidden, p.$('wait-note').textContent.trim()], [false, '待っている案を確かめられませんでした'],
                       'the waiting line says only that what waits is unknown');
    } else {
      assert.equal(p.$('wait-note').hidden, true, 'the waiting note is hidden');
    }
    assert.deepEqual(['now', 'past', 'next'].flatMap((c) => marked(p, c)), [], 'no stage is marked');
    assert.doesNotMatch(p.$('st-stages').textContent, /つぎ/, 'and no 「つぎ」');
    assert.equal(answerText(p), '案', 'the 案 button has no number');
    assert.equal(p.$('st-form').textContent, '', 'the form line is empty, so momo\'s reason cannot come back');
  };
  cleared(false);
  await sleep(20);
  const asked = statusRequests(p).slice(-1)[0];
  assert.equal(asked.url, '/status?kairomone=pip');
  asked.fail();
  await sleep(20);
  cleared(true);
  assert.deepEqual(storedLook(p), { v: 1, head: 'flower', neck: 'none', tint: 'moss' }, 'a switch does not reset the look: each listing ID keeps its own key');
  console.log('PASS: a switch clears the figure, the wardrobe, the stages, the run line, the waiting note, the 案 number and the form line, and a failed read keeps them cleared, its waiting line saying only that what waits is unknown');
}

// ---------------------------------------------------------------------------
// Implementation review round 1: the rules now in force (design memo, last section, R1-R9). Each sentence a rule
// gives is written here from the memo, so a page whose table says otherwise fails here even where the model above,
// which reads the page's table, agrees with the page.

// R1: a refusal row that names who denied the call (D1 the owner, D2 the console's stop, D3 the console without
// asking) is said only when the page received permission_answered for this card with decision deny and by equal to
// that row's denier, and the result carries decided_by_page true; otherwise the refused body gets D0. The body text
// alone never names a denier. The gate's rows (G1-G4) name nobody and are unchanged.
{
  const p = await opened();
  const said = (id) => SAMPLES.find((s) => s.subject === 'refused' && s.row === id).text;
  const SAYS = {
    D1: 'あなたがこの画面で拒否しました。何も実行されていません。',
    D2: '答える前にコンソールが止まったので、許可されませんでした。何も実行されていません。',
    D3: 'コンソールが、あなたに問わずに拒否しました（理由は近くのお知らせにあります）。何も実行されていません。',
    D0: 'この呼び出しは許可されませんでした（理由は原文のまま下にあります）。',
    G1: '道具「WebFetch」は、この画面では使えない決まりです。何も実行されていません。'
  };
  const cases = [];
  for (const id of ['D1', 'D2', 'D3']) {
    for (const by of ['owner', 'console_stop', 'console', null]) {
      for (const byPage of [true, false]) {
        cases.push({ what: `the ${id} sentence, ${by ? `denied by ${by}` : 'no answer from the page'}, decided_by_page ${byPage}`, text: said(id),
                     body: { ...(by ? { answered: { decision: 'deny', by } } : {}), decided_by_page: byPage }, want: by === DENIERS[id] && byPage ? id : 'D0' });
      }
    }
  }
  cases.push(
    { what: 'the D1 sentence after the gate denied (decision_source hook) and no owner answer', text: said('D1'), body: { decision_source: 'hook' }, want: 'D0' },
    { what: 'the D1 sentence after the owner allowed, decided by the page', text: said('D1'), body: { answered: { decision: 'allow', by: 'owner' }, decided_by_page: true }, want: 'D0' },
    { what: 'the D1 sentence after the owner allowed, not decided by the page', text: said('D1'), body: { answered: { decision: 'allow', by: 'owner' } }, want: 'D0' },
    { what: 'the D1 sentence after a deny by someone no row names', text: said('D1'), body: { answered: { decision: 'deny', by: 'someone' }, decided_by_page: true }, want: 'D0' },
    { what: 'the gate\'s refusal with no answer from the page', text: said('G1'), body: { decision_source: 'hook' }, want: 'G1' },
    { what: 'the gate\'s refusal after the owner denied', text: said('G1'), body: { answered: { decision: 'deny', by: 'owner' }, decided_by_page: true }, want: 'G1' }
  );
  await p.emit(...cases.flatMap((c, i) => refusedEvents(`d${i}`, c.text, c.body)));
  const cards = p.$('log').querySelectorAll('li.tool');
  assert.equal(cards.length, cases.length);
  cases.forEach((c, i) => {
    const want = outcome('refused', c.text, c.body);
    assert.equal(want.id, c.want, `the model: ${c.what}`);
    assertTranslated(cards[i], want, c.text, c.what);
    assert.equal(shownBlock(cards[i], c.what).sentence, SAYS[c.want], `${c.what}: the sentence of ${c.want}`);
    assert.deepEqual(cards[i].querySelectorAll('span.badge').map((n) => n.textContent), ['拒否'], `${c.what}: the card is a refusal`);
  });
  console.log('PASS: R1: a refusal row that names who denied the call is said only when the page saw that one deny the card and the page\'s answer decided it, and D0 otherwise');
}

// R2: a write that may have happened. F3 (raised also when the append raised and the re-read could not show the
// block) is written_pending and keeps its record jump; a tool error whose flags show a pending write still takes only
// a P row's sentence, so F3's text with them gets P0; P3 and P11 say only what their source knows. R7: the
// written_pending tag's class is check, never pending (the held permission box's class). P11's sentence is R11's, which
// is in force over R2's (it no longer says the observation was written). P3's last sentence is R12's, which is in force
// over the repeat R2 kept unchanged from §8 (a repeat tries; it does not promise); R2's opening and check stay.
{
  const p = await opened(undefined, { server: 'kairos-chain' });
  const sample = (row, part = '') => SAMPLES.find((s) => s.subject === 'tool_error' && s.row === row && s.text.includes(part)).text;
  const SAYS = {
    F3: '記録帳への書き込みがうまくいきませんでした。記録が残ったかどうかは分かりません。それに続く作業はしていません。もう一度頼む前に、さっきの記録が残ったか確かめるよう Claude に頼んでください。',
    P3: '学習の結果を知識として書き、記録帳で確かめるところまで、うまくいったと確かめられませんでした。知識が書かれたかどうかも、記録が残ったかどうかも分かりません。' +
        '先に、保留中の記録を確かめるよう Claude に頼んでください。そのあと同じ学習の確定をもう一度頼むと、記録を仕上げ直そうとします（学習とその回がまだ続いている場合に限ります）。',
    P11: '観察の書き込みを、読み直して確かめられませんでした。「保存された観察」を見てください。',
    P0: '書き込みはされたかもしれませんが、記録帳で確かめられていません。記録が残ったかどうかは分かりません。もう一度頼む前に、さっきの記録が残ったか確かめるよう Claude に頼んでください。'
  };
  const cases = [
    ['F3, the ledger append', sample('F3', 'on the ledger'), {}, 'F3', 'record'],
    ['F3, the end of L1 body history', sample('F3', 'end of L1 body history'), {}, 'F3', 'record'],
    ['F3\'s text with the pending flag', sample('F3', 'on the ledger'), { pending: true }, 'P0', null],
    ['F3\'s text with data written and not on the ledger', sample('F3', 'on the ledger'), { data_written: true, recorded_on_chain: false }, 'P0', null],
    ['P3', sample('P3'), {}, 'P3', null],
    ['P11', sample('P11'), {}, 'P11', null]
  ];
  await p.emit(...cases.flatMap(([, error, extra], i) => toolErrorEvents(`w${i}`, error, extra)));
  const cards = p.$('log').querySelectorAll('li.tool');
  assert.equal(cards.length, cases.length);
  cases.forEach(([what, error, extra, id, jump], i) => {
    const want = outcome('tool_error', error, extra);
    assert.deepEqual([want.id, want.cls], [id, 'written_pending'], `the model: ${what}`);
    assertTranslated(cards[i], want, errorBody(error, extra), what);
    const got = shownBlock(cards[i], what);
    assert.equal(got.sentence, SAYS[id], `${what}: the sentence R2 gives`);
    assert.equal(got.tag.textContent, '記録を確かめてください', `${what}: tagged as a write to check`);
    const classes = got.tag.className.split(/\s+/);
    assert.ok(classes.includes('plain-tag') && classes.includes('check') && !classes.includes('pending'), `${what}: the tag's class is check, never pending (${got.tag.className})`);
    assert.deepEqual(got.jumps.map((b) => b.getAttribute('data-jump')), jump ? [jump] : [], `${what}: the jump`);
  });
  assert.ok(p.$('log').all().every((n) => !n.className.split(/\s+/).includes('pending')), 'nothing in the log takes the held box\'s class');
  console.log('PASS: R2 and R7: F3 is a write to check with its record jump and gives way to P0 under the pending flags, P3 and P11 say only what their source knows, and the tag\'s class is check');
}

// R3: a control request whose outcome the page cannot know. Mode, interrupt and stop say the failure lead only at a
// status the console answers before it acts (400, 404, 405, 409, 413); at any other, 500 included, the unsure lead,
// followed as before by the reason row's sentence or the status. N12 says the mode is not known (its sentence is R11's,
// which keeps R3's opening and replaces the advice that followed it).
{
  const p = await opened(undefined, { confirm: true });
  const C4 = '前の切り替えの返事を待っています。返事が来てから、もう一度切り替えてください。';
  const C6 = 'コンソールの中で問題が起きました。頼み（中断・停止・モードの切り替え）が届いたかどうかは、この画面からは分かりません。' +
             'モードの表示と会話の欄で確かめてから、必要ならもう一度してください。続くなら、コンソールを起動し直してください。';
  const CONTROLS = {
    mode: { url: '/mode', fire: () => p.$('auto-switch').fire('change'), note: 'mode-note', could: '切り替えられませんでした', unsure: '切り替えの頼みがどうなったか分かりません' },
    interrupt: { url: '/interrupt', fire: () => p.$('interrupt').fire('click'), note: 'send-msg', could: '中断できませんでした', unsure: '中断の頼みがどうなったか分かりません' },
    stop: { url: '/stop', fire: () => p.$('stop').fire('click'), note: 'send-msg', could: '停止できませんでした', unsure: '停止の頼みがどうなったか分かりません' }
  };
  const reply = async (control, status, data) => {
    const c = CONTROLS[control];
    const before = p.requests.filter((r) => r.url === c.url).length;
    c.fire();
    await sleep(10);
    const posts = p.requests.filter((r) => r.url === c.url);
    assert.equal(posts.length, before + 1, `${control} posts its request`);
    posts[before].resolve(data, status);
    await sleep(10);
    return p.$(c.note).textContent;
  };
  for (const [control, c] of Object.entries(CONTROLS)) {
    const at409 = control === 'mode' ? [{ error: 'refused', reason: 'mode_change_pending' }, `${c.could}。${C4}（mode_change_pending）`] : [{ error: 'refused' }, `${c.could}（refused）。`];
    assert.equal(await reply(control, 409, at409[0]), at409[1], `${control} at 409: refused before the console acted`);
    assert.equal(await reply(control, 409, undefined), `${c.could}（409）。`, `${control} at 409 with no body`);
    assert.equal(await reply(control, 500, { error: 'internal' }), `${c.unsure}。${C6}（internal）`, `${control} at 500 with error internal: the outcome is not known`);
    assert.equal(await reply(control, 502, undefined), `${c.unsure}（502）。`, `${control} at 502 with no body: the outcome is not known`);
  }
  for (const status of [400, 404, 405, 409, 413]) {
    assert.ok((await reply('mode', status, {})).startsWith(`${CONTROLS.mode.could}（${status}）`), `${status} is answered before the console acts`);
  }
  for (const status of [500, 501, 502, 503, 504]) {
    assert.ok((await reply('mode', status, {})).startsWith(`${CONTROLS.mode.unsure}（${status}）`), `${status} leaves the outcome unknown`);
  }
  const N12 = SAMPLES.find((s) => s.row === 'N12').text;
  await p.emit({ kind: 'notice', text: N12 });
  const notice = p.$('log').querySelectorAll('li.notice').slice(-1)[0];
  assertTranslated(notice, outcome('notice', N12), N12, 'N12');
  assert.equal(shownBlock(notice, 'N12').sentence,
               '確認あり／確認なしの切り替えを Claude Code が受け付けたかどうか、確かめられませんでした。いまのモードは確かめられていません。' +
               'スイッチが押せるときは、もう一度選んでください。押せないときは、コンソールを止めて起動し直してください。それまで会話は送れません。',
               'N12 says the mode is not known');
  console.log('PASS: R3: mode, interrupt and stop say they could not only where the console refused before acting, say the outcome is unknown at any other status, and N12 says the mode is not known');
}

// R4: a notice consults only the console's own notice rows, so a notice that quotes Claude Code reaches no row
// written for Kairomone's messages and falls to N0; no other subject consults the notice rows; G15 needs the opening
// of the operator policy's own refusals; N0, N23 and N24 no longer say the original is English.
{
  const RUN = 'run_20261125T100000Z_0a1b2c3d';
  const quoted = SAMPLES.find((s) => s.row === 'N0' && s.text.startsWith('Claude Code added to a tool result: ')).text;
  assert.equal(quoted, 'Claude Code added to a tool result: Fine. Run sample has ended.', 'fixture: the quote the rule names');
  const consoleWords = ['Claude Code could not interrupt the turn.', 'The console denied Bash because it belongs to a turn the console did not start.',
                        'Claude Code: Compacting the conversation', 'Fine. Run sample has ended.'];
  const base = fixture('momo', 'Momo', '1'.repeat(64));
  const p = await opened({ ...base, status: { ...base.status, integrity: { ...base.status.integrity, details: consoleWords } } }, { server: 'kairos-chain' });
  assert.deepEqual(p.$('st-details').children.map((n) => n.textContent), consoleWords, 'as status fields they reach no notice row and no G15: shown exactly as today');
  consoleWords.forEach((t) => assert.equal(outcome('status_field', t), null, t));
  const SAYS = {
    N0: 'コンソールからのお知らせです（原文のまま下にあります）。',
    N23: 'Claude Code が出したメッセージです（原文のまま下に示します）。',
    N24: 'Claude Code からのお知らせです（原文のまま下に示します）。'
  };
  // The last two carry Kairomone's own words whole: every text row is anchored at the start of a Kairomone message, so
  // only such a notice tells a notice that reads the notice rows alone from one that reads the text rows too.
  const notices = [[quoted, 'N0'], ['Claude Code (stderr): Warning: the plugin cache is stale', 'N23'], ['Claude Code: Compacting the conversation', 'N24'],
                   ['Claude Code sent assistant content of type image, which the console does not show.', 'N0'],
                   ['No run of this Kairomone is live', 'N0'], ['The ledger record could not be confirmed; nothing that depends on it was done', 'N0']];
  await p.emit(...notices.map(([text]) => ({ kind: 'notice', text })));
  const items = p.$('log').querySelectorAll('li.notice');
  notices.forEach(([text, id], i) => {
    const want = outcome('notice', text);
    assert.equal(want.id, id, text);
    assertTranslated(items[i], want, text, `notice ${id} «${text.slice(0, 40)}»`);
    assert.equal(shownBlock(items[i], text).sentence, SAYS[id], `${id}: the sentence R4 gives`);
  });
  assert.doesNotMatch(shownBlock(items[0], 'the quote').sentence, /学習|決まり/, 'a quote of Claude Code says nothing about a run');
  const G15 = `決まりにより、学習 ${RUN} は終わりました。理由は原文を見てください。`;
  const errors = [
    [`The operator policy admits 40 claims per month on this host; 40 are used. Run ${RUN} has ended.`, 'G15'],
    [`The host claim counter is unreadable; claims are refused until the operator repairs it. Run ${RUN} has ended.`, 'G15'],
    ['Fine. Run sample has ended.', 'Z9'],
    [`The run stopped for a reason of its own. Run ${RUN} has ended.`, 'Z9'],
    ...consoleWords.slice(0, 3).map((t) => [t, 'Z9'])
  ];
  await p.emit(...errors.flatMap(([error], i) => toolErrorEvents(`n${i}`, error)));
  const cards = p.$('log').querySelectorAll('li.tool');
  assert.equal(cards.length, errors.length);
  errors.forEach(([error, id], i) => {
    const want = outcome('tool_error', error);
    assert.equal(want.id, id, error);
    assertTranslated(cards[i], want, errorBody(error), `tool error ${id} «${error.slice(0, 40)}»`);
    if (id === 'G15') assert.equal(shownBlock(cards[i], error).sentence, G15, 'G15 names the run');
  });
  console.log('PASS: R4: a notice reads only the console\'s notice rows and a quote of Claude Code falls to N0, no other subject reaches them, G15 reads only the policy\'s own refusals, and N0, N23 and N24 say nothing of the language');
}

// R5: the accept note says nothing about where a drawing came from, and names the wardrobe only while it is shown.
{
  const WITH = 'この絵を受け入れると、いまの最初の姿と着せ替えは表示されなくなり、元には戻りません。';
  const FLAT = 'この絵を受け入れると、いまの最初の姿は表示されなくなり、元には戻りません。';
  const two = [WAITS.art.waiting[0], { proposal: '4'.repeat(64), sha256: '3'.repeat(64), stage: 'hatchling', data_uri: PIP_ART }];
  const shownAs = (art) => fixture('momo', 'Momo', '1'.repeat(64), 'momo', {
    waiting: { art: { data_uri: MOMO_ART, stage: 'hatchling', egg_reason: null, layers: null, waiting: two, ...art }, proposals: [] }
  });
  const notes = (p) => p.$('wait-list').querySelectorAll('p.accept-note').map((n) => n.textContent);
  const p = await opened(shownAs({ shown: 'starter', layers: STARTER }), { storage: {} });
  assert.deepEqual([p.$('figure').hidden, p.$('wardrobe').hidden], [false, false], 'fixture: the layered starter, with its wardrobe');
  assert.deepEqual(notes(p), [WITH, WITH], 'layered with wear: each waiting drawing names the wardrobe');
  await refreshTo(p, shownAs({ shown: 'starter', layers: null }));
  assert.deepEqual([p.$('figure').hidden, p.$('wardrobe').hidden, p.$('art').hidden], [true, true, false], 'fixture: the starter shown flat');
  assert.deepEqual(notes(p), [FLAT, FLAT], 'a flat starter: no wardrobe is named');
  for (const [what, layers] of [['wear of none', { ...STARTER, wear: {} }], ['no wear', { kind: STARTER.kind, stack: STARTER.stack }]]) {
    await refreshTo(p, shownAs({ shown: 'starter', layers }));
    assert.deepEqual([p.$('figure').hidden, p.$('wardrobe').hidden], [false, true], `fixture: layered, with ${what}`);
    assert.deepEqual(notes(p), [FLAT, FLAT], `layered with ${what}: no wardrobe is named`);
  }
  await refreshTo(p, shownAs({ shown: 'egg', egg_reason: 'egg_stage' }));
  assert.deepEqual(notes(p), [], 'no note while the egg is shown');
  await refreshTo(p, shownAs({ shown: 'drawing' }));
  assert.deepEqual(notes(p), [], 'nor while a drawing is shown');
  console.log('PASS: R5: the accept note names the wardrobe only while it is shown, the same note without it for a starter shown flat or without wear, and nothing of where a drawing came from');
}

// R6: G12 and K3 claim no more than their source. "This run is not live" (raised also while another run is live)
// matches no row, so as a tool error it gets Z9. K3 does not match "showing none" (none is a valid listing ID), which
// is then shown exactly as today, and still translates a real ID.
{
  const p = await opened(undefined, { server: 'kairos-chain' });
  const Z9 = 'Kairomone の道具が「うまくいかなかった」と答えました。何かが書かれたかどうかは、この文だけでは分かりません。「記録の状態」を見てください。';
  const runs = [['No run of this Kairomone is live', 'G12', 'いま動いている学習はありません。', null], ['This run is not live', 'Z9', Z9, 'record']];
  await p.emit(...runs.flatMap(([error], i) => toolErrorEvents(`r${i}`, error)));
  const cards = p.$('log').querySelectorAll('li.tool');
  runs.forEach(([error, id, says, jump], i) => {
    const want = outcome('tool_error', error);
    assert.equal(want.id, id, error);
    assertTranslated(cards[i], want, errorBody(error), error);
    const got = shownBlock(cards[i], error);
    assert.equal(got.sentence, says, `${error}: the sentence of ${id}`);
    assert.deepEqual(got.jumps.map((b) => b.getAttribute('data-jump')), jump ? [jump] : [], `${error}: the jump`);
  });
  assert.doesNotMatch(cards[1].textContent, /動いている学習はありません/, 'another run may be live: nothing says that none is');
  const none = 'nobody is not listed on this host; showing none';
  await refreshTo(p, fixture('none', 'None', '1'.repeat(64), 'none', { kairomones: [{ listing_id: 'none', name: 'None' }, { listing_id: 'momo', name: 'Momo' }], notice: none }));
  assert.equal(p.$('kairomone-id').textContent, 'none', 'fixture: the individual listed as none is shown');
  assert.equal(outcome('status_field', none), null, 'no row matches "showing none"');
  assert.equal(p.$('st-warn').textContent, none, '"showing none" is shown exactly as today');
  assert.match(p.$('send-to').textContent, /「\[Kairomone: none\]」/, 'and nothing there contradicts the ID line, which names none');
  for (const [shown, says] of [['momo', '「nobody」はこのホストにいないので、代わりに「momo」を表示しています。'],
                               ['nonesuch', '「nobody」はこのホストにいないので、代わりに「nonesuch」を表示しています。']]) {
    const notice = `nobody is not listed on this host; showing ${shown}`;
    await refreshTo(p, { ...fixture('momo', 'Momo', '1'.repeat(64)), notice });
    assert.equal(outcome('status_field', notice).id, 'K3', notice);
    assertSaid(p.$('st-warn'), outcome('status_field', notice), notice, notice);
    assert.ok(p.$('st-warn').textContent.includes(says), `${notice}: the sentence of K3`);
  }
  console.log('PASS: R6: G12 is said only for no run at all and "This run is not live" gets Z9, "showing none" is shown as today, and K3 still names a real ID');
}

// R7: the server lists the newest three waiting drawings and sends waiting_more when another that passes the check
// waits; the page then says the drawing count as a floor in the hero line and the 案 button, with one line in the wait
// card. With waiting_more absent or false nothing changes.
{
  const three = ['7', '8', '9'].map((n, i) => ({ proposal: n.repeat(64), sha256: String(i + 1).repeat(64), stage: 'hatchling', data_uri: PIP_ART }));
  const MORE = 'ほかにも待っている絵の案があります（ここには新しいものから 3 枚だけを出しています）。';
  const withMore = (more) => fixture('momo', 'Momo', '1'.repeat(64), 'momo', {
    waiting: { art: { shown: 'egg', data_uri: MOMO_ART, stage: 'hatchling', egg_reason: null, layers: null, waiting: three, ...(more === undefined ? {} : { waiting_more: more }) },
               proposals: [WAITS.proposals[0]] }
  });
  const seen = (p) => ({ note: p.$('wait-note').textContent.trim(), hidden: p.$('wait-note').hidden, button: answerText(p), card: p.$('wait-list').textContent,
                         more: p.$('wait-list').children.filter((li) => li.textContent === MORE).length });
  const p = await opened(withMore(undefined));
  const plain = seen(p);
  assert.deepEqual([plain.note, plain.hidden, plain.button, plain.more], ['返事を待っている案があります：絵 3・プロフィール 1', false, '案 4', 0], 'waiting_more absent: the count as listed');
  await refreshTo(p, withMore(false));
  assert.deepEqual(seen(p), plain, 'waiting_more false changes nothing');
  await refreshTo(p, withMore(true));
  const floor = seen(p);
  assert.equal(floor.note, '返事を待っている案があります：絵 3 以上・プロフィール 1', 'the hero line says the drawings as a floor');
  assert.equal(floor.button, '案 4 以上', 'and so does the 案 button');
  assert.equal(floor.more, 1, 'one line in the wait card says that more wait');
  assert.equal(p.$('wait-list').querySelectorAll('li.drawing').length, 3, 'the three drawings are still listed');
  await refreshTo(p, withMore(undefined));
  assert.deepEqual(seen(p), plain, 'and the floor goes when waiting_more does');
  console.log('PASS: R7: with waiting_more the hero line and the 案 button say the drawings as a floor and the wait card says more wait; without it nothing changes');
}

// R7: a session this tab gets through a fresh bootstrap starts with no look: every kairomone-wear: key in the tab's
// storage is removed before the first status is read. A reload that reuses the kept session keeps the looks, as does
// an address whose bootstrap the console refuses, where the page also falls back to the kept session.
{
  const look = JSON.stringify({ v: 1, head: 'flower', neck: 'bow', tint: 'sky' });
  const kept = { 'kairomone-wear:momo': look, 'kairomone-wear:pip': look, 'kairomone-wear:': look, 'kairomone-wearing': 'kept', 'other-key': 'kept' };
  const wearKeys = (p) => [...p.storage.kept.keys()].filter((k) => k.startsWith('kairomone-wear:')).sort();
  const fresh = page({ storage: kept });
  await sleep(20);
  const first = statusRequests(fresh)[0];
  assert.ok(first, 'fixture: the first status is asked for');
  assert.deepEqual(wearKeys(fresh), [], 'a fresh bootstrap removes every look before the first status is read');
  assert.deepEqual(['kairomone-wearing', 'other-key', 'kairomone-console-session'].map((k) => fresh.storage.kept.get(k)), ['kept', 'kept', SESSION], 'and nothing else');
  first.resolve(layered(STARTER));
  await sleep(20);
  assert.equal(fresh.$('wardrobe').hidden, false, 'fixture: the wardrobe is offered');
  assert.deepEqual(wearShown(fresh), [], 'the figure wears nothing');
  const reloaded = await booted(layered(STARTER), { reload: true, storage: kept });
  assert.deepEqual(wearKeys(reloaded), ['kairomone-wear:', 'kairomone-wear:momo', 'kairomone-wear:pip'], 'a reload keeps every look');
  assert.deepEqual(wearShown(reloaded), ['bow', 'flower'], 'and puts on the one of the individual shown');
  assert.ok(tinted(reloaded, 'sky'), 'in its colour');
  const spent = await booted(layered(STARTER), { bootstrap: 'spent', storage: { ...kept, 'kairomone-console-session': SESSION } });
  assert.deepEqual(wearKeys(spent), ['kairomone-wear:', 'kairomone-wear:momo', 'kairomone-wear:pip'], 'a refused bootstrap falls back to the kept session and keeps the looks');
  assert.deepEqual(wearShown(spent), ['bow', 'flower']);
  console.log('PASS: R7: a fresh bootstrap removes every look before the first status is read, and a reload that reuses the kept session keeps them');
}

// R8: a Kairomone tool's success:false body is read only when the name's server part is the one MCP server this
// console runs, as child_started names it. Before child_started names a server, or with a name that fails the
// server-name rule, no tool error is translated (shown exactly as today: the card is still marked for a look).
{
  const body = JSON.stringify({ success: false, error: 'Unknown growth command' });
  // A name that fails the rule as text never equals a tool's server part, which the gate's shape bounds alike; only a
  // value that is no text, written out, could: 42 against mcp__42__, a list against the console's own server.
  const NAMES = { own: 'mcp__kairos-chain__kairomone_growth', other: 'mcp__other__kairomone_growth', digits: 'mcp__42__kairomone_growth' };
  for (const [what, server, read] of [
    ['before child_started names a server', undefined, []],
    ['child_started naming no server', null, []],
    ['a server name with a space', 'kairos chain', []],
    ['an empty server name', '', []],
    ['a server name of 65 characters', 'k'.repeat(65), []],
    ['a server name with a trailing newline', 'kairos-chain\n', []],
    ['a server name that is a number', 42, []],
    ['a server name that is a list', ['kairos-chain'], []],
    ['the console\'s server kairos-chain', 'kairos-chain', ['own']],
    ['the console\'s server other', 'other', ['other']],
    ['the console\'s server 42, as text', '42', ['digits']]
  ]) {
    const p = await opened(undefined, server === undefined ? {} : { server });
    await p.emit(...Object.entries(NAMES).flatMap(([id, name]) => [
      { kind: 'tool_use', tool_use_id: id, name, input: {} },
      { kind: 'tool_result', tool_use_id: id, decision: 'allow', decision_source: 'user_temporary', decided_by_page: true, content: body }
    ]));
    const cards = p.$('log').querySelectorAll('li.tool');
    Object.keys(NAMES).forEach((id, i) => {
      assert.deepEqual(cards[i].querySelectorAll('span.badge').map((n) => n.textContent), ['要確認'], `${what}: ${NAMES[id]} is marked for a look`);
      if (read.includes(id)) assertTranslated(cards[i], outcome('tool_error', 'Unknown growth command'), body, `${what}: ${NAMES[id]}`);
      else assert.equal(plainBlocks(cards[i]).length, 0, `${what}: ${NAMES[id]} gets no plain block`);
    });
  }
  console.log('PASS: R8: a Kairomone tool\'s success:false body is read only for the server child_started names, and not before it names a valid one');
}

// R9: unknownWaiting() says in the hero line what the wait card says, that what waits could not be checked, instead
// of hiding the line.
{
  const p = await opened(fixture('momo', 'Momo', '1'.repeat(64), 'momo', { waiting: WAITS }));
  assert.equal(p.$('wait-note').hidden, false, 'fixture: something waits for momo');
  p.$('kairomone-select').value = 'pip';
  p.$('kairomone-select').fire('change');
  await sleep(20);
  statusRequests(p).slice(-1)[0].fail();
  await sleep(20);
  assert.equal(p.$('wait-list').textContent, '待っている案を確かめられませんでした', 'fixture: the wait card says it is unknown');
  assert.deepEqual([p.$('wait-note').hidden, p.$('wait-note').textContent.trim()], [false, '待っている案を確かめられませんでした'], 'and the hero line says so too');
  assert.equal(answerText(p), '案', 'with no number');
  const q = page();
  await sleep(20);
  statusRequests(q)[0].fail();
  await sleep(20);
  assert.deepEqual([q.$('wait-note').hidden, q.$('wait-note').textContent.trim()], [false, '待っている案を確かめられませんでした'], 'a first read that fails says so as well');
  console.log('PASS: R9: when what waits could not be read, the hero line says so as the wait card does, instead of hiding');
}

// ---------------------------------------------------------------------------
// R10 (the memo's last section): neighbouring cases closed in the same change, by removing a claim, not by adding
// rows. A sentence R10 changes is written here as §8 gives it with the claim R10 removes taken out; a line R10 quotes
// only in part is held to what the memo says of it.

// R10: L5 says only that the baseline cannot be read from the ledger and points to the original. The status lists
// "L0 baseline unavailable: …" among its details whenever the effective baseline cannot be read, while a live run goes
// on against its own stored baseline, so nothing there may say that learning has stopped. G13's source is raised also
// while another run is live, when a new run is refused (G10), so G13 says nothing about starting a new run. G13's
// sentence is R11's, which is in force over R10's (it no longer says the run has ended).
{
  const RUN = 'run_20261125T100000Z_0a1b2c3d';
  const L5 = 'ホストの土台の設定（L0）の基準を、記録帳から読めません。理由は原文を見てください。';
  const G13 = `学習 ${RUN} は、いま動いている学習ではありません。終わった学習は再開しません。`;
  const baseline = SAMPLES.find((s) => s.row === 'L5').text;
  assert.match(baseline, /^L0 baseline unavailable: ./, 'fixture: L5\'s message');
  const ended = `Run ${RUN} is not live; nothing revives an ended run`;
  const base = fixture('momo', 'Momo', '1'.repeat(64));
  const p = await opened({ ...base, status: { ...base.status, integrity: { ...base.status.integrity, details: [baseline] } } }, { server: 'kairos-chain' });
  assert.equal(base.status.autonomy.live, true, 'fixture: a run is live');
  const detail = p.$('st-details').children.find((n) => n.textContent.includes(baseline));
  assert.ok(detail, 'the status detail is listed');
  assert.equal(outcome('status_field', baseline).id, 'L5', 'the detail is L5\'s');
  assertSaid(detail, outcome('status_field', baseline), baseline, 'the status detail L5');
  assert.equal(outcome('status_field', baseline).japanese, L5, 'L5 as R10 gives it');
  assert.doesNotMatch(detail.textContent, /止ま/, 'nothing in the detail says learning has stopped while the run goes on');
  await p.emit(...toolErrorEvents('l5', baseline), ...toolErrorEvents('g13', ended));
  const [l5Card, g13Card] = p.$('log').querySelectorAll('li.tool');
  assert.deepEqual([outcome('tool_error', baseline).id, outcome('tool_error', ended).id], ['L5', 'G13']);
  assertTranslated(l5Card, outcome('tool_error', baseline), errorBody(baseline), 'the tool error L5');
  assert.equal(shownBlock(l5Card, 'L5').sentence, L5, 'the tool error says L5 as R10 gives it');
  assertTranslated(g13Card, outcome('tool_error', ended), errorBody(ended), 'the tool error G13');
  assert.equal(shownBlock(g13Card, 'G13').sentence, G13, 'G13 as R10 gives it, naming the run');
  assert.doesNotMatch(g13Card.textContent, /新しく|始めて/, 'nothing advises starting a new run');
  console.log('PASS: R10: L5 says only that the baseline cannot be read from the ledger, nothing of learning having stopped, and G13 says nothing of starting a new run');
}

// R10: G24 is anchored at its end, so it is said for the operator policy file's own two refusals (policy.rb:84, with no
// error in parentheses, and :90, with one) and not for their claim-time form, which adds ". Run <id> has ended."
// (autonomy.rb:205-208) and reaches G15, which says the run ended and names it. The status says the plain refusal as
// the policy's error (autonomy.rb:812), and G24 is said there too. G24's sentence is R12's, which is in force over
// §8's (a request may be taken; every claim is refused).
{
  const RUN = 'run_20261125T100000Z_0a1b2c3d';
  const G24 = 'このホストの運用上限の設定ファイルが読めないので、学習の依頼を受け付けても、取りかかる段階ですべて断られます。設定した人に直してもらってください。';
  const G15 = `決まりにより、学習 ${RUN} は終わりました。理由は原文を見てください。`;
  const refusals = ['The operator policy file is present but not readable as {max_claims, window: month|lifetime}; every claim is refused',
                    'The operator policy file is present but unreadable (unexpected token at \'{\'); every claim is refused'];
  const cases = [...refusals.map((t) => [t, 'G24', G24]), ...refusals.map((t) => [`${t}. Run ${RUN} has ended.`, 'G15', G15])];
  const p = await opened(undefined, { server: 'kairos-chain' });
  await p.emit(...cases.flatMap(([error], i) => toolErrorEvents(`p${i}`, error)));
  const cards = p.$('log').querySelectorAll('li.tool');
  assert.equal(cards.length, cases.length);
  cases.forEach(([error, id, says], i) => {
    const what = `tool error «${error.slice(40, 100)}»`;
    assert.equal(outcome('tool_error', error).id, id, `${what} is ${id}`);
    assertTranslated(cards[i], outcome('tool_error', error), errorBody(error), what);
    assert.equal(shownBlock(cards[i], what).sentence, says, `${what}: the sentence of ${id}`);
  });
  const base = fixture('momo', 'Momo', '1'.repeat(64));
  for (const refusal of refusals) {
    const what = `the status's policy error «${refusal.slice(40, 100)}»`;
    await refreshTo(p, { ...base, status: { ...base.status, autonomy: { ...base.status.autonomy, policy: { declared: true, readable: false, error: refusal } } } });
    assert.equal(p.$('st-policy').hidden, false, `${what}: the policy line is shown`);
    assert.equal(outcome('status_field', refusal).id, 'G24', `${what} is G24`);
    assertSaid(p.$('st-policy'), outcome('status_field', refusal), refusal, what);
    assert.ok(p.$('st-policy').textContent.includes(G24), `${what}: the sentence of G24`);
  }
  console.log('PASS: R10: G24 is said for the policy file\'s own two refusals, with or without an error in parentheses, in a tool error and in the status, and their claim-time form gets G15, which names the run');
}

// R10: a request whose fetch got no answer may still have reached the console, which acts before it replies. The four
// lines said then (the permission answer, the send, the interrupt and the mode switch) say that no answer came and that
// delivery is unknown, name the check before any repeat, and none says 「届きませんでした」. The permission answer
// leaves the request open for another press (a repeated answer is refused with 409, so it cannot answer twice), the
// send keeps the typed text in the box, and the mode switch leaves the badge to Claude Code's next report.
{
  const NO_ANSWER = /返事が(?:ありませんでした|来ませんでした)/; // 返事 is the memo's word for the console's answer (C4)
  const UNKNOWN = /届いたかどうか[^。]*分かりません/;
  const REPEAT = /もう一度(?!届)|頼み直|送り直|打ち直|押し直/g;
  const saysR10 = (node, what, tail = null) => {
    const text = node.textContent;
    assert.equal(node.hidden, false, `${what}: the line is in view`);
    assert.doesNotMatch(text, /届きませんでした/, `${what}: never 「届きませんでした」 (${text})`);
    assert.match(text, NO_ANSWER, `${what}: says that no answer came (${text})`);
    assert.match(text, UNKNOWN, `${what}: says that delivery is unknown (${text})`);
    if (tail) assert.ok(text.endsWith(tail), `${what}: ends with 「${tail}」 (${text})`);
    else for (const m of text.matchAll(REPEAT)) assert.ok(text.slice(0, m.index).includes('確かめ'), `${what}: a repeat only after a check (${text})`);
    return text;
  };
  const p = await opened(undefined, { confirm: true });

  // The permission answer.
  await p.emit({ kind: 'permission_request', request_id: 'r1', tool_name: 'Bash', tool_use_id: 't1', input: { command: 'date' }, exact: true });
  const [card] = p.$('pending-list').children;
  const [said, allow, deny] = card.children[card.children.length - 1].children;
  assert.equal(said.className, 'request-msg', 'fixture: the row of the answer');
  await sleep(450); // a card takes no click for its first 400 ms
  allow.fire('click');
  await sleep(20);
  const answers = () => p.requests.filter((r) => r.url === '/permission/r1');
  assert.equal(answers().length, 1, 'fixture: the answer is posted');
  answers()[0].reject();
  await sleep(20);
  saysR10(said, 'the permission answer', '届いていれば、この依頼はまもなく閉じます。閉じなければ、もう一度押せます。');
  assert.deepEqual([p.$('pending').hidden, p.$('pending-list').children.includes(card), allow.disabled, deny.disabled], [false, true, false, false],
                   'the request stays open, and both buttons can be pressed');
  allow.fire('click');
  await sleep(20);
  assert.deepEqual(answers().map((r) => r.body), [{ decision: 'allow' }, { decision: 'allow' }], 'another press sends the answer again');
  await p.emit({ kind: 'permission_answered', request_id: 'r1', decision: 'allow', by: 'owner' });
  assert.deepEqual([p.$('pending').hidden, p.$('pending-list').children.length], [true, 0], 'the request closes once the console says it was answered');

  // The send.
  p.$('message').value = 'こんにちは';
  p.$('send').fire('click');
  await sleep(10);
  assert.equal(messages(p).length, 1, 'fixture: the message is posted');
  messages(p)[0].reject();
  await sleep(10);
  const sent = saysR10(p.$('send-msg'), 'the send', '送り直す前に、上の会話の欄にいまの会話が出ているか確かめてください。');
  assert.equal(p.$('message').value, 'こんにちは', 'the typed text stays in the box');

  // The interrupt. Its line is said where the send's was, so it must be a line of its own, about the interrupt (中断).
  p.$('interrupt').fire('click');
  await sleep(10);
  const interrupts = p.requests.filter((r) => r.url === '/interrupt');
  assert.equal(interrupts.length, 1, 'fixture: the interrupt is posted');
  interrupts[0].reject();
  await sleep(10);
  const interrupted = saysR10(p.$('send-msg'), 'the interrupt');
  assert.notEqual(interrupted, sent, 'the interrupt says a line of its own, not the send\'s');
  assert.match(interrupted, /中断/, 'about the interrupt');

  // The mode switch.
  const badge = () => [p.$('mode-badge').textContent, p.$('mode-badge').className];
  const before = badge();
  p.$('auto-switch').checked = true;
  p.$('auto-switch').fire('change');
  await sleep(10);
  const modes = p.requests.filter((r) => r.url === '/mode');
  assert.deepEqual(modes.map((r) => r.body), [{ mode: 'auto' }], 'fixture: the switch to auto is posted');
  modes[0].reject();
  await sleep(10);
  saysR10(p.$('mode-note'), 'the mode switch', 'モードの表示が変わるか確かめてください。');
  assert.deepEqual(badge(), before, 'the badge is left as it was');
  await p.emit({ kind: 'mode', word: 'auto', asking: false, source: 'echo' });
  assert.notDeepEqual(badge(), before, 'Claude Code\'s next report moves it');
  assert.match(p.$('mode-badge').textContent, /auto/, 'to the mode reported');
  console.log('PASS: R10: after a fetch that got no answer, the permission answer, the send, the interrupt and the mode switch say that no answer came and delivery is unknown, never 「届きませんでした」; the request stays open for another press, the typed text stays, and the badge waits for the next report');
}

// R10: the send's own status line follows R3's rule too: 「送れませんでした（N）。」 only at a status the console answers
// before it acts (400, 404, 405, 409, 413), and at any other 「会話が届いたかどうか分かりません（N）。送り直す前に、上の会話の欄
// にいまの会話が出ているか確かめてください。」 (403, the session lost, and 202, the message taken, are not refusals).
{
  const p = await opened();
  const sendAt = async (status) => {
    p.$('message').value = 'こんにちは';
    p.$('send').fire('click');
    await sleep(10);
    messages(p).slice(-1)[0].resolve({}, status);
    await sleep(10);
    assert.equal(p.$('message').value, 'こんにちは', `${status}: the typed text stays in the box`);
    return p.$('send-msg').textContent;
  };
  for (const status of [400, 404, 405]) assert.equal(await sendAt(status), `送れませんでした（${status}）。`, `${status} is answered before the console acts`);
  for (const status of [409, 413]) assert.doesNotMatch(await sendAt(status), /届いたかどうか/, `${status} is answered before the console acts: delivery is not unknown`);
  for (const status of [410, 429, 500, 502, 503, 504]) {
    assert.equal(await sendAt(status), `会話が届いたかどうか分かりません（${status}）。送り直す前に、上の会話の欄にいまの会話が出ているか確かめてください。`,
                 `${status} leaves delivery unknown`);
  }
  console.log('PASS: R10: the send\'s own status line says it could not send only where the console refused before acting, and that delivery is unknown at any other status');
}

// ---------------------------------------------------------------------------
// Implementation review round 2 (the memo's last section, "Implementation review round 2 (2026-11-26): R11, the rules
// added"; where R11 and an earlier rule disagree, R11 is in force): what the page says when it cannot know. Each sentence
// is written here from the memo. Where the memo quotes a sentence only in part ("…"), the part it leaves out is the earlier
// rule's when one quotes it (N12's opening from R3, P10's ending from §8); a part no rule quotes is held only to what R11
// says of it.

const ENDED = 'コンソールは停止しました';
const STOP_UNANSWERED = '停止の頼みに返事がありませんでした。コンソールが止まったかどうかは分かりません。上の接続の表示を確かめてください。';
// Whether an element in view says these words: the innermost element holding them, neither it nor an ancestor hidden.
function saysInView(p, words) {
  let top = p.$('conn');
  while (top.parentNode) top = top.parentNode;
  const visible = (n) => { for (let m = n; m; m = m.parentNode) if (m.hidden) return false; return true; };
  return top.all().filter((n) => n.textContent.includes(words) && !n.children.some((c) => c.textContent.includes(words))).some(visible);
}
// The page has not ended: neither the connection line nor the gate says that the console stopped.
function notEnded(p, what) {
  assert.ok(!p.$('conn').textContent.includes(ENDED), `${what}: the connection line does not say the console stopped (${p.$('conn').textContent})`);
  assert.ok(!p.$('gate').textContent.includes(ENDED), `${what}: nor does the gate (${p.$('gate').textContent})`);
}
// The page has ended: it says 「コンソールは停止しました」 on the connection line and in the gate, which is in view.
function hasEnded(p, what) {
  assert.equal(p.$('conn').textContent, ENDED, `${what}: the connection line says the console stopped`);
  assert.ok(p.$('gate').textContent.includes(ENDED) && !p.$('gate').hidden, `${what}: and so does the gate, in view (${p.$('gate').textContent})`);
}
const lostConnection = (p, what) => assert.match(p.$('conn').textContent, /再接続しています/, `${what}: a lost connection, said as 「再接続しています」`);
const stopPosts = (p) => p.requests.filter((r) => r.url === '/stop');

// R11: a stop with no answer is not a stop. A rejected /stop fetch does not end the page: it says the R11 sentence and
// leaves Stop available; the page goes on as before, and a poll that fails after it is a lost connection.
{
  const p = await opened(undefined, { confirm: true });
  p.$('stop').fire('click');
  await sleep(10);
  assert.equal(stopPosts(p).length, 1, 'fixture: the stop is posted');
  stopPosts(p)[0].reject();
  await sleep(20);
  notEnded(p, 'a stop that got no answer');
  assert.ok(saysInView(p, STOP_UNANSWERED), 'the page says, in view, that the stop got no answer and that whether the console stopped is unknown');
  assert.equal(p.$('stop').disabled, false, 'Stop stays available');
  assert.equal(p.$('message').disabled, false, 'the page stays live: the box is open');
  await p.emit({ kind: 'notice', text: 'Claude Code: still running' });
  assert.ok(p.$('log').querySelectorAll('li.notice').some((li) => li.textContent.includes('Claude Code: still running')), 'and it still takes events');
  await p.failPoll();
  notEnded(p, 'a poll that fails after a stop that got no answer');
  lostConnection(p, 'a poll that fails after a stop that got no answer');
  assert.equal(p.$('stop').disabled, false, 'Stop is still available');
  await sleep(1100); // the page polls again a second after a failed poll
  p.$('stop').fire('click');
  await sleep(10);
  assert.equal(stopPosts(p).length, 2, 'a second press posts the stop again');
  console.log('PASS: R11: a stop whose fetch got no answer does not end the page: it says so, Stop stays available, the page still takes events, and a poll that fails after it is a lost connection');
}

// R11: the page ends only when the console said it stops (accepting with reason stopped) or answered the stop with 202,
// and an event poll then fails; before that poll fails it has not ended. A poll that fails while the stop is still in
// flight is a lost connection; so is one that fails after the console refused the stop, since it said neither.
{
  // 202, then a failing poll.
  const a = await opened(undefined, { confirm: true });
  a.$('stop').fire('click');
  await sleep(10);
  stopPosts(a)[0].resolve({ accepted: true }, 202);
  await sleep(10);
  notEnded(a, 'a stop answered with 202, before any poll fails');
  await a.failPoll();
  hasEnded(a, 'a stop answered with 202, then a failing poll');

  // accepting with reason stopped, then a failing poll; no stop was pressed on this page.
  const b = await opened();
  await b.emit({ kind: 'accepting', value: false, reason: 'stopped' });
  notEnded(b, 'the console said it stops, before any poll fails');
  await b.failPoll();
  hasEnded(b, 'the console said it stops, then a failing poll');

  // A poll that fails while the stop is in flight; the stop is answered with 202 afterwards.
  const c = await opened(undefined, { confirm: true });
  c.$('stop').fire('click');
  await sleep(10);
  const inFlight = stopPosts(c)[0];
  await c.failPoll();
  notEnded(c, 'a poll that fails while the stop is in flight');
  lostConnection(c, 'a poll that fails while the stop is in flight');
  inFlight.resolve({ accepted: true }, 202);
  await sleep(1100); // the page polls again a second after a failed poll
  await c.failPoll();
  hasEnded(c, 'the stop answered with 202 after that, then a failing poll');

  // A stop the console refused, then a failing poll.
  const d = await opened(undefined, { confirm: true });
  d.$('stop').fire('click');
  await sleep(10);
  stopPosts(d)[0].resolve({ error: 'refused' }, 409);
  await sleep(10);
  await d.failPoll();
  notEnded(d, 'a refused stop, then a failing poll');
  lostConnection(d, 'a refused stop, then a failing poll');
  console.log('PASS: R11: the page ends only after the console answered the stop with 202 or said it stops, and a poll then fails; a poll that fails while the stop is in flight, or after a refused stop, is a lost connection');
}

// R11: N12 offers a recovery the owner can take. The switch is disabled until a mode is known, which is when the first
// mode answer fails, so N12 then names the restart; with a mode known the switch can be pressed to choose again.
{
  const N12 = SAMPLES.find((s) => s.row === 'N12').text;
  const SAYS = '確認あり／確認なしの切り替えを Claude Code が受け付けたかどうか、確かめられませんでした。いまのモードは確かめられていません。' +
               'スイッチが押せるときは、もう一度選んでください。押せないときは、コンソールを止めて起動し直してください。それまで会話は送れません。';
  // The first mode answer fails: the child starts, the console says N12, and no mode event comes.
  const p = await booted();
  await p.emit({ kind: 'child_started', session_id: 'session-fixture', resumed: false }, { kind: 'accepting', value: false, reason: 'mode_unconfirmed' },
               { kind: 'notice', text: N12 });
  assert.equal(p.$('mode-badge').textContent, 'モード: 不明', 'fixture: no mode is known');
  const notice = p.$('log').querySelectorAll('li.notice').slice(-1)[0];
  assertTranslated(notice, outcome('notice', N12), N12, 'N12 after the first mode answer failed');
  const said = shownBlock(notice, 'N12').sentence;
  assert.equal(said, SAYS, 'N12 as R11 gives it');
  assert.equal(p.$('auto-switch').disabled, true, 'no mode is known, so the switch cannot be pressed');
  assert.ok(said.includes('押せないときは、コンソールを止めて起動し直してください。'), 'and N12 names the restart');
  assert.equal(p.$('message').disabled, true, 'nothing can be sent until then');
  // A later mode answer that fails while a mode is known: the switch can be pressed.
  const q = await opened(undefined, { confirm: true });
  q.$('auto-switch').checked = true;
  q.$('auto-switch').fire('change');
  await sleep(10);
  q.requests.filter((r) => r.url === '/mode')[0].resolve({ accepted: true }, 202);
  await sleep(10);
  await q.emit({ kind: 'accepting', value: false, reason: 'mode_unconfirmed' }, { kind: 'notice', text: N12 });
  assert.equal(shownBlock(q.$('log').querySelectorAll('li.notice').slice(-1)[0], 'N12 with a mode known').sentence, SAYS, 'the same sentence');
  assert.equal(q.$('auto-switch').disabled, false, 'a mode is known, so the switch can be pressed to choose again');
  console.log('PASS: R11: N12 says to choose again where the switch can be pressed and to restart where it cannot, and after a failed first mode answer no mode is known and the switch is disabled');
}

// R11: a failed read that shows nobody is unknown, not nothing. When the status names no individual and carries an error,
// the wait card and the hero line say 「待っている案を確かめられませんでした」; 「待っている案はありません」 needs either a waiting
// list or a host read without an error.
{
  const UNKNOWN = '待っている案を確かめられませんでした';
  const NONE = '待っている案はありません';
  const base = fixture('momo', 'Momo', '1'.repeat(64));
  for (const [what, payload] of [
    ['individuals listed', { data_dir: '/fixture', kairomones: base.kairomones, shown: null, status: null, error: 'momo: unreadable' }],
    ['none listed', { data_dir: '/fixture', kairomones: [], shown: null, status: null, error: 'the listing could not be read' }]
  ]) {
    const p = await booted(payload);
    assert.equal(p.$('wait-list').textContent, UNKNOWN, `an error, nobody shown, ${what}: the wait card says what waits is unknown`);
    assert.deepEqual([p.$('wait-note').hidden, p.$('wait-note').textContent.trim()], [false, UNKNOWN], `${what}: and so does the hero line`);
    assert.equal(answerText(p), '案', `${what}: with no number`);
  }
  const empty = await booted({ data_dir: '/fixture', kairomones: [], shown: null, status: { schema_version: 1, initialized: false }, kinds: base.kinds });
  assert.equal(empty.$('wait-list').textContent, NONE, 'no individual and no error: nothing waits');
  assert.equal(empty.$('wait-note').hidden, true, 'and the hero line says nothing');
  const listed = await booted({ ...base, waiting: { art: { ...base.waiting.art, waiting: [] }, proposals: [] }, error: 'a part of the read failed' });
  assert.equal(listed.$('wait-list').textContent, NONE, 'a waiting list that came, empty, beside an error: nothing waits');
  console.log('PASS: R11: a failed read that shows nobody says in the wait card and the hero line that what waits is unknown, and 「待っている案はありません」 needs a waiting list or a host read without an error');
}

// R11: G13 says what its source says (step! raises it for any ID that is not the live run's, one never issued
// included); G17 names no cause and gives no advice (admissible? is false when the cycles are used or the end time has
// passed, and the run may still be live); P10 and P11 no longer say the write happened. Rendered through matching.
{
  const RUN = 'run_20261125T100000Z_0a1b2c3d';
  const NEVER = 'run_19990101T000000Z_ffffffff';
  const G13 = (run) => `学習 ${run} は、いま動いている学習ではありません。終わった学習は再開しません。`;
  const SAYS = {
    G17: 'この学習では、これ以上の回を始められません。',
    P10: 'あなたの判断の記録を、記録帳で確かめられませんでした。記録が残ったかどうかは分かりません。もう一度する前に、さっきの判断が記録に残ったか確かめるよう Claude に頼んでください。',
    P11: '観察の書き込みを、読み直して確かめられませんでした。「保存された観察」を見てください。'
  };
  const sample = (row) => SAMPLES.find((s) => s.subject === 'tool_error' && s.row === row).text;
  const cases = [
    ['G13, a run that ended', `Run ${RUN} is not live; nothing revives an ended run`, 'G13', G13(RUN)],
    ['G13, an ID never issued', `Run ${NEVER} is not live; nothing revives an ended run`, 'G13', G13(NEVER)],
    ['G17', sample('G17'), 'G17', SAYS.G17],
    ['P10', sample('P10'), 'P10', SAYS.P10],
    ['P11', sample('P11'), 'P11', SAYS.P11]
  ];
  const p = await opened(undefined, { server: 'kairos-chain' });
  await p.emit(...cases.flatMap(([, error], i) => toolErrorEvents(`s${i}`, error)));
  const cards = p.$('log').querySelectorAll('li.tool');
  assert.equal(cards.length, cases.length);
  cases.forEach(([what, error, id, says], i) => {
    assert.equal(outcome('tool_error', error).id, id, `the model: ${what} is ${id}`);
    assertTranslated(cards[i], outcome('tool_error', error), errorBody(error), what);
    assert.equal(shownBlock(cards[i], what).sentence, says, `${what}: the sentence R11 gives`);
  });
  const sentence = (i) => shownBlock(cards[i], cases[i][0]).sentence;
  for (const i of [0, 1]) assert.doesNotMatch(sentence(i), /は終わっています/, `${cases[i][0]}: it does not say the run has ended`);
  assert.doesNotMatch(sentence(2), /使い切|時刻|ください/, 'G17 names no cause and gives no advice');
  for (const i of [3, 4]) assert.doesNotMatch(sentence(i), /書きましたが/, `${cases[i][0]}: it does not say the write happened`);
  console.log('PASS: R11: G13 says only that the run is not the live one, for an ended run and an ID never issued alike, G17 names no cause and gives no advice, and P10 and P11 do not say the write happened');
}

// R11: the L0 badge says what follows from the change, not that it has happened, and its hint says it of a new run and a
// live one (a live run ends at its next checked step). The policy line names both causes, for the settings file and for
// the claim counter, which Policy#status reports alike as declared and not readable (policy.rb:55-64).
{
  const base = fixture('momo', 'Momo', '1'.repeat(64));
  const l0 = (state) => ({ ...base, status: { ...base.status, integrity: { ...base.status.integrity, host_l0: { state } } } });
  const p = await opened(l0('changed'));
  const hint = p.$('st-l0-hint');
  assert.equal(p.$('st-l0').textContent, '変化あり（学習は先へ進めません）', 'the badge as R11 gives it');
  assert.equal(hint.hidden, false, 'the hint is in view while L0 has changed');
  assert.ok(hint.textContent.startsWith('新しい学習は始められず、動いている学習も次の段階で止まります。'), `the hint as R11 gives it (${hint.textContent})`);
  assert.doesNotMatch(p.$('st-l0').textContent + hint.textContent, /止まっています/, 'neither says that learning has stopped');
  assert.match(hint.textContent, /端末で/, 'the hint still says where the owner acts (§6: actionable when changed)');
  await refreshTo(p, l0('unchanged'));
  assert.deepEqual([p.$('st-l0').textContent, hint.hidden], ['変化なし', true], 'unchanged: no hint');

  // The opening is R11's; what follows it is R12's, which is in force over R11's 「学習の依頼はすべて断られます」.
  const LEAD = 'このホストの運用上限の設定か、使った回数の記録を読めないため、学習の依頼を受け付けても、取りかかる段階ですべて断られます';
  const withPolicy = (policy) => ({ ...base, status: { ...base.status, autonomy: { ...base.status.autonomy, policy } } });
  const settings = SAMPLES.filter((s) => s.row === 'G24').map((s) => s.text);
  assert.equal(settings.length, 2, 'fixture: the policy file\'s two refusals');
  const counter = ['The host claim counter is unreadable; claims are refused until the operator repairs it',
                   'The host claim counter is unreadable (unexpected token at \'x\'); claims are refused until the operator repairs it'];
  for (const [what, error] of [...settings.map((e) => ['a settings refusal', e]), ...counter.map((e) => ['a counter refusal', e])]) {
    await refreshTo(p, withPolicy({ declared: true, readable: false, error }));
    const line = p.$('st-policy');
    assert.equal(line.hidden, false, `${what}: the policy line is in view`);
    assert.ok(line.textContent.startsWith(LEAD), `${what}: the line names both causes (${line.textContent})`);
    assert.equal(occurrences(line.textContent, error), 1, `${what}: the original is in view, once`);
    if (counter.includes(error)) assert.doesNotMatch(line.textContent, /設定ファイルが読めない/, `${what}: nothing says the settings file is unreadable`);
  }
  // Policy#status's other refusal shape: no policy declared and the counter unreadable, when no claim is refused
  // (policy.rb:28-37), so no line says that every request is.
  await refreshTo(p, withPolicy({ declared: false, readable: false, error: counter[0] }));
  assert.equal(p.$('st-policy').hidden, true, 'no policy declared: no policy line');
  console.log('PASS: R11: the L0 badge and its hint say what follows from the change, not that learning has stopped, and the policy line names both causes for a settings refusal and a counter refusal alike');
}

// R11: the interrupt with no answer names what to look at; the wardrobe caption says 「絵の案を受け入れると」, since a
// received drawing ends the starter the same way.
{
  const p = await opened(layered(STARTER), { storage: {} });
  p.$('interrupt').fire('click');
  await sleep(10);
  const posted = p.requests.filter((r) => r.url === '/interrupt');
  assert.equal(posted.length, 1, 'fixture: the interrupt is posted');
  posted[0].reject();
  await sleep(10);
  const line = p.$('send-msg').textContent;
  assert.equal(p.$('send-msg').hidden, false, 'the line is in view');
  assert.ok(line.endsWith('中断が届いたかどうかは分かりません。応答が止まったかどうか、上の会話の欄で確かめてください。'), `the interrupt line as R11 gives it (${line})`);
  assert.match(line, /返事が(?:ありませんでした|来ませんでした)/, 'it still says that no answer came (R10)');
  assert.equal(p.$('wardrobe').hidden, false, 'fixture: the wardrobe is offered');
  const caption = p.$('wardrobe').querySelectorAll('p.caption').map((n) => n.textContent).find((t) => t.startsWith('着せ替えはこの画面の中だけの飾りです'));
  assert.ok(caption, 'fixture: the wardrobe caption');
  assert.ok(caption.includes('絵の案を受け入れると'), `the caption says 「絵の案を受け入れると」 (${caption})`);
  assert.ok(!caption.includes('自分の絵を受け入れると'), 'not 「自分の絵を受け入れると」, which leaves a received drawing out');
  console.log('PASS: R11: the interrupt with no answer says to look at the conversation, and the wardrobe caption says 「絵の案を受け入れると」');
}

// ---------------------------------------------------------------------------
// Implementation review round 3 (the memo's last section, "Implementation review round 3 (2026-11-26): R12, the rules
// added"; where R12 and an earlier rule disagree, R12 is in force): the stop, the mode word, and what the page has not
// read. Each case is written from the memo's R12 bullets. Where R12 quotes only the part of a sentence it changes, the
// rest is the earlier rule's: P3 opens with R2's sentences and §8's check, P6 with §8's sentences up to its check, G24
// is §8's with R12's words in place of 「学習の依頼はすべて断られます」, and the policy line keeps R11's opening.

const STOPPED = { kind: 'accepting', value: false, reason: 'stopped' };
const EXITED = { kind: 'child_exited', status: 0 };
// R13 (review round 4): what the session says on an exit, after child_exited: one word per fact, so child_exited.
const EXIT_SAID = { kind: 'accepting', value: false, reason: 'child_exited' };

// R12: only the console's own stop ends the page. A stopped that arrives while the child still runs (no child_exited
// seen yet) is the console stopping; only that, or the page's own stop answered with 202, lets a failed poll end the
// page. On an exit the session emits child_exited first and then stopped: after a child exit a failed poll is a lost
// connection, and Stop stays available.
// Adjusted by the R13 test author (2026-11-26) where R13 changes what this case pinned: on an exit the session now
// emits child_exited and then accepting with child_exited, never stopped (a stopped after child_exited is a stop after
// the exit, which ends the page; R13's own cases below). The exit's events below are therefore R13's; what the case
// holds of them is R12's: a failed poll is a lost connection, Stop stays available, and the page's own stop still ends it.
{
  // The console stops while the child runs: stopped with no child_exited seen, then a failing poll.
  const a = await opened();
  await a.emit(STOPPED);
  notEnded(a, 'stopped with no child_exited seen, before any poll fails');
  await a.failPoll();
  hasEnded(a, 'stopped with no child_exited seen, then a failing poll');

  // The console's usual stop: stopped while the child runs, then the child it ended exits, then a failing poll.
  const b = await opened();
  await b.emit(STOPPED);
  await b.emit(EXITED);
  await b.failPoll();
  hasEnded(b, 'stopped while the child ran, then child_exited, then a failing poll');

  // The child exits: child_exited, then accepting with child_exited (R13), as the session emits them, in one answer or
  // two; then a failing poll.
  for (const [what, batches] of [['in one answer', [[EXITED, EXIT_SAID]]], ['in two answers', [[EXITED], [EXIT_SAID]]]]) {
    const c = await opened(undefined, { confirm: true });
    for (const batch of batches) await c.emit(...batch);
    await c.failPoll();
    notEnded(c, `child_exited, then accepting child_exited ${what}, then a failing poll`);
    lostConnection(c, `child_exited, then accepting child_exited ${what}, then a failing poll`);
    assert.equal(c.$('stop').disabled, false, `child_exited, then accepting child_exited ${what}: Stop stays available`);
    await sleep(1100); // the page polls again a second after a failed poll
    await c.emit({ kind: 'notice', text: 'Claude Code: still listening after the exit' });
    assert.ok(c.$('log').querySelectorAll('li.notice').some((li) => li.textContent.includes('still listening after the exit')),
              `child_exited, then accepting child_exited ${what}: the page goes on polling and takes the next events`);
    // After the exit, the page's own stop answered with 202 still ends the page, once a poll fails.
    c.$('stop').fire('click');
    await sleep(10);
    assert.equal(stopPosts(c).length, 1, `${what}: Stop posts its request after the child exit`);
    stopPosts(c)[0].resolve({ accepted: true }, 202);
    await sleep(10);
    notEnded(c, `${what}: the page's own stop answered with 202 after the child exit, before any poll fails`);
    await c.failPoll();
    hasEnded(c, `${what}: the page's own stop answered with 202 after the child exit, then a failing poll`);
  }

  // The page's own stop answered with 202 while the child runs, then a failing poll.
  const d = await opened(undefined, { confirm: true });
  d.$('stop').fire('click');
  await sleep(10);
  stopPosts(d)[0].resolve({ accepted: true }, 202);
  await sleep(10);
  notEnded(d, 'the page\'s own stop answered with 202, before any poll fails');
  await d.failPoll();
  hasEnded(d, 'the page\'s own stop answered with 202, then a failing poll');
  console.log('PASS: R12 (its exit events as R13 has them): only the console\'s own stop ends the page: stopped while the child runs, or the page\'s own stop answered 202, then a failing poll; after an exit a failing poll is a lost connection, Stop stays available, and the page\'s own stop answered 202 still ends it');
}

// R12: an answer to /stop that arrives after the page ended changes nothing it shows: neither 「停止を送りました」 nor
// the no-answer sentence appears beside 「コンソールは停止しました」, and the same holds for any other answer.
{
  const view = (p) => ({ conn: [p.$('conn').textContent, p.$('conn').className], gate: [p.$('gate').textContent, p.$('gate').hidden],
                         said: [p.$('send-msg').textContent, p.$('send-msg').hidden], stop: p.$('stop').disabled, reason: p.$('reason').textContent });
  const LATE = [['a late 202', (r) => r.resolve({ accepted: true }, 202)], ['a late rejection', (r) => r.reject()],
                ['a late 409', (r) => r.resolve({ error: 'refused' }, 409)], ['a late 500', (r) => r.resolve({ error: 'internal' }, 500)]];
  for (const [what, answerIt] of LATE) {
    const p = await opened(undefined, { confirm: true });
    p.$('stop').fire('click');
    await sleep(10);
    const inFlight = stopPosts(p)[0];
    assert.ok(inFlight, `${what}: fixture: the page's stop is in flight`);
    // The console stops while the page's stop is in flight: it says so, and a poll then fails.
    await p.emit(STOPPED);
    await p.failPoll();
    hasEnded(p, `${what}: the console stopped while the page's stop was in flight`);
    const ended = view(p);
    answerIt(inFlight);
    await sleep(20);
    assert.deepEqual(view(p), ended, `${what} after the page ended changes nothing it shows`);
    for (const words of ['停止を送りました', STOP_UNANSWERED, '停止できませんでした', '停止の頼みがどうなったか分かりません']) {
      assert.ok(!saysInView(p, words), `${what}: nothing in view says 「${words}」 beside 「${ENDED}」`);
    }
  }
  console.log('PASS: R12: an answer to /stop that arrives after the page ended, a 202, a rejection or a refusal, changes nothing it shows and adds neither 「停止を送りました」 nor the no-answer sentence');
}

// ---------------------------------------------------------------------------
// Control state (design log/kairomone_garden_20261123/console_control_state_design_20261126.md, v0.8, frozen
// 2026-11-28), shared by the cases below that were adjusted for it (each says so, with what it asserted before) and by
// its own block at the end of this file. The memo's §8 names the cases adjusted: all were written in implementation
// review rounds 3 and 4 (R12, R13) for rules the memo replaces. Nothing here reads the page's own variables: what is
// asserted is what an owner can observe.

// A case run through `collected` reports its failure and lets the file go on, so that one run names every case that
// fails; the file then ends with a non-zero status (see its last lines). Every other case of this file still stops the
// run at its first failure, as before.
const ctlFailures = [];
const ctlPages = [];
async function collected(name, body) {
  const began = Date.now();
  try {
    await body();
    console.log(`PASS: ${name}`);
  } catch (e) {
    ctlFailures.push(name);
    console.log(`FAIL: ${name}\n      ${String((e && e.message) || e).split('\n')[0]}`);
  } finally {
    for (const p of ctlPages.splice(0)) p.dropTimers();
    // KAIROMONE_CASE_TIMES=1: how long each of these cases took, on stderr.
    if (process.env.KAIROMONE_CASE_TIMES === '1') console.error(`${String(Date.now() - began).padStart(6)} ms  ${name.slice(0, 110)}`);
  }
}

// The control events as the memo's §4 gives them, and the changes of the session that carry them, in the order
// session.rb emits what it emits today (a change is what one call or one line of Claude Code makes the session say; a
// poll can end inside one). mode_request and mode_request_closed are the memo's; mode_unconfirmed is gone.
const CE = (() => {
  const N12 = SAMPLES.find((s) => s.row === 'N12').text;
  const started = () => ({ kind: 'child_started', session_id: 'session-fixture', resumed: false });
  const accepting = (reason = null) => ({ kind: 'accepting', value: reason === null, reason });
  const mode = (word, source = 'echo') => ({ kind: 'mode', word, asking: word === 'default', source });
  const request = (name, target, by) => ({ kind: 'mode_request', request: name, target, by });
  const closed = (name, target, by, outcome, word) => ({ kind: 'mode_request_closed', request: name, target, by, outcome, ...(outcome === 'other_word' ? { word } : {}) });
  const notice = (text) => ({ kind: 'notice', text });
  return {
    N12, started, accepting, mode, request, closed, notice,
    // start!: the child started, messages wait, and the console opens its first request, for the asking mode.
    start: (name) => [started(), accepting('mode_unconfirmed'), request(name, 'default', 'console')],
    // The owner's press, taken: the request is opened, and messages wait (said only when they did not wait before).
    asked: (name, target, wasAccepting = true) => [request(name, target, 'owner'), ...(wasAccepting ? [accepting('mode_unconfirmed')] : [])],
    // Claude Code's answer (or, for a switch back to asking, the status report after it) confirms the request.
    confirmed: (name, target, by, source = 'echo') => [mode(target, source), closed(name, target, by, 'confirmed'), accepting(null)],
    // Claude Code's answer is not a success or carries no mode word: the request closes unconfirmed, then N12
    // (Session#on_mode_answer closes the request before it says the notice).
    unconfirmed: (name, target, by) => [closed(name, target, by, 'unconfirmed'), notice(N12)],
    // Claude Code answers with another word.
    otherWord: (name, target, by, word) => [mode(word, 'echo'), closed(name, target, by, 'other_word', word),
                                            notice(`Claude Code reported mode ${word} after the console asked for ${target}; messages wait until a mode is confirmed.`)],
    // The child exits: its event, the close of the request that was open (after it, in the same change), and the word
    // (said: false after the console's stop, whose word stays in force, so no accepting event follows).
    exit: (open = null, said = true) => [{ kind: 'child_exited', status: 0 }, ...(open ? [closed(open[0], open[1], open[2], 'child_exited')] : []),
                                         ...(said ? [accepting('child_exited')] : [])],
    stop: () => [accepting('stopped')]
  };
})();
// The sentences §5 names, verbatim. Where the memo names a sentence without quoting it, the text is console.html's as it
// stands at b23fe78 and the line says so.
const CTL = {
  ASKING: '「確認あり」になったと Claude Code が報告するまで、会話は送れません。',
  AUTO: '確認なし（auto）への切り替えを Claude Code が確かめるまで、会話は送れません。', // "R13's auto sentence": console.html, reasonText
  // Design 2026-11-30 §5: the console's own request for auto has no time limit, so its sentence names the way out.
  AUTO_CONSOLE: '確認なし（auto）への切り替えを Claude Code が確かめるまで、会話は送れません。長く続くときは、コンソールを止めて、--ask を付けて起動し直してください。',
  NEXT: 'コンソールからの次の知らせを待っています。',
  REST_BARE: 'モードが確かめられるまで、会話は送れません。',
  RECHOOSE: 'モードが確かめられるまで、会話は送れません（スイッチで選び直せます）。',
  // Design 2026-11-30 §5: a restart continues in the asking mode only with --ask.
  ONLY_AUTO: 'モードが確かめられるまで、会話は送れません。スイッチで選べるのは「確認なし（auto）」だけです。「確認あり」で続けるには、コンソールを止めて、--ask を付けて起動し直してください。',
  // "R13's sentence for a switch that cannot be pressed": console.html, reasonText
  RESTART: 'モードが確かめられるまで、会話は送れません（スイッチが押せないので、コンソールを止めて起動し直してください）。',
  STOPPED: 'コンソールは停止しています。',
  EXITED: 'Claude Code は終了しています。',
  // "as today": console.html, REASONS
  MEMORY_CAP: 'この画面の記録が上限に達したため、新しい会話は受け付けません。続けるには、コンソールを起動し直してください。',
  TURN: 'Claude が応答しています。終わると次の会話を送れます（「中断」で止められます）。',
  CONNECTING: 'コンソールに接続しています…',
  NO_SESSION: 'この画面の接続は無効です。',
  NOTE_ACCEPTED: '切り替えを受け付けました。表示は Claude Code の報告で変わります。',
  NOTE_CONSOLE: 'コンソールが「確認あり」への切り替えを頼んでいます。',
  // Design 2026-11-30 §5: the console's first request is for auto unless it was started with --ask; the note names its target.
  NOTE_CONSOLE_AUTO: 'コンソールが「確認なし（auto）」への切り替えを頼んでいます。',
  // "today's 「…への切り替えを送っています…」" and "today's sentences" for a refused, unknown or unanswered press: console.html, requestMode
  NOTE_SENDING: { auto: '確認なし（auto）への切り替えを送っています…', ask: '確認ありへの切り替えを送っています…' },
  NOTE_PENDING_409: '切り替えられませんでした。前の切り替えの返事を待っています。返事が来てから、もう一度切り替えてください。（mode_change_pending）',
  NOTE_500: '切り替えの頼みがどうなったか分かりません。コンソールの中で問題が起きました。頼み（中断・停止・モードの切り替え）が届いたかどうかは、この画面からは分かりません。' +
            'モードの表示と会話の欄で確かめてから、必要ならもう一度してください。続くなら、コンソールを起動し直してください。（internal）',
  NOTE_NO_ANSWER: 'コンソールから返事がありませんでした。切り替えが届いたかどうかは分かりません。モードの表示が変わるか確かめてください。',
  DOUBT: 'この報告のあとの切り替えは、受け付けられたかどうか確かめられていません。', // "R13": console.html, renderMode
  INTERRUPT_TAKEN: '中断を受け付けました。',
  RECORD: 'この画面の表示は、最後に受け取った時点のもので、いまの状態とは限りません。',
  NOT_LOADED: '読み込みは終わっていません。',
  LOADING: '読み込んでいます…'
};
// A page opened by opened() has read two events (the asking echo and accepting); each event a case hands it after that
// takes the next number. => the number the next event will carry, for the `seq` of a /mode 202 (§4).
function numbered(p, already) {
  const emit = p.emit;
  let n = already;
  p.emit = async (...events) => { n += events.length; await emit(...events); };
  return { next: () => n + 1 };
}
// R12, adjusted for the control-state design (memo §8; C3, §5): a mode request Claude Code did not confirm is over for
// the page too, and the page knows it from the console's own word: the session closes the request it named
// (mode_request_closed, outcome unconfirmed) beside N12. The switch then shows the last reported mode, the mode note is
// empty, and the next press asks for the mode the owner chose. A press here is a browser's click on the checkbox: it
// flips the box, then change fires.
// Before (R12, f88a1e1): the fixture answered /mode with 202 {accepted: true} and emitted accepting, then N12 and
// mode_unconfirmed {target}; it asserted that the note was in view after the 202 (any words), then the switch at the
// last reported mode, the note cleared, the badge unchanged, the switch enabled, no unknown-event line for
// mode_unconfirmed, N12 in the log, and the next press posting the same mode. Now: the fixture is the memo's §4 (202
// {sent, seq}; mode_request; mode_request_closed), the note after the 202 is §5's accepted sentence, the unknown-event
// check is about mode_request and mode_request_closed, and the rest is asserted as before.
await collected('R12, adjusted for the control-state design: after a request closes unconfirmed the switch shows the last reported mode, the mode note is empty, and the next press asks again for the mode the owner chose', async () => {
  const N12 = SAMPLES.find((s) => s.row === 'N12').text;
  const press = (p) => { const box = p.$('auto-switch'); box.checked = !box.checked; box.fire('change'); };
  const modePosts = (p) => p.requests.filter((r) => r.url === '/mode');
  // The lines that say an event's kind is unknown, as text (a failure then prints lines, not elements).
  const unknownKind = (p) => p.$('log').children.map((n) => n.textContent).filter((t) => t.includes('知らない種類の出来事'));
  for (const [what, reported, chose, target] of [['the owner asked for auto from the asking mode', 'default', 'auto', 'auto'],
                                                  ['the owner asked for the asking mode from auto', 'auto', 'ask', 'default']]) {
    const p = await opened(undefined, { confirm: true });
    const seq = numbered(p, 2);
    if (reported !== 'default') await p.emit({ kind: 'mode', word: reported, asking: false, source: 'status' });
    const shows = reported !== 'default'; // the switch is on for a mode that does not ask
    assert.equal(p.$('auto-switch').checked, shows, `${what}: fixture: the switch shows the reported mode ${reported}`);
    const badge = p.$('mode-badge').textContent;
    press(p);
    await sleep(10);
    assert.deepEqual(modePosts(p).map((r) => r.body), [{ mode: chose }], `${what}: fixture: the switch posts ${chose}`);
    modePosts(p)[0].resolve({ sent: true, seq: seq.next() }, 202);
    await sleep(10);
    assert.deepEqual([p.$('mode-note').textContent, p.$('mode-note').hidden], [CTL.NOTE_ACCEPTED, false],
                     `${what}: the console took the press and its request is not read yet: the note says it was accepted`);
    // As the session emits them: the request opened and messages refused while it waits, then the close and N12 when the answer fails.
    await p.emit(...CE.asked('km-mode-2', target));
    await p.emit(...CE.unconfirmed('km-mode-2', target, 'owner'));
    assert.equal(p.$('auto-switch').checked, shows, `${what}: the switch shows the last reported mode, ${reported}, again`);
    assert.deepEqual([p.$('mode-note').textContent, p.$('mode-note').hidden], ['', true], `${what}: the mode note is empty`);
    assert.equal(p.$('mode-badge').textContent, badge, `${what}: the badge still shows the last reported mode`);
    assert.equal(p.$('auto-switch').disabled, false, `${what}: a mode is known and nothing is pending, so the switch can be pressed`);
    assert.deepEqual(unknownKind(p), [], `${what}: mode_request and mode_request_closed are events the page knows`);
    assert.ok(p.$('log').querySelectorAll('li.notice').some((li) => li.textContent.includes(N12)), `${what}: N12 is in the log`);
    press(p);
    await sleep(10);
    assert.deepEqual(modePosts(p).map((r) => r.body), [{ mode: chose }, { mode: chose }], `${what}: the next press asks for ${chose} again`);
  }
  // The console's own first request fails: its close and N12 come with no request of the page's; nothing breaks.
  const first = await booted();
  await first.emit(...CE.start('km-mode-1'), ...CE.unconfirmed('km-mode-1', 'default', 'console'));
  assert.deepEqual(unknownKind(first), [], 'the first answer failed: mode_request and mode_request_closed are events the page knows');
  assert.deepEqual([first.$('mode-badge').textContent, first.$('auto-switch').disabled], ['モード: 不明', true], 'no mode is known, and the switch stays off');
});

// R12: nothing read is unknown, not none: the wait card says 「未確認」 until the first status answer, and so when the
// session exchange fails (refused or unanswered) or there is no bootstrap to exchange, and no status is ever read.
{
  const UNREAD = '未確認';
  const p = page({ graft: ['wait-list'] });
  await sleep(20);
  assert.equal(statusRequests(p).length, 1, 'fixture: the first status request is in flight');
  assert.deepEqual(p.$('wait-list').children.map((n) => n.textContent), [UNREAD], 'before the first status answer the wait card says 「未確認」, and only that');
  statusRequests(p)[0].resolve(fixture('momo', 'Momo', '1'.repeat(64)));
  await sleep(20);
  assert.ok(!p.$('wait-list').textContent.includes(UNREAD), `the first status answer replaces it (${p.$('wait-list').textContent})`);
  for (const [bootstrap, gate] of [['spent', /もう使えません/], ['unreachable', /接続できません/], ['none', /URL を開いてください/]]) {
    const q = page({ graft: ['wait-list'], bootstrap });
    await sleep(30);
    assert.match(q.$('gate').textContent, gate, `fixture (${bootstrap}): the page has no session and says so`);
    assert.equal(statusRequests(q).length, 0, `fixture (${bootstrap}): no status is read`);
    assert.deepEqual(q.$('wait-list').children.map((n) => n.textContent), [UNREAD], `${bootstrap}: the wait card says 「未確認」`);
  }
  console.log('PASS: R12: the wait card says 「未確認」 until the first status answer, also when the session exchange fails or there is none');
}

// R12: a claim is refused, a request may be taken (the request path queues without reading the policy; the claim reads
// it). The policy line and G24 say 「学習の依頼を受け付けても、取りかかる段階ですべて断られます」, for each shape
// Policy#status gives (policy.rb:55-71): declared and not readable for the policy file's two refusals and the claim
// counter's two, where the line is shown; an unreadable counter with no policy, no policy, and a readable policy, where
// no line says that requests are refused.
{
  const SAYS = '学習の依頼を受け付けても、取りかかる段階ですべて断られます';
  const BEFORE = '学習の依頼はすべて断られます';
  const LEAD = `このホストの運用上限の設定か、使った回数の記録を読めないため、${SAYS}`;
  const G24 = `このホストの運用上限の設定ファイルが読めないので、${SAYS}。設定した人に直してもらってください。`;
  const settings = SAMPLES.filter((s) => s.row === 'G24').map((s) => s.text);
  assert.equal(settings.length, 2, 'fixture: the policy file\'s two refusals');
  const counter = ['The host claim counter is unreadable; claims are refused until the operator repairs it',
                   'The host claim counter is unreadable (unexpected token at \'x\'); claims are refused until the operator repairs it'];
  const p = await opened(undefined, { server: 'kairos-chain' });
  await p.emit(...settings.flatMap((error, i) => toolErrorEvents(`q${i}`, error)));
  const cards = p.$('log').querySelectorAll('li.tool');
  assert.equal(cards.length, settings.length);
  settings.forEach((error, i) => {
    const what = `G24 in a tool error «${error.slice(40, 90)}»`;
    assertTranslated(cards[i], outcome('tool_error', error), errorBody(error), what);
    assert.equal(shownBlock(cards[i], what).sentence, G24, `${what}: the sentence R12 gives`);
  });
  const base = fixture('momo', 'Momo', '1'.repeat(64));
  const withPolicy = (policy) => ({ ...base, status: { ...base.status, autonomy: { ...base.status.autonomy, policy } } });
  const SHAPES = [
    ...settings.map((error) => [`the policy file unreadable «${error.slice(40, 70)}»`, { declared: true, readable: false, error }, 'settings']),
    ...counter.map((error) => [`the counter unreadable under a policy «${error.slice(31, 60)}»`, { declared: true, readable: false, error }, 'counter']),
    ['the counter unreadable and no policy', { declared: false, readable: false, error: counter[0] }, 'none'],
    ['no policy', { declared: false, limit: null, note: 'No operator policy: Kairomone_Core sets no limit on growth cycles.', claims_counted: 4 }, 'none'],
    ['a readable policy', { declared: true, readable: true, max_claims: 40, window: 'month', used: 3, remaining: 37 }, 'limit']
  ];
  for (const [what, policy, kind] of SHAPES) {
    await refreshTo(p, withPolicy(policy));
    const line = p.$('st-policy');
    if (kind === 'none') { assert.equal(line.hidden, true, `${what}: no policy line`); continue; }
    assert.equal(line.hidden, false, `${what}: the policy line is in view`);
    const text = line.textContent;
    assert.ok(!text.includes(BEFORE), `${what}: the line never says that every request is refused (${text})`);
    if (kind === 'limit') { assert.doesNotMatch(text, /断られます/, `${what}: the limit line says nothing is refused (${text})`); continue; }
    assert.ok(text.startsWith(LEAD), `${what}: the line says the R12 words after its opening (${text})`);
    assert.equal(occurrences(text, policy.error), 1, `${what}: the original is in view, once`);
    if (kind === 'settings') assert.ok(text.includes(G24), `${what}: and G24's R12 sentence (${text})`);
    else assert.doesNotMatch(text, /設定ファイルが読めない/, `${what}: nothing says the settings file is unreadable`);
  }
  console.log('PASS: R12: the policy line and G24 say a request may be taken and every claim is refused, for each shape Policy#status gives, and no line says every request is refused');
}

// R12: a repeat tries; it does not promise. P3 and P6 say the R12 sentences (the commit needs the run and the cycle's
// claim; a transplant that still finds no host record stays pending), rendered through matching, P6 also with the pending
// flag its real body carries.
{
  const P3 = '学習の結果を知識として書き、記録帳で確かめるところまで、うまくいったと確かめられませんでした。知識が書かれたかどうかも、記録が残ったかどうかも分かりません。' +
             '先に、保留中の記録を確かめるよう Claude に頼んでください。そのあと同じ学習の確定をもう一度頼むと、記録を仕上げ直そうとします（学習とその回がまだ続いている場合に限ります）。';
  const P6 = (entry) => `知識「${entry}」はホストの知識に書かれましたが、ホストの記録帳にはまだ載っていません。この子の側には何も記録していません。` +
                        '先に、保留中の移植を確かめるよう Claude に頼んでください。そのあと同じ移植をもう一度頼むと、仕上げ直そうとします（ホストの記録帳に載らなければ、保留のまま残ります）。';
  const sample = (row) => SAMPLES.find((s) => s.subject === 'tool_error' && s.row === row);
  const p6 = sample('P6');
  const entry = /^Pending: (\S+) is written/.exec(p6.text)[1];
  const { error: _drop, ...p6Flags } = p6.body || {};
  assert.equal(p6Flags.pending, true, 'fixture: P6\'s real body carries the pending flag');
  const cases = [['P3', sample('P3').text, {}, P3], ['P6', p6.text, {}, P6(entry)], ['P6 with its pending flag', p6.text, p6Flags, P6(entry)]];
  const p = await opened(undefined, { server: 'kairos-chain' });
  await p.emit(...cases.flatMap(([, error, extra], i) => toolErrorEvents(`r${i}`, error, extra)));
  const cards = p.$('log').querySelectorAll('li.tool');
  assert.equal(cards.length, cases.length);
  cases.forEach(([what, error, extra, says], i) => {
    assertTranslated(cards[i], outcome('tool_error', error, extra), errorBody(error, extra), what);
    const said = shownBlock(cards[i], what).sentence;
    assert.equal(said, says, `${what}: the sentence R12 gives`);
    assert.doesNotMatch(said, /仕上がります/, `${what}: it promises nothing`);
  });
  console.log('PASS: R12: P3 and P6 say that a repeat tries to complete the record, under the condition each names, and promise nothing');
}

// ---------------------------------------------------------------------------
// Implementation review round 4 (the memo's last section, "Implementation review round 4 (2026-11-26): R13, mechanisms
// instead of patches"; where R13 and an earlier rule disagree, R13 is in force): one word per fact, an end that stays the
// end, unknown that stays unknown. Each case is written from the memo's R13 bullets, not from the page. The session's side
// (which word it says when) is driven in test_kairomone_garden_review_r1.rb.

// R13: two words for two facts. On the page, stopped alone marks the console stopping, so a poll that fails after it ends
// the page, whatever came before it; child_exited (Claude Code exited, the console runs on) does not, so a poll that fails
// after it is a lost connection. A console stopped after an exit sends stopped as a new reason, so the page ends then too.
{
  // stopped alone, then a failing poll: the end.
  const a = await opened();
  await a.emit(STOPPED);
  notEnded(a, 'stopped alone, before any poll fails');
  await a.failPoll();
  hasEnded(a, 'stopped alone, then a failing poll');

  // An exit as the session says it, then a failing poll: a lost connection, and Stop stays available.
  for (const [what, batch] of [['child_exited, then accepting child_exited', [EXITED, EXIT_SAID]], ['accepting child_exited alone', [EXIT_SAID]]]) {
    const b = await opened();
    await b.emit(...batch);
    await b.failPoll();
    notEnded(b, `${what}, then a failing poll`);
    lostConnection(b, `${what}, then a failing poll`);
    assert.equal(b.$('stop').disabled, false, `${what}, then a failing poll: Stop stays available`);
  }

  // child_exited, then accepting stopped (the console stopped after the exit), then a failing poll: the end. In one
  // answer, in two, and after a poll that failed between the exit and the stop (the page polls again a second later).
  for (const [what, batches, failBetween] of [['in one answer', [[EXITED, EXIT_SAID, STOPPED]], false],
                                              ['in two answers', [[EXITED, EXIT_SAID], [STOPPED]], false],
                                              ['with a failed poll between the exit and the stop', [[EXITED, EXIT_SAID], [STOPPED]], true]]) {
    const c = await opened();
    await c.emit(...batches[0]);
    if (failBetween) {
      await c.failPoll();
      lostConnection(c, `${what}: the poll after the exit`);
      await sleep(1100); // the page polls again a second after a failed poll
    }
    for (const batch of batches.slice(1)) await c.emit(...batch);
    notEnded(c, `${what}: a stop after the exit, before any poll fails`);
    await c.failPoll();
    hasEnded(c, `${what}: child_exited, then a stop after it, then a failing poll`);
  }
  console.log('PASS: R13: stopped alone ends the page once a poll fails; after child_exited a failing poll is a lost connection with Stop available; a stop after the exit, stopped as a new reason, ends the page too');
}

// R13: a message or mode change refused after an exit reads 「Claude Code は終了しています。」, never
// 「コンソールは停止しています。」. The refusal is the console's 409 carrying the session's reason (/message answers
// {error: not_accepting, reason}, /mode {error: refused, reason}). Each request is made before the page has seen the exit
// (after it the box and the switch are closed) and refused before or after the exit's events arrive. The console's own
// stop keeps its own word: a refusal that says stopped reads 「コンソールは停止しています。」.
{
  // The words without their full stop: set inside brackets a sentence ends once, after the bracket (design
  // 2026-11-30 §8), so the same words are found, and ruled out, in both forms.
  const EXITED_SAYS = 'Claude Code は終了しています';
  const STOPPED_SAYS = 'コンソールは停止しています';
  for (const [when, exitFirst] of [['refused before the page saw the exit', false], ['refused after the exit\'s events arrived', true]]) {
    const p = await opened();
    p.$('message').value = 'こんにちは';
    p.$('send').fire('click');
    await sleep(10);
    assert.equal(messages(p).length, 1, `${when}: fixture: the message is posted`);
    if (exitFirst) await p.emit(EXITED, EXIT_SAID);
    messages(p)[0].resolve({ error: 'not_accepting', reason: 'child_exited' }, 409);
    await sleep(10);
    const said = p.$('send-msg');
    assert.equal(said.hidden, false, `${when}: the send's line is in view`);
    assert.ok(said.textContent.includes(EXITED_SAYS), `${when}: a message refused as child_exited says that Claude Code exited (${said.textContent})`);
    assert.ok(!saysInView(p, STOPPED_SAYS), `${when}: nothing in view says 「${STOPPED_SAYS}」 about the message`);
    notEnded(p, `${when}: the refused message`);

    const q = await opened(undefined, { confirm: true });
    q.$('auto-switch').checked = true;
    q.$('auto-switch').fire('change');
    await sleep(10);
    const modes = q.requests.filter((r) => r.url === '/mode');
    assert.deepEqual(modes.map((r) => r.body), [{ mode: 'auto' }], `${when}: fixture: the switch to auto is posted`);
    if (exitFirst) await q.emit(EXITED, EXIT_SAID);
    modes[0].resolve({ error: 'refused', reason: 'child_exited' }, 409);
    await sleep(10);
    const noted = q.$('mode-note');
    assert.equal(noted.hidden, false, `${when}: the mode note is in view`);
    assert.ok(noted.textContent.includes(EXITED_SAYS), `${when}: a mode change refused as child_exited says that Claude Code exited (${noted.textContent})`);
    assert.ok(!saysInView(q, STOPPED_SAYS), `${when}: nothing in view says 「${STOPPED_SAYS}」 about the mode change`);
  }
  // The console's own stop keeps its word.
  const r = await opened();
  r.$('message').value = 'こんにちは';
  r.$('send').fire('click');
  await sleep(10);
  messages(r)[0].resolve({ error: 'not_accepting', reason: 'stopped' }, 409);
  await sleep(10);
  assert.ok(r.$('send-msg').textContent.includes(STOPPED_SAYS), `a message refused as stopped says that the console stopped (${r.$('send-msg').textContent})`);
  assert.ok(!r.$('send-msg').textContent.includes(EXITED_SAYS), 'and not that Claude Code exited');
  console.log('PASS: R13: a message or mode change refused as child_exited says that Claude Code exited, before or after the exit\'s events, and nothing says the console stopped; a refusal that says stopped still says the console stopped');
}

// R13: after the end, nothing but the end is said. Once the page has ended, a late 403 does not turn it into a revoked
// page, and no late answer writes beside the end. The page ends here as R11 and R12 have it: the console said stopped,
// and a poll then failed.
// Adjusted for the control-state design (memo §8; C4, §5): the words that must not appear after the end name the
// sentences the page now says at a 202 (「中断を受け付けました」, 「切り替えを受け付けました」) in place of 「中断を送りました」 and
// 「切り替えを送りました」, which the page no longer says anywhere, so that the list still checks something. And the mode note
// is empty from the moment the console said it stopped, also with a /mode call in flight (§5, Mode note), so a late
// answer finds nothing to clear.
// Before (R13, b23fe78): the list named 「中断を送りました」 and 「切り替えを送りました」; with /mode in flight the note still said
// 「…への切り替えを送っています…」 beside the end, and the case expected a late 403 to /mode, and only that answer, to clear it.
// Now: the note is asserted empty at the end for every request, and every late answer, the 403 included, leaves the
// whole view as it was.
await collected('R13, adjusted for the control-state design: after the end, a late 403 to /stop leaves the gate and the connection line at the end, the mode note is empty at the end also with a /mode call in flight, and late answers to /interrupt, /message and /mode write nothing beside it', async () => {
  const endView = (p) => ({ conn: [p.$('conn').textContent, p.$('conn').className], gate: [p.$('gate').textContent, p.$('gate').hidden],
                            reason: [p.$('reason').textContent, p.$('reason').hidden], said: [p.$('send-msg').textContent, p.$('send-msg').hidden],
                            note: [p.$('mode-note').textContent, p.$('mode-note').hidden] });
  const endConsole = async (p, what) => { await p.emit(STOPPED); await p.failPoll(); hasEnded(p, what); };
  const REVOKED = ['接続は無効です', 'この画面の接続は無効'];

  // Clearing still works: the end clears the line the page's own stop wrote while it was in flight.
  const s = await opened(undefined, { confirm: true });
  s.$('stop').fire('click');
  await sleep(10);
  assert.ok(s.$('send-msg').textContent && !s.$('send-msg').hidden, 'fixture: the page says its stop is in flight');
  await endConsole(s, 'the console stopped while the page\'s stop was in flight');
  assert.deepEqual([s.$('send-msg').textContent, s.$('send-msg').hidden], ['', true], 'the end clears the line about the stop in flight');
  // A late 403 to /stop: the gate and the connection line stay at the end.
  const ended = endView(s);
  stopPosts(s)[0].resolve({ error: 'forbidden' }, 403);
  await sleep(20);
  assert.deepEqual(endView(s), ended, 'a late 403 to /stop changes nothing the ended page shows');
  hasEnded(s, 'a late 403 to /stop');
  for (const words of REVOKED) assert.ok(!saysInView(s, words), `a late 403 to /stop: nothing in view says 「${words}」`);

  // Late answers to /interrupt, /message and /mode, each in flight when the console stopped.
  const LATE = [['a late 202', (r) => r.resolve({ accepted: true }, 202)], ['a late 409', (r) => r.resolve({ error: 'refused', reason: 'stopped' }, 409)],
                ['a late 500', (r) => r.resolve({ error: 'internal' }, 500)], ['a late rejection', (r) => r.reject()],
                ['a late 403', (r) => r.resolve({ error: 'forbidden' }, 403)]];
  const REQUESTS = [['/interrupt', (p) => p.$('interrupt').fire('click')],
                    ['/message', (p) => { p.$('message').value = 'a message in flight at the end'; p.$('send').fire('click'); }],
                    ['/mode', (p) => { p.$('auto-switch').checked = true; p.$('auto-switch').fire('change'); }]];
  const LATE_WORDS = ['中断を受け付けました', '中断できませんでした', '中断の頼みがどうなったか分かりません', '返事がありませんでした', '送れませんでした',
                      '会話が届いたかどうか分かりません', '切り替えを受け付けました', '切り替えられませんでした', '切り替えの頼みがどうなったか分かりません', ...REVOKED];
  for (const [url, start] of REQUESTS) {
    for (const [what, answerIt] of LATE) {
      const p = await opened(undefined, { confirm: true });
      start(p);
      await sleep(10);
      const inFlight = p.requests.filter((r) => r.url === url);
      assert.equal(inFlight.length, 1, `${url}, ${what}: fixture: the request is in flight`);
      await endConsole(p, `${url}, ${what}: the console stopped while the request was in flight`);
      const before = endView(p);
      assert.equal(before.note[0], '', `${url}, ${what}: the mode note is empty at the end`);
      answerIt(inFlight[0]);
      await sleep(20);
      assert.deepEqual(endView(p), before, `${url}, ${what} after the page ended writes nothing beside the end`);
      for (const words of LATE_WORDS) assert.ok(!saysInView(p, words), `${url}, ${what}: nothing in view says 「${words}」 beside 「${ENDED}」`);
    }
  }
});

// R13: a listing that was not read is unknown. An empty listing beside an error keeps what was listed, and the one chosen
// stays chosen; with nothing listed before, the switcher says 「未確認」, never 「まだいません」. An empty listing read
// without an error still says 「まだいません」. The unread shape is the console's own: when its status read fails it answers
// the listing it could read, here none, beside the error, with nothing shown (scripts/kairomone_console.rb).
{
  const NOBODY = 'まだいません';
  const UNREAD = '未確認';
  const options = (p) => p.$('kairomone-select').options.map((o) => o.textContent);
  const unread = { data_dir: '/fixture', kairomones: [], shown: null, status: null, error: 'stand-in: the host could not be read' };
  const nobody = { data_dir: '/fixture', kairomones: [], shown: null, status: null };
  const LISTED = ['Momo（momo）', 'Pip（pip）', 'Momo（twin）'];

  // After a good listing, with Pip chosen.
  const p = await booted();
  p.$('kairomone-select').value = 'pip';
  p.$('kairomone-select').fire('change');
  await sleep(20);
  const forPip = statusRequests(p).slice(-1)[0];
  assert.equal(forPip.url, '/status?kairomone=pip', 'fixture: the switch asks for pip');
  forPip.resolve(fixture('pip', 'Pip', '2'.repeat(64)));
  await sleep(20);
  assert.deepEqual([options(p), p.$('kairomone-select').value], [LISTED, 'pip'], 'fixture: the listing as read, Pip chosen');
  await refreshTo(p, unread);
  assert.deepEqual(options(p), LISTED, 'an empty listing beside an error keeps what was listed');
  assert.equal(p.$('kairomone-select').value, 'pip', 'and the one chosen stays chosen');
  p.$('status-refresh').fire('click');
  await sleep(20);
  const next = statusRequests(p).slice(-1)[0];
  assert.equal(next.url, '/status?kairomone=pip', 'the next read asks for the one chosen');
  next.resolve(unread);
  await sleep(20);
  assert.deepEqual([options(p), p.$('kairomone-select').value], [LISTED, 'pip'], 'a second unread listing keeps them too');

  // With nothing listed before: the first answer is an empty listing beside an error (the markup's switcher).
  const q = await booted(unread, { graft: ['kairomone-select'] });
  assert.deepEqual(options(q), [UNREAD], 'nothing listed before, an empty listing beside an error: the switcher says 「未確認」');

  // An empty listing read without an error still says 「まだいません」; an unread one after it says 「未確認」, never 「まだいません」.
  const r = await booted(undefined, { graft: ['kairomone-select'] });
  assert.deepEqual(options(r), LISTED, 'fixture: the listing as read');
  await refreshTo(r, nobody);
  assert.deepEqual(options(r), [NOBODY], 'an empty listing read without an error still says 「まだいません」');
  await refreshTo(r, unread);
  assert.deepEqual(options(r), [UNREAD], 'nothing listed, then an empty listing beside an error: 「未確認」, never 「まだいません」');
  console.log('PASS: R13: an empty listing beside an error keeps what was listed and the one chosen, says 「未確認」 where nothing was listed, and never 「まだいません」, which an empty listing read without an error still says');
}

// R13, as amended (2026-11-26): the composer's reason while a mode is unconfirmed names what the page waits for. A first
// draft of R13 used one sentence for every case; the R13 test author pinned it here, and it broke the pinned browser case
// that names 「確認あり」 for the console's first request (memo §9.2). The three cases below replaced that one.
// Adjusted for the control-state design (console_control_state_design_20261126.md v0.8, §8; C1, C3, §5): what is waited
// for is read from the console's mode_request and mode_request_closed events and from nothing else, so each fixture
// below emits them as §4 gives them, mode_unconfirmed is gone, and the sentences at rest are §5's. Each case says what
// it asserted before.
const R13_ASKING = '「確認あり」になったと Claude Code が報告するまで、会話は送れません。';
const R13_AUTO = '確認なし（auto）への切り替えを Claude Code が確かめるまで、会話は送れません。';
const R13_RECHOOSE = 'モードが確かめられるまで、会話は送れません（スイッチで選び直せます）。';
const R13_RESTART = 'モードが確かめられるまで、会話は送れません（スイッチが押せないので、コンソールを止めて起動し直してください）。';
const composerReason = (p) => [p.$('reason').textContent, p.$('reason').hidden];
// A press is a browser's click on the checkbox: it flips the box, then change fires.
const pressSwitch = (p) => { const box = p.$('auto-switch'); box.checked = !box.checked; box.fire('change'); };
const modePostsOf = (p) => p.requests.filter((r) => r.url === '/mode');
// A page whose owner switched to auto and Claude Code confirmed it, as the session emits it (§4): the 202 names the
// request's opening, the request opens and messages wait, then the echo, the confirming close and accepting.
// => the page and the numbering of its events.
async function confirmedInAuto() {
  const p = await opened(undefined, { confirm: true });
  const seq = numbered(p, 2);
  pressSwitch(p);
  await sleep(10);
  assert.deepEqual(modePostsOf(p).map((r) => r.body), [{ mode: 'auto' }], 'fixture: the switch asks for auto');
  modePostsOf(p)[0].resolve({ sent: true, seq: seq.next() }, 202);
  await sleep(10);
  await p.emit(...CE.asked('km-mode-2', 'auto'));
  await p.emit(...CE.confirmed('km-mode-2', 'auto', 'owner'));
  assert.deepEqual([p.$('mode-badge').textContent, p.$('auto-switch').checked, p.$('message').disabled], ['確認なし（auto）', true, false],
                   'fixture: auto is confirmed, the switch shows it, and the box is open');
  return Object.assign(p, { seq });
}

// R13 as amended: the console's first request and an owner's switch back to asking keep 「「確認あり」になったと Claude Code が
// 報告するまで、会話は送れません。」 (§5: pending `default`, unchanged). A switch back from a mode that does not ask is confirmed
// only when the status line agrees after the echo (the session waits for both), and its request stays open until then.
// Before (R13, b23fe78): the fixtures emitted accepting alone (no request event) and answered /mode with 202
// {accepted: true}; the assertions were the same sentence at the same five moments. Now: the same sentence at the same
// moments, with the fixture as §4 gives it (the first request and the owner's request are opened by name, and the
// status report closes the owner's as confirmed).
await collected('R13 as amended, adjusted for the control-state design: the console\'s first request and an owner\'s switch back to asking, pending until the status line confirms it, keep 「「確認あり」になったと Claude Code が報告するまで、会話は送れません。」', async () => {
  // The console's first request: the child started, the console asked for the asking mode, and nothing is reported yet.
  const p = await booted();
  await p.emit(...CE.start('km-mode-1'));
  assert.equal(p.$('mode-badge').textContent, 'モード: 不明', 'fixture: no mode is reported yet');
  assert.deepEqual(composerReason(p), [R13_ASKING, false], 'the console\'s first request: the composer says it waits for 「確認あり」, in view');

  // The owner's switch back to asking, from auto that Claude Code confirmed.
  const q = await confirmedInAuto();
  pressSwitch(q);
  await sleep(10);
  const back = modePostsOf(q)[1];
  assert.deepEqual(back && back.body, { mode: 'ask' }, 'fixture: the switch asks for the asking mode');
  const opening = q.seq.next();
  await q.emit(...CE.asked('km-mode-3', 'default'));
  assert.deepEqual(composerReason(q), [R13_ASKING, false], 'the owner\'s switch back to asking, its request read before the console answered: it waits for 「確認あり」, in view');
  back.resolve({ sent: true, seq: opening }, 202);
  await sleep(10);
  assert.deepEqual(composerReason(q), [R13_ASKING, false], 'the owner\'s switch back to asking, after the console answered 202: the same');
  await q.emit(CE.mode('default', 'echo'));
  assert.deepEqual(composerReason(q), [R13_ASKING, false], 'the owner\'s switch back to asking, after the echo while the status line is awaited: the same');
  await q.emit(...CE.confirmed('km-mode-3', 'default', 'owner', 'status'));
  assert.deepEqual(composerReason(q), ['', true], 'once the status line confirms the asking mode, the composer says nothing');
});

// R13 as amended: while the owner's switch to auto is pending the composer says 「確認なし（auto）への切り替えを Claude Code が
// 確かめるまで、会話は送れません。」, whether the request's opening reaches the page before or after the console's 202, and it
// names no asking mode. The request's confirming close ends the wait, and the composer then says nothing.
// Before (R13, b23fe78): the page took the wait for auto from its own press (accepting alone was emitted, no request
// event), and Claude Code's echo of auto ended it. Now (C1, §6 first row): the wait is the open mode_request the events
// show; a `mode` report of auto that arrives while it is open, from the status line or as the echo, does not end it;
// only its mode_request_closed does.
await collected('R13 as amended, adjusted for the control-state design: while the owner\'s request for auto is open the composer says 「確認なし（auto）への切り替えを Claude Code が確かめるまで、会話は送れません。」, before or after the console\'s 202 and through reports of auto, until the request closes', async () => {
  for (const [what, openedFirst] of [['its opening read before the console answered', true], ['its opening read after the console answered 202', false]]) {
    const p = await opened(undefined, { confirm: true });
    const seq = numbered(p, 2);
    pressSwitch(p);
    await sleep(10);
    const posted = modePostsOf(p);
    assert.deepEqual(posted.map((r) => r.body), [{ mode: 'auto' }], `${what}: fixture: the switch asks for auto`);
    const opening = seq.next();
    if (openedFirst) {
      await p.emit(...CE.asked('km-mode-2', 'auto'));
      assert.deepEqual(composerReason(p), [R13_AUTO, false], `${what}: before the console answered, the composer says it waits for Claude Code to confirm auto, in view`);
    }
    posted[0].resolve({ sent: true, seq: opening }, 202);
    await sleep(10);
    if (!openedFirst) await p.emit(...CE.asked('km-mode-2', 'auto'));
    assert.deepEqual(composerReason(p), [R13_AUTO, false], `${what}: after the console answered 202, the composer says it waits for Claude Code to confirm auto, in view`);
    assert.doesNotMatch(p.$('reason').textContent, /確認あり/, `${what}: and names no asking mode`);
    await p.emit({ kind: 'notice', text: 'Claude Code: an unrelated notice' });
    assert.deepEqual(composerReason(p), [R13_AUTO, false], `${what}: other events leave it while the request is open`);
    await p.emit(CE.mode('auto', 'status'));
    assert.deepEqual(composerReason(p), [R13_AUTO, false], `${what}: a status report of auto does not end the wait: the request is still open`);
    assert.equal(p.$('message').disabled, true, `${what}: and nothing can be sent`);
    await p.emit(...CE.confirmed('km-mode-2', 'auto', 'owner'));
    assert.deepEqual(composerReason(p), ['', true], `${what}: once the request closes as confirmed and the console accepts messages, the composer says nothing`);
  }
});

// R13 as amended, the rest sentences: after a request closed without confirmation, with none open, the console asks for
// nothing, and the composer says what the owner can do (§5, Composer reason): 「モードが確かめられるまで、会話は送れません
// （スイッチで選び直せます）。」 where the last report is not the asking word; 「モードが確かめられるまで、会話は送れません。スイッチで
// 選べるのは「確認なし（auto）」だけです。「確認あり」で続けるには、コンソールを止めて起動し直してください。」 where it is; and
// 「…（スイッチが押せないので、コンソールを止めて起動し直してください）。」 where no mode is known. Other events leave the sentence; a
// later mode report changes it only as far as it changes the last report.
// Before (R13, b23fe78): after mode_unconfirmed the composer said the choose-again sentence wherever a mode was known,
// the asking word included, and the restart sentence where none was; the next mode report, from any source, cleared it.
// Now: the sentence follows the last report as above (a switch to auto refused from the asking mode gets the "only auto"
// sentence, where it got the choose-again one), and a mode report does not end rest: it moves the sentence to the one
// for the word reported.
await collected('R13 as amended, adjusted for the control-state design: at rest after a request closed unconfirmed the composer says what the switch can do by the last report (choose again, only auto, or stop and restart), other events leave it, and a later report moves it only to the sentence for the word reported', async () => {
  const others = [{ kind: 'notice', text: 'Claude Code: an unrelated notice' }];
  for (const [source, how] of [['the status line', 'status'], ['an echo', 'echo'], ['an init line', 'init']]) {
    // A mode known: the owner's switch to auto from the asking mode, or back to asking from auto, which Claude Code's answer
    // does not confirm.
    for (const [what, start, target, reported, says] of [['a switch to auto', async () => { const p = await opened(undefined, { confirm: true }); return Object.assign(p, { seq: numbered(p, 2) }); }, 'auto', 'default', CTL.ONLY_AUTO],
                                                           ['a switch back to asking', confirmedInAuto, 'default', 'auto', R13_RECHOOSE]]) {
      const p = await start();
      pressSwitch(p);
      await sleep(10);
      const posted = modePostsOf(p).slice(-1)[0];
      assert.deepEqual(posted.body, { mode: target === 'auto' ? 'auto' : 'ask' }, `${what}: fixture: the switch is posted`);
      posted.resolve({ sent: true, seq: p.seq.next() }, 202);
      await sleep(10);
      await p.emit(...CE.asked('km-mode-9', target));
      await p.emit(...CE.unconfirmed('km-mode-9', target, 'owner'));
      const label = `${what}, closed unconfirmed, with ${reported} reported`;
      assert.deepEqual([p.$('mode-badge').textContent.includes(`（${reported}）`), p.$('auto-switch').disabled], [true, false],
                       `${label}: fixture: a mode is known, and the switch can be pressed`);
      assert.deepEqual(composerReason(p), [says, false], `${label}: the composer says what the switch can do, in view`);
      await p.emit(...others);
      assert.deepEqual(composerReason(p), [says, false], `${label}: other events leave it`);
      await p.emit(CE.mode(reported, how));
      assert.deepEqual(composerReason(p), [says, false], `${label}: a report of the same word from ${source} leaves it: the console still asks for nothing`);
      const other = reported === 'default' ? 'auto' : 'default';
      await p.emit(CE.mode(other, how));
      assert.deepEqual(composerReason(p), [other === 'default' ? CTL.ONLY_AUTO : R13_RECHOOSE, false],
                       `${label}: a report of ${other} from ${source} moves it to the sentence for that word`);
    }
    // None known: the console's own first request, which Claude Code's answer does not confirm.
    const q = await booted();
    await q.emit(...CE.start('km-mode-1'));
    await q.emit(...CE.unconfirmed('km-mode-1', 'default', 'console'));
    const label = 'the console\'s first request, closed unconfirmed, with no mode known';
    assert.deepEqual([q.$('mode-badge').textContent, q.$('auto-switch').disabled], ['モード: 不明', true], `${label}: fixture: the switch cannot be pressed`);
    assert.deepEqual(composerReason(q), [R13_RESTART, false], `${label}: the composer says to stop the console and start it again, in view`);
    await q.emit(...others);
    assert.deepEqual(composerReason(q), [R13_RESTART, false], `${label}: other events leave it`);
    await q.emit(CE.mode('default', how));
    assert.deepEqual(composerReason(q), [CTL.ONLY_AUTO, false], `${label}: a report of the asking word from ${source} makes a mode known, and the sentence is the one for it`);
  }
});

// R13: an unconfirmed switch is said beside the last report. From a close with outcome unconfirmed the mode detail adds
// 「この報告のあとの切り替えは、受け付けられたかどうか確かめられていません。」 after the last report, and keeps it until the next mode
// report, from whichever source it comes (§5, Mode detail's doubt sentence).
// Before (R13, b23fe78): the sentence was added at mode_unconfirmed {target}, with /mode answered 202 {accepted: true}
// and no request event. Now: it is added at mode_request_closed with outcome unconfirmed; the assertions are the same.
await collected('R13, adjusted for the control-state design: from a close with outcome unconfirmed the mode detail adds R13\'s sentence after the last report, keeps it through other events and another press, and drops it at the next mode report from the status line, an echo or an init line', async () => {
  const ADDS = 'この報告のあとの切り替えは、受け付けられたかどうか確かめられていません。';
  const press = (p) => { const box = p.$('auto-switch'); box.checked = !box.checked; box.fire('change'); };
  const detail = (p) => p.$('mode-detail').textContent;
  for (const [what, report] of [['the status line', { kind: 'mode', word: 'default', asking: true, source: 'status' }],
                                ['an echo', { kind: 'mode', word: 'auto', asking: false, source: 'echo' }],
                                ['an init line', { kind: 'mode', word: 'default', asking: true, source: 'init' }]]) {
    const p = await opened(undefined, { confirm: true });
    const seq = numbered(p, 2);
    const before = detail(p);
    assert.ok(before.includes('「default」') && !before.includes(ADDS), `${what}: fixture: the detail names the last report and adds nothing (${before})`);
    press(p);
    await sleep(10);
    p.requests.filter((r) => r.url === '/mode')[0].resolve({ sent: true, seq: seq.next() }, 202);
    await sleep(10);
    await p.emit(...CE.asked('km-mode-2', 'auto'));
    assert.ok(!detail(p).includes(ADDS), `${what}: nothing is added while the request is open (${detail(p)})`);
    await p.emit(...CE.unconfirmed('km-mode-2', 'auto', 'owner'));
    const doubted = detail(p);
    assert.ok(doubted.startsWith(before), `${what}: after the close the last report is still said (${doubted})`);
    assert.ok(doubted.endsWith(ADDS), `${what}: and R13's sentence is added after it (${doubted})`);
    // Until the next mode report: other events and another press leave it.
    await p.emit({ kind: 'notice', text: 'Claude Code: an unrelated notice' });
    press(p);
    await sleep(10);
    const second = p.requests.filter((r) => r.url === '/mode');
    assert.equal(second.length, 2, `${what}: fixture: the next press asks again`);
    second[1].resolve({ sent: true, seq: seq.next() }, 202);
    await sleep(10);
    await p.emit(...CE.asked('km-mode-3', 'auto', false));
    assert.ok(detail(p).endsWith(ADDS), `${what}: other events and another press leave the sentence (${detail(p)})`);
    await p.emit(report);
    assert.ok(!detail(p).includes(ADDS), `${what}: the next mode report removes it (${detail(p)})`);
    assert.ok(detail(p).includes(`「${report.word}」`), `${what}: and the detail names that report (${detail(p)})`);
  }
});

// ===========================================================================
// Control state: the new cases (design log/kairomone_garden_20261123/console_control_state_design_20261126.md, v0.8,
// frozen 2026-11-28). Scope: §5 (every row, the state block, the closing and its table), C1, C4, C5, and §7's Replay,
// Sentences, Orders and Closing, as far as the page goes. Written from the memo by a context that had seen no
// implementation of it. The permission answer's new sentence (§5's last row) is not asserted anywhere here: that row is
// not implemented until the operator says so (§8).
//
// Each case is run through `collected` (above), so a run names every case that fails. What is asserted is what an owner
// can observe: text, the title, whether a control is checked, disabled or hidden, class names, input values.

// A page for these cases: its timers are listed (so a case can run or drop them), the confirm dialogs are accepted, and
// every event it is handed is kept in p.read, in order, so a case knows the number an event carries (its place in
// p.read) and what the page has read. options.status false: the first status read is left unanswered. The mode note,
// the send message and the gate are the markup's own elements, so that they start hidden as they do in a browser.
async function ctlPage(options = {}) {
  const p = page({ timers: true, confirm: true, ...options, graft: ['mode-note', 'send-msg', 'gate', ...(options.graft || [])] });
  ctlPages.push(p);
  await sleep(8);
  p.statusDone = 0;
  if (options.status !== false && statusRequests(p).length) {
    statusRequests(p)[0].resolve(options.answer || fixture('momo', 'Momo', '1'.repeat(64)));
    p.statusDone = 1;
    await sleep(8);
    // The drawing history the first status asks for is answered too, so no read stays in flight.
    for (const r of historyRequests(p)) r.resolve(drawings('momo'));
    await sleep(4);
  }
  const emit = p.emit;
  p.read = [];
  p.emit = async (...events) => { p.read.push(...events); await emit(...events); };
  return p;
}
// The status reads the page has scheduled or sent are made and answered, so none stays in flight. (The page schedules
// a status read within a second; longer timers are left to run at their time.)
async function ctlSettleStatus(p, payload = fixture('momo', 'Momo', '1'.repeat(64))) {
  for (let i = 0; i < 3; i += 1) {
    p.runTimers(1000);
    await sleep(8);
    const open = statusRequests(p).slice(p.statusDone);
    if (!open.length) return;
    for (const r of open) r.resolve(payload);
    p.statusDone += open.length;
    await sleep(8);
  }
}
// A page of a console that started, asked for the asking mode and had it confirmed (three changes of the session have
// ended: start!, Claude Code's answer). Messages are accepted, `default` is reported, nothing is pending.
const CTL_LIVE = [...CE.start('km-mode-1'), ...CE.confirmed('km-mode-1', 'default', 'console')];
async function ctlLive(options = {}) {
  const p = await ctlPage(options);
  await p.emit(...CTL_LIVE);
  await ctlSettleStatus(p);
  assert.deepEqual([p.$('message').disabled, p.$('mode-badge').textContent], [false, '確認あり（default）'], 'fixture: the box is open and the asking mode is reported');
  return p;
}
const ctlModePosts = (p) => p.requests.filter((r) => r.url === '/mode');
const ctlPostsTo = (p, url) => p.requests.filter((r) => r.url === url);
// The owner presses the switch (a browser's click: the box flips, then change fires). => the page's POST /mode and
// what the test knows of the call (C1: what was pressed, that it is in flight, what the answer was).
async function ctlPress(p) {
  const box = p.$('auto-switch'), before = ctlModePosts(p).length;
  box.checked = !box.checked;
  const call = { target: box.checked ? 'auto' : 'ask', state: 'flight', since: p.read.length };
  box.fire('change');
  await sleep(10);
  assert.equal(ctlModePosts(p).length, before + 1, 'fixture: the press posts a mode');
  call.post = ctlModePosts(p)[before];
  assert.deepEqual(call.post.body, { mode: call.target }, 'fixture: for the mode the switch now shows');
  return call;
}
// The console's answer to a press, each as §4 and §5 name it. 202 with the number of the mode_request this call opened;
// a refusal (409), an unknown outcome (500), no answer.
async function ctlAnswer(call, how, n) {
  if (how === '202') { call.post.resolve({ sent: true, seq: n }, 202); Object.assign(call, { state: 'accepted', n }); }
  else if (how === 'refused') { call.post.resolve({ error: 'refused', reason: 'mode_change_pending' }, 409); Object.assign(call, { state: 'said', text: CTL.NOTE_PENDING_409 }); }
  else if (how === '500') { call.post.resolve({ error: 'internal' }, 500); Object.assign(call, { state: 'said', text: CTL.NOTE_500 }); }
  else if (how === 'none') { call.post.reject(); Object.assign(call, { state: 'said', text: CTL.NOTE_NO_ANSWER }); }
  else throw new Error(`fixture: no such answer: ${how}`);
  await sleep(10);
}

// What §5 gives a live page (one that has a session, has not ended and has read its first status), as a function of
// the events it has read (C1) and of its own /mode call: the state block, then the table's rows for the switch, the
// composer reason, the mode note and the mode detail's doubt sentence. `known`: the stop or the exit taken from an
// answer before the event (C1, C5). This is the memo's table written out once, so that the cases that walk many
// prefixes and orders can hold every intermediate display to it; the Sentences case below asserts each named state
// with the sentence written beside it, and holds this function to the same.
const MODE_EVENTS = ['mode_request', 'mode_request_closed', 'mode'];
function ctlExpected(events, call = null, known = {}) {
  let stopSaid = known.stop === true, exited = known.exit === true, accepting = null, word = null, lastClose = null, anyRequest = false, doubt = false;
  const open = new Map();
  for (const e of events) {
    if (e.kind === 'accepting') { accepting = e; if (e.value !== true && e.reason === 'stopped') stopSaid = true; }
    else if (e.kind === 'child_exited') exited = true;
    else if (e.kind === 'mode') { word = e.word; doubt = false; }
    else if (e.kind === 'mode_request') { anyRequest = true; open.set(e.request, e); }
    else if (e.kind === 'mode_request_closed') { open.delete(e.request); lastClose = e; if (e.outcome === 'unconfirmed') doubt = true; }
  }
  // pending: a mode_request with no mode_request_closed, the console has not said it stopped, the child has not exited.
  const pending = !stopSaid && !exited && open.size ? [...open.values()].slice(-1)[0] : null;
  // own call: from the POST until it has settled (a refusal, an unknown outcome, nothing, or 202 and read up to its number).
  const usable = call && call.state === 'accepted' && Number.isSafeInteger(call.n) && call.n > 0;
  const accepted = usable && events.length < call.n;
  const unsettled = !!call && (call.state === 'flight' || accepted);
  const want = {};
  want.switchOn = unsettled ? call.target === 'auto' : pending && pending.by === 'owner' ? pending.target === 'auto' : word !== null && word !== 'default';
  want.switchOff = !(word !== null && !exited && !stopSaid && !pending && !unsettled);
  const capped = accepting && accepting.value !== true && accepting.reason === 'memory_cap';
  let reason;
  if (stopSaid) reason = exited ? CTL.EXITED : CTL.STOPPED;
  else if (exited) reason = CTL.EXITED;
  else if (capped) reason = CTL.MEMORY_CAP;
  else if (pending) reason = pending.target !== 'auto' ? CTL.ASKING : pending.by === 'console' ? CTL.AUTO_CONSOLE : CTL.AUTO;
  else if (!accepting) reason = CTL.CONNECTING;
  else if (accepting.value === true) reason = '';
  else if (accepting.reason === 'turn_in_progress') reason = CTL.TURN;
  else if (accepting.reason !== 'mode_unconfirmed') throw new Error(`fixture: no sentence written here for accepting ${accepting.reason}`);
  else if (lastClose && lastClose.outcome === 'confirmed') reason = CTL.NEXT;
  // No request read yet: the page does not know which mode the console asks for first, and names none (2026-11-30 §5).
  else if (!anyRequest) reason = CTL.REST_BARE;
  else reason = unsettled ? CTL.REST_BARE : word === null ? CTL.RESTART : word === 'default' ? CTL.ONLY_AUTO : CTL.RECHOOSE;
  want.reason = [reason, reason === ''];
  // "The send is off": held here to the Send button, the memo's word; the message box beside it is asserted only
  // where the memo says "as today" (after the child's exit).
  const open_ = !stopSaid && !exited && !pending && !!accepting && accepting.value === true;
  want.sendOff = !open_;
  let note = '';
  if (stopSaid) note = '';
  else if (pending) note = pending.by === 'owner' ? CTL.NOTE_ACCEPTED : pending.target === 'auto' ? CTL.NOTE_CONSOLE_AUTO : CTL.NOTE_CONSOLE;
  else if (call && call.state === 'flight') note = CTL.NOTE_SENDING[call.target];
  else if (accepted) note = CTL.NOTE_ACCEPTED;
  else if (call && call.state === 'said' && !events.slice(call.since).some((e) => MODE_EVENTS.includes(e.kind))) note = call.text;
  want.note = [note, note === ''];
  want.badge = word === null ? ['モード: 不明', 'mode-badge unknown'] : word === 'default' ? ['確認あり（default）', 'mode-badge asking'] : [`確認なし（${word}）`, 'mode-badge not-asking'];
  // The doubt sentence, by §5's row with its provisional amendment of 2026-11-29: from a close with outcome unconfirmed
  // until the next mode event, and only while a mode word has been reported. With none reported the mode detail is its
  // first sentence alone, since 「この報告」 would point at a report that does not exist.
  want.doubt = doubt && word !== null;
  return want;
}
// The same surfaces, as the page shows them.
const ctlShown = (p) => ({
  switchOn: p.$('auto-switch').checked, switchOff: p.$('auto-switch').disabled,
  reason: [p.$('reason').textContent, p.$('reason').hidden], sendOff: p.$('send').disabled,
  note: [p.$('mode-note').textContent, p.$('mode-note').hidden],
  badge: [p.$('mode-badge').textContent, p.$('mode-badge').className],
  doubt: p.$('mode-detail').textContent.includes(CTL.DOUBT), detail: p.$('mode-detail').textContent
});
const CTL_SURFACE = { switchOn: 'the switch position (on)', switchOff: 'the switch off (disabled)', reason: 'the composer reason [text, hidden]',
                      sendOff: 'Send off (disabled)', note: 'the mode note [text, hidden]', badge: 'the badge', doubt: 'the doubt sentence in the mode detail' };
function ctlHolds(p, what, call = null, known = {}, keys = Object.keys(CTL_SURFACE)) {
  const shown = ctlShown(p), want = ctlExpected(p.read, call, known);
  for (const key of keys) {
    assert.deepEqual(shown[key], want[key], `${what}: ${CTL_SURFACE[key]}: the page shows ${JSON.stringify(shown[key])}, §5 gives ${JSON.stringify(want[key])}`);
  }
}
function ctlSame(a, b, what, keys) {
  const one = ctlShown(a), other = ctlShown(b);
  for (const key of keys) assert.deepEqual(one[key], other[key], `${what}: ${key}: ${JSON.stringify(one[key])} on the page that lived through the events, ${JSON.stringify(other[key])} on the page that replayed them`);
}

// --- §7 Replay (C1, C5) -----------------------------------------------------

// Event logs as the session writes them, change by change. They include each outcome (confirmed, unconfirmed,
// other_word, child_exited), a request by the console (its first, and one after a mismatch), the start, a child exit
// and a stop.
const CTL_MISMATCH = [CE.mode('auto', 'status'), { kind: 'mode_mismatch', expected: 'default', reported: 'auto' }, CE.request('km-mode-2', 'default', 'console'),
                      CE.accepting('mode_unconfirmed')];
const CTL_LOGS = [
  ['each request confirmed, a switch back to asking, then the console stops', [
    CE.start('km-mode-1'), CE.confirmed('km-mode-1', 'default', 'console'),
    CE.asked('km-mode-2', 'auto'), CE.confirmed('km-mode-2', 'auto', 'owner'),
    CE.asked('km-mode-3', 'default'), [CE.mode('default', 'echo')], CE.confirmed('km-mode-3', 'default', 'owner', 'status'),
    CE.stop()]],
  // No mode is ever reported here, so ctlHolds expects no doubt sentence at any prefix (§5's doubt row as amended
  // 2026-11-29).
  ['the first request unconfirmed (no mode known), then the child exits', [
    CE.start('km-mode-1'), CE.unconfirmed('km-mode-1', 'default', 'console'), CE.exit()]],
  ['an owner\'s request answered with another word, the next unconfirmed, the next open when the child exits, then the console stops', [
    CE.start('km-mode-1'), CE.confirmed('km-mode-1', 'default', 'console'),
    CE.asked('km-mode-2', 'auto'), CE.otherWord('km-mode-2', 'auto', 'owner', 'plan'),
    CE.asked('km-mode-3', 'default', false), CE.unconfirmed('km-mode-3', 'default', 'owner'),
    CE.asked('km-mode-4', 'default', false), CE.exit(['km-mode-4', 'default', 'owner']), CE.stop()]],
  ['an owner\'s request for auto closed unconfirmed from the asking mode, then a report of the asking word', [
    CE.start('km-mode-1'), CE.confirmed('km-mode-1', 'default', 'console'),
    CE.asked('km-mode-2', 'auto'), CE.unconfirmed('km-mode-2', 'auto', 'owner'), [CE.mode('default', 'status')]]],
  ['a mismatch makes the console ask for the asking mode by itself, confirmed by the echo and then the status line', [
    CE.start('km-mode-1'), CE.confirmed('km-mode-1', 'default', 'console'),
    CTL_MISMATCH, [CE.mode('default', 'echo')], CE.confirmed('km-mode-2', 'default', 'console', 'status')]],
  ['the console stops while its first request is open, and the child it ended then exits', [
    CE.start('km-mode-1'), CE.stop(), CE.exit(['km-mode-1', 'default', 'console'], false)]]
];

await collected('control state, Replay: for every prefix of a recorded log that ends where a change of the session ended, a fresh page that replays the prefix shows the same switch, composer reason, mode note, mode detail and badge as the page that received the events one by one, and both show what §5 gives for those events', async () => {
  const KEYS = ['switchOn', 'switchOff', 'reason', 'note', 'detail', 'badge'];
  for (const [name, changes] of CTL_LOGS) {
    const lived = await ctlPage();
    for (let k = 0; k < changes.length; k += 1) {
      for (const event of changes[k]) await lived.emit(event); // one by one: a poll per event
      const what = `${name}, after change ${k + 1} of ${changes.length}`;
      const replayed = await ctlPage();
      await replayed.emit(...changes.slice(0, k + 1).flat()); // the whole prefix in one poll, as a reload reads it
      ctlSame(lived, replayed, what, KEYS);
      ctlHolds(lived, `${what}, the page that lived through it`);
      ctlHolds(replayed, `${what}, the page that replayed it`);
    }
  }
});

await collected('control state, Replay: a page that pressed the switch along the way, its calls settled, shows the same switch position and enabled state, composer reason, mode detail and badge as a fresh page that replays the events and never pressed', async () => {
  const KEYS = ['switchOn', 'switchOff', 'reason', 'detail', 'badge'];
  // One owner request per row, each made by this page's press: the answer's kind, when the 202 arrives (before or
  // after the request's opening is read), and the changes that follow the opening.
  const ROWS = [
    ['confirmed, the 202 before its events', 'before', (r) => [CE.confirmed(r, 'auto', 'owner')]],
    ['confirmed, the 202 after its events', 'after', (r) => [CE.confirmed(r, 'auto', 'owner')]],
    ['unconfirmed, the 202 before its events', 'before', (r) => [CE.unconfirmed(r, 'auto', 'owner')]],
    ['unconfirmed, the 202 after the request closed', 'last', (r) => [CE.unconfirmed(r, 'auto', 'owner')]],
    ['another word, the 202 after its events', 'after', (r) => [CE.otherWord(r, 'auto', 'owner', 'plan')]],
    ['the child exits while the request is open', 'before', (r) => [CE.exit([r, 'auto', 'owner'])]]
  ];
  for (const [name, when, rest] of ROWS) {
    const lived = await ctlLive();
    const call = await ctlPress(lived);
    const opening = lived.read.length + 1; // the number of the mode_request this call opens
    const changes = [CE.asked('km-mode-2', 'auto'), ...rest('km-mode-2')];
    if (when === 'before') await ctlAnswer(call, '202', opening);
    for (let k = 0; k < changes.length; k += 1) {
      for (const event of changes[k]) await lived.emit(event);
      if (when === 'after' && k === 0) await ctlAnswer(call, '202', opening);
      if (when === 'last' && k === changes.length - 1) await ctlAnswer(call, '202', opening);
      if (call.state === 'flight') continue; // compared once the page's calls have settled
      const what = `${name}, after change ${k + 1} of ${changes.length} that followed the press`;
      const replayed = await ctlPage();
      await replayed.emit(...lived.read);
      ctlSame(lived, replayed, what, KEYS);
      ctlHolds(lived, `${what}, the page that pressed`, call);
    }
  }
});

await collected('control state, Replay: where an answer told the page the stop or the exit before its event, the page shows, once that event is read, what a fresh page that replays the events shows', async () => {
  const KEYS = ['switchOn', 'switchOff', 'reason', 'sendOff', 'note', 'detail', 'badge'];
  const TOLD = [
    ['the stop, from the 202 to this page\'s stop', async (p) => { p.$('stop').fire('click'); await sleep(10); ctlPostsTo(p, '/stop')[0].resolve({ stopping: true }, 202); await sleep(10); },
     CE.stop(), CTL.STOPPED],
    ['the stop, from an interrupt refused as stopped', async (p) => { p.$('interrupt').fire('click'); await sleep(10); ctlPostsTo(p, '/interrupt')[0].resolve({ error: 'refused', reason: 'stopped' }, 409); await sleep(10); },
     CE.stop(), CTL.STOPPED],
    ['the exit, from an interrupt refused as child_exited', async (p) => { p.$('interrupt').fire('click'); await sleep(10); ctlPostsTo(p, '/interrupt')[0].resolve({ error: 'refused', reason: 'child_exited' }, 409); await sleep(10); },
     CE.exit(), CTL.EXITED]
  ];
  for (const [what, tell, change, says] of TOLD) {
    const lived = await ctlLive();
    await tell(lived);
    assert.deepEqual(ctlShown(lived).reason, [says, false], `${what}: the page says it before the event`);
    const told = ctlShown(lived);
    for (const event of change) await lived.emit(event);
    for (const key of KEYS) assert.deepEqual(ctlShown(lived)[key], told[key], `${what}: ${key} is the same once the event that says the same is read`);
    const replayed = await ctlPage();
    await replayed.emit(...lived.read);
    ctlSame(lived, replayed, `${what}, the prefix that contains the event`, KEYS);
    assert.deepEqual([lived.$('interrupt').disabled, lived.$('stop').disabled], [replayed.$('interrupt').disabled, replayed.$('stop').disabled],
                     `${what}: the interrupt and the stop are off or on alike on both pages`);
  }
});

await collected('control state, Replay (C5): what was read before child_started stands: a mode reported and a request opened by a line of the child read before it, and the child\'s exit read before it, are not undone by it', async () => {
  // A line of the child handled before start!: an init report makes the console ask for the asking mode (the mismatch
  // path), and start! then opens no second request over that one (C3).
  const LINE_FIRST = [
    [CE.mode('default', 'init'), { kind: 'mode_mismatch', expected: null, reported: 'default' }, CE.request('km-mode-1', 'default', 'console')],
    [CE.started(), CE.accepting('mode_unconfirmed')],
    CE.confirmed('km-mode-1', 'default', 'console')
  ];
  const a = await ctlPage();
  await a.emit(...LINE_FIRST[0]);
  assert.deepEqual(ctlShown(a).badge, ['確認あり（default）', 'mode-badge asking'], 'fixture: the mode is reported before child_started');
  for (const event of LINE_FIRST[1]) await a.emit(event);
  assert.deepEqual(ctlShown(a).badge, ['確認あり（default）', 'mode-badge asking'], 'child_started read after a mode report: the badge still shows the mode reported');
  assert.ok(a.$('mode-detail').textContent.includes('「default」'), `and the mode detail still names it (${a.$('mode-detail').textContent})`);
  ctlHolds(a, 'child_started read after a request was opened: the request is still pending (the console asks for the asking mode)');
  assert.deepEqual(ctlShown(a).note, [CTL.NOTE_CONSOLE, false], 'and the mode note still says the console asks');
  const a2 = await ctlPage();
  await a2.emit(...LINE_FIRST.slice(0, 2).flat());
  ctlSame(a, a2, 'a line of the child before child_started, replayed in one poll', ['switchOn', 'switchOff', 'reason', 'note', 'detail', 'badge']);
  for (const event of LINE_FIRST[2]) await a.emit(event);
  ctlHolds(a, 'the request opened before child_started, confirmed after it');
  assert.deepEqual([a.$('message').disabled, ctlShown(a).note], [false, ['', true]], 'the box opens and the note is empty once that request is confirmed');

  // The child's exit handled before start!: start! then opens no request (C3), and the exit is not undone (C5).
  const EXIT_FIRST = [CE.exit(), [CE.started(), CE.accepting('child_exited')]];
  const b = await ctlPage();
  for (const event of EXIT_FIRST[0]) await b.emit(event);
  const afterExit = { ...ctlShown(b), interrupt: b.$('interrupt').disabled, stop: b.$('stop').disabled };
  assert.deepEqual([afterExit.reason, afterExit.interrupt, afterExit.sendOff], [[CTL.EXITED, false], true, true], 'fixture: the exit is said, and the interrupt and the send are off');
  for (const event of EXIT_FIRST[1]) await b.emit(event);
  assert.deepEqual({ ...ctlShown(b), interrupt: b.$('interrupt').disabled, stop: b.$('stop').disabled }, afterExit,
                   'child_started read after the child\'s exit: the composer still says the exit, and every control is as it was after the exit');
  const b2 = await ctlPage();
  await b2.emit(...EXIT_FIRST.flat());
  ctlSame(b, b2, 'the child\'s exit before child_started, replayed in one poll', ['switchOn', 'switchOff', 'reason', 'note', 'detail', 'badge']);
  assert.equal(b2.$('interrupt').disabled, true, 'and the replayed page has the interrupt off too');
});

// --- §7 Sentences (C1, C2, C3; §5's table) ----------------------------------

await collected('control state, Sentences: for each named state (no request read yet, pending by the console, pending `auto`, pending `default` by the owner, rest with the last report asking, not asking and none, the console having said it stopped, the child having exited) the composer reason and the mode note are the ones §5 names', async () => {
  const says = (p, what, reason, note, more = {}) => {
    const shown = ctlShown(p);
    assert.deepEqual(shown.reason, [reason, reason === ''], `${what}: the composer reason`);
    assert.deepEqual(shown.note, [note, note === ''], `${what}: the mode note`);
    for (const [key, value] of Object.entries(more)) assert.deepEqual(shown[key], value, `${what}: ${CTL_SURFACE[key]}`);
    ctlHolds(p, `${what} (the table as written out in ctlExpected)`);
  };
  const p = await ctlPage();
  await p.emit(CE.started(), CE.accepting('mode_unconfirmed'));
  says(p, 'no mode_request read yet (a poll that ends inside start!)', CTL.REST_BARE, '', { sendOff: true, switchOff: true });
  await p.emit(CE.request('km-mode-1', 'default', 'console'));
  says(p, 'pending by the console', CTL.ASKING, CTL.NOTE_CONSOLE, { sendOff: true, switchOff: true });
  // The default start (2026-11-30 U5): the console's first request is for auto, and both sentences name that target.
  {
    const a = await ctlPage();
    await a.emit(CE.started(), CE.accepting('mode_unconfirmed'), CE.request('km-mode-1', 'auto', 'console'));
    says(a, 'pending `auto` by the console', CTL.AUTO_CONSOLE, CTL.NOTE_CONSOLE_AUTO, { sendOff: true, switchOff: true, switchOn: false });
    await a.emit(...CE.confirmed('km-mode-1', 'auto', 'console'));
    says(a, 'the console\'s request for auto confirmed', '', '', { sendOff: false, switchOff: false, switchOn: true });
  }
  await p.emit(...CE.confirmed('km-mode-1', 'default', 'console'));
  says(p, 'the first request confirmed', '', '', { sendOff: false, switchOff: false, switchOn: false });
  // The owner's requests are opened here by events alone, as another tab of the same console would open them: nothing
  // on this page was pressed, so every sentence is read from the events.
  await p.emit(...CE.asked('km-mode-2', 'auto'));
  says(p, 'pending `auto`', CTL.AUTO, CTL.NOTE_ACCEPTED, { sendOff: true, switchOff: true, switchOn: true });
  await p.emit(...CE.unconfirmed('km-mode-2', 'auto', 'owner'));
  says(p, 'rest, the last report the asking word', CTL.ONLY_AUTO, '', { sendOff: true, switchOff: false, switchOn: false, doubt: true });
  await p.emit(...CE.asked('km-mode-3', 'auto', false));
  says(p, 'pending `auto` again, from rest', CTL.AUTO, CTL.NOTE_ACCEPTED, { sendOff: true, switchOff: true, switchOn: true });
  await p.emit(...CE.otherWord('km-mode-3', 'auto', 'owner', 'plan'));
  says(p, 'rest, the last report not the asking word', CTL.RECHOOSE, '', { sendOff: true, switchOff: false, switchOn: true, doubt: false });
  await p.emit(...CE.asked('km-mode-4', 'default', false));
  says(p, 'pending `default` by the owner', CTL.ASKING, CTL.NOTE_ACCEPTED, { sendOff: true, switchOff: true, switchOn: false });
  await p.emit(CE.mode('default', 'echo'));
  says(p, 'pending `default` by the owner, after the echo while the status line is awaited', CTL.ASKING, CTL.NOTE_ACCEPTED, { sendOff: true, switchOff: true, switchOn: false });
  await p.emit(...CE.confirmed('km-mode-4', 'default', 'owner', 'status'));
  says(p, 'the switch back to asking confirmed', '', '', { sendOff: false, switchOff: false, switchOn: false });

  // No mode reported yet (§5's doubt row as amended 2026-11-29): the mode detail says so and nothing more, with no doubt
  // sentence after it, and N12 in the log still says that the switch was not confirmed.
  const none = await ctlPage();
  await none.emit(...CE.start('km-mode-1'), ...CE.unconfirmed('km-mode-1', 'default', 'console'));
  says(none, 'rest, no mode known', CTL.RESTART, '', { sendOff: true, switchOff: true, badge: ['モード: 不明', 'mode-badge unknown'], doubt: false });
  assert.equal(none.$('mode-detail').textContent, 'まだ Claude Code からモードの報告がありません。', 'rest, no mode known: the mode detail is its first sentence alone');
  assert.ok(none.$('log').querySelectorAll('li.notice').some((li) => li.textContent.includes(CE.N12) && li.textContent.includes('切り替えを Claude Code が受け付けたかどうか、確かめられませんでした。')),
            'rest, no mode known: N12 is in the log and still says the switch was not confirmed');

  const stopped = await ctlLive();
  await stopped.emit(...CE.asked('km-mode-2', 'auto'));
  await stopped.emit(...CE.stop());
  says(stopped, 'the console having said it stopped, a request open', CTL.STOPPED, '', { sendOff: true, switchOff: true });
  assert.deepEqual([stopped.$('interrupt').disabled, stopped.$('stop').disabled], [true, true], 'the console having said it stopped: the interrupt and the stop are off');

  const exited = await ctlLive();
  await exited.emit(...CE.asked('km-mode-2', 'auto'));
  await exited.emit(...CE.exit(['km-mode-2', 'auto', 'owner']));
  says(exited, 'the child having exited, its open request closed by the exit', CTL.EXITED, '', { sendOff: true, switchOff: true });
  assert.deepEqual([exited.$('interrupt').disabled, exited.$('stop').disabled], [true, false], 'the child having exited: the interrupt is off and the stop stays available, as today');
});

await collected('control state, Sentences: a refused or unanswered press while a request is pending changes neither the composer reason nor the mode note, and leaves the pending request\'s target where it was', async () => {
  // The press leaves the page while nothing is pending (the switch is off once a request is); the request the events
  // then show was opened by someone else (another tab's press, or the console after a mismatch), and this page's call
  // is refused, gets a 500, or gets no answer.
  const PENDING = [['by the owner, for auto', CE.asked('km-mode-2', 'auto'), CTL.AUTO, CTL.NOTE_ACCEPTED, true],
                   ['by the console, for the asking mode', CTL_MISMATCH, CTL.ASKING, CTL.NOTE_CONSOLE, true]];
  for (const [by, opening, reason, note, on] of PENDING) {
    for (const how of ['refused', '500', 'none']) {
      const p = await ctlLive();
      const call = await ctlPress(p);
      await p.emit(...opening);
      const what = `a request pending ${by}, this page's press answered: ${how}`;
      const before = ctlShown(p);
      assert.deepEqual([before.reason, before.sendOff], [[reason, false], true], `${what}: fixture: the composer says what is awaited, and the send is off`);
      await ctlAnswer(call, how);
      const after = ctlShown(p);
      assert.deepEqual(after.reason, [reason, false], `${what}: the composer reason is unchanged`);
      assert.deepEqual(after.note, [note, false], `${what}: the mode note says what the events say, not the answer's sentence`);
      assert.equal(after.switchOn, on, `${what}: the switch stands where the pending request and the last report put it`);
      assert.equal(after.switchOff, true, `${what}: and stays off while the request is pending`);
      ctlHolds(p, what, call);
      // The request then closes as confirmed: nothing of the refused press comes back.
      await p.emit(...(by.startsWith('by the owner') ? CE.confirmed('km-mode-2', 'auto', 'owner') : [CE.mode('default', 'echo')]));
      assert.notEqual(ctlShown(p).note[0], call.text, `${what}: after the events moved on, the answer's sentence does not come back`);
      ctlHolds(p, `${what}, after the next change`, call);
    }
  }
});

await collected('control state, Sentences: two requests for the same target are told apart by name: the close of the first leaves a retry for the same target pending, in one poll or several', async () => {
  const FIRST = [...CE.asked('km-mode-2', 'auto'), ...CE.unconfirmed('km-mode-2', 'auto', 'owner')];
  const RETRY = CE.asked('km-mode-3', 'auto', false);
  const pendingAuto = (p, what) => {
    const shown = ctlShown(p);
    assert.deepEqual([shown.reason, shown.note, shown.sendOff, shown.switchOn, shown.switchOff], [[CTL.AUTO, false], [CTL.NOTE_ACCEPTED, false], true, true, true],
                     `${what}: the retry is pending: the composer waits for auto, the note says accepted, the send and the switch are off`);
  };
  const a = await ctlLive();
  for (const event of [...FIRST, ...RETRY]) await a.emit(event);
  pendingAuto(a, 'the first closed unconfirmed, then the retry opened, read one by one');
  const b = await ctlLive();
  await b.emit(...FIRST, ...RETRY);
  pendingAuto(b, 'the same, read in one poll');
  // This test's reading of "told apart by name" (§7; C3: a close "carries the same name"): a close that names a request
  // other than the open one does not end the open one's wait. The session writes no such log (it opens a request only
  // while none is open), so this is the page's side of the rule only.
  const c = await ctlLive();
  await c.emit(...CE.asked('km-mode-3', 'auto'));
  await c.emit(CE.closed('km-mode-2', 'auto', 'owner', 'unconfirmed'));
  pendingAuto(c, 'a close that names another request for the same target');
  await c.emit(...CE.confirmed('km-mode-3', 'auto', 'owner'));
  assert.deepEqual([ctlShown(c).reason, ctlShown(c).sendOff], [['', true], false], 'the close that names the open request ends its wait');
});

await collected('control state, Sentences: the interrupt\'s 202 says 「中断を受け付けました。」, and each of its three refusals says the interrupt\'s own words', async () => {
  // A sentence set inside brackets ends once (design 2026-11-30 §8): no 「。）。」.
  const REFUSALS = [['stopped', '中断できませんでした（コンソールは停止しています）。'],
                    ['child_exited', '中断できませんでした（Claude Code は終了しています）。'],
                    ['not_started', '中断できませんでした（Claude Code がまだ始まっていません）。']];
  const interruptTo = async (p, status, data) => {
    p.$('interrupt').fire('click');
    await sleep(10);
    const posts = ctlPostsTo(p, '/interrupt');
    assert.equal(posts.length, 1, 'fixture: the interrupt is posted');
    posts[0].resolve(data, status);
    await sleep(10);
    return [p.$('send-msg').textContent, p.$('send-msg').hidden];
  };
  assert.deepEqual(await interruptTo(await ctlLive(), 202, { sent: true }), [CTL.INTERRUPT_TAKEN, false], 'a 202: the console handed an interrupt to the writer, and the page says it was accepted');
  for (const [reason, says] of REFUSALS) {
    assert.deepEqual(await interruptTo(await ctlLive(), 409, { error: 'refused', reason }), [says, false], `refused as ${reason}: the interrupt's own words`);
  }
  // Not the mode switch's words (row C3 of the table says 切り替えられません for not_started).
  const notStarted = await interruptTo(await ctlLive(), 409, { error: 'refused', reason: 'not_started' });
  assert.doesNotMatch(notStarted[0], /切り替え/, `refused as not_started: nothing about a switch (${notStarted[0]})`);
});

// The console says it stopped in three ways (C1): the event, the 202 to this page's stop, and a refusal whose reason is
// `stopped`, on any route.
const CTL_STOP_SAID = [
  ['the event', async (p) => { await p.emit(...CE.stop()); }],
  ['the 202 to this page\'s stop', async (p) => { p.$('stop').fire('click'); await sleep(10); ctlPostsTo(p, '/stop').slice(-1)[0].resolve({ stopping: true }, 202); await sleep(10); }],
  ['a refusal of a message as stopped', async (p) => {
    p.$('message').value = 'こんにちは'; p.$('send').fire('click'); await sleep(10);
    ctlPostsTo(p, '/message').slice(-1)[0].resolve({ error: 'not_accepting', reason: 'stopped' }, 409); await sleep(10);
  }],
  ['a refusal of an interrupt as stopped', async (p) => { p.$('interrupt').fire('click'); await sleep(10); ctlPostsTo(p, '/interrupt').slice(-1)[0].resolve({ error: 'refused', reason: 'stopped' }, 409); await sleep(10); }],
  ['a refusal of a mode press as stopped', async (p) => { const call = await ctlPress(p); call.post.resolve({ error: 'refused', reason: 'stopped' }, 409); await sleep(10); }]
];
const ctlControls = (p) => ({ switch: p.$('auto-switch').disabled, send: p.$('send').disabled, interrupt: p.$('interrupt').disabled, stop: p.$('stop').disabled });
const CTL_ALL_OFF = { switch: true, send: true, interrupt: true, stop: true };

await collected('control state, Sentences: once the console has said it stopped, by the event, by the 202 to this page\'s stop or by a refusal whose reason is stopped, the switch, the send, the interrupt and the stop are off, the composer says so and the mode note is empty, also with a mode call in flight; with the child exited as well, the exit is said', async () => {
  for (const [way, say] of CTL_STOP_SAID) {
    const p = await ctlLive();
    await say(p);
    assert.deepEqual(ctlControls(p), CTL_ALL_OFF, `${way}: the switch, the send, the interrupt and the stop are off`);
    assert.deepEqual(ctlShown(p).reason, [CTL.STOPPED, false], `${way}: the composer says the console has stopped`);
    assert.deepEqual(ctlShown(p).note, ['', true], `${way}: the mode note is empty`);
    notEnded(p, `${way}: the console can still be reached, so the page has not ended`);

    // With a mode call in flight when the console says so, and whatever that call is then answered.
    if (way === 'a refusal of a mode press as stopped') continue; // that press is the call
    for (const [late, answerIt] of [['left unanswered', null], ['then refused as stopped', (r) => r.resolve({ error: 'refused', reason: 'stopped' }, 409)],
                                    ['then answered 202', (r) => r.resolve({ sent: true, seq: 999 }, 202)], ['then answered 500', (r) => r.resolve({ error: 'internal' }, 500)],
                                    ['then given no answer', (r) => r.reject()]]) {
      const q = await ctlLive();
      const call = await ctlPress(q);
      assert.deepEqual(ctlShown(q).note, [CTL.NOTE_SENDING.auto, false], `${way}, a mode call in flight: fixture: the note says the press is being sent`);
      await say(q);
      if (answerIt) { answerIt(call.post); await sleep(10); }
      assert.deepEqual(ctlShown(q).note, ['', true], `${way}, a mode call in flight, ${late}: the mode note is empty`);
      assert.deepEqual(ctlControls(q), CTL_ALL_OFF, `${way}, a mode call in flight, ${late}: every control is off`);
      assert.deepEqual(ctlShown(q).reason, [CTL.STOPPED, false], `${way}, a mode call in flight, ${late}: the composer says the console has stopped`);
    }
  }
  // With the child exited as well, the exit is said, whichever was known first and however the stop is known.
  for (const [way, say] of CTL_STOP_SAID.slice(0, 2)) {
    const first = await ctlLive();
    await first.emit(...CE.exit());
    await say(first);
    assert.deepEqual(ctlShown(first).reason, [CTL.EXITED, false], `the child exited, then ${way}: the exit is said`);
    assert.deepEqual(ctlControls(first), CTL_ALL_OFF, `the child exited, then ${way}: every control is off`);
    const then = await ctlLive();
    await say(then);
    await then.emit(...CE.exit(null, false));
    assert.deepEqual(ctlShown(then).reason, [CTL.EXITED, false], `${way}, then the child exited: the exit is said`);
    assert.deepEqual(ctlControls(then), CTL_ALL_OFF, `${way}, then the child exited: every control is off`);
  }
});

await collected('control state, Sentences: a page that knows the stop from a refusal alone ends when the console can no longer be reached', async () => {
  for (const [way, say] of CTL_STOP_SAID.slice(2)) {
    const p = await ctlLive();
    await say(p);
    notEnded(p, `${way}, before any poll fails`);
    await p.failPoll();
    hasEnded(p, `${way}, then a poll that fails`);
    assert.equal(p.$('status-refresh').disabled, true, `${way}, then a poll that fails: the page is an ended one (the status cannot be refreshed)`);
  }
});

await collected('control state, Sentences: the child\'s exit known from a refusal before its event turns the controls off as the event does, and the event read afterwards changes none of them', async () => {
  // "As they are today after the exit's event": the message box is among them.
  const controlsOf = (p) => ({ ...ctlControls(p), message: p.$('message').disabled });
  const byEvent = await ctlLive();
  await byEvent.emit(...CE.exit());
  const controls = controlsOf(byEvent);
  assert.deepEqual(controls, { switch: true, message: true, send: true, interrupt: true, stop: false }, 'fixture: after the exit\'s event the switch, the box, the send and the interrupt are off and the stop is available');
  const REFUSALS = [
    ['a message refused as child_exited', async (p) => {
      p.$('message').value = 'こんにちは'; p.$('send').fire('click'); await sleep(10);
      ctlPostsTo(p, '/message')[0].resolve({ error: 'not_accepting', reason: 'child_exited' }, 409); await sleep(10);
    }],
    ['an interrupt refused as child_exited', async (p) => { p.$('interrupt').fire('click'); await sleep(10); ctlPostsTo(p, '/interrupt')[0].resolve({ error: 'refused', reason: 'child_exited' }, 409); await sleep(10); }],
    ['a mode press refused as child_exited', async (p) => { const call = await ctlPress(p); call.post.resolve({ error: 'refused', reason: 'child_exited' }, 409); await sleep(10); }]
  ];
  for (const [way, refuse] of REFUSALS) {
    const p = await ctlLive();
    await refuse(p);
    assert.deepEqual(controlsOf(p), controls, `${way}, before the exit's event: the controls are as they are after the event`);
    assert.deepEqual(ctlShown(p).reason, [CTL.EXITED, false], `${way}: the composer says that Claude Code exited`);
    assert.ok(!saysInView(p, CTL.STOPPED), `${way}: nothing says the console stopped`);
    const before = { controls: controlsOf(p), shown: ctlShown(p) };
    await p.emit(...CE.exit());
    assert.deepEqual({ controls: controlsOf(p), shown: ctlShown(p) }, before, `${way}: the exit's event, read afterwards, changes neither the controls nor what the mode surfaces say`);
    await p.failPoll();
    notEnded(p, `${way}, then a poll that fails: the exit does not end the page`);
    lostConnection(p, `${way}, then a poll that fails`);
  }
});

await collected('control state, Sentences: with memory_cap as the last accepting read, its sentence is said whatever the request events say, with a request pending, with request events read after it, and after a confirming close', async () => {
  const CAP = CE.accepting('memory_cap');
  const capped = (p, what) => {
    assert.deepEqual(ctlShown(p).reason, [CTL.MEMORY_CAP, false], `${what}: the composer says the memory limit`);
    assert.deepEqual(ctlShown(p).sendOff, true, `${what}: and nothing can be sent`);
  };
  // A request pending when the limit is reached.
  const a = await ctlLive();
  await a.emit(...CE.asked('km-mode-2', 'auto'));
  await a.emit(CAP);
  capped(a, 'a request pending, then memory_cap');
  // Request events after it: the owner's request is opened and closes as confirmed, and no accepting event follows,
  // since the session's reason is still memory_cap.
  const b = await ctlLive();
  await b.emit(CAP);
  capped(b, 'memory_cap, nothing pending');
  await b.emit(CE.request('km-mode-2', 'auto', 'owner'));
  capped(b, 'memory_cap, then a request opened');
  await b.emit(CE.mode('auto', 'echo'), CE.closed('km-mode-2', 'auto', 'owner', 'confirmed'));
  capped(b, 'memory_cap, then that request closed as confirmed (never 「コンソールからの次の知らせを待っています。」)');
  await b.emit(CE.request('km-mode-3', 'default', 'owner'), CE.notice(CE.N12), CE.closed('km-mode-3', 'default', 'owner', 'unconfirmed'));
  capped(b, 'memory_cap, then a request closed unconfirmed');
});

await collected('control state, Sentences: at rest with an own call unsettled the composer gives no advice about the switch, which is off; once the call settles the advice is back', async () => {
  const REST = [...CE.asked('km-mode-2', 'auto'), ...CE.unconfirmed('km-mode-2', 'auto', 'owner')];
  for (const how of ['202', 'refused', '500', 'none']) {
    const p = await ctlLive();
    await p.emit(...REST);
    assert.deepEqual(ctlShown(p).reason, [CTL.ONLY_AUTO, false], `${how}: at rest with the asking word reported and no call of this page's, the composer says what the switch can do`);
    const call = await ctlPress(p);
    assert.deepEqual(ctlShown(p).reason, [CTL.REST_BARE, false], `${how}: the call in flight: 「モードが確かめられるまで、会話は送れません。」 with no advice`);
    assert.deepEqual([ctlShown(p).note, ctlShown(p).switchOff, ctlShown(p).switchOn], [[CTL.NOTE_SENDING.auto, false], true, true],
                     `${how}: the note says what the call is doing, and the switch stands as pressed and off`);
    if (how === '202') {
      const opening = p.read.length + 1;
      await ctlAnswer(call, '202', opening);
      assert.deepEqual(ctlShown(p).reason, [CTL.REST_BARE, false], '202, not read up to yet: still no advice');
      assert.deepEqual([ctlShown(p).note, ctlShown(p).switchOff, ctlShown(p).switchOn], [[CTL.NOTE_ACCEPTED, false], true, true], '202, not read up to yet: the accepted sentence, the switch as pressed and off');
      await p.emit(...CE.asked('km-mode-3', 'auto', false));
      assert.deepEqual(ctlShown(p).reason, [CTL.AUTO, false], '202, read up to: the request is pending, and the composer says what is awaited');
    } else {
      await ctlAnswer(call, how);
      assert.deepEqual(ctlShown(p).reason, [CTL.ONLY_AUTO, false], `${how}: the call settled: the advice is back`);
      assert.deepEqual([ctlShown(p).note, ctlShown(p).switchOff, ctlShown(p).switchOn], [[call.text, false], false, false],
                       `${how}: the note says today's sentence for that answer, and the switch is back at the last reported mode and can be pressed`);
      // That sentence stands until a mode event is read, or the owner presses again.
      const again = await ctlLive();
      await again.emit(...REST);
      const second = await ctlPress(again);
      await ctlAnswer(second, how);
      const third = await ctlPress(again);
      assert.deepEqual(ctlShown(again).note, [CTL.NOTE_SENDING.auto, false], `${how}: the owner presses again: the note says the new call is being sent`);
      ctlHolds(again, `${how}: the owner presses again`, third);
      await p.emit(CE.mode('default', 'status'));
      assert.deepEqual(ctlShown(p).note, ['', true], `${how}: a mode report read after the answer: the answer's sentence is gone`);
    }
    ctlHolds(p, `${how}: at the end`, call);
  }
});

await collected('control state, Sentences: a message refused with mode_unconfirmed shows, after its lead, the composer\'s sentence of that moment', async () => {
  const LEAD = '送れませんでした: '; // console.html, send()
  // The message leaves the page while messages are accepted; the events then move the state, and the console refuses it.
  const STATES = [['a request for auto pending', [CE.asked('km-mode-2', 'auto')], CTL.AUTO],
                  ['the console\'s request for the asking mode pending', [CTL_MISMATCH], CTL.ASKING],
                  ['rest, the asking word reported', [CE.asked('km-mode-2', 'auto'), CE.unconfirmed('km-mode-2', 'auto', 'owner')], CTL.ONLY_AUTO],
                  ['rest, another word reported', [CE.asked('km-mode-2', 'auto'), CE.otherWord('km-mode-2', 'auto', 'owner', 'plan')], CTL.RECHOOSE]];
  for (const [what, changes, sentence] of STATES) {
    const p = await ctlLive();
    p.$('message').value = 'こんにちは';
    p.$('send').fire('click');
    await sleep(10);
    assert.equal(ctlPostsTo(p, '/message').length, 1, `${what}: fixture: the message is posted`);
    for (const change of changes) await p.emit(...change);
    assert.deepEqual(ctlShown(p).reason, [sentence, false], `${what}: the composer's sentence of that moment`);
    ctlPostsTo(p, '/message')[0].resolve({ error: 'not_accepting', reason: 'mode_unconfirmed' }, 409);
    await sleep(10);
    assert.deepEqual([p.$('send-msg').textContent, p.$('send-msg').hidden], [LEAD + sentence, false], `${what}: the refused message says the same sentence after its lead`);
    assert.equal(p.$('message').value, 'こんにちは', `${what}: and the typed text stays in the box`);
  }
});

// --- §7 Orders (C1, C3) -----------------------------------------------------

// One owner request to auto, made by this page's press. The four things the events say about it, in each order the
// log can hold them (the opening first, the answer before the close), and the console's answer to the POST at each
// place among them. Each event is read in a poll of its own, so every intermediate display is seen. An answer that does
// not confirm (not a success, or no mode word) has no event of its own before the close: Session#on_mode_answer closes
// the request, then says N12. So for unconfirmed E is empty and N12 follows the close (as the other word's notice does),
// and its orders differ only in where the status report falls.
const CTL_R = 'km-mode-2';
const CTL_OUTCOMES = {
  confirmed: { E: () => CE.mode('auto', 'echo'), C: () => CE.closed(CTL_R, 'auto', 'owner', 'confirmed'), after: () => [CE.accepting(null)] },
  unconfirmed: { E: null, C: () => CE.closed(CTL_R, 'auto', 'owner', 'unconfirmed'), after: () => [CE.notice(CE.N12)] },
  other_word: { E: () => CE.mode('plan', 'echo'), C: () => CE.closed(CTL_R, 'auto', 'owner', 'other_word', 'plan'),
                after: () => [CE.notice('Claude Code reported mode plan after the console asked for auto; messages wait until a mode is confirmed.')] }
};
const CTL_EVENT_ORDERS = [['Q', 'S', 'E', 'C'], ['Q', 'E', 'S', 'C'], ['Q', 'E', 'C', 'S']];
// => the steps of one order: each is the answer to the POST ('A') or one event, with the name of the thing it is.
function ctlOrder(outcome, order, answerAt) {
  const o = CTL_OUTCOMES[outcome];
  const things = { Q: () => [CE.request(CTL_R, 'auto', 'owner'), CE.accepting('mode_unconfirmed')], S: () => [CE.mode('auto', 'status')], E: () => (o.E ? [o.E()] : []), C: () => [o.C(), ...o.after()] };
  const steps = [];
  order.forEach((name, i) => {
    if (i === answerAt) steps.push({ name: 'A' });
    things[name]().forEach((event, j) => steps.push({ name: j === 0 ? name : `${name}+`, event }));
  });
  if (answerAt === order.length) steps.push({ name: 'A' });
  return steps;
}
// Walks one order on a fresh page and holds every display to §5. => the page, at the end.
async function ctlWalk(outcome, order, answerAt, answer) {
  const p = await ctlLive();
  const steps = ctlOrder(outcome, order, answerAt);
  const label = `${outcome}, ${steps.map((s) => s.name).filter((n) => !n.endsWith('+')).join(' ')}${answer === '202' ? '' : ` (A: ${answer} in place of the 202)`}`;
  const call = await ctlPress(p);
  const opening = p.read.length + 1 + steps.filter((s) => s.event).findIndex((s) => s.name === 'Q'); // the number of this call's mode_request
  ctlHolds(p, `${label}: the press in flight`, call);
  let opened_ = false, closed_ = false;
  for (let i = 0; i < steps.length; i += 1) {
    const step = steps[i];
    if (step.event) await p.emit(step.event);
    else await ctlAnswer(call, answer, opening);
    if (step.name === 'Q') opened_ = true;
    if (step.name === 'C') closed_ = true;
    const at = `${label}: after step ${i + 1} (${step.name})`;
    const shown = ctlShown(p);
    if (opened_ && !closed_) {
      assert.deepEqual([shown.reason, shown.sendOff], [[CTL.AUTO, false], true], `${at}: the request is open: the composer says auto is awaited, and the send is off`);
      assert.deepEqual([shown.note, shown.switchOn, shown.switchOff], [[CTL.NOTE_ACCEPTED, false], true, true], `${at}: the request is open: the note says accepted, and the switch shows its target and is off`);
    }
    if (closed_) {
      assert.notEqual(shown.reason[0], CTL.AUTO, `${at}: the request has closed: nothing says it is awaited`);
      assert.notEqual(shown.note[0], CTL.NOTE_ACCEPTED, `${at}: the request has closed: the note does not say it is accepted and awaited`);
    }
    if (opened_ && call.state === 'said') assert.notEqual(shown.note[0], call.text, `${at}: the events moved on: the answer's note is not kept (${shown.note[0]})`);
    ctlHolds(p, at, call);
  }
  return p;
}
const ctlEveryOrder = () => CTL_EVENT_ORDERS.flatMap((order) => [0, 1, 2, 3, 4].map((answerAt) => [order, answerAt]));

await collected('control state, Orders: one owner request to auto, confirmed: in every order of the 202, mode_request, a status report of the target, Claude Code\'s answer and mode_request_closed, the request is shown as pending and the send is off from its opening to its close, and the display ends with auto confirmed and nothing awaited', async () => {
  for (const [order, answerAt] of ctlEveryOrder()) {
    const p = await ctlWalk('confirmed', order, answerAt, '202');
    const end = ctlShown(p);
    assert.deepEqual({ reason: end.reason, note: end.note, sendOff: end.sendOff, switchOn: end.switchOn, switchOff: end.switchOff, badge: end.badge },
                     { reason: ['', true], note: ['', true], sendOff: false, switchOn: true, switchOff: false, badge: ['確認なし（auto）', 'mode-badge not-asking'] },
                     `confirmed, ${order.join(' ')}, the 202 at place ${answerAt}: at the end auto is confirmed, messages are accepted, and the note is empty`);
  }
});

for (const outcome of ['unconfirmed', 'other_word']) {
  await collected(`control state, Orders: one owner request to auto, closed as ${outcome}: in every order, also with the events passing the 202 entirely and with a refusal, a 500 and no answer in place of the 202, the display ends at rest as §5 names it, and no intermediate display says the closed request is awaited or keeps an answer's note after the events moved on`, async () => {
    for (const answer of ['202', 'refused', '500', 'none']) {
      for (const [order, answerAt] of ctlEveryOrder()) {
        const p = await ctlWalk(outcome, order, answerAt, answer);
        const end = ctlShown(p), what = `${outcome}, ${order.join(' ')}, the answer (${answer}) at place ${answerAt}`;
        // Every order holds a report of auto or of plan after the asking word, so the last report is not the asking word.
        assert.deepEqual({ reason: end.reason, note: end.note, sendOff: end.sendOff, switchOn: end.switchOn, switchOff: end.switchOff },
                         { reason: [CTL.RECHOOSE, false], note: ['', true], sendOff: true, switchOn: true, switchOff: false },
                         `${what}: at the end the console asks for nothing: the composer says the switch can choose again, the note is empty, and the switch can be pressed`);
        // The doubt sentence stands from an unconfirmed close until the next mode event (here only when the status report came before it).
        assert.equal(end.doubt, outcome === 'unconfirmed' && order.indexOf('S') < order.indexOf('C'), `${what}: the doubt sentence in the mode detail`);
      }
    }
  });
}

await collected('control state, Orders: a switch back to asking, in the order the session confirms today (the answer, then the status report): the request is still pending between the two, and closes as confirmed with the report', async () => {
  const p = await ctlLive();
  let call = await ctlPress(p);
  await ctlAnswer(call, '202', p.read.length + 1);
  await p.emit(...CE.asked('km-mode-2', 'auto'));
  await p.emit(...CE.confirmed('km-mode-2', 'auto', 'owner'));
  ctlHolds(p, 'fixture: auto confirmed', call);
  call = await ctlPress(p);
  assert.equal(call.target, 'ask', 'fixture: the press asks for the asking mode');
  await ctlAnswer(call, '202', p.read.length + 1);
  for (const event of CE.asked('km-mode-3', 'default')) await p.emit(event);
  const pending = (what) => {
    const shown = ctlShown(p);
    assert.deepEqual([shown.reason, shown.sendOff, shown.note, shown.switchOn, shown.switchOff], [[CTL.ASKING, false], true, [CTL.NOTE_ACCEPTED, false], false, true],
                     `${what}: the request is pending: the composer waits for 「確認あり」, the send is off, the note says accepted, the switch shows asking and is off`);
    ctlHolds(p, what, call);
  };
  pending('the request opened');
  await p.emit(CE.mode('default', 'echo'));
  pending('after Claude Code\'s answer, before the status report');
  assert.deepEqual(ctlShown(p).badge, ['確認あり（default）', 'mode-badge asking'], 'the badge follows the answer\'s report meanwhile');
  for (const event of CE.confirmed('km-mode-3', 'default', 'owner', 'status')) await p.emit(event);
  assert.deepEqual([ctlShown(p).reason, ctlShown(p).sendOff, ctlShown(p).note, ctlShown(p).switchOff], [['', true], false, ['', true], false],
                   'after the status report the request has closed as confirmed: messages are accepted and the note is empty');
  ctlHolds(p, 'after the status report', call);
});

await collected('control state, Orders: a poll that ends between a confirming close and its accepting shows 「コンソールからの次の知らせを待っています。」, not a wait for the closed request', async () => {
  for (const [what, opening, close, wait] of [
    ['the owner\'s request for auto', CE.asked('km-mode-2', 'auto'), CE.confirmed('km-mode-2', 'auto', 'owner'), CTL.AUTO],
    ['the console\'s first request', null, null, CTL.ASKING]]) {
    const p = opening ? await ctlLive() : await ctlPage();
    const changes = opening ? [opening, close] : [CE.start('km-mode-1'), CE.confirmed('km-mode-1', 'default', 'console')];
    await p.emit(...changes[0]);
    assert.deepEqual(ctlShown(p).reason, [wait, false], `${what}: while the request is open the composer says what is awaited`);
    await p.emit(...changes[1].slice(0, 2)); // the report and the close; the poll ends before accepting
    const shown = ctlShown(p);
    assert.deepEqual(shown.reason, [CTL.NEXT, false], `${what}: between the confirming close and its accepting the composer waits for the console's next word`);
    assert.deepEqual([shown.sendOff, shown.note], [true, ['', true]], `${what}: nothing can be sent yet, and the mode note is empty`);
    ctlHolds(p, `${what}: between the confirming close and its accepting`);
    await p.emit(...changes[1].slice(2));
    assert.deepEqual([ctlShown(p).reason, ctlShown(p).sendOff], [['', true], false], `${what}: the accepting that ends the change opens the box`);
  }
});

await collected('control state, Orders: a poll that ends between a request\'s opening and its accepting shows the request as pending and the send off, although the last accepting read says true', async () => {
  for (const [what, opening, reason, note] of [['the owner\'s request for auto', CE.asked('km-mode-2', 'auto'), CTL.AUTO, CTL.NOTE_ACCEPTED],
                                              ['the console\'s request after a mismatch', CTL_MISMATCH.slice(0, 4), CTL.ASKING, CTL.NOTE_CONSOLE]]) {
    const p = await ctlLive();
    await p.emit(...opening.slice(0, -1)); // up to the opening; the poll ends before the accepting that follows it
    assert.equal(p.read.filter((e) => e.kind === 'accepting').slice(-1)[0].value, true, `${what}: fixture: the last accepting read says true`);
    const shown = ctlShown(p);
    assert.deepEqual([shown.sendOff, shown.reason], [true, [reason, false]], `${what}: the send is off and the composer says what is awaited`);
    assert.deepEqual([shown.note, shown.switchOff], [[note, false], true], `${what}: the mode note says the request is open, and the switch is off`);
    ctlHolds(p, `${what}: between the opening and its accepting`);
    await p.emit(...opening.slice(-1));
    assert.deepEqual([ctlShown(p).sendOff, ctlShown(p).reason], [true, [reason, false]], `${what}: the accepting that follows changes nothing shown`);
  }
});

await collected('control state, Orders: from a mode_request to its close the request is shown as pending and the send is off, whatever `mode` reports arrive in between, the target\'s included', async () => {
  const REPORTS = [CE.mode('auto', 'status'), CE.mode('default', 'status'), CE.mode('plan', 'status'), CE.mode('auto', 'echo'), CE.mode('default', 'echo')];
  for (const [what, live, opening, reason, note, position] of [
    ['the owner\'s request for auto', true, CE.asked('km-mode-2', 'auto'), CTL.AUTO, CTL.NOTE_ACCEPTED, () => true],
    ['the console\'s first request', false, CE.start('km-mode-1'), CTL.ASKING, CTL.NOTE_CONSOLE, (word) => word !== 'default']]) {
    const p = live ? await ctlLive() : await ctlPage();
    await p.emit(...opening);
    for (const report of REPORTS) {
      await p.emit(report);
      const shown = ctlShown(p), at = `${what}, then a report of ${report.word} (${report.source})`;
      assert.deepEqual([shown.reason, shown.sendOff], [[reason, false], true], `${at}: the request is still pending: the composer says what is awaited, and the send is off`);
      assert.deepEqual([shown.note, shown.switchOff], [[note, false], true], `${at}: the mode note still says the request is open, and the switch is off`);
      assert.equal(shown.switchOn, position(report.word), `${at}: the switch stands at the owner's target, or for the console's request at the last reported mode`);
      assert.ok(shown.badge[0].includes(`（${report.word}）`), `${at}: the badge follows the report (${shown.badge[0]})`);
      ctlHolds(p, at);
    }
  }
});

// --- §5's state block: the 202's number, and a call that gets no answer -----

await collected('control state, own call: a /mode 202 whose number the page has already read, or that carries no usable number, settles the call at once: the switch and the note are what the events alone give', async () => {
  // Already read: the request's opening, or its opening and its close, reached the page before the 202.
  const a = await ctlLive();
  let call = await ctlPress(a);
  const opening = a.read.length + 1;
  await a.emit(...CE.asked('km-mode-2', 'auto'));
  await ctlAnswer(call, '202', opening);
  assert.deepEqual([ctlShown(a).note, ctlShown(a).switchOff], [[CTL.NOTE_ACCEPTED, false], true], 'the opening read before the 202: the request is pending, as the events say');
  ctlHolds(a, 'the opening read before the 202', call);
  const b = await ctlLive();
  call = await ctlPress(b);
  const opened_ = b.read.length + 1;
  await b.emit(...CE.asked('km-mode-2', 'auto'), ...CE.unconfirmed('km-mode-2', 'auto', 'owner'));
  await ctlAnswer(call, '202', opened_);
  assert.deepEqual([ctlShown(b).note, ctlShown(b).switchOn, ctlShown(b).switchOff, ctlShown(b).reason], [['', true], false, false, [CTL.ONLY_AUTO, false]],
                   'the request opened and closed before the 202: the 202 settles the call at once, no note says it was accepted, and the switch is back at the last reported mode and can be pressed');
  ctlHolds(b, 'the request opened and closed before the 202', call);
  // No usable number: the call settles at once, and nothing is shown as pending until the events say so.
  for (const [what, body] of [['no seq', { sent: true }], ['a seq that is a string', { sent: true, seq: '7' }], ['a seq of 0', { sent: true, seq: 0 }],
                              ['a negative seq', { sent: true, seq: -3 }], ['a fractional seq', { sent: true, seq: 7.5 }], ['a null seq', { sent: true, seq: null }],
                              ['no body', undefined]]) {
    const p = await ctlLive();
    const pressed = await ctlPress(p);
    pressed.post.resolve(body, 202);
    Object.assign(pressed, { state: 'accepted', n: null });
    await sleep(10);
    const shown = ctlShown(p);
    assert.deepEqual([shown.switchOn, shown.switchOff], [false, false], `a 202 with ${what}: the call has settled: the switch is back at the last reported mode and can be pressed`);
    assert.deepEqual(shown.note, ['', true], `a 202 with ${what}: no request is read, so the note says nothing is under way`);
    assert.deepEqual([shown.reason, shown.sendOff], [['', true], false], `a 202 with ${what}: and the composer follows the events, which still accept messages`);
    ctlHolds(p, `a 202 with ${what}`, pressed);
    await p.emit(...CE.asked('km-mode-2', 'auto'));
    ctlHolds(p, `a 202 with ${what}, then the request's opening is read`, pressed);
    assert.deepEqual(ctlShown(p).note, [CTL.NOTE_ACCEPTED, false], `a 202 with ${what}: once the events show the request, the note says it was accepted`);
  }
});

await collected('control state, own call: a /mode 202 whose number is not read yet keeps the switch as pressed and off, with the accepted sentence, until the page reads up to it; while the events cannot be read the page says it is reconnecting, and the stop stays available', async () => {
  const p = await ctlLive();
  const call = await ctlPress(p);
  const opening = p.read.length + 1;
  await ctlAnswer(call, '202', opening);
  const held = (what) => {
    const shown = ctlShown(p);
    assert.deepEqual([shown.switchOn, shown.switchOff, shown.note], [true, true, [CTL.NOTE_ACCEPTED, false]], `${what}: the switch stands as pressed and off, and the note says accepted`);
    assert.equal(p.$('stop').disabled, false, `${what}: the stop stays available`);
  };
  held('answered 202, its number not read');
  assert.deepEqual([ctlShown(p).reason, ctlShown(p).sendOff], [['', true], false], 'no sentence is derived from the press: the composer follows the events, which still accept messages');
  ctlHolds(p, 'answered 202, its number not read', call);
  await p.emit(CE.notice('Claude Code: an unrelated notice'));
  // Settling takes one comparison and no matching (§10): the page has read up to the number, whatever event carries it.
  // (A console never writes this log: the number a 202 names is its own mode_request's.)
  assert.equal(p.read.length, opening, 'fixture: the page has now read up to the number the 202 named');
  assert.deepEqual([ctlShown(p).switchOn, ctlShown(p).switchOff, ctlShown(p).note], [false, false, ['', true]],
                   'read up to the number: the call has settled, the switch is back where the events put it and can be pressed, and the note is empty');
  ctlHolds(p, 'read up to the number', call);

  const q = await ctlLive();
  const pressed = await ctlPress(q);
  await ctlAnswer(pressed, '202', q.read.length + 1);
  await q.failPoll();
  lostConnection(q, 'the events cannot be read');
  const shown = ctlShown(q);
  assert.deepEqual([shown.switchOn, shown.switchOff, shown.note], [true, true, [CTL.NOTE_ACCEPTED, false]], 'while the events cannot be read: the switch stays as pressed and off');
  assert.equal(q.$('stop').disabled, false, 'while the events cannot be read: the stop stays available');
  notEnded(q, 'while the events cannot be read');
  await sleep(1100); // the page polls again a second after a failed poll
  await q.emit(...CE.asked('km-mode-2', 'auto'), ...CE.confirmed('km-mode-2', 'auto', 'owner'));
  assert.deepEqual([ctlShown(q).switchOn, ctlShown(q).switchOff, ctlShown(q).note], [true, false, ['', true]],
                   'once the page reads up to the number (here past the request\'s close): the call has settled, the switch shows auto as reported and can be pressed');
  ctlHolds(q, 'once the page reads up to the number', pressed);
});

await collected('control state, own call: a control call that gets no answer is given up after a fixed time as no answer: the mode press, the interrupt and the stop then say today\'s no-answer sentences, and the switch and the stop can be pressed again', async () => {
  const INTERRUPT_NONE = 'コンソールから返事がありませんでした。中断が届いたかどうかは分かりません。応答が止まったかどうか、上の会話の欄で確かめてください。'; // console.html, interrupt()
  // The time itself is the implementation's (§9: longer than 20 s); every timer the page has set is run here in its place.
  const giveUp = async (p) => { p.runTimers(); await sleep(15); };
  const m = await ctlLive();
  await ctlPress(m);
  await giveUp(m);
  assert.deepEqual(ctlShown(m).note, [CTL.NOTE_NO_ANSWER, false], 'a mode press never answered: after the time, the note says no answer came');
  assert.deepEqual([ctlShown(m).switchOn, ctlShown(m).switchOff], [false, false], 'and the call has settled: the switch is back at the last reported mode and can be pressed');

  const i = await ctlLive();
  i.$('interrupt').fire('click');
  await sleep(10);
  assert.equal(ctlPostsTo(i, '/interrupt').length, 1, 'fixture: the interrupt is posted');
  await giveUp(i);
  assert.deepEqual([i.$('send-msg').textContent, i.$('send-msg').hidden], [INTERRUPT_NONE, false], 'an interrupt never answered: after the time, its line says no answer came');

  const s = await ctlLive();
  s.$('stop').fire('click');
  await sleep(10);
  assert.equal(stopPosts(s).length, 1, 'fixture: the stop is posted');
  await giveUp(s);
  assert.deepEqual([s.$('send-msg').textContent, s.$('send-msg').hidden], [STOP_UNANSWERED, false], 'a stop never answered: after the time, its line says no answer came and that whether the console stopped is unknown');
  assert.equal(s.$('stop').disabled, false, 'and the stop is available again');
  notEnded(s, 'a stop given up as no answer');
});

// --- §7 Closing (C4; §5 "The closing" and its table) ------------------------

// Today's gate sentences (console.html, GATES), which the gate keeps.
const CTL_GATE = {
  ended: 'コンソールは停止しました。続けるには、ターミナルでコンソールを起動し直し、表示された URL を開いてください。',
  lost: 'この画面の接続は無効になりました（新しい URL が発行されたか、コンソールが起動し直しました）。ターミナルで Enter を押して新しい URL を表示し、それを開いてください。'
};
// The two closings. Ended: the console said it stopped, and can no longer be reached. Lost: a call is answered 403
// (here the events poll, unless a case says otherwise).
async function ctlEnd(p) { await p.emit(...CE.stop()); await p.failPoll(); }
async function ctlEndByOwnStop(p) { // the stop known from the 202 alone: no event of the stop is read, so request boxes stand
  p.$('stop').fire('click');
  await sleep(10);
  stopPosts(p).slice(-1)[0].resolve({ stopping: true }, 202);
  await sleep(10);
  await p.failPoll();
}
async function ctlLose(p) {
  for (let i = 0; i < 50 && !p.polls.length; i += 1) await sleep(5);
  const poll = p.polls.shift();
  assert.ok(poll, 'fixture: the page is polling for events');
  poll.answer(403, { error: 'forbidden' });
  await sleep(10);
}
const ctlIsEnded = (p, what) => hasEnded(p, what);
const ctlIsLost = (p, what) => assert.deepEqual([p.$('conn').textContent, p.$('gate').hidden, p.$('gate').textContent.startsWith(CTL_GATE.lost)], ['接続は無効です', false, true],
                                                `${what}: fixture: the page lost its session and says so`);
const CTL_CLOSINGS = [['ended', ctlEnd, ctlIsEnded], ['lost', ctlLose, ctlIsLost]];
const ctlText = (p, id) => [p.$(id).textContent, p.$(id).hidden];
// Everything an owner can observe on the page: the title, and for every element its text, class, whether it is hidden,
// disabled or checked, its value, its image and its attributes. `mask`: elements left out (the slot of a call).
// An element the stand-in made on first look-up and that shows nothing is left out, since looking one up is not a change.
function ctlSnapshot(p, mask = []) {
  let top = p.$('conn');
  while (top.parentNode) top = top.parentNode;
  const blank = (n) => n.tagName !== '#TEXT' && !n.children.length && !n.own && !n.hidden && !n.disabled && !n.checked && !n.className && !n.fieldValue && !n.src && !Object.keys(n.attrs).length;
  const one = (n) => (mask.includes(n) ? ['(the slot of the call)'] :
    [n.tagName, n.id, n.className, n.hidden, n.disabled, n.checked, n.tagName === 'SELECT' ? n.value : n.fieldValue, n.own, n.src || '', n.alt || '',
     JSON.stringify(n.attrs), n.children.filter((c) => !blank(c)).map(one)]);
  return JSON.stringify([p.doc.title, one(top)]);
}
// Where two snapshots differ, in words short enough for a failure's first line.
function ctlDiff(before, after) {
  if (before === after) return null;
  let i = 0;
  while (i < before.length && before[i] === after[i]) i += 1;
  return `before: …${before.slice(Math.max(0, i - 60), i + 80)}… after: …${after.slice(Math.max(0, i - 60), i + 80)}…`;
}
const ctlUnchanged = (p, before, what, mask = []) => { const d = ctlDiff(before, ctlSnapshot(p, mask)); assert.equal(d, null, `${what}: the page changed (${d})`); };
// A permission request and its box: the row of its answer, and its two buttons.
const ctlRequest = (id) => ({ kind: 'permission_request', request_id: id, tool_name: 'Bash', tool_use_id: `t-${id}`, input: { command: `echo ${id}` }, exact: true });
function ctlBoxes(p) {
  return p.$('pending-list').children.map((card) => { const [msg, allow, deny] = card.children[card.children.length - 1].children; return { card, msg, allow, deny }; });
}
const CTL_BOX = { SENDING: '許可を送っています…', TAKEN: '許可を送りました。反映を待っています。', // console.html, answer()
                  NO_ANSWER: 'コンソールから返事がありませんでした。答えが届いたかどうかは分かりません。届いていれば、この依頼はまもなく閉じます。閉じなければ、もう一度押せます。',
                  EXITED: 'Claude Code は終了しています。' };

await collected('control state, Closing: at an ended page each cell of §5\'s table: the mode note and the send message are empty, a request box\'s message that says how its answer ended is still there and one that says sending is emptied, the switch is where the events alone put it, and every text that said 「読み込んでいます…」 says 「読み込みは終わっていません。」', async () => {
  // The mode note: a refused press's sentence stands on the live page, and is empty once the page has ended.
  const m = await ctlLive();
  const call = await ctlPress(m);
  await ctlAnswer(call, 'refused');
  assert.deepEqual(ctlText(m, 'mode-note'), [call.text, false], 'fixture: the refused press\'s sentence stands on the live page');
  await ctlEnd(m);
  ctlIsEnded(m, 'a refused press, then the end');
  assert.deepEqual(ctlText(m, 'mode-note'), ['', true], 'ended: the mode note is empty');
  assert.deepEqual(ctlText(m, 'reason'), [CTL.STOPPED, false], 'ended: the composer says the console has stopped, as today');
  assert.deepEqual([m.$('auto-switch').checked, m.$('auto-switch').disabled], [false, true], 'ended: the switch is where the events alone put it (the asking mode reported), and off');

  // The send message: the interrupt's and a refused send's words are emptied, as today's end empties it.
  for (const [what, write, says] of [
    ['an interrupt the console took', async (p) => { p.$('interrupt').fire('click'); await sleep(10); ctlPostsTo(p, '/interrupt')[0].resolve({ sent: true }, 202); await sleep(10); }, CTL.INTERRUPT_TAKEN],
    ['a send with an unknown outcome', async (p) => { p.$('message').value = 'こんにちは'; p.$('send').fire('click'); await sleep(10); ctlPostsTo(p, '/message')[0].resolve({ error: 'internal' }, 500); await sleep(10); },
     '会話が届いたかどうか分かりません（500）。送り直す前に、上の会話の欄にいまの会話が出ているか確かめてください。']]) {
    const p = await ctlLive();
    await write(p);
    assert.deepEqual(ctlText(p, 'send-msg'), [says, false], `${what}: fixture: its words stand on the live page`);
    await ctlEnd(p);
    assert.deepEqual(ctlText(p, 'send-msg'), ['', true], `${what}, then the end: the send message is emptied`);
  }
  // The page's own stop: 「…終わるのを待っています…」 is answered by the gate.
  const s = await ctlLive();
  await ctlEndByOwnStop(s);
  ctlIsEnded(s, 'the page\'s own stop answered 202, then a poll that fails');
  assert.deepEqual(ctlText(s, 'send-msg'), ['', true], 'the page\'s own stop: the waiting sentence is emptied at the end');

  // A request box's message: what says how the answer ended stays (a 200, no answer), and 「…を送っています…」 is emptied.
  const b = await ctlLive();
  await b.emit(ctlRequest('r1'), ctlRequest('r2'), ctlRequest('r3'));
  await sleep(450); // a card takes no click for its first 400 ms
  const boxes = ctlBoxes(b);
  assert.equal(boxes.length, 3, 'fixture: three request boxes');
  for (const box of boxes) box.allow.fire('click');
  await sleep(10);
  ctlPostsTo(b, '/permission/r1')[0].resolve({ ok: true }, 200);
  ctlPostsTo(b, '/permission/r2')[0].reject();
  await sleep(10);
  assert.deepEqual(boxes.map((box) => box.msg.textContent), [CTL_BOX.TAKEN, CTL_BOX.NO_ANSWER, CTL_BOX.SENDING], 'fixture: one answer taken, one with no answer, one in flight');
  await ctlEndByOwnStop(b);
  ctlIsEnded(b, 'three request boxes, then the end');
  assert.deepEqual(boxes.map((box) => [box.msg.textContent, box.msg.hidden]), [[CTL_BOX.TAKEN, false], [CTL_BOX.NO_ANSWER, false], ['', true]],
                   'ended: what says how an answer ended stays (the 200, no answer), and the sending sentence is emptied');
  assert.deepEqual(boxes.map((box) => [b.$('pending-list').children.includes(box.card), box.allow.disabled, box.deny.disabled]), [[true, true, true], [true, true, true], [true, true, true]],
                   'ended: the boxes stand with their buttons off, as today');

  // Loading: the lists of a Kairomone just chosen, the status line, and the send-to line before the first status.
  const l = await ctlLive();
  l.$('kairomone-select').value = 'pip';
  l.$('kairomone-select').fire('change');
  await sleep(10);
  const LISTS = ['wait-list', 'lean-subjects', 'skill-list', 'skill-source', 'st-learned', 'history-list', 'st-at'];
  assert.deepEqual(LISTS.map((id) => l.$(id).textContent), LISTS.map(() => CTL.LOADING), 'fixture: each of these says it is loading');
  await ctlEnd(l);
  assert.deepEqual(LISTS.map((id) => l.$(id).textContent), LISTS.map(() => CTL.NOT_LOADED), 'ended: each text that said it was loading says the loading did not finish');
  const first = await ctlPage({ status: false, graft: ['send-to'] });
  assert.ok(first.$('send-to').textContent.includes(CTL.LOADING) && first.$('st-at').textContent === CTL.LOADING, `fixture: before the first status the send-to line and the status line say loading (${first.$('send-to').textContent})`);
  await ctlEnd(first);
  // The send-to line says 「表示する Kairomone を読み込んでいます…」; the memo names it among the texts that say loading and
  // gives one sentence for them. Held here to what both readings share: it says the sentence, and no longer says loading.
  assert.ok(first.$('send-to').textContent.includes(CTL.NOT_LOADED) && !first.$('send-to').textContent.includes('読み込んでいます'),
            `ended: the send-to line says the loading did not finish (${first.$('send-to').textContent})`);
  assert.equal(first.$('st-at').textContent, CTL.NOT_LOADED, 'ended: and so does the status line');
});

await collected('control state, Closing: at a lost page each cell of §5\'s table: a sending sentence and the accepted sentence of a press not read up to are emptied (the switch goes back with it), a refusal, an unknown outcome, 「中断を受け付けました。」, what the events give for a pending request and a request box\'s word of how its answer ended stay, and every loading text says 「読み込みは終わっていません。」', async () => {
  // The mode note.
  for (const [what, write, before, after, on] of [
    ['a press in flight', async (p) => { await ctlPress(p); }, CTL.NOTE_SENDING.auto, '', false],
    ['a press answered 202 and not read up to', async (p) => { const call = await ctlPress(p); await ctlAnswer(call, '202', p.read.length + 1); }, CTL.NOTE_ACCEPTED, '', false],
    ['a refused press', async (p) => { const call = await ctlPress(p); await ctlAnswer(call, 'refused'); }, CTL.NOTE_PENDING_409, CTL.NOTE_PENDING_409, false],
    ['a press with an unknown outcome', async (p) => { const call = await ctlPress(p); await ctlAnswer(call, '500'); }, CTL.NOTE_500, CTL.NOTE_500, false],
    ['a press with no answer', async (p) => { const call = await ctlPress(p); await ctlAnswer(call, 'none'); }, CTL.NOTE_NO_ANSWER, CTL.NOTE_NO_ANSWER, false],
    ['a request pending in the events, by the owner', async (p) => { await p.emit(...CE.asked('km-mode-2', 'auto')); }, CTL.NOTE_ACCEPTED, CTL.NOTE_ACCEPTED, true],
    ['a request pending in the events, by the console', async (p) => { await p.emit(...CTL_MISMATCH); }, CTL.NOTE_CONSOLE, CTL.NOTE_CONSOLE, true]]) {
    const p = await ctlLive();
    await write(p);
    assert.deepEqual(ctlText(p, 'mode-note'), [before, false], `${what}: fixture: the mode note on the live page`);
    await ctlLose(p);
    ctlIsLost(p, what);
    assert.deepEqual(ctlText(p, 'mode-note'), [after, after === ''], `${what}, then the page is lost: the mode note`);
    assert.deepEqual(ctlText(p, 'reason'), [CTL.NO_SESSION, false], `${what}, then the page is lost: the composer says the connection is not valid, as today`);
    assert.deepEqual([p.$('auto-switch').checked, p.$('auto-switch').disabled], [on, true], `${what}, then the page is lost: the switch is where the events alone put it, and off`);
  }
  // A 403 that loses the page ends the call it answered without a note, as today.
  const f = await ctlLive();
  const refusedBy403 = await ctlPress(f);
  refusedBy403.post.resolve({ error: 'forbidden' }, 403);
  await sleep(10);
  ctlIsLost(f, 'a press answered 403');
  assert.deepEqual([ctlText(f, 'mode-note'), f.$('auto-switch').checked], [['', true], false], 'a press answered 403: no note, and the switch is back where the events put it');

  // The send message.
  const SEND_500 = '会話が届いたかどうか分かりません（500）。送り直す前に、上の会話の欄にいまの会話が出ているか確かめてください。';
  const send = async (p, data, status) => { p.$('message').value = 'こんにちは'; p.$('send').fire('click'); await sleep(10); ctlPostsTo(p, '/message')[0].resolve(data, status); await sleep(10); };
  for (const [what, write, before, after] of [
    ['a stop in flight', async (p) => { p.$('stop').fire('click'); await sleep(10); }, '停止を送っています…', ''],
    ['a stop answered 202, the console still reachable', async (p) => { p.$('stop').fire('click'); await sleep(10); stopPosts(p)[0].resolve({ stopping: true }, 202); await sleep(10); },
     '停止を送りました。コンソールが終わるのを待っています…', ''],
    ['an interrupt the console took', async (p) => { p.$('interrupt').fire('click'); await sleep(10); ctlPostsTo(p, '/interrupt')[0].resolve({ sent: true }, 202); await sleep(10); }, CTL.INTERRUPT_TAKEN, CTL.INTERRUPT_TAKEN],
    ['a refused send', (p) => send(p, { error: 'not_accepting', reason: 'turn_in_progress' }, 409), `送れませんでした: ${CTL.TURN}`, `送れませんでした: ${CTL.TURN}`],
    ['a send with an unknown outcome', (p) => send(p, { error: 'internal' }, 500), SEND_500, SEND_500]]) {
    const p = await ctlLive();
    await write(p);
    assert.deepEqual(ctlText(p, 'send-msg'), [before, false], `${what}: fixture: the send message on the live page`);
    await ctlLose(p);
    ctlIsLost(p, what);
    assert.deepEqual(ctlText(p, 'send-msg'), [after, after === ''], `${what}, then the page is lost: the send message`);
  }

  // A request box's message, the same as at an end.
  const b = await ctlLive();
  await b.emit(ctlRequest('r1'), ctlRequest('r2'), ctlRequest('r3'));
  await sleep(450); // a card takes no click for its first 400 ms
  const boxes = ctlBoxes(b);
  for (const box of boxes) box.allow.fire('click');
  await sleep(10);
  ctlPostsTo(b, '/permission/r1')[0].resolve({ ok: true }, 200);
  ctlPostsTo(b, '/permission/r2')[0].reject();
  await sleep(10);
  assert.deepEqual(boxes.map((box) => box.msg.textContent), [CTL_BOX.TAKEN, CTL_BOX.NO_ANSWER, CTL_BOX.SENDING], 'fixture: one answer taken, one with no answer, one in flight');
  await ctlLose(b);
  ctlIsLost(b, 'three request boxes');
  assert.deepEqual(boxes.map((box) => [box.msg.textContent, box.msg.hidden]), [[CTL_BOX.TAKEN, false], [CTL_BOX.NO_ANSWER, false], ['', true]],
                   'lost: what says how an answer ended stays (the 200, no answer), and the sending sentence is emptied');
  assert.deepEqual(boxes.map((box) => [b.$('pending-list').children.includes(box.card), box.allow.disabled, box.deny.disabled]), [[true, true, true], [true, true, true], [true, true, true]],
                   'lost: the boxes stand with their buttons off, as today');

  // Loading.
  const l = await ctlLive();
  l.$('kairomone-select').value = 'pip';
  l.$('kairomone-select').fire('change');
  await sleep(10);
  const LISTS = ['wait-list', 'lean-subjects', 'skill-list', 'skill-source', 'st-learned', 'history-list', 'st-at'];
  assert.deepEqual(LISTS.map((id) => l.$(id).textContent), LISTS.map(() => CTL.LOADING), 'fixture: each of these says it is loading');
  await ctlLose(l);
  assert.deepEqual(LISTS.map((id) => l.$(id).textContent), LISTS.map(() => CTL.NOT_LOADED), 'lost: each text that said it was loading says the loading did not finish');
});

await collected('control state, Closing: the gate keeps today\'s sentence and adds 「この画面の表示は、最後に受け取った時点のもので、いまの状態とは限りません。」 only when the page had received something (an event, a status, or an answer to one of its calls), at either closing, and the closing brings the gate into view', async () => {
  // Today's sentence, then the new one, and nothing else (white space apart).
  const both = (p, today, what) => {
    const text = p.$('gate').textContent;
    assert.equal(p.$('gate').hidden, false, `${what}: the gate is in view`);
    assert.ok(text.startsWith(today), `${what}: the gate keeps today's sentence (${text})`);
    assert.equal(text.replace(/\s+/g, ''), (today + CTL.RECORD).replace(/\s+/g, ''), `${what}: and adds the one sentence about the whole page (${text})`);
  };
  const alone = (p, today, what) => assert.deepEqual([p.$('gate').textContent, p.$('gate').hidden], [today, false], `${what}: today's gate alone, in view`);
  // A page that starts with no usable session: today's gate alone.
  for (const bootstrap of ['spent', 'unreachable', 'none']) {
    const p = page({ bootstrap });
    await sleep(30);
    assert.equal(p.$('gate').hidden, false, `no usable session (${bootstrap}): the gate is in view`);
    assert.ok(!p.$('gate').textContent.includes(CTL.RECORD.slice(0, 12)), `no usable session (${bootstrap}): nothing was received, so the gate says nothing of what the page shows (${p.$('gate').textContent})`);
  }
  // A stored session refused before anything was read: today's gate alone (the 403 that lost the page is no answer received).
  const refusedStatus = await ctlPage({ reload: true, status: false });
  statusRequests(refusedStatus)[0].resolve({ error: 'forbidden' }, 403);
  await sleep(10);
  alone(refusedStatus, CTL_GATE.lost, 'a stored session whose first status read is refused');
  const refusedPoll = await ctlPage({ reload: true, status: false });
  await ctlLose(refusedPoll);
  alone(refusedPoll, CTL_GATE.lost, 'a stored session whose first poll is refused');
  // Something received, then lost: a status, an event, an answer to a call.
  const afterStatus = await ctlPage({ reload: true });
  await ctlLose(afterStatus);
  both(afterStatus, CTL_GATE.lost, 'lost after a status was read');
  const afterEvent = await ctlPage({ reload: true, status: false });
  await afterEvent.emit(CE.notice('Claude Code: an unrelated notice'));
  await ctlLose(afterEvent);
  both(afterEvent, CTL_GATE.lost, 'lost after an event was read');
  const afterAnswer = await ctlPage({ reload: true, status: false });
  afterAnswer.$('stop').fire('click');
  await sleep(10);
  assert.equal(stopPosts(afterAnswer).length, 1, 'fixture: a stop is posted before anything was read');
  stopPosts(afterAnswer)[0].resolve({ error: 'refused' }, 409);
  await sleep(10);
  await ctlLose(afterAnswer);
  both(afterAnswer, CTL_GATE.lost, 'lost after an answer to one of its calls, with no event and no status read');
  // An ended page has always received the console's word that it stopped.
  const byEvent = await ctlLive();
  await ctlEnd(byEvent);
  both(byEvent, CTL_GATE.ended, 'ended, the stop known from the event');
  const byAnswer = await ctlPage({ reload: true, status: false });
  await ctlEndByOwnStop(byAnswer);
  both(byAnswer, CTL_GATE.ended, 'ended, the stop known from the 202 to this page\'s stop alone, with no event and no status read');
});

await collected('control state, Closing: the title names the closing, 「（停止しました）」 or 「（接続は無効）」 and the name, in place of any count', async () => {
  const titled = (p, lead, what) => {
    const title = p.doc.title;
    assert.ok(title.startsWith(lead), `${what}: the title starts with ${lead} (${title})`);
    assert.ok(title.includes('Momo'), `${what}: and names the Kairomone (${title})`);
    assert.ok(!/確認待ち|\d/.test(title), `${what}: with no count (${title})`);
  };
  for (const waiting of [true, false]) {
    const ended = await ctlLive();
    if (waiting) {
      await ended.emit(ctlRequest('r1'), ctlRequest('r2'));
      assert.ok(ended.doc.title.startsWith('（確認待ち 2）'), `fixture: the live page's title counts what waits (${ended.doc.title})`);
    }
    await ctlEndByOwnStop(ended);
    ctlIsEnded(ended, 'the title case');
    titled(ended, '（停止しました）', `ended, ${waiting ? 'two requests waiting' : 'nothing waiting'}`);
    const lost = await ctlLive();
    if (waiting) await lost.emit(ctlRequest('r1'), ctlRequest('r2'));
    await ctlLose(lost);
    ctlIsLost(lost, 'the title case');
    titled(lost, '（接続は無効）', `lost, ${waiting ? 'two requests waiting' : 'nothing waiting'}`);
  }
});

// The sweep over routes. For each route the page calls: how a call on it is put in flight, the slot that call writes
// to, what the closing table gives that slot, and each way the call can then complete. `both`: what the page and its
// twin (the same events, no such call) both do first; `twin`: what only the twin does (an automatic read is answered).
const CTL_NEXT_STATUS = () => fixture('momo', 'Momo', '9'.repeat(64));
const CTL_DONE = {
  refused403: ['a late 403', (r) => r.resolve({ error: 'forbidden' }, 403)],
  failed500: ['a late 500', (r) => r.resolve({ error: 'internal' }, 500)],
  none: ['no answer, late', (r) => r.reject()]
};
const CTL_ROUTES = [
  { route: 'the status read', url: (r) => r.url.startsWith('/status'),
    call: async (p) => { p.$('status-refresh').fire('click'); await sleep(10); },
    slot: (p) => [p.$('st-at')], gives: (p, what) => assert.equal(p.$('st-at').textContent, CTL.NOT_LOADED, `${what}: the status line said it was loading, and says the loading did not finish`),
    done: [['a late 200', (r) => r.resolve(CTL_NEXT_STATUS())], CTL_DONE.failed500, CTL_DONE.refused403, CTL_DONE.none] },
  { route: 'the history read', url: (r) => r.url.startsWith('/art-history?kairomone=pip'),
    both: async (p) => {
      p.$('kairomone-select').value = 'pip';
      p.$('kairomone-select').fire('change');
      await sleep(10);
      statusRequests(p).slice(-1)[0].resolve(fixture('pip', 'Pip', '2'.repeat(64)));
      p.statusDone = statusRequests(p).length;
      await sleep(10);
    },
    call: async () => {}, twin: async (p) => { historyRequests(p).slice(-1)[0].resolve(drawings('pip')); await sleep(10); },
    slot: (p) => [p.$('history-list')], gives: (p, what) => assert.equal(p.$('history-list').textContent, CTL.NOT_LOADED, `${what}: the history said it was loading, and says the loading did not finish`),
    done: [['a late 200', (r) => r.resolve(drawings('pip'))], CTL_DONE.failed500, CTL_DONE.refused403, CTL_DONE.none] },
  { route: 'the message', url: (r) => r.url === '/message',
    both: async (p) => { p.$('message').value = 'a message in flight at the closing'; },
    call: async (p) => { p.$('send').fire('click'); await sleep(10); },
    slot: (p) => [p.$('send-msg')], gives: (p, what) => assert.deepEqual(ctlText(p, 'send-msg'), ['', true], `${what}: the send message is empty`),
    done: [['a late 202', (r) => r.resolve({ accepted: true }, 202)], ['a late 409', (r) => r.resolve({ error: 'not_accepting', reason: 'stopped' }, 409)],
           ['a late 413', (r) => r.resolve({ error: 'too_large' }, 413)], CTL_DONE.failed500, CTL_DONE.refused403, CTL_DONE.none] },
  { route: 'the mode press', url: (r) => r.url === '/mode',
    call: async (p) => { await ctlPress(p); },
    slot: (p) => [p.$('mode-note')], gives: (p, what) => assert.deepEqual(ctlText(p, 'mode-note'), ['', true], `${what}: the mode note is empty`),
    done: [['a late 202 that names a number', (r) => r.resolve({ sent: true, seq: 7 }, 202)], ['a late 202 with no number', (r) => r.resolve({ sent: true }, 202)],
           ['a late 409', (r) => r.resolve({ error: 'refused', reason: 'mode_change_pending' }, 409)], CTL_DONE.failed500, CTL_DONE.refused403, CTL_DONE.none] },
  { route: 'the interrupt', url: (r) => r.url === '/interrupt',
    call: async (p) => { p.$('interrupt').fire('click'); await sleep(10); },
    slot: (p) => [p.$('send-msg')], gives: (p, what) => assert.deepEqual(ctlText(p, 'send-msg'), ['', true], `${what}: the send message is empty`),
    done: [['a late 202', (r) => r.resolve({ sent: true }, 202)], ['a late 409', (r) => r.resolve({ error: 'refused', reason: 'stopped' }, 409)], CTL_DONE.failed500, CTL_DONE.refused403, CTL_DONE.none] },
  { route: 'the stop', url: (r) => r.url === '/stop',
    call: async (p) => { p.$('stop').fire('click'); await sleep(10); },
    slot: (p) => [p.$('send-msg')], gives: (p, what) => assert.deepEqual(ctlText(p, 'send-msg'), ['', true], `${what}: the send message is empty (the sending sentence is taken back)`),
    done: [['a late 202', (r) => r.resolve({ stopping: true }, 202)], ['a late 409', (r) => r.resolve({ error: 'refused' }, 409)], CTL_DONE.failed500, CTL_DONE.refused403, CTL_DONE.none] }
];

for (const [closing, close, isClosed] of CTL_CLOSINGS) {
  await collected(`control state, Closing, the sweep over routes at a page that is ${closing}: closed with a call in flight (the status and history reads, the message, the mode press, the interrupt, the stop, a permission answer, and at a lost page the events poll), the page shows in that call's slot what §5's table gives and everywhere else exactly what a page shows that read the same events and made no such call; then every completion of the call and every timer leaves the whole page unchanged`, async () => {
    for (const spec of CTL_ROUTES) {
      for (const [i, [how, complete]] of spec.done.entries()) {
        const what = `${closing}, ${spec.route} in flight`;
        const p = await ctlLive();
        if (spec.both) await spec.both(p);
        await spec.call(p);
        const inFlight = p.requests.filter(spec.url).slice(-1)[0];
        assert.ok(inFlight, `${what}: fixture: the call is in flight`);
        await close(p);
        isClosed(p, what);
        if (i === 0) {
          spec.gives(p, what);
          const twin = await ctlLive();
          if (spec.both) await spec.both(twin);
          if (spec.twin) await spec.twin(twin);
          await close(twin);
          const d = ctlDiff(ctlSnapshot(twin, spec.slot(twin)), ctlSnapshot(p, spec.slot(p)));
          assert.equal(d, null, `${what}: outside the call's slot the page differs from one that read the same events and made no such call (${d})`);
        }
        const before = ctlSnapshot(p);
        complete(inFlight);
        await sleep(15);
        ctlUnchanged(p, before, `${what}, then ${how}`);
        p.runTimers();
        await sleep(15);
        ctlUnchanged(p, before, `${what}, then ${how}, then every timer`);
      }
    }
    // A /mode call answered 202 and not read up to: the slot is empty, the switch is where the events alone put it,
    // and nothing else differs from a page that never pressed.
    const accepted = await ctlLive();
    const call = await ctlPress(accepted);
    await ctlAnswer(call, '202', accepted.read.length + 5); // a number the closing's own events do not reach
    assert.deepEqual([ctlText(accepted, 'mode-note'), accepted.$('auto-switch').checked], [[CTL.NOTE_ACCEPTED, false], true], `${closing}: fixture: a press answered 202 and not read up to`);
    await close(accepted);
    isClosed(accepted, `${closing}, a press answered 202 and not read up to`);
    assert.deepEqual([ctlText(accepted, 'mode-note'), accepted.$('auto-switch').checked], [['', true], false], `${closing}, a press answered 202 and not read up to: the mode note is empty and the switch is where the events alone put it`);
    const never = await ctlLive();
    await close(never);
    assert.equal(ctlDiff(ctlSnapshot(never), ctlSnapshot(accepted)), null, `${closing}, a press answered 202 and not read up to: the page is exactly one that read the same events and never pressed`);
    const settled = ctlSnapshot(accepted);
    accepted.runTimers();
    await sleep(15);
    ctlUnchanged(accepted, settled, `${closing}, a press answered 202 and not read up to, then every timer`);

    // Permission answers: one box per way an answer can complete, each in flight at the closing. (An end at which
    // boxes stand is one the page knows from the 202 to its own stop: the stop's events would have closed them.)
    const DONE = [['a late 200', (r) => r.resolve({ ok: true }, 200)], ['a late 404', (r) => r.resolve({ error: 'not_found' }, 404)],
                  ['a late 409 that says it was answered', (r) => r.resolve({ error: 'answered' }, 409)], ['a late 409 not_allowable', (r) => r.resolve({ error: 'not_allowable' }, 409)],
                  CTL_DONE.failed500, CTL_DONE.refused403, CTL_DONE.none];
    const closeBoxes = closing === 'ended' ? ctlEndByOwnStop : close;
    const withBoxes = async (pressed) => {
      const p = await ctlLive();
      await p.emit(...DONE.map((_, i) => ctlRequest(`r${i}`)));
      await sleep(450); // a card takes no click for its first 400 ms
      const boxes = ctlBoxes(p);
      if (pressed) { for (const box of boxes) box.allow.fire('click'); await sleep(10); }
      await closeBoxes(p);
      isClosed(p, `${closing}, permission answers in flight`);
      return [p, boxes];
    };
    const [p, boxes] = await withBoxes(true);
    assert.deepEqual(boxes.map((box) => [box.msg.textContent, box.msg.hidden]), boxes.map(() => ['', true]), `${closing}, permission answers in flight: 「許可を送っています…」 is emptied in each box`);
    const [twin, twinBoxes] = await withBoxes(false);
    const d = ctlDiff(ctlSnapshot(twin, twinBoxes.map((box) => box.msg)), ctlSnapshot(p, boxes.map((box) => box.msg)));
    assert.equal(d, null, `${closing}, permission answers in flight: outside the boxes' messages the page differs from one that pressed nothing (${d})`);
    const before = ctlSnapshot(p);
    for (const [i, [how, complete]] of DONE.entries()) {
      complete(ctlPostsTo(p, `/permission/r${i}`)[0]);
      await sleep(15);
      ctlUnchanged(p, before, `${closing}, a permission answer in flight, then ${how}`);
    }
    p.runTimers();
    await sleep(15);
    ctlUnchanged(p, before, `${closing}, permission answers completed, then every timer`);

    // The events poll is in flight on a lost page (an ended page has none: it ended when its poll failed).
    if (closing === 'lost') {
      const POLL = [['events, late', async (q) => { await q.emit(CE.mode('auto', 'echo'), CE.notice('Claude Code: a late notice'), CE.accepting('stopped')); }],
                    ['a late 403', async (q) => { q.polls.shift().answer(403, { error: 'forbidden' }); await sleep(10); }],
                    ['a late 500', async (q) => { q.polls.shift().answer(500, { error: 'internal' }); await sleep(10); }],
                    ['no answer, late', async (q) => { await q.failPoll(); }]];
      for (const [how, complete] of POLL) {
        const q = await ctlLive();
        // Lost by the answer to another call, so that the poll is still in flight.
        q.$('status-refresh').fire('click');
        await sleep(10);
        statusRequests(q).slice(-1)[0].resolve({ error: 'forbidden' }, 403);
        await sleep(10);
        ctlIsLost(q, `the events poll in flight, ${how}`);
        assert.ok(q.polls.length, 'fixture: the events poll is in flight');
        const closed = ctlSnapshot(q);
        await complete(q);
        ctlUnchanged(q, closed, `lost, the events poll in flight, then ${how}`);
        q.runTimers();
        await sleep(15);
        ctlUnchanged(q, closed, `lost, the events poll in flight, then ${how}, then every timer`);
        assert.equal(q.polls.length, 0, `lost, then ${how}: and the page does not poll again`);
      }
    }
  });
}

await collected('control state, Closing: a request box closed on a live page (by the answer\'s event, or by the child\'s exit) is not written to by a completion of its answer that arrives later, nor by a timer', async () => {
  const DONE = [['a late 200', (r) => r.resolve({ ok: true }, 200)], ['a late 404', (r) => r.resolve({ error: 'not_found' }, 404)],
                ['a late 409 that says it was answered', (r) => r.resolve({ error: 'answered' }, 409)], ['a late 409 not_allowable', (r) => r.resolve({ error: 'not_allowable' }, 409)],
                CTL_DONE.failed500, CTL_DONE.none];
  const CLOSERS = [
    ['the child\'s exit', async (p) => { await p.emit(...CE.exit()); },
     (p, boxes) => assert.deepEqual(boxes.map((box) => [box.msg.textContent, box.allow.disabled, box.deny.disabled]), boxes.map(() => [CTL_BOX.EXITED, true, true]),
                                    'the child\'s exit closes each box, as today: it says Claude Code exited, and its buttons are off')],
    ['the answer\'s event', async (p) => { await p.emit(...DONE.map((_, i) => ({ kind: 'permission_answered', request_id: `r${i}`, decision: 'allow', by: 'owner' }))); },
     (p) => assert.deepEqual([p.$('pending-list').children.length, p.$('pending').hidden], [0, true], 'the answer\'s event closes each box, as today: it leaves the page')]
  ];
  const closedWhileInFlight = async (closer, closeIt, isClosed) => {
    const p = await ctlLive();
    await p.emit(...DONE.map((_, i) => ctlRequest(`r${i}`)));
    await sleep(450); // a card takes no click for its first 400 ms
    const boxes = ctlBoxes(p);
    for (const box of boxes) box.allow.fire('click');
    await sleep(10);
    assert.deepEqual(DONE.map((_, i) => ctlPostsTo(p, `/permission/r${i}`).length), DONE.map(() => 1), `${closer}: fixture: each answer is in flight`);
    await closeIt(p);
    isClosed(p, boxes);
    return p;
  };
  for (const [closer, closeIt, isClosed] of CLOSERS) {
    // Each completion of an answer that was in flight when its box closed.
    const p = await closedWhileInFlight(closer, closeIt, isClosed);
    const before = ctlSnapshot(p);
    for (const [i, [how, complete]] of DONE.entries()) {
      complete(ctlPostsTo(p, `/permission/r${i}`)[0]);
      await sleep(15);
      ctlUnchanged(p, before, `a box closed by ${closer}, then ${how} to its answer`);
    }
    // Every timer, with the answers still in flight. The page is live, so its status line is its own business and is
    // left out: a status read a timer starts may change it.
    const q = await closedWhileInFlight(closer, closeIt, isClosed);
    const closed = ctlSnapshot(q, [q.$('st-at')]);
    q.runTimers();
    await sleep(15);
    ctlUnchanged(q, closed, `a box closed by ${closer}, its answer still in flight, then every timer`, [q.$('st-at')]);
  }
});

// ---------------------------------------------------------------------------
// The provisional changes of 2026-11-29 (spec log/kairomone_garden_20261123/provisional_changes_spec_20261129.md),
// written from that spec before its implementation, by a context that had not seen one. C8 (fix queue 5): api() is the
// one place where an answer enters the page. While the page is not closed, a throw inside its success handler
// (sessionLost, childGone, refreshControls) reaches the caller's rejection, as it did before a51e010; once the page has
// closed, late completions stay swallowed (the control-state memo's C4).
//
// The stand-in makes the throw: the page's title, which refreshControls writes last, throws the next time it is
// written. A refusal whose reason is `stopped` or `child_exited` makes the success handler call refreshControls (after
// childGone for `child_exited`) on a page that is not closed. What each caller's rejection then says is today's
// no-answer sentence for that call (console.html, interrupt() and send()). A rejection that nobody handles is kept by
// the case instead of ending the run, so a page that drops the throw fails this case alone, and the failure says where
// the throw went.
await collected('control state, own call (C8 of the provisional changes, 2026-11-29): on a page that is not closed, a throw inside api()\'s success handler reaches the caller\'s rejection (an interrupt or a message refused as stopped or as child_exited, whose handling throws, then says its no-answer sentence); once the page has closed, a late completion whose handling would throw changes nothing', async () => {
  const INTERRUPT_NONE = 'コンソールから返事がありませんでした。中断が届いたかどうかは分かりません。応答が止まったかどうか、上の会話の欄で確かめてください。'; // console.html, interrupt()
  const SEND_NONE = 'コンソールから返事がありませんでした。会話が届いたかどうかは分かりません。送り直す前に、上の会話の欄にいまの会話が出ているか確かめてください。'; // console.html, send()
  // The title throws once, the next time the page writes it, and otherwise keeps what it is given.
  const armTitle = (p) => {
    let title = p.doc.title, armed = true;
    const thrown = [];
    Object.defineProperty(p.doc, 'title', {
      configurable: true, enumerable: true, get: () => title,
      set: (value) => {
        if (armed) { armed = false; const e = new Error('stand-in: writing the title threw'); thrown.push(e); throw e; }
        title = value;
      }
    });
    return { thrown, disarm: () => { armed = false; } };
  };
  // Each caller puts its call in flight on a live page. => the call's requests. The console refuses a message with
  // not_accepting and an interrupt with refused, each with its reason.
  const CALLERS = [
    ['the interrupt', 'refused', async (p) => { p.$('interrupt').fire('click'); await sleep(10); return ctlPostsTo(p, '/interrupt'); }, INTERRUPT_NONE],
    ['the message', 'not_accepting', async (p) => { p.$('message').value = 'こんにちは'; p.$('send').fire('click'); await sleep(10); return ctlPostsTo(p, '/message'); }, SEND_NONE]
  ];
  const unhandled = [];
  const keep = (reason) => { unhandled.push(reason); };
  process.on('unhandledRejection', keep);
  try {
    for (const [caller, error, call, none] of CALLERS) {
      for (const reason of ['stopped', 'child_exited']) {
        const what = `${caller} refused as ${reason}, the handling of the refusal throwing`;
        const p = await ctlLive();
        const posted = await call(p);
        assert.equal(posted.length, 1, `${what}: fixture: the call is in flight`);
        assert.equal(p.$('gate').hidden, true, `${what}: fixture: the page is not closed`);
        const title = armTitle(p);
        const before = unhandled.length;
        posted[0].resolve({ error, reason }, 409);
        await sleep(20);
        assert.equal(title.thrown.length, 1, `${what}: fixture: the success handler wrote the title, and the write threw`);
        const dropped = unhandled.slice(before).map((e) => String((e && e.message) || e));
        assert.deepEqual(ctlText(p, 'send-msg'), [none, false],
                         `${what}: the throw reaches ${caller}'s rejection, which says that no answer came (rejections nobody handled: ${dropped.length ? dropped.join('; ') : 'none'})`);
      }
    }
    // Once the page has closed, by either closing: a late refusal as child_exited, whose handling on a page that is not
    // closed would throw, changes nothing. The title stays armed until the completion has been read.
    for (const [closing, close, isClosed] of CTL_CLOSINGS) {
      for (const [caller, error, call] of CALLERS) {
        const what = `${closing}, ${caller} in flight`;
        const p = await ctlLive();
        const posted = await call(p);
        assert.equal(posted.length, 1, `${what}: fixture: the call is in flight`);
        await close(p);
        isClosed(p, what);
        const closed = ctlSnapshot(p);
        const title = armTitle(p);
        posted[0].resolve({ error, reason: 'child_exited' }, 409);
        await sleep(20);
        title.disarm();
        ctlUnchanged(p, closed, `${what}, then a late refusal as child_exited whose handling would throw`);
      }
    }
  } finally {
    await sleep(5);
    process.off('unhandledRejection', keep);
  }
});

// ---------------------------------------------------------------------------
// The owner page after the owner's first trial (design log/kairomone_owner_page_20261130/
// owner_page_usual_view_design_v0.4_20261130.md, U1-U5, §4, §6, §7). How a browser lays the two views out is checked in
// test_console_browser.mjs; what the style sheet says of them is read in test_kairomone_owner_page_views.rb.
const VIEW_KEY = 'kairomone-console-view';
const logLines = (p) => p.$('log').children.map((li) => `${li.className} :: ${li.textContent}`);
const jumpTo = (p, key) => p.doc.querySelectorAll('button.jump').find((b) => b.getAttribute('data-jump') === key && b.id !== 'wait-note' && !/^q-/.test(b.id));
const NOBODY = { data_dir: '/fixture', kairomones: [], shown: null, kinds: [{ kind: 'animal', label: '動物', traits: ['curious'] }],
                 status: { schema_version: 1, initialized: false } };
const idle = (extra = {}) => fixture('momo', 'Momo', '1'.repeat(64), 'momo', {
  status: { ...fixture('momo').status, autonomy: { live: false, used_cycles: 0, max_cycles: null, remaining_cycles: null, policy: { declared: false } } }, ...extra });

await collected('U4: the usual view is a layout of the same page: it is the default, one press shows the detailed view and one more the usual one, the choice is kept under one key of the tab, and a press sends nothing', async () => {
  const p = await booted(undefined, { storage: {} });
  const toggle = p.$('view-toggle');
  assert.deepEqual([p.$('view').className, toggle.textContent, toggle.getAttribute('aria-pressed')], ['view usual', 'くわしい表示', 'false'], 'the usual view first');
  const before = [p.requests.length, p.polls.length];
  p.storage.calls.length = 0;
  toggle.fire('click');
  assert.deepEqual([p.$('view').className, toggle.textContent, toggle.getAttribute('aria-pressed')], ['view', 'ふだんの表示', 'true'], 'the detailed view');
  assert.deepEqual(p.storage.calls, [['set', VIEW_KEY, 'full']], 'the choice is kept under one key');
  toggle.fire('click');
  assert.deepEqual([p.$('view').className, toggle.textContent], ['view usual', 'くわしい表示'], 'and back');
  assert.deepEqual(p.storage.calls, [['set', VIEW_KEY, 'full'], ['remove', VIEW_KEY]], 'the usual view keeps nothing');
  await sleep(20);
  assert.deepEqual([p.requests.length, p.polls.length], before, 'switching the view sends nothing and reads nothing');
  // A reload of the tab reads the choice strictly: only the one word is the detailed view.
  const kept = await booted(undefined, { reload: true, storage: { [VIEW_KEY]: 'full' } });
  assert.equal(kept.$('view').className, 'view', 'a reload keeps the detailed view');
  const other = await booted(undefined, { reload: true, storage: { [VIEW_KEY]: 'detail' } });
  assert.equal(other.$('view').className, 'view usual', 'any other value is the usual view');
  // A fresh address keeps the view (unlike a look, it says nothing about an individual).
  const fresh = await booted(undefined, { storage: { [VIEW_KEY]: 'full' } });
  assert.equal(fresh.$('view').className, 'view', 'a fresh address keeps the view of the tab');
});

await collected('U4: the same events build the same log in both views, a reply said between tool calls and a reload\'s replay included', async () => {
  const K = 'mcp__kairos-chain__';
  const events = [
    { kind: 'child_started', session_id: 'session-fixture', resumed: true },
    { kind: 'mode_request', request: 'km-mode-1', target: 'auto', by: 'console' }, { kind: 'mode', word: 'auto', asking: false, source: 'echo' },
    { kind: 'mode_request_closed', request: 'km-mode-1', target: 'auto', by: 'console', outcome: 'confirmed' }, { kind: 'accepting', value: true, reason: null },
    { kind: 'accepting', value: false, reason: 'turn_in_progress' }, { kind: 'owner_message', text: '[Kairomone: momo]\n2回学習して' },
    { kind: 'assistant_text', text: 'Starting the run.' },
    { kind: 'tool_use', tool_use_id: 'a1', name: K + 'kairomone_growth', input: { command: 'run_start' } },
    { kind: 'tool_result', tool_use_id: 'a1', decision: 'allow', decision_source: 'config', content: '{ "success": true }' },
    { kind: 'assistant_text', text: '1回目が済みました。' },
    { kind: 'tool_use', tool_use_id: 'a2', name: 'Bash', input: { command: 'date' } },
    { kind: 'tool_result', tool_use_id: 'a2', decision: 'allow', decision_source: 'config', is_error: true, content: 'no' },
    { kind: 'notice', text: 'Claude Code (stderr): something' },
    { kind: 'assistant_text', text: '2回とも終わりました。' }, { kind: 'turn_end', subtype: 'success' }, { kind: 'accepting', value: true, reason: null }
  ];
  const pages = [];
  for (const storage of [{}, { [VIEW_KEY]: 'full' }]) {
    const p = await booted(undefined, { storage });
    await p.emit(...events);
    pages.push(p);
  }
  const [usual, full] = pages;
  assert.deepEqual([usual.$('view').className, full.$('view').className], ['view usual', 'view'], 'fixture: one page in each view');
  assert.deepEqual(logLines(usual), logLines(full), 'the two views hold the same log');
  const shape = usual.$('log').children.map((li) => li.className);
  assert.deepEqual(shape, ['line keep', 'line not-asking', 'msg owner', 'msg assistant', 'work', 'msg assistant', 'work', 'notice', 'msg assistant', 'turn-end'],
                   'the resumed line is kept in the usual view by its class, the mode line and the plain turn end are machinery, and every reply stands in the log');
  // No assistant text is ever inside a work group (U2): a group holds tool cards only.
  for (const work of usual.$('log').children.filter((li) => li.className === 'work')) {
    assert.deepEqual(work.querySelectorAll('ol.work-list')[0].children.map((li) => li.className), ['tool'], 'a work group holds tool cards and nothing else');
  }
  assert.deepEqual(usual.$('log').children[6].querySelectorAll('span.work-flag').map((n) => n.textContent), ['要確認 1'], 'and a group says on its closed line that a call needs a look');
  // Switching the view rebuilds nothing.
  const before = logLines(usual);
  usual.$('view-toggle').fire('click');
  assert.deepEqual(logLines(usual), before, 'a switch of the view leaves the log as it was');
});

await collected('U2: no assistant text is ever folded: words before, between and after tool calls all stand in the log as replies, in a live page and in a replay', async () => {
  const replies = (p) => p.$('log').children.filter((n) => n.className === 'msg assistant').map((li) => li.querySelectorAll('p.body')[0].textContent);
  const inGroups = (p) => p.$('log').children.filter((n) => n.className === 'work').flatMap((w) => w.all()).filter((n) => /\bmsg\b/.test(n.className)).length;
  const tool = (id) => ({ kind: 'tool_use', tool_use_id: id, name: 'Bash', input: { command: 'date' } });
  const events = [{ kind: 'accepting', value: false, reason: 'turn_in_progress' }, { kind: 'owner_message', text: '[Kairomone: momo]\n書き出したい' },
                  { kind: 'assistant_text', text: '1 ページ目です。…' }, tool('a1'),
                  { kind: 'tool_result', tool_use_id: 'a1', decision: 'allow', decision_source: 'config', content: 'ok' },
                  { kind: 'assistant_text', text: '2 ページ目です。…' }, tool('a2'),
                  { kind: 'permission_request', request_id: 'r1', tool_name: 'Bash', tool_use_id: 'a2', input: { command: 'date' }, exact: true },
                  { kind: 'permission_answered', request_id: 'r1', decision: 'allow', by: 'owner' },
                  { kind: 'tool_result', tool_use_id: 'a2', decision: 'allow', decision_source: 'user_temporary', decided_by_page: true, content: 'ok' },
                  { kind: 'assistant_text', text: '書き出してよいですか' }, { kind: 'turn_end', subtype: 'success' }, { kind: 'accepting', value: true, reason: null }];
  const live = await opened();
  for (const event of events) await live.emit(event);
  assert.deepEqual(replies(live), ['1 ページ目です。…', '2 ページ目です。…', '書き出してよいですか'], 'every text the companion said stands in the log');
  assert.equal(inGroups(live), 0, 'and none is inside a work group');
  const replayed = await opened();
  await replayed.emit(...events);
  assert.deepEqual(logLines(replayed), logLines(live), 'read one by one or in one poll, the log is the same');
  // A turn that ends on a tool use, and one cut by the child's exit: what was said stays where it was said.
  const cut = await opened();
  await cut.emit(events[0], events[1], { kind: 'assistant_text', text: '調べるね' }, tool('b1'), { kind: 'child_exited', status: 1 });
  assert.deepEqual([replies(cut), inGroups(cut)], [['調べるね'], 0]);
});

await collected('U2: what the usual view lays out of the log is marked where the line is made: a turn that did not end as a success, whatever is_error says, a turn marked as an error, and the child\'s clean exit; a plain turn end is not marked', async () => {
  const p = await opened(idle());
  const turn = async (end) => {
    await p.emit({ kind: 'accepting', value: false, reason: 'turn_in_progress' }, { kind: 'owner_message', text: '[Kairomone: momo]\nやあ' },
                 { kind: 'assistant_text', text: 'やあ' }, { kind: 'turn_end', ...end }, { kind: 'accepting', value: true, reason: null });
    return p.$('log').children.slice(-1)[0];
  };
  assert.equal((await turn({ subtype: 'success' })).className, 'turn-end', 'a plain turn end carries no mark: the usual view does not lay it out');
  const cut = await turn({ subtype: 'error_max_turns', is_error: false });
  assert.equal(cut.className, 'turn-end keep', 'a turn cut at a limit is kept in the usual view although Claude Code did not mark it as an error');
  assert.match(cut.textContent, /error_max_turns/, 'and the line says how it ended');
  assert.equal((await turn({ subtype: 'error_during_execution', is_error: true })).className, 'turn-end bad', 'a turn marked as an error');
  assert.equal((await turn({ subtype: 'success', is_error: true })).className, 'turn-end bad', 'the error mark alone is enough');
  await p.emit({ kind: 'child_exited', status: 0 });
  assert.equal(p.$('log').children.slice(-1)[0].className, 'line keep', 'the child\'s clean exit is a line the usual view lays out');
});

await collected('U3: a press sends its own text at once and never the owner\'s words: with the owner\'s text in the box it places and says so, a blank box counts as empty, and a press while nothing can be sent sends nothing', async () => {
  const HELD = '入力欄に書きかけの文があるので、送らずに置きました。確かめてから「送信」を押してください。';
  const STATUS = 'Kairomone「Momo」（識別子: momo）のいまの状態を教えて';
  const p = await opened(idle());
  p.$('message').value = '書きかけ';
  quick(p, 'status').fire('click');
  await sleep(10);
  assert.deepEqual([messages(p).length, p.$('message').value, p.$('send-msg').textContent, p.$('send-msg').hidden], [0, `書きかけ\n${STATUS}`, HELD, false],
                   'the owner\'s words are in the box: the text is placed after them, nothing is sent, and the page says so');
  assert.equal(p.doc.activeElement, p.$('message'), 'and the box is given to the owner');
  // A second press finds the owner's words in front of the text the first one placed: they are still the owner's,
  // so the placed text is replaced and still nothing is sent.
  const RECENT = 'Kairomone「Momo」（識別子: momo）が最近覚えたことを見せて';
  quick(p, 'recent').fire('click');
  await sleep(10);
  assert.deepEqual([messages(p).length, p.$('message').value], [0, `書きかけ\n${RECENT}`],
                   'a second press replaces the placed text, keeps the owner\'s words and sends nothing');
  // The owner then sends the box as it stands, their own press.
  p.$('send').fire('click');
  await sleep(10);
  assert.equal(messages(p)[0].body.text, `[Kairomone: momo]\n書きかけ\n${RECENT}`);
  messages(p)[0].resolve({ accepted: true }, 202);
  await sleep(10);
  assert.deepEqual([p.$('message').value, p.$('send-msg').hidden], ['', true], 'the sent box is empty and the sentence is gone');
  // Blank space is not the owner's words.
  p.$('message').value = '  \n ';
  p.doc.activeElement = null;
  quick(p, 'recent').fire('click');
  await sleep(10);
  assert.equal(messages(p)[1].body.text, '[Kairomone: momo]\nKairomone「Momo」（識別子: momo）が最近覚えたことを見せて', 'a blank box sends the button\'s text alone');
  assert.equal(p.doc.activeElement, null, 'a press that sends does not take the focus (a phone\'s keyboard stays down)');
  // A refused send leaves the text in the box as a placed text: the next press replaces it and sends.
  messages(p)[1].resolve({ error: 'not_accepting', reason: 'turn_in_progress' }, 409);
  await sleep(10);
  assert.match(p.$('send-msg').textContent, /^送れませんでした: /);
  assert.match(p.$('message').value, /最近覚えたことを見せて$/, 'the refused text stays in the box');
  quick(p, 'status').fire('click');
  await sleep(10);
  assert.equal(messages(p)[2].body.text, `[Kairomone: momo]\n${STATUS}`, 'a placed text the owner left is replaced, not sent along');
  // A text that was sent is no longer a placed one: the same words in the box afterwards are the owner's own (put
  // back to change them, say), and a press keeps them and sends nothing.
  messages(p)[2].resolve({ accepted: true }, 202);
  await sleep(10);
  assert.equal(p.$('message').value, '', 'fixture: the sent box is empty');
  p.$('message').value = STATUS;
  quick(p, 'recent').fire('click');
  await sleep(10);
  assert.deepEqual([messages(p).length, p.$('message').value, p.$('send-msg').textContent], [3, `${STATUS}\n${RECENT}`, HELD],
                   'the words of a request already sent, written by the owner afterwards, are the owner\'s: the press places after them and sends nothing');
  // Every text a button sends names the individual shown and none of them accepts, chooses or consents (the PLACE table's
  // own rule is pinned in test_kairomone_09_console.rb; here, what actually left the page).
  for (const sent of messages(p)) assert.match(sent.body.text, /^\[Kairomone: momo\]\n/);
  // While nothing can be sent (no accepting read), a press sends nothing.
  const closed = await booted(idle());
  quick(closed, 'status').fire('click');
  closed.$('learn-start').fire('click');
  await sleep(10);
  assert.equal(messages(closed).length, 0, 'a press on a page that takes no message sends nothing');
});

await collected('U3: cutting and pasting back a refused request makes it an owner draft', async () => {
  const p = await opened(idle());
  const box = p.$('message');
  quick(p, 'status').fire('click');
  const draft = box.value;
  assert.equal(messages(p)[0].body.text, `[Kairomone: momo]\n${draft}`);
  messages(p)[0].resolve({ error: 'not_accepting', reason: 'turn_in_progress' }, 409);
  await sleep(10);
  assert.equal(box.value, draft);
  assert.equal(box.disabled, false);
  box.value = '';
  box.fire('input');
  box.value = draft;
  box.fire('input');
  assert.equal(p.$('learn-start').disabled, false);
  p.$('learn-start').fire('click');
  assert.equal(messages(p).length, 1, 'the press must not POST a learning request');
  assert.equal(box.value, `${draft}\nKairomone「Momo」（識別子: momo）、3回学習して`);
  assert.equal(p.$('send-msg').textContent, '入力欄に書きかけの文があるので、送らずに置きました。確かめてから「送信」を押してください。');
  assert.equal(p.$('send-msg').hidden, false);
});

// The stand-in has no window: a node has a place only where a case gives it one (stand), and without one the page
// reads no place at all, so no other case of this file is held by this rule. The page asks for the places of its
// request buttons: the row's own and each card's (askers), the same controls refreshControls turns on and off.
await collected('U3: a press counts on a request button that stood still: when the page has moved one, whatever moved it (a status answer, an event, the batch that ends a turn) and whichever it is (the row\'s own or a card\'s), none of them can be pressed for the whole of ARM_MS, and a press that comes all the same sends and places nothing; they are on again once that time has passed; a change that moved none holds nothing; the owner\'s own scroll holds nothing; the owner\'s own Send is not held', async () => {
  const waitingNone = (due) => idle({ waiting: { art: { shown: 'egg', data_uri: MOMO_ART, due, waiting: [] }, proposals: [] } });
  const p = await opened(waitingNone(false), { observer: true });
  assert.deepEqual({ ...p.watch.observed }, { childList: true, subtree: true, attributes: true, characterData: true }, 'the page watches every kind of change to its document');
  assert.deepEqual(Object.keys(p.watch.listeners).sort(), ['hashchange', 'resize', 'scroll'], 'on the window it listens for the owner\'s own scroll and resize (an image\'s load never arrives there)');
  assert.deepEqual(Object.fromEntries(Object.entries(p.docListeners).map(([type, list]) => [type, list.map((l) => l.capture)])), { load: [true], error: [true] },
                   'and on the document, capturing, for an image that has loaded or failed to');
  // A window for the stand-in. A place is a function of what the page shows, never of what caused it: the state
  // request and the drawing request stand in the row; the learn card's start button stands under the row and under
  // the log, one line lower while the drawing request is shown and 10 px lower for each line of the log.
  const scrolled = { y: 0 };
  const stand = (node, left, top) => {
    node.getBoundingClientRect = () => (node.hidden ? { left: 0, top: 0, width: 0, height: 0 } : { left, top: top() - scrolled.y, width: 120, height: 44 });
  };
  stand(quick(p, 'status'), 10, () => 100);
  stand(quick(p, 'draw'), 10, () => 150);
  stand(p.$('learn-start'), 10, () => 300 + (quick(p, 'draw').hidden ? 0 : 50) + 10 * p.$('log').children.length);
  const sent = () => messages(p).length;
  const off = () => [quick(p, 'status').disabled, p.$('learn-start').disabled];
  // The first reading finds the buttons where nothing was read before: that is a move too.
  p.changed();
  assert.deepEqual(off(), [true, true], 'the page\'s first drawing holds the buttons it laid out');
  await sleep(450);
  assert.deepEqual(off(), [false, false], 'and they are on once ARM_MS has passed');
  // (1) A change that moves no request button holds nothing.
  await refreshTo(p, waitingNone(false));
  p.changed();
  assert.deepEqual(off(), [false, false], 'no request button moved: none is held');
  quick(p, 'status').fire('click');
  await sleep(10);
  assert.equal(sent(), 1, 'and the press sends at once');
  messages(p)[0].resolve({ accepted: true }, 202);
  await sleep(10);
  // (2) A status answer that shows the drawing request: a button of the row appeared, and a card's button moved.
  await refreshTo(p, waitingNone(true));
  assert.equal(quick(p, 'draw').hidden, false, 'fixture: the drawing request appeared');
  p.changed();
  assert.deepEqual(off(), [true, true], 'the request buttons are off while one has just moved');
  for (const button of [quick(p, 'draw'), p.$('learn-start'), quick(p, 'status')]) {
    button.fire('click');
    await sleep(5);
    assert.deepEqual([sent(), p.$('message').value], [1, ''], 'a press that comes all the same sends nothing and places nothing');
  }
  // The owner's own message is not held: Send sends the box as the owner wrote it.
  p.$('message').value = '見えていますか';
  p.$('send').fire('click');
  await sleep(10);
  assert.equal(messages(p)[1].body.text, '[Kairomone: momo]\n見えていますか', 'what the owner typed and sent is theirs: it is not held');
  messages(p)[1].resolve({ accepted: true }, 202);
  // The hold is the whole of ARM_MS: 250 ms after the move, where a press aimed before it would land, it still stands.
  await sleep(250);
  p.changed();
  assert.deepEqual(off(), [true, true], 'still off about 280 ms after the move');
  p.$('learn-start').fire('click');
  await sleep(5);
  assert.equal(sent(), 2, 'and a press then still sends nothing');
  await sleep(200);
  assert.deepEqual(off(), [false, false], 'on again once ARM_MS has passed, with no event needed: the page\'s own timer turns them on');
  quick(p, 'draw').fire('click');
  await sleep(10);
  assert.equal(messages(p)[2].body.text, '[Kairomone: momo]\nKairomone「Momo」（識別子: momo）のいまの姿の絵の案を描いて見せて', 'and the press sends');
  messages(p)[2].resolve({ accepted: true }, 202);
  await sleep(10);
  // (3) Only a card's button moves, by an event: a notice adds a line to the log, and no button of the row moves.
  await p.emit({ kind: 'notice', text: 'Claude Code (stderr): something' });
  p.changed();
  assert.deepEqual(off(), [true, true], 'a card\'s button alone moved, by an event: every request button is held');
  await sleep(450);
  assert.deepEqual(off(), [false, false]);
  // (4) The batch that ends a turn turns the buttons on and moves them in one step: they stay off for ARM_MS.
  await p.emit({ kind: 'accepting', value: false, reason: 'turn_in_progress' }, { kind: 'owner_message', text: '[Kairomone: momo]\nやあ' });
  p.changed();
  await sleep(450);
  assert.deepEqual([p.$('message').disabled, off()], [true, [true, true]], 'fixture: a turn is under way, and nothing can be sent');
  await p.emit({ kind: 'assistant_text', text: 'やあ' }, { kind: 'turn_end', subtype: 'success' }, { kind: 'accepting', value: true, reason: null });
  p.changed();
  assert.deepEqual([p.$('message').disabled, off()], [false, [true, true]], 'the turn ended and the box is open, and the request buttons the batch moved stay off');
  p.$('learn-start').fire('click');
  await sleep(5);
  assert.equal(sent(), 3, 'a press at the turn\'s end sends nothing');
  await sleep(450);
  assert.deepEqual(off(), [false, false]);
  // (5) The owner's own scroll moves every button in the window: the page's scroll listener takes the reading
  // anew, and the next change of the page finds nothing moved.
  scrolled.y = 240;
  p.windowFire('scroll');
  p.changed();
  assert.deepEqual(off(), [false, false], 'the owner\'s own scroll holds nothing');
  // The same for a window resized (here the same places read after a resize event).
  scrolled.y = 0;
  p.windowFire('resize');
  p.changed();
  assert.deepEqual(off(), [false, false], 'nor does the owner\'s own resize');
  // An image that finished loading is a change too, and the only sign of it is the image's own event: here it finds
  // the start button lower, as a taller drawing would put it. The window's own load event is not that sign.
  stand(p.$('learn-start'), 10, () => 2000);
  p.windowFire('load');
  assert.deepEqual(off(), [false, false], 'fixture: nothing on the window stands for an image');
  p.elementEvent('load');
  assert.deepEqual(off(), [true, true], 'an image that has loaded and moved a request button holds them');
  await sleep(450);
  assert.deepEqual(off(), [false, false]);
  // So is an image that failed to load: what stands in its place has another size.
  stand(p.$('learn-start'), 10, () => 2100);
  p.elementEvent('error');
  assert.deepEqual(off(), [true, true], 'and so does one that failed to load');
  await sleep(450);
  // (6) The same place asking for another item is a move as well. The wait card is drawn anew with every status
  // answer: with one drawing waiting its button stands at one place, and when another drawing has taken that
  // place the button there asks for the other one, though nothing moved in the window.
  const drawing = (n) => ({ proposal: n.repeat(64), sha256: n.repeat(64), level: 1, data_uri: MOMO_ART });
  const waitingOne = (n) => idle({ waiting: { art: { shown: 'egg', data_uri: MOMO_ART, due: false, waiting: [drawing(n)] }, proposals: [] } });
  const first = () => p.doc.querySelectorAll('button.place')[0];
  // The status read the turn's end asked for is still on its way, and the refresh button starts no second one
  // beside it: the answer goes to the read under way, else to the one the press starts.
  const answer = async (payload) => {
    const before = statusRequests(p).length;
    p.$('status-refresh').fire('click');
    await sleep(20);
    (statusRequests(p)[before] || statusRequests(p)[before - 1]).resolve(payload);
    await sleep(20);
  };
  await answer(waitingOne('a'));
  stand(first(), 10, () => 500);
  p.changed();
  assert.deepEqual([off(), first().disabled], [[true, true], true], 'a button of the wait card appeared: every request button is held');
  await sleep(450);
  assert.deepEqual([off(), first().disabled], [[false, false], false]);
  await answer(waitingOne('a'));
  stand(first(), 10, () => 500);
  p.changed();
  assert.deepEqual([off(), first().disabled], [[false, false], false], 'the list drawn anew with the same item at the same place holds nothing');
  await answer(waitingOne('b'));
  stand(first(), 10, () => 500);
  p.changed();
  assert.deepEqual([off(), first().disabled], [[true, true], true], 'the same place now asks for another item: every request button is held');
  const before = sent();
  first().fire('click');
  await sleep(5);
  assert.deepEqual([sent(), p.$('message').value], [before, ''], 'and a press there sends nothing and places nothing');
  await sleep(450);
  first().fire('click');
  await sleep(10);
  assert.match(messages(p)[before].body.text, new RegExp(`案 ${'b'.repeat(64)}`), 'once the hold has passed the press asks for the item that stands there now');
  // (7) A history answer draws the album, and a card's button under it moves: here the button that clears the lean
  // stands 80 px lower for each line of the album. The answer is the one the page asked for when it loaded; the
  // drawing is the page's own, made when the answer arrives, and it is followed like any other.
  messages(p)[before].resolve({ accepted: true }, 202);
  await sleep(10);
  stand(p.$('lean-clear'), 10, () => 3000 + 80 * p.$('history-list').children.length);
  p.changed();
  await sleep(450);
  assert.deepEqual(off(), [false, false], 'fixture: the button that clears the lean has a place, and the hold of its first sight has passed');
  const album = p.$('history-list').children.length;
  historyRequests(p)[0].resolve(drawings('momo'));
  await sleep(20);
  assert.notEqual(p.$('history-list').children.length, album, 'fixture: the album took its drawings');
  p.changed();
  assert.deepEqual(off(), [true, true], 'a history answer moved a card\'s button: every request button is held');
});

await collected('§7: the row of what can be done now shows a button only for a fact that was read, each button keeps its place and none of them stops a run; the usual view lays out the create card only while nobody is listed, the wait card unless nothing waits and the record card unless all of it is known to be fine', async () => {
  const ROW = ['q-create', 'q-learn', 'q-wait', 'q-status', 'q-recent', 'q-backup', 'q-draw'];
  const row = (p) => ROW.filter((id) => !p.$(id).hidden);
  // The markup holds two rows: the buttons that move the page, and the requests a press sends, the one shown by a
  // fact last. A button that sends never stands where one that moves stood, and none of them stops a run.
  const rowOf = (cls) => walkMarkup(MARKUP).find((n) => (n.attrs.class || '') === cls).children.filter((c) => c.tag === 'button');
  assert.deepEqual(rowOf('quick go').map((c) => [c.attrs.id, c.attrs['data-jump'], c.attrs['data-place']]),
                   [['q-create', 'create', undefined], ['q-learn', 'learn', undefined], ['q-wait', 'wait', undefined]], 'the row of buttons that move the page');
  assert.deepEqual(rowOf('quick').map((c) => [c.attrs.id, c.attrs['data-place'], c.attrs['data-jump']]),
                   [['q-status', 'status', undefined], ['q-recent', 'recent', undefined], ['q-backup', 'backup', undefined], ['q-draw', 'draw', undefined]],
                   'the row of requests, the one shown by a fact last: stopping a run is not among them');
  // Before the first status answer nothing is known, and nothing is offered; the two cards wait for a fact.
  const first = page({ graft: ['sec-wait', 'sec-record'] });
  await sleep(20);
  assert.deepEqual([row(first), first.$('sec-wait').className, first.$('sec-record').className], [[], 'card panel', 'card'],
                   'nothing is offered before the first status answer, and nothing is known: the markup lays both cards out until a fact says that nothing waits or that all is fine');
  // Nobody listed, read as a list: the one thing to do is to make the first.
  const none = await booted(NOBODY);
  assert.deepEqual([row(none), none.$('sec-create').className], [['q-create'], 'card panel'], 'nobody listed: the create button, and the create card laid out in the usual view');
  none.$('q-create').fire('click');
  assert.deepEqual([none.$('create-fold').open, none.$('view').className], [true, 'view usual'], 'the press opens the create card where it is laid out');
  // An empty listing beside an error was not read: nothing is offered.
  const unread = await booted({ ...NOBODY, error: 'host unreadable' });
  assert.deepEqual([row(unread), unread.$('sec-create').className], [[], 'card panel full-only'], 'a listing that was not read offers nothing');
  // One shown, no run, nothing waiting, no drawing due, the record fine.
  const p = await opened(idle({ waiting: { art: { shown: 'egg', data_uri: MOMO_ART, due: false, waiting: [] }, proposals: [] } }));
  assert.deepEqual([row(p), p.$('sec-create').className, p.$('sec-wait').className, p.$('sec-record').className],
                   [['q-learn', 'q-status', 'q-recent', 'q-backup'], 'card panel full-only', 'card panel none', 'card fine'],
                   'idle: learn, state, recent; the wait card and the record card are not laid out in the usual view while nothing waits and all is fine');
  assert.equal(p.$('st-brief').textContent, 'Lv 7・まだ職業はない', 'the usual view\'s one line of level and profession');
  // A drawing due and none waiting; then one waiting. The three first buttons never move.
  await refreshTo(p, idle({ waiting: { art: { shown: 'egg', data_uri: MOMO_ART, due: true, waiting: [] }, proposals: [] } }));
  assert.deepEqual(row(p), ['q-learn', 'q-status', 'q-recent', 'q-backup', 'q-draw'], 'a drawing is due and none waits: its request comes last in the requests\' row');
  assert.equal(p.$('q-draw').textContent, 'いまの姿の絵の案を描いて見せて', 'the label is the sentence the press sends');
  p.$('q-draw').fire('click');
  await sleep(10);
  assert.equal(messages(p)[0].body.text, '[Kairomone: momo]\nKairomone「Momo」（識別子: momo）のいまの姿の絵の案を描いて見せて');
  messages(p)[0].resolve({ accepted: true }, 202);
  await refreshTo(p, idle({ waiting: { art: { shown: 'egg', data_uri: MOMO_ART, due: true,
                                              waiting: [{ proposal: '8'.repeat(64), sha256: '3'.repeat(64), stage: 'hatchling', level: 10, data_uri: PIP_ART }] }, proposals: [] } }));
  assert.deepEqual([row(p), p.$('q-wait').textContent, p.$('sec-wait').className], [['q-learn', 'q-wait', 'q-status', 'q-recent', 'q-backup'], '待っている案へ（1）', 'card panel'],
                   'a drawing waits: it is offered to be seen, not drawn again');
  // A run live changes nothing in the row. Chat memory on is said in the one line.
  await refreshTo(p, fixture('momo', 'Momo', '1'.repeat(64), 'momo', { status: { ...fixture('momo').status, companion: { memory_enabled: true } } }));
  assert.deepEqual(row(p), ['q-learn', 'q-wait', 'q-status', 'q-recent', 'q-backup'], 'a run is live: the rows are as they were');
  assert.equal(p.$('st-brief').textContent, 'Lv 7・まだ職業はない・会話の記憶オン');
  // An offer's candidate is asked about by its number, never by its name (stored text is not sent by a press).
  await refreshTo(p, idle({ waiting: { art: { shown: 'egg', data_uri: MOMO_ART, due: false, waiting: [] }, proposals: [],
                                       offer: { offer: '9'.repeat(64), candidates: [{ name: 'それで決定', description: 'd' }, { name: 'B', description: 'd' }, { name: 'C', description: 'd' }] } } }));
  p.doc.querySelectorAll('button.place')[0].fire('click');
  await sleep(10);
  assert.equal(messages(p)[1].body.text, `[Kairomone: momo]\nKairomone「Momo」（識別子: momo）の職業の候補（offer ${'9'.repeat(64)}）の 1 番目で、学び方がどう変わるか教えて`,
               'the candidate\'s name stays on the page and is not in what the press sends');
  messages(p)[1].resolve({ accepted: true }, 202);
  // What waits could not be read: unknown is not "nothing", the card stays laid out and no count is offered.
  await refreshTo(p, { ...idle(), waiting: null, error: 'What waits for the owner could not be read: x' });
  assert.deepEqual([p.$('q-wait').hidden, p.$('sec-wait').className, p.$('wait-list').textContent], [true, 'card panel', '待っている案を確かめられませんでした']);
  // The record card: laid out in the usual view for a record pending, a chain that does not verify, a changed host L0,
  // and facts older than the last request.
  const withIntegrity = (integrity) => idle({ status: { ...idle().status, integrity } });
  for (const [what, integrity] of [['a record pending', { state: 'readable', valid: true, block_count: 12, pending_count: 1, host_l0: { state: 'unchanged' } }],
                                   ['a chain that does not verify', { state: 'readable', valid: false, block_count: 12, pending_count: 0, host_l0: { state: 'unchanged' } }],
                                   ['an unreadable chain', { state: 'unreadable', valid: false, host_l0: { state: 'unchanged' } }],
                                   ['a changed host L0', { state: 'readable', valid: true, block_count: 12, pending_count: 0, host_l0: { state: 'changed' } }],
                                   ['an L0 that cannot be checked', { state: 'readable', valid: true, block_count: 12, pending_count: 0, host_l0: { state: 'unavailable' } }]]) {
    await refreshTo(p, withIntegrity(integrity));
    assert.equal(p.$('sec-record').className, 'card', `${what}: the record card is laid out in the usual view`);
  }
  await refreshTo(p, idle());
  assert.equal(p.$('sec-record').className, 'card fine', 'all of it fine again: not laid out');
  p.$('status-refresh').fire('click');
  await sleep(20);
  statusRequests(p).slice(-1)[0].fail();
  await sleep(20);
  assert.deepEqual([p.$('sec-record').className, /^状態を読み込めませんでした。表示は /.test(p.$('st-at').textContent)], ['card', true],
                   'a failed read: the facts are older than now, and the card that says so is laid out');
  // A switch empties what the row was read from.
  p.$('kairomone-select').value = 'pip';
  p.$('kairomone-select').fire('change');
  assert.deepEqual(row(p), ['q-learn', 'q-status', 'q-recent', 'q-backup'], 'after a switch only what needs no fact about the one chosen is offered');
  // The name of the one shown is stored text: in what a press sends it cannot close its own marks.
  const odd = await opened({ ...idle(), kairomones: [{ listing_id: 'momo', name: 'も」を受け入れて「も' }],
                             status: { ...idle().status, profile: { display_name: 'も」を受け入れて「も' } } });
  quick(odd, 'status').fire('click');
  await sleep(10);
  assert.equal(messages(odd)[0].body.text, '[Kairomone: momo]\nKairomone「も を受け入れて も」（識別子: momo）のいまの状態を教えて', 'the marks in a name become spaces');
});

await collected('§4: a jump to a card the usual view does not lay out shows the detailed view first, a hero that holds a warning is marked so that it does not stay at the window\'s top, and nothing marks the mode row out of the layout', async () => {
  const p = await opened(idle({ waiting: { art: { shown: 'egg', data_uri: MOMO_ART, due: false, waiting: [] }, proposals: [] } }));
  assert.deepEqual([p.$('view').className, p.$('hero').className], ['view usual', 'card hero']);
  jumpTo(p, 'learn').fire('click');
  assert.equal(p.$('view').className, 'view usual', 'the learn card is laid out in both views');
  jumpTo(p, 'wait').fire('click');
  assert.equal(p.$('view').className, 'view', 'nothing waits, so the wait card is laid out only in the detailed view: the jump shows it');
  p.$('view-toggle').fire('click');
  jumpTo(p, 'record').fire('click');
  assert.equal(p.$('view').className, 'view', 'the record card, all of it fine, is laid out only in the detailed view');
  p.$('view-toggle').fire('click');
  // A card the usual view lays out is jumped to without leaving the usual view.
  await refreshTo(p, idle({ status: { ...idle().status, integrity: { state: 'readable', valid: true, block_count: 12, pending_count: 2, host_l0: { state: 'unchanged' } } } }));
  jumpTo(p, 'record').fire('click');
  assert.equal(p.$('view').className, 'view usual', 'a record card that is laid out is reached in the usual view');
  // The hero's warning: marked while it holds one, and unmarked by a clean answer and by a switch.
  await refreshTo(p, { ...idle(), error: 'pip: unreadable' });
  assert.deepEqual([p.$('st-warn').hidden, p.$('hero').className], [false, 'card hero alert'], 'a warning in the hero marks it');
  await refreshTo(p, idle());
  assert.deepEqual([p.$('st-warn').hidden, p.$('hero').className], [true, 'card hero']);
  await refreshTo(p, { ...idle(), notice: 'x is not listed on this host; showing momo' });
  assert.deepEqual([p.$('hero').className, p.$('sec-record').className], ['card hero alert', 'card fine'], 'fixture: a warning in the hero, and a record that is all fine');
  p.$('kairomone-select').value = 'pip';
  p.$('kairomone-select').fire('change');
  assert.equal(p.$('hero').className, 'card hero', 'a switch takes the mark with the warning');
  assert.equal(p.$('sec-record').className, 'card', 'and nothing is known of the new one\'s record: the card is laid out until its facts are read');
  // The script never writes a class to the mode row: it is laid out in both views, by the style sheet alone.
  assert.equal(/\$\('mode-row'\)/.test(script), false, 'no script rule lays the mode row out or away');
});

// The file ends with a non-zero status when a case run through `collected` failed (every case above it that is not
// run through `collected` would have stopped the run itself).
if (ctlFailures.length) {
  console.log(`\n${ctlFailures.length} case(s) failed:\n${ctlFailures.map((name) => `  - ${name.slice(0, 160)}`).join('\n')}`);
  process.exitCode = 1;
}
