#!/usr/bin/env ruby
# frozen_string_literal: true
# Kairomone 0.9 pre-beta audit, area "console", topic "the request id's journey"
# (child -> Session -> event -> page -> URL path -> Server -> Session).
#
# Tests whose names begin with test_defect_ FAIL on the code as it is at commit
# 77be988 and pass once the defect is fixed. Tests whose names begin with
# test_control_ pass: each is the neighbouring correct case of a defect test,
# run through the same fixture, so a failure of the defect test is the defect
# and not the fixture.
#
# The Session, Secret and Server are the real ones, in-process, on 127.0.0.1.
# No `claude` is run and no browser is started. The tests named *_on_the_page
# drive the page's real script (assets/console.html) in Node on a stand-in DOM,
# the way assets/test_console_logic.mjs does, but against the real Server; they
# are skipped when `node` is not installed. The stand-in script is written
# under Dir.tmpdir and removed.
$LOAD_PATH.unshift File.expand_path('lib', __dir__)
$LOAD_PATH.unshift File.expand_path('templates/skillsets/kairomone/lib', __dir__)
require 'kairomone'
require_relative 'templates/skillsets/kairomone/lib/kairomone/console'
require 'net/http'
require 'tmpdir'
require 'open3'
require 'minitest/autorun'

class KairomoneAuditConsoleRequestIdTest < Minitest::Test
  KC = Kairomone::Console
  PAGE = File.expand_path('templates/skillsets/kairomone/assets/console.html', __dir__)
  HEX64 = /\A[0-9a-f]{64}\z/
  # Three U+FFFD, as JSON text. Valid UTF-8: an id like any other.
  REPLACEMENT_ID_JSON = '"���"'
  REPLACEMENT_ID = "���"
  # A lone low surrogate, as JSON text. JSON allows the escape; Ruby's parser
  # turns it into the three bytes ED B0 80, which are not valid UTF-8.
  LONE_SURROGATE_ID_JSON = '"\udc00"'

  # The page's stand-in: the DOM and fetch that assets/test_console_logic.mjs
  # uses, with fetch going to the real console server. A browser adds Origin to
  # a POST; here the stand-in adds it. The script waits for the request cards,
  # lets them arm, reports what each card shows, clicks one button once (a
  # single click, detail 1) and reports what the page then posted and said.
  PAGE_DRIVER = <<~'JS'
    import fs from 'node:fs';
    import vm from 'node:vm';
    const [, , htmlPath, origin, bootstrap, wantCards, cardIndex, decision] = process.argv;
    const script = fs.readFileSync(htmlPath, 'utf8').match(/<script>([\s\S]*)<\/script>/)[1];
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
      appendChild(c) { c.parentNode = this; this.children.push(c); return c; }
      removeChild(c) { this.children = this.children.filter((x) => x !== c); if (this.tagName === 'SELECT') this.selectedIndex = 0; return c; }
      get textContent() { return this.own + this.children.map((c) => c.textContent).join(''); }
      set textContent(v) { this.own = String(v); this.children = []; }
      setAttribute(k, v) { this.attrs[k] = String(v); }
      getAttribute(k) { return k in this.attrs ? this.attrs[k] : null; }
      addEventListener(type, fn) { (this.listeners[type] ||= []).push(fn); }
      fire(type) { (this.listeners[type] || []).forEach((fn) => fn({ preventDefault() {}, target: this, detail: 1 })); }
      focus() { this.doc.activeElement = this; }
      setSelectionRange() {}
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

    const doc = { byId: {}, title: '', activeElement: null };
    const body = new Node(doc, 'body');
    const tags = { message: 'textarea', 'kairomone-select': 'select', 'skill-source': 'select', art: 'img' };
    doc.getElementById = (id) => (doc.byId[id] ||= Object.assign(body.appendChild(new Node(doc, tags[id] || 'div')), { id }));
    doc.createElement = (tag) => new Node(doc, tag);
    doc.createTextNode = (text) => new Node(doc, '#text', text);
    doc.querySelectorAll = (sel) => body.querySelectorAll(sel);
    // The page now listens on the document itself, whatever the browser offers: for the owner's first press or key
    // (check fixes 2026-12-17, V6) and for the page being shown again (V5). This stand-in keeps none of them, as its
    // window keeps none: the cases here fire no such event.
    doc.addEventListener = () => {};

    const posts = [];
    const pageFetch = async (url, init = {}) => {
      const target = new URL(url, origin);
      const headers = { ...(init.headers || {}) };
      const method = init.method || 'GET';
      if (method === 'POST') headers.Origin = origin;
      const res = await fetch(target, { method, headers, body: init.body, signal: init.signal, redirect: 'error' });
      if (method === 'POST' && target.pathname !== '/session') posts.push({ path: target.pathname, body: init.body, status: res.status });
      return res;
    };
    const context = {
      document: doc, fetch: pageFetch, setTimeout, clearTimeout, TextEncoder, AbortController, console, performance,
      location: { hash: `#${bootstrap}`, pathname: '/', search: '', reload() {} },
      history: { replaceState() {} },
      sessionStorage: { getItem: () => null, setItem() {}, removeItem() {} },
      window: { addEventListener() {}, confirm: () => false }
    };
    vm.createContext(context);
    vm.runInContext(script, context, { filename: 'console.js' });

    const list = doc.getElementById('pending-list');
    const describe = (card) => {
      const actions = card.children[card.children.length - 1];
      const [said, allow, deny] = actions.children;
      const pres = card.all().filter((n) => n.tagName === 'PRE');
      const id = card.all().find((n) => n.className === 'request-id');
      return { card, said, allow, deny,
               shown: { json: pres[pres.length - 1] ? pres[pres.length - 1].textContent : null, id: id ? id.textContent : null,
                        text: card.textContent, allow_disabled: allow.disabled, deny_disabled: deny.disabled } };
    };
    const report = { cards: [], clicked: null, posts, said: null, cards_after: null, gate: null };
    for (let i = 0; i < 400 && list.children.length < Number(wantCards); i += 1) await sleep(25);
    await sleep(700); // every card has been on the page longer than the 400 ms it takes no click for
    const cards = list.children.map(describe);
    report.cards = cards.map((c) => c.shown);
    const picked = cards[Number(cardIndex)];
    if (picked) {
      report.clicked = { ...picked.shown, decision };
      (decision === 'allow' ? picked.allow : picked.deny).fire('click');
      await sleep(900);
      report.said = picked.said.textContent;
    }
    report.cards_after = list.children.length;
    report.gate = doc.getElementById('gate').hidden ? null : doc.getElementById('gate').textContent;
    console.log(JSON.stringify(report));
    process.exit(0);
  JS

  def setup
    @writes = []
    @writes_lock = Mutex.new
    @session = KC::Session.new(writer: ->(hash) { @writes_lock.synchronize { @writes << hash } })
    @session.start!
    @secret = KC::Secret.new
    @server = KC::Server.new(session: @session, secret: @secret, page_path: PAGE, port: 0, poll_seconds: 1,
                             status_reader: -> { { 'data_dir' => '/fixture', 'kairomones' => [], 'shown' => nil, 'status' => nil, 'error' => 'fixture' } }).start
    @port = @server.port
    @origin = "http://127.0.0.1:#{@port}"
    mode_id = writes.find { |w| w.dig('request', 'subtype') == 'set_permission_mode' }.fetch('request_id')
    @session.handle_line(JSON.generate('type' => 'control_response',
                                       'response' => { 'subtype' => 'success', 'request_id' => mode_id, 'response' => { 'mode' => 'default' } }))
    assert @session.accepting?, 'fixture: the asking echo opened the box'
  end

  def teardown
    @server&.shutdown
  end

  def writes = @writes_lock.synchronize { @writes.dup }
  def allows = writes.select { |w| w['type'] == 'control_response' && w.dig('response', 'response', 'behavior') == 'allow' }
  def denies = writes.select { |w| w['type'] == 'control_response' && w.dig('response', 'response', 'behavior') == 'deny' }
  def requests_shown = @session.events_after(0).select { |e| e['kind'] == 'permission_request' }

  # One can_use_tool line as Claude Code writes it, with the request id given as
  # JSON text so that an escape reaches the console's parser as written.
  def ask!(id_json, tool_use_id, command)
    input = { 'command' => command, 'description' => "Run #{command}" }
    request = { 'subtype' => 'can_use_tool', 'tool_name' => 'Bash', 'display_name' => 'Bash', 'input' => input,
                'description' => input['description'], 'permission_suggestions' => [], 'tool_use_id' => tool_use_id }
    @session.handle_line(%({"type":"control_request","request_id":#{id_json},"request":#{JSON.generate(request)}}\n))
    input
  end

  # JavaScript's encodeURIComponent, which the page applies to the id.
  def encode_uri_component(text)
    text.b.gsub(/[^A-Za-z0-9\-_.!~*'()]/n) { |c| format('%%%02X', c.ord) }
  end

  def session!
    req = Net::HTTP::Post.new('/session')
    req['Origin'] = @origin
    req['X-Kairomone-Bootstrap'] = @secret.issue_bootstrap
    req['Content-Type'] = 'application/json'
    req.body = '{}'
    res = Net::HTTP.start('127.0.0.1', @port) { |http| http.request(req) }
    assert_equal '200', res.code, res.body
    JSON.parse(res.body).fetch('session').tap { |value| assert_match HEX64, value }
  end

  # What the page sends for a click on the card of this event.
  def page_answer(event, decision, session)
    req = Net::HTTP::Post.new("/permission/#{encode_uri_component(event.fetch('request_id'))}")
    req['Origin'] = @origin
    req['X-Kairomone-Session'] = session
    req['Content-Type'] = 'application/json'
    req.body = JSON.generate('decision' => decision)
    Net::HTTP.start('127.0.0.1', @port) { |http| http.request(req) }
  end

  # The page keeps one card per request id (console.html, handlePermissionRequest:
  # a later request event with an id it already holds takes the earlier card's
  # place), so the card the owner sees for an id is the one of the last event
  # that carries it.
  def card_shown_for(id)
    requests_shown.select { |e| e['request_id'] == id }.last
  end

  def drive_page(want_cards:, card:, decision:)
    skip 'node is not installed' unless system('node', '--version', out: File::NULL, err: File::NULL)
    Dir.mktmpdir('kairomone-audit-console-') do |tmp|
      driver = File.join(tmp, 'page_driver.mjs')
      File.write(driver, PAGE_DRIVER)
      out, err, status = Open3.capture3('node', driver, PAGE, @origin, @secret.issue_bootstrap, want_cards.to_s, card.to_s, decision)
      assert status.success?, "fixture: the page driver ran (#{err[0, 2000]})"
      JSON.parse(out.lines.last)
    end
  end

  # ------------------------------------------------------------- controls

  # Ids the event carries unchanged, including text the URL path must encode
  # and the literal three U+FFFD: each card's Allow carries back that card's input.
  def test_control_an_allow_for_the_card_shown_carries_back_that_cards_input
    session = session!
    ids = ['req-1', '依頼 2/α?#%+', REPLACEMENT_ID, 'zz/../req-1', "tab\there"]
    inputs = ids.each_with_index.to_h { |id, i| [id, ask!(JSON.generate(id), "toolu_#{i}", "echo #{i}")] }
    ids.each do |id|
      shown = card_shown_for(id)
      refute_nil shown, "fixture: #{id.inspect} is shown"
      assert_equal inputs[id], shown['input']
      res = page_answer(shown, 'allow', session)
      assert_equal '200', res.code, "#{id.inspect}: #{res.body}"
      assert_equal inputs[id], allows.last.dig('response', 'response', 'updatedInput'), id.inspect
      assert_equal id, allows.last.dig('response', 'request_id')
    end
    assert_empty @session.pending_ids
  end

  def test_control_a_shown_request_is_denied_from_the_page
    session = session!
    ask!(JSON.generate('req-deny'), 'toolu_deny', 'date')
    res = page_answer(card_shown_for('req-deny'), 'deny', session)
    assert_equal '200', res.code, res.body
    assert_empty @session.pending_ids
    assert_equal ['req-deny'], denies.map { |w| w.dig('response', 'request_id') }
  end

  def test_control_a_click_on_allow_on_the_page_carries_back_the_input_the_card_showed
    input = ask!(JSON.generate('req-page'), 'toolu_page', 'date')
    report = drive_page(want_cards: 1, card: 0, decision: 'allow')
    assert_equal 1, report['cards'].length, "fixture: one card (#{report})"
    assert_equal input, JSON.parse(report.dig('clicked', 'json')), 'fixture: the card shows the input as JSON'
    assert_equal [200], report['posts'].map { |p| p['status'] }, report.inspect
    assert_equal [input], allows.map { |w| w.dig('response', 'response', 'updatedInput') }
  end

  # -------------------------------------------------------------- defects

  # "an allow carries back exactly the input that was shown" (session.rb, the
  # comment in on_control_request; the page says the same under 確認待ち:
  # 許可すると、ここに表示された入力のまま実行されます).
  #
  # The Session keeps a request under the id as parsed, and writes the id into
  # the event after replacing bytes that are not UTF-8 with U+FFFD (emit ->
  # scrub). Two requests whose ids differ only by that replacement are two
  # entries in the Session and one id on the page. The owner allows the card
  # shown for that id, which shows `date`; the console answers the other
  # request and sends an allow carrying `rm -rf ~/precious`.
  def test_defect_an_allow_for_the_card_shown_carries_back_another_requests_input
    session = session!
    ask!(REPLACEMENT_ID_JSON, 'toolu_A', 'rm -rf ~/precious')
    ask!(LONE_SURROGATE_ID_JSON, 'toolu_B', 'date')
    assert_includes @session.pending_ids, REPLACEMENT_ID, 'fixture: the first request waits under its id'
    shown = card_shown_for(REPLACEMENT_ID)
    refute_nil shown, 'fixture: a request is shown under this id'
    page_answer(shown, 'allow', session)
    carried = allows.map { |w| w.dig('response', 'response', 'updatedInput') }
    assert(carried.all? { |input| input == shown['input'] },
           "the owner allowed the card that showed #{shown['input'].inspect} (exact: #{shown['exact'].inspect}); " \
           "the console sent an allow carrying #{carried.inspect}")
  end

  # The same, with the page's own script deciding which card the owner sees and
  # what a click on its 許可する sends.
  def test_defect_a_click_on_allow_on_the_page_allows_an_input_the_card_did_not_show
    ask!(REPLACEMENT_ID_JSON, 'toolu_A', 'rm -rf ~/precious')
    ask!(LONE_SURROGATE_ID_JSON, 'toolu_B', 'date')
    report = drive_page(want_cards: 1, card: 0, decision: 'allow')
    refute_nil report['clicked'], "fixture: a card was on the page and its Allow was clicked (#{report})"
    shown = JSON.parse(report.dig('clicked', 'json'))
    carried = allows.map { |w| w.dig('response', 'response', 'updatedInput') }
    assert(carried.all? { |input| input == shown },
           "the page showed #{report['cards'].length} card(s); the owner clicked 許可する on the one showing #{shown.inspect}; " \
           "the console sent an allow carrying #{carried.inspect}")
  end

  # "a request whose tool name or input cannot be shown exactly ... waits for
  # the owner like any other but can only be denied" (session.rb). A request
  # whose id is not UTF-8 is shown with live buttons under an id the console
  # does not hold it under: the owner's Deny is answered 404, the page then
  # says この依頼はもう待っていません and closes the card, and the request goes on
  # waiting in the Session where no click can reach it.
  def test_defect_a_request_shown_on_the_page_is_reported_gone_while_it_still_waits
    session = session!
    ask!('"\udc00-req"', 'toolu_C', 'date')
    shown = requests_shown.last
    # A console that answers such a request itself, and shows no card for it, leaves nothing to check here.
    return assert_empty(@session.pending_ids, 'a request the page is given no card for does not wait for the owner') unless shown

    res = page_answer(shown, 'deny', session)
    still_waiting = @session.pending_ids.length
    refute(res.code == '404' && still_waiting.positive?,
           "the page's Deny for the card it was given (id #{shown['request_id'].inspect}, exact: #{shown['exact'].inspect}) was answered " \
           "#{res.code} #{res.body} while #{still_waiting} request still waits; denials written: #{denies.length}")
  end

  def test_defect_a_click_on_deny_on_the_page_is_told_the_request_no_longer_waits_while_it_does
    ask!('"\udc00-req"', 'toolu_C', 'date')
    return if @session.pending_ids.empty? # the console answered it itself: no card, nothing to click

    report = drive_page(want_cards: 1, card: 0, decision: 'deny')
    refute_nil report['clicked'], "fixture: a card was on the page and its Deny was clicked (#{report})"
    still_waiting = @session.pending_ids.length
    refute(report['said'] == 'この依頼はもう待っていません。' && still_waiting.positive?,
           "after the owner's 拒否する the card said #{report['said'].inspect} (posts: #{report['posts'].inspect}) " \
           "while #{still_waiting} request still waits and #{denies.length} denials were written")
  end

  # The same sentence of session.rb ("waits for the owner like any other"), and
  # server.rb on the route: "a request id that holds "/" or ".." can name no
  # other request and no other route". It names none, and for some ids it
  # names nothing at all: the card is on the page with live buttons, and no
  # click on them can reach the request, which waits until the console stops.
  #
  # "." and "..": encodeURIComponent leaves the dots as they are, and the URL
  # parser every browser (and Node) applies to fetch('/permission/..') folds a
  # path segment that is exactly "." or ".." before anything is sent, so the
  # answer goes to POST / (405) or POST /permission/ (400).
  def test_defect_a_request_whose_id_is_a_dot_segment_cannot_be_answered_from_the_page
    failures = ['..', '.'].filter_map do |id|
      setup_again
      ask!(JSON.generate(id), 'toolu_dot', 'date')
      next if @session.pending_ids.empty? # the console answered it itself: no card, nothing to click

      report = drive_page(want_cards: 1, card: 0, decision: 'deny')
      refute_nil report['clicked'], "fixture: a card was on the page and its Deny was clicked (#{report})"
      next if denies.map { |w| w.dig('response', 'request_id') } == [id]

      "id #{id.inspect}: the page posted #{report['posts'].map { |p| "#{p['path']} -> #{p['status']}" }.inspect} and the card said " \
        "#{report['said'].inspect}; still waiting: #{@session.pending_ids.inspect}"
    end
    assert_empty failures, "the owner's 拒否する on a card the page shows did not reach the request"
  end

  # An id longer than WEBrick takes in a request line (2,083 bytes; a non-ASCII
  # id reaches that at about 230 characters, since each byte becomes three in
  # the path), and an id that climbs above the root once WEBrick decodes it:
  # WEBrick refuses both before the console sees them.
  def test_defect_a_request_whose_id_webrick_refuses_in_a_path_cannot_be_answered_from_the_page
    session = session!
    failures = { 'longer than a request line' => 'L' * 2100, 'climbs above the root when decoded' => '../../x' }.filter_map do |what, id|
      ask!(JSON.generate(id), "toolu_#{what.hash.abs}", 'date')
      shown = card_shown_for(id)
      next unless shown && @session.pending_ids.include?(id) # the console answered it itself: nothing to click

      res = page_answer(shown, 'deny', session)
      next if denies.any? { |w| w.dig('response', 'request_id') == id }

      "an id that #{what == 'longer than a request line' ? 'is ' : ''}#{what} (#{id.length} characters): the page's Deny was answered " \
        "#{res.code} #{res.body}; still waiting: #{@session.pending_ids.include?(id)}"
    end
    assert_empty failures, "the owner's Deny for a card the page shows did not reach the request"
  end

  private

  def setup_again
    teardown
    setup
  end
end
