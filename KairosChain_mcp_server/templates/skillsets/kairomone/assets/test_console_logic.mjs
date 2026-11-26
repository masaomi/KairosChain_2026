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
function page(options = {}) {
  const doc = { byId: {}, title: '', activeElement: null };
  const body = new Node(doc, 'body');
  const tags = { message: 'textarea', 'kairomone-select': 'select', 'create-id': 'input', 'create-free': 'textarea', 'learn-cycles': 'input',
                 'skill-source': 'select', art: 'img' };
  doc.getElementById = (id) => (doc.byId[id] ||= Object.assign(body.appendChild(new Node(doc, tags[id] || 'div')), { id }));
  doc.createElement = (tag) => new Node(doc, tag);
  doc.createTextNode = (text) => new Node(doc, '#text', text);
  doc.querySelectorAll = (sel) => body.querySelectorAll(sel);
  graftMarkup(doc, body, options.graft || []);
  // The markup the script finds by class or inside fieldsets.
  for (const key of ['status', 'recent', 'learn', 'backup']) {
    const b = body.appendChild(new Node(doc, 'button'));
    Object.assign(b, { className: 'q' }).setAttribute('data-place', key);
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
                                                                     { reject: () => reject(new TypeError('Failed to fetch')) })));
    }
    // reject: no answer at all, the fetch itself rejects, as a browser's does when the console's reply never arrives (R10).
    return new Promise((resolve, reject) => requests.push({ url, method: init.method, body: init.body ? JSON.parse(init.body) : null,
                                                             resolve: (data, status = 200) => resolve(answer(status, data)),
                                                             fail: () => resolve(answer(500, { error: 'stand-in failure' })),
                                                             reject: () => reject(new TypeError('Failed to fetch')) }));
  };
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
  const context = {
    document: doc, fetch, setTimeout, clearTimeout, TextEncoder, AbortController, console, performance,
    location: { hash: options.reload || options.bootstrap === 'none' ? '' : `#${TOKEN}`, pathname: '/', search: '', reload() {} },
    history: { replaceState() {} },
    sessionStorage: storage,
    window: { addEventListener() {}, confirm: () => options.confirm === true }
  };
  vm.createContext(context);
  vm.runInContext(script, context, { filename: 'console.js' });
  return { doc, requests, emit, failPoll, storage, $: (id) => doc.getElementById(id) };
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
  p.doc.querySelectorAll('button.q')[0].fire('click');
  assert.equal(p.$('message').value, 'Kairomone「Pip」（識別子: pip）のいまの状態を教えて');
  console.log('PASS: a switch survives a status answer already in flight');
}

// What the owner typed stays when one placed text replaces another.
{
  const p = await booted();
  const [status, recent] = p.doc.querySelectorAll('button.q');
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
  p.doc.querySelectorAll('button.q')[0].fire('click');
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
  p.doc.querySelectorAll('button.q')[1].fire('click');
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
  console.log('PASS: the left column shows profession, lean and skills, and clearing the lean is placed');
}

// The learn panel: N cycles placed as the owner chose them, a stop request,
// the live run's counts, lifetime cycles (unknown is not zero), the
// operator limit only when declared, and the learned subjects.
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
  for (const bad of ['0', '1000', '2.5', '-1', 'abc', '']) {
    p.$('message').value = '';
    p.$('learn-cycles').value = bad;
    p.$('learn-start').fire('click');
    assert.equal(p.$('message').value, '', `${JSON.stringify(bad)} is not placed`);
    assert.equal(p.$('learn-msg').hidden, false);
  }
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
  console.log('PASS: the learn panel places N cycles and a stop, and shows the counts and the limit');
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
  assert.equal(p.$('message').value, `Kairomone「Momo」（識別子: momo）の学んだ知識「Ferns」（growth_fern、sha256: ${'e'.repeat(64)}）から、スキルの案を作って全部見せて`);
  p.doc.querySelectorAll('button.place')[0].fire('click');
  assert.equal(p.$('message').value, `Kairomone「Momo」（識別子: momo）のスキルの案 ${'5'.repeat(64)}（中身の sha256: ${'6'.repeat(64)}）を全部見せて`);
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
const answerButtons = (p) => p.doc.querySelectorAll('button.jump').filter((b) => b.getAttribute('data-jump') === 'wait' && b.id !== 'wait-note');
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

// R12: a mode request the console could not confirm is over for the page too. The session emits mode_unconfirmed
// {target} with N12; the page forgets the request, so the switch shows the last reported mode, the mode note is cleared,
// and the next press asks for the mode the owner chose. A press here is a browser's click on the checkbox: it flips the
// box, then change fires.
{
  const N12 = SAMPLES.find((s) => s.row === 'N12').text;
  const press = (p) => { const box = p.$('auto-switch'); box.checked = !box.checked; box.fire('change'); };
  const modePosts = (p) => p.requests.filter((r) => r.url === '/mode');
  const unknownKind = (p) => p.$('log').all().filter((n) => n.textContent.includes('知らない種類の出来事'));
  for (const [what, reported, chose, target] of [['the owner asked for auto from the asking mode', 'default', 'auto', 'auto'],
                                                  ['the owner asked for the asking mode from auto', 'auto', 'ask', 'default']]) {
    const p = await opened(undefined, { confirm: true });
    if (reported !== 'default') await p.emit({ kind: 'mode', word: reported, asking: false, source: 'status' });
    const shows = reported !== 'default'; // the switch is on for a mode that does not ask
    assert.equal(p.$('auto-switch').checked, shows, `${what}: fixture: the switch shows the reported mode ${reported}`);
    const badge = p.$('mode-badge').textContent;
    press(p);
    await sleep(10);
    assert.deepEqual(modePosts(p).map((r) => r.body), [{ mode: chose }], `${what}: fixture: the switch posts ${chose}`);
    modePosts(p)[0].resolve({ accepted: true }, 202);
    await sleep(10);
    assert.equal(p.$('mode-note').hidden, false, `${what}: fixture: the note says the switch was sent`);
    // As the session emits them: refused while the request waits, then N12 and mode_unconfirmed when the answer fails.
    await p.emit({ kind: 'accepting', value: false, reason: 'mode_unconfirmed' });
    await p.emit({ kind: 'notice', text: N12 }, { kind: 'mode_unconfirmed', target });
    assert.equal(p.$('auto-switch').checked, shows, `${what}: the switch shows the last reported mode, ${reported}, again`);
    assert.deepEqual([p.$('mode-note').textContent, p.$('mode-note').hidden], ['', true], `${what}: the mode note is cleared`);
    assert.equal(p.$('mode-badge').textContent, badge, `${what}: the badge still shows the last reported mode`);
    assert.equal(p.$('auto-switch').disabled, false, `${what}: a mode is known, so the switch can be pressed`);
    assert.deepEqual(unknownKind(p), [], `${what}: mode_unconfirmed is an event the page knows`);
    assert.ok(p.$('log').querySelectorAll('li.notice').some((li) => li.textContent.includes(N12)), `${what}: N12 is in the log`);
    press(p);
    await sleep(10);
    assert.deepEqual(modePosts(p).map((r) => r.body), [{ mode: chose }, { mode: chose }], `${what}: the next press asks for ${chose} again`);
  }
  // The console's own first request fails: N12 and mode_unconfirmed come with no request of the page's; nothing breaks.
  const first = await booted();
  await first.emit({ kind: 'child_started', session_id: 'session-fixture', resumed: false }, { kind: 'accepting', value: false, reason: 'mode_unconfirmed' },
                   { kind: 'notice', text: N12 }, { kind: 'mode_unconfirmed', target: 'default' });
  assert.deepEqual(unknownKind(first), [], 'the first answer failed: mode_unconfirmed is an event the page knows');
  assert.deepEqual([first.$('mode-badge').textContent, first.$('auto-switch').disabled], ['モード: 不明', true], 'no mode is known, and the switch stays off');
  console.log('PASS: R12: after mode_unconfirmed the switch shows the last reported mode, the mode note is cleared, and the next press asks again for the mode the owner chose');
}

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
  const EXITED_SAYS = 'Claude Code は終了しています。';
  const STOPPED_SAYS = 'コンソールは停止しています。';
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
// page, and no late answer writes beside the end: the send's line and the mode note take only clearing. The page ends
// here as R11 and R12 have it: the console said stopped, and a poll then failed.
{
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
  const LATE_WORDS = ['中断を送りました', '中断できませんでした', '中断の頼みがどうなったか分かりません', '返事がありませんでした', '送れませんでした',
                      '会話が届いたかどうか分かりません', '切り替えを送りました', '切り替えられませんでした', '切り替えの頼みがどうなったか分かりません', ...REVOKED];
  for (const [url, start] of REQUESTS) {
    for (const [what, answerIt] of LATE) {
      const p = await opened(undefined, { confirm: true });
      start(p);
      await sleep(10);
      const inFlight = p.requests.filter((r) => r.url === url);
      assert.equal(inFlight.length, 1, `${url}, ${what}: fixture: the request is in flight`);
      await endConsole(p, `${url}, ${what}: the console stopped while the request was in flight`);
      const before = endView(p);
      answerIt(inFlight[0]);
      await sleep(20);
      // A late 403 to /mode is the one late answer that clears: its handler clears the mode note, and clearing still works.
      const expected = url === '/mode' && what === 'a late 403' ? { ...before, note: ['', true] } : before;
      assert.deepEqual(endView(p), expected, `${url}, ${what} after the page ended writes nothing beside the end`);
      for (const words of LATE_WORDS) assert.ok(!saysInView(p, words), `${url}, ${what}: nothing in view says 「${words}」 beside 「${ENDED}」`);
    }
  }
  console.log('PASS: R13: after the end, a late 403 to /stop leaves the gate and the connection line at the end, late answers to /interrupt, /message and /mode write nothing beside it, and clearing still works');
}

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
// that names 「確認あり」 for the console's first request (memo §9.2). The three cases below replace that one and are written
// from the amended bullet ("The composer's reason while a mode is unconfirmed names what the page waits for"), not from the
// page. The first draft's claim about a refused message's line is not carried over: the amended bullet names the composer's
// reason only. Where two of the bullet's cases hold at once (a switch the owner makes after mode_unconfirmed, before the
// next report), the bullet does not say which sentence the composer gives, and nothing here pins it.
const R13_ASKING = '「確認あり」になったと Claude Code が報告するまで、会話は送れません。';
const R13_AUTO = '確認なし（auto）への切り替えを Claude Code が確かめるまで、会話は送れません。';
const R13_RECHOOSE = 'モードが確かめられるまで、会話は送れません（スイッチで選び直せます）。';
const R13_RESTART = 'モードが確かめられるまで、会話は送れません（スイッチが押せないので、コンソールを止めて起動し直してください）。';
const composerReason = (p) => [p.$('reason').textContent, p.$('reason').hidden];
// A press is a browser's click on the checkbox: it flips the box, then change fires.
const pressSwitch = (p) => { const box = p.$('auto-switch'); box.checked = !box.checked; box.fire('change'); };
const modePostsOf = (p) => p.requests.filter((r) => r.url === '/mode');
// A page whose owner switched to auto and Claude Code confirmed it, as the session emits it: refused while the request
// waits, then the echo and accepting.
async function confirmedInAuto() {
  const p = await opened(undefined, { confirm: true });
  pressSwitch(p);
  await sleep(10);
  assert.deepEqual(modePostsOf(p).map((r) => r.body), [{ mode: 'auto' }], 'fixture: the switch asks for auto');
  modePostsOf(p)[0].resolve({ accepted: true }, 202);
  await sleep(10);
  await p.emit({ kind: 'accepting', value: false, reason: 'mode_unconfirmed' });
  await p.emit({ kind: 'mode', word: 'auto', asking: false, source: 'echo' }, { kind: 'accepting', value: true, reason: null });
  assert.deepEqual([p.$('mode-badge').textContent, p.$('auto-switch').checked, p.$('message').disabled], ['確認なし（auto）', true, false],
                   'fixture: auto is confirmed, the switch shows it, and the box is open');
  return p;
}

// R13 as amended: the console's first request and an owner's switch back to asking keep 「「確認あり」になったと Claude Code が
// 報告するまで、会話は送れません。」. A switch back from a mode that does not ask is confirmed only when the status line agrees after
// the echo (the session waits for both), so the sentence stays until then.
{
  // The console's first request: the child started, the console asked for the asking mode, and nothing is reported yet.
  const p = await booted();
  await p.emit({ kind: 'child_started', session_id: 'session-fixture', resumed: false }, { kind: 'accepting', value: false, reason: 'mode_unconfirmed' });
  assert.equal(p.$('mode-badge').textContent, 'モード: 不明', 'fixture: no mode is reported yet');
  assert.deepEqual(composerReason(p), [R13_ASKING, false], 'the console\'s first request: the composer says it waits for 「確認あり」, in view');

  // The owner's switch back to asking, from auto that Claude Code confirmed.
  const q = await confirmedInAuto();
  pressSwitch(q);
  await sleep(10);
  const back = modePostsOf(q)[1];
  assert.deepEqual(back && back.body, { mode: 'ask' }, 'fixture: the switch asks for the asking mode');
  await q.emit({ kind: 'accepting', value: false, reason: 'mode_unconfirmed' });
  assert.deepEqual(composerReason(q), [R13_ASKING, false], 'the owner\'s switch back to asking, refused before the console answered: it waits for 「確認あり」, in view');
  back.resolve({ accepted: true }, 202);
  await sleep(10);
  assert.deepEqual(composerReason(q), [R13_ASKING, false], 'the owner\'s switch back to asking, after the console answered 202: the same');
  await q.emit({ kind: 'mode', word: 'default', asking: true, source: 'echo' });
  assert.deepEqual(composerReason(q), [R13_ASKING, false], 'the owner\'s switch back to asking, after the echo while the status line is awaited: the same');
  await q.emit({ kind: 'mode', word: 'default', asking: true, source: 'status' }, { kind: 'accepting', value: true, reason: null });
  assert.deepEqual(composerReason(q), ['', true], 'once the status line confirms the asking mode, the composer says nothing');
  console.log('PASS: R13 as amended: the console\'s first request and an owner\'s switch back to asking, until the status line confirms it, keep 「「確認あり」になったと Claude Code が報告するまで、会話は送れません。」');
}

// R13 as amended: while the owner's switch to auto is pending the composer says 「確認なし（auto）への切り替えを Claude Code が
// 確かめるまで、会話は送れません。」, whether the session's refusal reaches the page before or after the console's 202, and it names
// no asking mode. Claude Code's echo of auto ends the switch, and the composer then says nothing.
{
  for (const [what, refusedFirst] of [['refused before the console answered', true], ['refused after the console answered 202', false]]) {
    const p = await opened(undefined, { confirm: true });
    pressSwitch(p);
    await sleep(10);
    const posted = modePostsOf(p);
    assert.deepEqual(posted.map((r) => r.body), [{ mode: 'auto' }], `${what}: fixture: the switch asks for auto`);
    if (refusedFirst) {
      await p.emit({ kind: 'accepting', value: false, reason: 'mode_unconfirmed' });
      assert.deepEqual(composerReason(p), [R13_AUTO, false], `${what}: before the console answered, the composer says it waits for Claude Code to confirm auto, in view`);
    }
    posted[0].resolve({ accepted: true }, 202);
    await sleep(10);
    if (!refusedFirst) await p.emit({ kind: 'accepting', value: false, reason: 'mode_unconfirmed' });
    assert.deepEqual(composerReason(p), [R13_AUTO, false], `${what}: after the console answered 202, the composer says it waits for Claude Code to confirm auto, in view`);
    assert.doesNotMatch(p.$('reason').textContent, /確認あり/, `${what}: and names no asking mode`);
    await p.emit({ kind: 'notice', text: 'Claude Code: an unrelated notice' }, { kind: 'accepting', value: false, reason: 'mode_unconfirmed' });
    assert.deepEqual(composerReason(p), [R13_AUTO, false], `${what}: other events leave it while the switch is pending`);
    await p.emit({ kind: 'mode', word: 'auto', asking: false, source: 'echo' }, { kind: 'accepting', value: true, reason: null });
    assert.deepEqual(composerReason(p), ['', true], `${what}: once the echo confirms auto, the composer says nothing`);
  }
  console.log('PASS: R13 as amended: while the owner\'s switch to auto is pending the composer says 「確認なし（auto）への切り替えを Claude Code が確かめるまで、会話は送れません。」, before or after the console\'s 202, and names no asking mode');
}

// R13 as amended: after mode_unconfirmed, until the next mode report, the composer says 「モードが確かめられるまで、会話は送れません
// （スイッチで選び直せます）。」 where a mode is known, and 「モードが確かめられるまで、会話は送れません（スイッチが押せないので、
// コンソールを止めて起動し直してください）。」 where none is known yet, so the switch cannot be pressed. The session emits N12 and
// mode_unconfirmed when Claude Code's answer does not confirm a request, and goes on refusing messages as mode_unconfirmed.
// Other events leave the sentence; the next mode report, from whichever source it comes, clears it.
{
  const N12 = SAMPLES.find((s) => s.row === 'N12').text;
  const DOUBT = 'モードが確かめられるまで'; // the start both of the sentences after mode_unconfirmed share
  const unconfirmed = (target) => [{ kind: 'notice', text: N12 }, { kind: 'mode_unconfirmed', target }];
  const others = [{ kind: 'notice', text: 'Claude Code: an unrelated notice' }, { kind: 'accepting', value: false, reason: 'mode_unconfirmed' }];
  for (const [source, how] of [['the status line', 'status'], ['an echo', 'echo'], ['an init line', 'init']]) {
    // A mode known: the owner's switch to auto from the asking mode, or back to asking from auto, which Claude Code's answer
    // does not confirm.
    for (const [what, start, target, reported] of [['a switch to auto', () => opened(undefined, { confirm: true }), 'auto', 'default'],
                                                     ['a switch back to asking', confirmedInAuto, 'default', 'auto']]) {
      const p = await start();
      pressSwitch(p);
      await sleep(10);
      const posted = modePostsOf(p).slice(-1)[0];
      assert.deepEqual(posted.body, { mode: target === 'auto' ? 'auto' : 'ask' }, `${what}: fixture: the switch is posted`);
      posted.resolve({ accepted: true }, 202);
      await sleep(10);
      await p.emit({ kind: 'accepting', value: false, reason: 'mode_unconfirmed' });
      await p.emit(...unconfirmed(target));
      const label = `${what}, then mode_unconfirmed, with ${reported} reported`;
      assert.deepEqual([p.$('mode-badge').textContent.includes(`（${reported}）`), p.$('auto-switch').disabled], [true, false],
                       `${label}: fixture: a mode is known, and the switch can be pressed`);
      assert.deepEqual(composerReason(p), [R13_RECHOOSE, false], `${label}: the composer says the switch can choose again, in view`);
      await p.emit(...others);
      assert.deepEqual(composerReason(p), [R13_RECHOOSE, false], `${label}: other events leave it`);
      await p.emit({ kind: 'mode', word: reported, asking: reported === 'default', source: how });
      assert.ok(!p.$('reason').textContent.includes(DOUBT), `${label}: the next mode report, from ${source}, clears it (${p.$('reason').textContent})`);
    }
    // None known: the console's own first request, which Claude Code's answer does not confirm.
    const q = await booted();
    await q.emit({ kind: 'child_started', session_id: 'session-fixture', resumed: false }, { kind: 'accepting', value: false, reason: 'mode_unconfirmed' });
    await q.emit(...unconfirmed('default'));
    const label = 'the console\'s first request, then mode_unconfirmed, with no mode known';
    assert.deepEqual([q.$('mode-badge').textContent, q.$('auto-switch').disabled], ['モード: 不明', true], `${label}: fixture: the switch cannot be pressed`);
    assert.deepEqual(composerReason(q), [R13_RESTART, false], `${label}: the composer says to stop the console and start it again, in view`);
    await q.emit(...others);
    assert.deepEqual(composerReason(q), [R13_RESTART, false], `${label}: other events leave it`);
    await q.emit({ kind: 'mode', word: 'default', asking: true, source: how });
    assert.ok(!q.$('reason').textContent.includes(DOUBT), `${label}: the next mode report, from ${source}, clears it (${q.$('reason').textContent})`);
  }
  console.log('PASS: R13 as amended: after mode_unconfirmed, until the next mode report, the composer says the switch can choose again where a mode is known and to stop and restart the console where none is, and the next report from the status line, an echo or an init line clears it');
}

// R13: an unconfirmed switch is said beside the last report. After mode_unconfirmed the mode detail adds
// 「この報告のあとの切り替えは、受け付けられたかどうか確かめられていません。」 after the last report, and keeps it until the next mode
// report, from whichever source it comes.
{
  const ADDS = 'この報告のあとの切り替えは、受け付けられたかどうか確かめられていません。';
  const N12 = SAMPLES.find((s) => s.row === 'N12').text;
  const press = (p) => { const box = p.$('auto-switch'); box.checked = !box.checked; box.fire('change'); };
  const detail = (p) => p.$('mode-detail').textContent;
  for (const [what, report] of [['the status line', { kind: 'mode', word: 'default', asking: true, source: 'status' }],
                                ['an echo', { kind: 'mode', word: 'auto', asking: false, source: 'echo' }],
                                ['an init line', { kind: 'mode', word: 'default', asking: true, source: 'init' }]]) {
    const p = await opened(undefined, { confirm: true });
    const before = detail(p);
    assert.ok(before.includes('「default」') && !before.includes(ADDS), `${what}: fixture: the detail names the last report and adds nothing (${before})`);
    press(p);
    await sleep(10);
    p.requests.filter((r) => r.url === '/mode')[0].resolve({ accepted: true }, 202);
    await sleep(10);
    await p.emit({ kind: 'accepting', value: false, reason: 'mode_unconfirmed' });
    assert.ok(!detail(p).includes(ADDS), `${what}: nothing is added while the request waits (${detail(p)})`);
    await p.emit({ kind: 'notice', text: N12 }, { kind: 'mode_unconfirmed', target: 'auto' });
    const doubted = detail(p);
    assert.ok(doubted.startsWith(before), `${what}: after mode_unconfirmed the last report is still said (${doubted})`);
    assert.ok(doubted.endsWith(ADDS), `${what}: and R13's sentence is added after it (${doubted})`);
    // Until the next mode report: other events and another press leave it.
    await p.emit({ kind: 'notice', text: 'Claude Code: an unrelated notice' }, { kind: 'accepting', value: false, reason: 'mode_unconfirmed' });
    press(p);
    await sleep(10);
    const second = p.requests.filter((r) => r.url === '/mode');
    assert.equal(second.length, 2, `${what}: fixture: the next press asks again`);
    second[1].resolve({ accepted: true }, 202);
    await sleep(10);
    assert.ok(detail(p).endsWith(ADDS), `${what}: other events and another press leave the sentence (${detail(p)})`);
    await p.emit(report);
    assert.ok(!detail(p).includes(ADDS), `${what}: the next mode report removes it (${detail(p)})`);
    assert.ok(detail(p).includes(`「${report.word}」`), `${what}: and the detail names that report (${detail(p)})`);
  }
  console.log('PASS: R13: after mode_unconfirmed the mode detail adds R13\'s sentence after the last report, keeps it through other events and another press, and drops it at the next mode report from the status line, an echo or an init line');
}
