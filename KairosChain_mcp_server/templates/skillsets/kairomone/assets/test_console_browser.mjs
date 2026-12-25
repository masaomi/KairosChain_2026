// Real-browser QA for the Kairomone console page (assets/console.html), driven
// end to end: the real console entry runs against a temporary host with a
// scripted fake `claude`, and headless Chromium opens the URL the console
// hands to its browser opener (--open; here a script that records the URL),
// with no network beyond the 127.0.0.1 servers this file starts.
// Gated so that it skips everywhere else:
//
//   KAIROMONE_BROWSER_QA=1 NODE_PATH=<node_modules holding playwright> \
//     node KairosChain_mcp_server/templates/skillsets/kairomone/assets/test_console_browser.mjs
//
// Optional: KAIROS_CORE_LIB (KairosChain lib dir; default ../../../../lib from
// here), RUBY (default "ruby"), CHROMIUM_PATH (default: Playwright's own
// headless shell), KAIROMONE_QA_TMP (default /tmp), KAIROMONE_QA_KEEP=1 keeps
// the temporary hosts. The fake calls no model and no network. Every process
// started here has its temporary root in its command line; teardown stops the
// console and then kills only those. KAIROMONE_QA_NO_SWEEP=1 skips that last
// step where `ps` is not permitted (see sweep).
import assert from 'node:assert/strict';
import { test, before, after } from 'node:test';
import { spawn, execFileSync } from 'node:child_process';
import fs from 'node:fs/promises';
import fsSync from 'node:fs';
import http from 'node:http';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { createRequire } from 'node:module';

if (process.env.KAIROMONE_BROWSER_QA !== '1') {
  console.log('SKIP: optional console browser QA; set KAIROMONE_BROWSER_QA=1 where Ruby, Playwright and Chromium are available.');
  process.exit(0);
}

function loadPlaywright() {
  const bases = [import.meta.url, ...(process.env.NODE_PATH || '').split(path.delimiter).filter(Boolean).map((dir) => path.join(dir, 'noop.js'))];
  for (const base of bases) {
    try { return createRequire(base)('playwright'); } catch { /* try the next base */ }
  }
  throw new Error('Playwright is not installed here; set NODE_PATH to a node_modules directory that holds it');
}

const { chromium } = loadPlaywright();
const ASSETS = path.dirname(fileURLToPath(import.meta.url));
const PACKAGE = path.resolve(ASSETS, '..');
const CORE_LIB = path.resolve(process.env.KAIROS_CORE_LIB || path.join(PACKAGE, '..', '..', '..', 'lib'));
const RUBY = process.env.RUBY || 'ruby';
const RUBY_PATH = execFileSync(RUBY, ['-e', 'print RbConfig.ruby'], { encoding: 'utf8' });
const TMP = process.env.KAIROMONE_QA_TMP || '/tmp';
assert.ok(fsSync.existsSync(path.join(CORE_LIB, 'kairos_mcp.rb')), `KairosChain core lib not found at ${CORE_LIB}; set KAIROS_CORE_LIB`);

const URL_RE = /http:\/\/127\.0\.0\.1:(\d+)\/#([0-9a-f]{64})/g;
// Stands in for the system's browser opener (KAIROMONE_CONSOLE_BROWSER, the
// console's own test hook): the console prints its one-time URL only to a
// terminal, and this harness is not one, so the console is started with
// --open and hands each URL to this script, which records it for the test.
const OPENER_SH = `#!/bin/sh
printf '%s\\n' "$1" >> "$(dirname "$0")/../reports/urls.txt"
`;
const ASKING = '確認あり（default）';
const UNKNOWN = 'モード: 不明';
// The request buttons (button.q) in the order the page holds them, all in the composer's row of requests
// (design 2026-11-30 §7: state, recent, backup, and a drawing while one is due; design 2026-12-17 §8: last, a due
// branch's candidates).
const QUICK = ['いまの状態を教えて', '最近覚えたことを見せて', 'バックアップを取って、検証して', 'いまの姿の絵の案を描いて見せて', '職業の候補を出して'];
// What a request button sends: the text names the Kairomone the page shows.
const WHO = 'Kairomone「Console fixture」（識別子: console_dot）';
const ID_LINE = '[Kairomone: console_dot]';
const VIEW_KEY = 'kairomone-console-view';
const textOfLine = (line) => (typeof line.message.content === 'string' ? line.message.content : line.message.content.map((b) => b.text).join(''));
// Markup, entities and bidirectional controls the stream may carry.
const PAYLOAD = [
  '<script>window.__KX__="script"</script>',
  '<img src=x onerror="window.__KX__=\'img\'">',
  '<svg onload="window.__KX__=\'svg\'"><a href="javascript:window.__KX__=1">x</a></svg>',
  '<iframe srcdoc="<script>parent.__KX__=1</script>"></iframe>',
  '&lt;b&gt;not bold&lt;/b&gt; &amp;amp; &#x3C;i&#x3E; &nbsp;',
  // RLO ... PDF, RLI ... PDI, Hebrew, Arabic
  '\u202Ereversed\u202C \u2067isolated\u2069 \u05E2\u05D1\u05E8\u05D9\u05EA \u0627\u0644\u0639\u0631\u0628\u064A\u0629',
  '{{7*7}} </script><b>bold?</b>',
].join(' | ');

const SETUP_RB = String.raw`
core, pkg, data, init, steps = ARGV
$LOAD_PATH.unshift(core)
$LOAD_PATH.unshift(File.join(pkg, 'lib'))
require 'kairomone'
require 'kairos_mcp/skillset_manager'
KairosMcp.data_dir = data
result = KairosMcp::SkillSetManager.new(skillsets_dir: File.join(data, 'skillsets')).install(pkg)
abort("install failed: #{result.inspect}") unless result[:success]
# Optional fixture steps for the garden page's cases (a JSON object): a kind named by an accepted
# profile, a level reached by distinct L1 entries, a drawing proposed and left waiting (its proposal
# ID goes to reports/proposal.txt for a later acceptance). look: the birth's random value, for an
# individual born with the picture library; without it the birth is one of 0.10.0's, so that the cases
# about the shipped starters and eggs do not depend on a draw.
require 'json'
plan = steps && !steps.empty? ? JSON.parse(steps) : {}
if plan['look']
  Kairomone::Birth.define_singleton_method(:value_roll) { plan['look'] }
else
  Kairomone::Looks.define_singleton_method(:birth_version) { nil }
end
Kairomone::Instance.new(host_root: data, bind: false).init(kairomone_id: 'console_dot', display_name: 'Console fixture') if init == 'init'
if init == 'init' && !plan.empty?
  store = Kairomone::Instance.new(host_root: data, kairomone: 'console_dot')
  if plan['kind']
    fields = { 'name' => 'Console fixture', 'kind' => plan['kind'], 'kind_label' => 'Fox', 'appearance' => 'A small round fox',
               'personality' => %w[curious], 'voice' => 'Soft', 'interests' => %w[stories] }
    store.accept_profile(proposal: store.propose_profile(fields: fields)[:proposal])
  end
  n = 0
  n += 1 while plan['level'] && store.progression_status[:level] < plan['level'] &&
               store.create_knowledge(id: "seed_#{n}", title: "Seed #{n}", content: "Distinct seed #{n}")
  abort("fixture: level #{plan['level']} not reached") if plan['level'] && store.progression_status[:level] < plan['level']
  if plan['propose_art']
    drawn = store.propose_art(svg: Kairomone::Art::EGG.sub('Kairomone egg', 'A first drawing'), form: 'A small round fox')
    File.write(File.expand_path('../../reports/proposal.txt', data), drawn[:proposal])
  end
end
`;
// Accepts the waiting drawing, as the owner would through Claude Code, while the console runs.
const ACCEPT_RB = String.raw`
core, pkg, data, proposal = ARGV
$LOAD_PATH.unshift(core)
$LOAD_PATH.unshift(File.join(pkg, 'lib'))
require 'kairomone'
KairosMcp.data_dir = data
Kairomone::Instance.new(host_root: data, kairomone: 'console_dot').accept_art(proposal: proposal)
`;

// Speaks the stream-json measured on 2026-10-21 (log/kairomone_console_probes_20261021/).
// Owner messages are scripts: PLAIN <text>, SAY <json string>, RESULT <spec>, ASKJSON <spec>, ASK2 [<spec>, <spec>],
// XSS, FOREIGN, HOLD, WRITE <spec>, FAIL, CUT, NOECHO, after the line naming the Kairomone shown that the page
// puts first (0.9 N7; recorded in ../reports/to.jsonl). A spec is {"tool","display_name","description","input","then"}:
// "then" is asked right after the first is answered, as the CLI does for the next
// tool use. Files in ../reports switch the k-th mode answer: hold_mode_<k> holds
// it until release_mode_<k>, echo_word_<k> replaces its word, echo_error_<k>
// refuses it.
const FAKE_CLAUDE = String.raw`
# frozen_string_literal: true
require 'json'
require 'time'
require 'securerandom'

REPORTS = File.expand_path('../reports', __dir__)
$stdout.sync = true
$stderr.sync = true
$term = false
trap('TERM') { $term = true }

def report(name) = File.join(REPORTS, name)
def flag?(name) = File.exist?(report(name))

def append(name, value)
  File.open(report(name), 'a') { |f| f.puts(JSON.generate(value)) }
end

# The full names Claude Code 2.1.353 gave for the four words (design 2026-12-20, Facts).
MODELS = { 'opus' => 'claude-opus-5-5', 'fable' => 'claude-fable-5-2', 'sonnet' => 'claude-sonnet-5-5', 'haiku' => 'claude-haiku-5-5' }.freeze

class Fake
  def initialize
    @mode = 'default'
    @model = MODELS.fetch(((i = ARGV.index('--model')) && ARGV[i + 1]).to_s, 'claude-opus-5-5')
    @effort = (i = ARGV.index('--effort')) && ARGV[i + 1]
    @n = 0
    @modes = 0
    @waiting = {}
    @in_turn = false
    @session = (i = ARGV.index('--resume')) ? ARGV[i + 1] : SecureRandom.uuid
  end

  def run
    pending = +''
    until $term
      next unless IO.select([$stdin], nil, nil, 0.1)
      chunk = $stdin.read_nonblock(65_536, exception: false)
      if chunk.nil?
        sleep 0.1 until $term
        break
      end
      next if chunk == :wait_readable
      pending << chunk
      while (newline = pending.index("\n"))
        handle(pending.slice!(0, newline + 1))
      end
    end
    drain(pending)
  end

  # A stopping console writes its last answers just before the watchdog's TERM.
  def drain(pending)
    loop do
      chunk = $stdin.read_nonblock(65_536, exception: false)
      break unless chunk.is_a?(String)
      pending << chunk
    end
    pending.each_line { |line| record(line) }
  rescue IOError, SystemCallError
    nil
  end

  def record(line)
    append('stdin.jsonl', JSON.parse(line))
  rescue JSON::ParserError
    append('stdin.jsonl', { 'unparsed' => line })
  end

  def handle(line)
    record(line)
    message = JSON.parse(line)
    case message['type']
    when 'control_request' then control(message)
    when 'control_response' then answered(message)
    when 'user' then turn(message)
    end
  rescue JSON::ParserError
    nil
  end

  def emit(hash)
    $stdout.puts(JSON.generate(hash))
  rescue Errno::EPIPE, IOError
    nil
  end

  def control(message)
    request = message['request'] || {}
    id = message['request_id']
    if request['subtype'] == 'set_permission_mode'
      set_mode(id, request['mode'])
    # Shaped as Claude Code 2.1.353 answered them (design 2026-12-20, Facts). choice_error refuses the next one.
    elsif %w[set_model apply_flag_settings get_settings].include?(request['subtype'])
      choice(id, request)
    else
      emit('type' => 'control_response', 'response' => { 'subtype' => 'success', 'request_id' => id })
      cut_off if request['subtype'] == 'interrupt' && @in_turn
    end
  end

  def choice(id, request)
    append('choices.jsonl', request)
    if flag?('choice_error')
      File.delete(report('choice_error'))
      emit('type' => 'control_response', 'response' => { 'subtype' => 'error', 'request_id' => id, 'error' => 'refused by the fake' })
      return
    end
    body = case request['subtype']
           when 'set_model'
             @model = MODELS.fetch(request['model'].to_s, request['model'])
             { 'model' => @model }
           when 'apply_flag_settings'
             effort = request['settings'].is_a?(Hash) ? request['settings']['effortLevel'] : nil
             @effort = effort if effort
             nil
           else
             { 'applied' => { 'model' => @model, 'effort' => @effort } }
           end
    response = { 'subtype' => 'success', 'request_id' => id }
    response['response'] = body if body
    emit('type' => 'control_response', 'response' => response)
  end

  # manual is echoed as default, and a change is followed by system/status (m8, m9).
  def set_mode(id, requested)
    @modes += 1
    k = @modes
    append('modes.jsonl', { 'k' => k, 'requested' => requested })
    if flag?("hold_mode_#{k}")
      append('held.jsonl', { 'k' => k })
      sleep 0.05 until flag?("release_mode_#{k}") || $term
    end
    if flag?("echo_error_#{k}")
      emit('type' => 'control_response', 'response' => { 'subtype' => 'error', 'request_id' => id, 'error' => 'refused by the fake' })
      return
    end
    word = flag?("echo_word_#{k}") ? File.read(report("echo_word_#{k}")) : (requested == 'manual' ? 'default' : requested.to_s)
    changed = word != @mode
    @mode = word
    emit('type' => 'control_response', 'response' => { 'subtype' => 'success', 'request_id' => id, 'response' => { 'mode' => word } })
    emit('type' => 'system', 'subtype' => 'status', 'status' => nil, 'permissionMode' => word, 'uuid' => SecureRandom.uuid, 'session_id' => @session) if changed
  end

  def turn(message)
    text = text_of(message.dig('message', 'content'))
    to = text[/\A\[Kairomone: ([^\]\n]*)\]\n/, 1]
    append('to.jsonl', { 'to' => to })
    text = text.sub(/\A\[Kairomone: [^\]\n]*\]\n/, '')
    @n += 1
    @in_turn = true
    command, argument = text.split(' ', 2)
    emit(init_line)
    # NOECHO: a turn that never echoes the message it answers (the console then says so in a notice).
    unless command == 'NOECHO'
      emit('type' => 'user', 'message' => message['message'], 'session_id' => @session, 'parent_tool_use_id' => nil,
           'uuid' => SecureRandom.uuid, 'timestamp' => Time.now.utc.iso8601(3), 'isReplay' => true)
    end
    case command
    when 'NOECHO'
      say('a reply to a message that was not echoed')
      finish
    when 'RESULT'
      # A tool use and its result, with no permission asked (as a tool the settings allow): {"tool","input","text"}.
      # "hold": true keeps the turn open after the result, as HOLD does: an interrupt then ends it as an error.
      # "until": a name: the turn stays open after the result until ../reports/<name> is there, and then ends as a
      # success, as the turn of a real model does that writes its reply after a tool's result.
      spec = JSON.parse(argument)
      id = "toolu_fake_result_#{@n}"
      emit(assistant([{ 'type' => 'tool_use', 'id' => id, 'name' => spec['tool'], 'input' => spec['input'] || {} }]))
      emit(tool_result(id, [{ 'type' => 'text', 'text' => spec['text'] }], 'accept', 'config', false))
      if spec['hold']
        say('holding the turn open')
      else
        sleep 0.02 until !spec['until'] || flag?(spec['until']) || $term
        say('after the result')
        finish
      end
    when 'PLAIN'
      say("ASSISTANT-REPLY: #{argument}")
      finish
    when 'SAY'
      # A reply of exactly the text given as one JSON string (its line breaks and marks as the companion would write them).
      say(JSON.parse(argument))
      finish
    when 'FAIL'
      # A notice of Claude Code's, then a turn it marks as an error.
      say('before the error')
      emit('type' => 'system', 'subtype' => 'informational', 'content' => 'a notice from the fake', 'level' => 'notice', 'uuid' => SecureRandom.uuid, 'session_id' => @session)
      finish('error_during_execution', true)
    when 'CUT'
      # A turn that did not end as a success and is not marked as an error: the turn limit was reached.
      say('cut at the limit')
      finish('error_max_turns', false)
    when 'ASKJSON'
      ask(JSON.parse(argument))
    when 'ASK2'
      pair = JSON.parse(argument)
      ids = pair.map { "toolu_fake_#{@n}_#{SecureRandom.hex(4)}" }
      emit(assistant(pair.each_with_index.map { |s, i| { 'type' => 'tool_use', 'id' => ids[i], 'name' => s['tool'], 'input' => s['input'] } }))
      pair.each_with_index { |s, i| ask(s, tool_use_id: ids[i], announce: false) }
    when 'XSS' then xss
    when 'FOREIGN' then foreign
    when 'HOLD' then say('holding the turn open')
    when 'WRITE'
      # A reply as Claude Code 2.1.357 writes it with --include-partial-messages: {"pieces": [...], "every": seconds
      # between two of them, "hold": true to leave it unfinished until an interrupt, "steps": true to wait for
      # ../reports/finish_<n> before the finished text and for end_<n> before the turn's end}.
      spec = JSON.parse(argument)
      piece('type' => 'message_start', 'message' => { 'id' => "msg_#{@n}", 'role' => 'assistant', 'content' => [] })
      piece('type' => 'content_block_start', 'index' => 0, 'content_block' => { 'type' => 'text', 'text' => '' })
      @written = +''
      spec['pieces'].each do |text|
        break if $term
        @written << text
        piece('type' => 'content_block_delta', 'index' => 0, 'delta' => { 'type' => 'text_delta', 'text' => text })
        sleep(spec['every'] || 0.02)
      end
      append('written.jsonl', { 'n' => @n })
      unless spec['hold']
        sleep 0.02 until !spec['steps'] || flag?("finish_#{@n}") || $term
        say(@written)
        @written = nil
        piece('type' => 'content_block_stop', 'index' => 0)
        piece('type' => 'message_stop')
        sleep 0.02 until !spec['steps'] || flag?("end_#{@n}") || $term
        finish
      end
    else
      say("unknown #{command}")
      finish
    end
  end

  def piece(event) = emit('type' => 'stream_event', 'event' => event, 'session_id' => @session, 'parent_tool_use_id' => nil, 'uuid' => SecureRandom.uuid)

  # An interrupted turn as Claude Code 2.1.357 ends it (captured 2026-12-24): the text written so far as a finished
  # line, a user line of its own that carries no mark of where it comes from, and the result.
  def cut_off
    if @written
      emit(assistant([{ 'type' => 'text', 'text' => @written }]).merge('aborted' => true))
      piece('type' => 'message_stop')
      @written = nil
    end
    emit('type' => 'user', 'message' => { 'role' => 'user', 'content' => [{ 'type' => 'text', 'text' => '[Request interrupted by user]' }] },
         'parent_tool_use_id' => nil, 'session_id' => @session, 'uuid' => SecureRandom.uuid)
    finish('error_during_execution', true)
  end

  def payload = JSON.parse(File.read(report('payload.json')))['text']

  def xss
    p = payload
    say(p)
    read_id = "toolu_fake_read_#{@n}"
    emit(assistant([{ 'type' => 'tool_use', 'id' => read_id, 'name' => 'Read', 'input' => { 'file_path' => p, 'nested' => [p, { 'k' => p }] } }]))
    emit(tool_result(read_id, [{ 'type' => 'text', 'text' => p }], 'accept', 'config', false))
    emit('type' => 'system', 'subtype' => 'informational', 'content' => p, 'level' => 'notice', 'uuid' => SecureRandom.uuid, 'session_id' => @session)
    $stderr.puts(p)
    ask({ 'tool' => 'Bash', 'display_name' => p, 'description' => p, 'input' => { 'command' => "echo #{p}", 'description' => p } })
  end

  # A turn from another session arriving while idle (m6).
  def foreign
    say('before the foreign turn')
    finish
    sleep 0.3
    @in_turn = true
    emit(init_line)
    emit('type' => 'user', 'message' => { 'role' => 'user', 'content' => payload }, 'session_id' => @session,
         'parent_tool_use_id' => nil, 'uuid' => SecureRandom.uuid, 'timestamp' => Time.now.utc.iso8601(3),
         'isReplay' => true, 'isSynthetic' => true, 'origin' => { 'kind' => 'peer', 'name' => payload })
  end

  def ask(spec, tool_use_id: "toolu_fake_#{@n}_#{SecureRandom.hex(4)}", announce: true)
    name = spec['tool']
    input = spec['input']
    # "quiet": the request comes without a preceding tool_use block.
    emit(assistant([{ 'type' => 'tool_use', 'id' => tool_use_id, 'name' => name, 'input' => input }])) if announce && !spec['quiet']
    request_id = SecureRandom.uuid
    request = { 'subtype' => 'can_use_tool', 'tool_name' => name, 'display_name' => spec['display_name'] || name,
                'input' => input, 'permission_suggestions' => [], 'tool_use_id' => tool_use_id }
    request['description'] = spec['description'] if spec.key?('description')
    @waiting[request_id] = { 'tool_use_id' => tool_use_id, 'then' => spec['then'] }
    append('requests.jsonl', { 'request_id' => request_id, 'tool_use_id' => tool_use_id, 'tool_name' => name,
                               'input' => input, 'label' => spec['label'] })
    emit('type' => 'control_request', 'request_id' => request_id, 'request' => request)
  end

  # The CLI writes the host's answer back on stdout (m8 line 24), then the result.
  def answered(message)
    waiting = @waiting.delete(message.dig('response', 'request_id'))
    return unless waiting
    emit(message)
    body = message.dig('response', 'response') || {}
    if body['behavior'] == 'allow'
      emit(tool_result(waiting['tool_use_id'], [{ 'type' => 'text', 'text' => "TOOL-RESULT #{waiting['tool_use_id']}" }], 'accept', 'user_temporary', false))
    else
      emit(tool_result(waiting['tool_use_id'], body['message'].to_s, 'reject', 'user_reject', true))
    end
    if waiting['then']
      ask(waiting['then'])
    elsif @waiting.empty?
      say('after the tools')
      finish
    end
  end

  def init_line
    { 'type' => 'system', 'subtype' => 'init', 'cwd' => Dir.pwd, 'session_id' => @session,
      'tools' => %w[Bash Glob Grep Read ToolSearch], 'mcp_servers' => [{ 'name' => 'kairos-chain', 'status' => 'connected' }],
      'model' => @model, 'permissionMode' => @mode, 'slash_commands' => [], 'apiKeySource' => 'none',
      'claude_code_version' => '2.1.303', 'output_style' => 'default', 'uuid' => SecureRandom.uuid }
  end

  def assistant(blocks)
    { 'type' => 'assistant',
      'message' => { 'model' => 'claude-haiku-5-5', 'id' => "msg_#{SecureRandom.hex(12)}", 'type' => 'message',
                     'role' => 'assistant', 'content' => blocks, 'stop_reason' => nil },
      'parent_tool_use_id' => nil, 'session_id' => @session, 'uuid' => SecureRandom.uuid }
  end

  def say(text) = emit(assistant([{ 'type' => 'text', 'text' => text }]))

  def tool_result(tool_use_id, content, decision, source, is_error)
    { 'type' => 'user',
      'message' => { 'role' => 'user', 'content' => [{ 'tool_use_id' => tool_use_id, 'type' => 'tool_result',
                                                       'content' => content, 'is_error' => is_error }] },
      'parent_tool_use_id' => nil, 'session_id' => @session, 'uuid' => SecureRandom.uuid, 'timestamp' => Time.now.utc.iso8601(3),
      'tool_result_meta' => [{ 'id' => tool_use_id, 'permission_decision' => { 'decision' => decision, 'source' => source } }] }
  end

  def finish(subtype = 'success', is_error = false)
    emit('type' => 'result', 'subtype' => subtype, 'is_error' => is_error, 'duration_ms' => 12, 'num_turns' => 1,
         'result' => 'fake', 'session_id' => @session, 'permission_denials' => [], 'uuid' => SecureRandom.uuid)
    @in_turn = false
  end

  def text_of(content)
    return content.to_s unless content.is_a?(Array)
    content.select { |b| b.is_a?(Hash) && b['type'] == 'text' }.map { |b| b['text'] }.join
  end
end

File.write(report("started-#{Process.pid}.json"), JSON.generate('pid' => Process.pid, 'argv' => ARGV))
Fake.new.run
exit!(0)
`;

// --- small helpers -----------------------------------------------------------

const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms));

class Fatal extends Error {}

async function waitFor(what, predicate, { timeout = 15000, interval = 50 } = {}) {
  const deadline = Date.now() + timeout;
  let problem = null;
  for (;;) {
    try {
      const value = await predicate();
      if (value) return value;
    } catch (error) {
      if (error instanceof Fatal) throw error;
      problem = error;
    }
    if (Date.now() > deadline) throw new Error(`timed out after ${timeout} ms waiting for ${what}${problem ? `: ${problem.message}` : ''}`);
    await sleep(interval);
  }
}

function run(command, args, options = {}) {
  return new Promise((resolve, reject) => {
    const child = spawn(command, args, { stdio: ['ignore', 'pipe', 'pipe'], ...options });
    let output = '';
    child.stdout.on('data', (d) => { output += d; });
    child.stderr.on('data', (d) => { output += d; });
    child.on('error', reject);
    child.on('exit', (code) => (code === 0 ? resolve(output) : reject(new Error(`${command} exited ${code}: ${output}`))));
  });
}

async function jsonl(host, name) {
  try {
    return (await fs.readFile(path.join(host.reports, name), 'utf8')).split('\n').filter(Boolean).map((line) => JSON.parse(line));
  } catch (error) {
    if (error.code === 'ENOENT') return [];
    throw error;
  }
}
const stdinOf = (host) => jsonl(host, 'stdin.jsonl');
const userLines = async (host) => (await stdinOf(host)).filter((m) => m.type === 'user');
const answersFor = async (host, requestId) => (await stdinOf(host)).filter((m) => m.type === 'control_response' && m.response?.request_id === requestId);
const modeRequests = async (host) => (await stdinOf(host)).filter((m) => m.type === 'control_request' && m.request?.subtype === 'set_permission_mode').map((m) => m.request.mode);
const setFlag = (host, name, content = '') => fs.writeFile(path.join(host.reports, name), content);

function processesUnder(root) {
  const listing = execFileSync('ps', ['-A', '-ww', '-o', 'pid=,stat=,command='], { encoding: 'utf8' });
  return listing.split('\n').map((line) => line.trim().match(/^(\d+)\s+(\S+)\s+(.*)$/)).filter(Boolean)
    .filter(([, pid, stat, command]) => Number(pid) !== process.pid && !stat.startsWith('Z') && command.includes(root))
    .map(([, pid]) => Number(pid));
}

// KAIROMONE_QA_NO_SWEEP=1 is for a host that does not permit listing processes: there `ps` fails, and with it
// every teardown, which hides what the test itself found. The sweep is then skipped and says so once. The
// consoles this file started are still stopped (stopConsole); a process that outlived its console is what
// the sweep would have found, and on such a host nothing looks for it.
const NO_SWEEP = process.env.KAIROMONE_QA_NO_SWEEP === '1';
let sweepSkipSaid = false;

async function sweep(root) {
  if (NO_SWEEP) {
    if (!sweepSkipSaid) console.log('NOTE: KAIROMONE_QA_NO_SWEEP=1: the process sweep after each test is skipped; a process that outlives its console is not looked for or killed.');
    sweepSkipSaid = true;
    return;
  }
  const deadline = Date.now() + 8000; // the watchdog's 5 s grace, and some
  while (processesUnder(root).length && Date.now() < deadline) await sleep(100);
  for (const pid of processesUnder(root)) {
    try { process.kill(pid, 'SIGKILL'); } catch { /* already gone */ }
  }
}

// --- hosts and consoles ------------------------------------------------------

async function makeHost({ init = true, steps = null } = {}) {
  const root = await fs.realpath(await fs.mkdtemp(path.join(TMP, 'kairomone-console-qa-')));
  const host = { root, project: path.join(root, 'project'), home: path.join(root, 'home'), bin: path.join(root, 'bin'),
                 reports: path.join(root, 'reports'), consoles: [] };
  host.data = path.join(host.project, '.kairos');
  for (const dir of [host.data, host.home, host.bin, host.reports]) await fs.mkdir(dir, { recursive: true });
  const setup = path.join(root, 'setup.rb');
  await fs.writeFile(setup, SETUP_RB);
  await run(RUBY, [setup, CORE_LIB, PACKAGE, host.data, init ? 'init' : '', ...(steps ? [JSON.stringify(steps)] : [])]);
  await fs.writeFile(path.join(host.project, '.mcp.json'),
    JSON.stringify({ mcpServers: { 'kairos-chain': { command: 'kairos-chain', args: ['--data-dir', host.data] } } }));
  host.fake = path.join(host.bin, 'claude');
  await fs.writeFile(host.fake, `#!${RUBY_PATH}\n${FAKE_CLAUDE}`, { mode: 0o755 });
  await fs.writeFile(path.join(host.reports, 'payload.json'), JSON.stringify({ text: PAYLOAD }));
  host.opener = path.join(host.bin, 'qa-open');
  await fs.writeFile(host.opener, OPENER_SH, { mode: 0o755 });
  return host;
}

// row: the column of the free and paid table this console runs in ('free' or 'paid', lib/kairomone/plan.rb), set as
// a host that serves that plan sets it. A case that names none runs with none set, whatever the runner's own environment
// holds: how often a day the acts come is the case's to choose, never its runner's.
async function startConsole(host, args = [], { row = null } = {}) {
  const entry = path.join(host.data, 'skillsets', 'kairomone', 'scripts', 'kairomone_console.rb');
  const env = { ...process.env, HOME: host.home, PATH: `${host.bin}${path.delimiter}${process.env.PATH || ''}`, KAIROMONE_CONSOLE_CLAUDE: host.fake,
                KAIROMONE_CONSOLE_BROWSER: host.opener };
  delete env.KAIROS_DATA_DIR;
  delete env.KAIROMONE_PLAN_ROW;
  if (row) env.KAIROMONE_PLAN_ROW = row;
  const handed = path.join(host.reports, 'urls.txt');
  const before = fsSync.existsSync(handed) ? fsSync.readFileSync(handed, 'utf8').length : 0;
  const child = spawn(RUBY, ['-I', CORE_LIB, entry, '--open', ...args], { cwd: host.project, env, stdio: ['pipe', 'pipe', 'pipe'] });
  const con = { child, host, text: '', exit: null };
  child.stdout.setEncoding('utf8');
  child.stderr.setEncoding('utf8');
  child.stdout.on('data', (d) => { con.text += d; });
  child.stderr.on('data', (d) => { con.text += d; });
  child.stdin.on('error', () => {});
  con.exited = new Promise((resolve) => child.on('exit', (code, signal) => { con.exit = { code, signal }; resolve(con.exit); }));
  // The URLs this console handed to the opener, in order; none is in its output.
  con.urls = () => {
    const text = fsSync.existsSync(handed) ? fsSync.readFileSync(handed, 'utf8').slice(before) : '';
    return [...text.matchAll(URL_RE)].map((m) => ({ url: m[0], port: Number(m[1]), bootstrap: m[2] }));
  };
  con.pressEnter = () => child.stdin.write('\n');
  con.alive = () => con.exit === null;
  host.consoles.push(con);
  const first = await waitFor('the console to hand its start URL to the opener', () => {
    if (con.exit) throw new Fatal(`the console ended before handing over a URL:\n${con.text}`);
    return con.urls()[0];
  }, { timeout: 40000 });
  assert.equal(URL_RE.test(con.text), false, 'with --open the console prints no URL');
  URL_RE.lastIndex = 0;
  return Object.assign(con, first, { origin: `http://127.0.0.1:${first.port}` });
}

async function stopConsole(con) {
  if (!con.alive()) return;
  con.child.kill('SIGTERM');
  if (await Promise.race([con.exited, sleep(15000).then(() => null)])) return;
  con.child.kill('SIGKILL');
  await Promise.race([con.exited, sleep(5000)]);
}

async function cleanupHost(host) {
  for (const con of host.consoles) await stopConsole(con);
  await sweep(host.root);
  if (process.env.KAIROMONE_QA_KEEP !== '1') await fs.rm(host.root, { recursive: true, force: true });
}

// --- browser -----------------------------------------------------------------

let browser;

before(async () => {
  browser = await chromium.launch({
    headless: true,
    ...(process.env.CHROMIUM_PATH ? { executablePath: process.env.CHROMIUM_PATH } : {}),
    // No name resolves except the one rebinding fixture, which points at loopback.
    args: ['--host-resolver-rules=MAP rebind.test 127.0.0.1, MAP * ~NOTFOUND, EXCLUDE 127.0.0.1', '--no-first-run'],
  });
});

after(async () => { if (browser) await browser.close(); });

// options.usual: the page opens in the usual view, its default. Every case written before the design of 2026-11-30
// drives the page as it was laid out then, which is the detailed view, so the choice is seeded in the tab before the
// page's script runs (the page reads it as a reload of the tab would hand it over).
async function newContext(origins, options = {}) {
  const { usual, ...settings } = options;
  const context = await browser.newContext({ viewport: { width: 1280, height: 900 }, ...settings });
  if (!usual) {
    await context.addInitScript((key) => { try { sessionStorage.setItem(key, 'full'); } catch (_) { /* a page without storage */ } }, VIEW_KEY);
  }
  await context.route('**/*', (route) => {
    const url = route.request().url();
    return origins.some((origin) => url === origin || url.startsWith(`${origin}/`)) ? route.continue() : route.abort('blockedbyclient');
  });
  // Injected by the test driver (not subject to the page's CSP): records violations.
  await context.addInitScript(() => {
    window.__qaCsp = [];
    document.addEventListener('securitypolicyviolation', (e) => {
      window.__qaCsp.push({ directive: e.violatedDirective, blocked: e.blockedURI, sample: e.sample });
    });
  });
  return context;
}

async function openPage(context, url) {
  const page = await context.newPage();
  const rec = { console: [], errors: [], requests: [], dialogs: [], answers: [] };
  page.on('console', (m) => rec.console.push({ type: m.type(), text: m.text() }));
  page.on('pageerror', (e) => rec.errors.push(String((e && e.message) || e)));
  page.on('request', (r) => rec.requests.push({ method: r.method(), url: r.url(), session: r.headers()['x-kairomone-session'] || null,
                                                bootstrap: r.headers()['x-kairomone-bootstrap'] || null, body: r.postData() }));
  page.on('dialog', async (dialog) => {
    rec.dialogs.push({ type: dialog.type(), message: dialog.message() });
    if ((rec.answers.length ? rec.answers.shift() : 'dismiss') === 'accept') await dialog.accept();
    else await dialog.dismiss();
  });
  if (url) await page.goto(url);
  return { page, rec };
}

async function withConsole(options, body) {
  const host = await makeHost(options);
  let context;
  try {
    if (options.prepare) await options.prepare(host);
    // Every case written for a console that starts in the asking mode starts it with --ask (design 2026-11-30 U5:
    // without it the console asks for auto first); the cases of the default start pass args: [].
    const con = await startConsole(host, options.args || ['--ask'], { row: options.row });
    context = await newContext([con.origin, ...(options.origins || [])], options.context || {});
    await body({ host, con, context });
  } finally {
    if (context) await context.close().catch(() => {});
    await cleanupHost(host);
  }
}

const badge = (page) => page.evaluate(() => {
  const node = document.getElementById('mode-badge');
  return { text: node.textContent, cls: node.className };
});
const waitBadge = (page, text, timeout = 15000) => waitFor(`the mode badge to read ${text}`, async () => (await badge(page)).text === text, { timeout });
const boxOpen = (page) => page.evaluate(() => !document.getElementById('message').disabled);
const waitBoxOpen = (page) => waitFor('the message box to open', () => boxOpen(page));
const logTexts = (page) => page.evaluate(() => Array.from(document.querySelectorAll('#log > li')).map((li) => `${li.className} :: ${li.textContent.replace(/\d{1,2}:\d{2}:\d{2}/g, '')}`));
const turnEnds = (page) => page.locator('#log > li.turn-end').count();
const cardFor = (page, requestId) => page.locator('#pending-list article.request', { hasText: `依頼 ID: ${requestId}` });

async function send(page, host, text) {
  const before = (await userLines(host)).length;
  await page.fill('#message', text);
  await page.click('#send');
  await waitFor(`the child to receive "${text.slice(0, 40)}"`, async () => (await userLines(host)).length > before);
}

async function nextRequest(host, count) {
  return waitFor('a permission request from the fake', async () => (await jsonl(host, 'requests.jsonl'))[count]);
}

async function assertCleanPage(page, rec, origin) {
  assert.deepEqual(rec.errors, [], 'no page error');
  assert.deepEqual(await page.evaluate(() => window.__qaCsp), [], 'no CSP violation event');
  assert.deepEqual(rec.console.filter((m) => /Content.Security.Policy|Refused to (execute|load|apply|frame)/i.test(m.text)), [], 'no CSP message in the console log');
  assert.deepEqual(rec.requests.filter((r) => !r.url.startsWith(`${origin}/`)), [], 'the page requests nothing outside the console origin');
  assert.equal(await page.evaluate(() => window.__KX__), undefined, 'no injected script ran');
}

// --- tests -------------------------------------------------------------------

test('the bootstrap leaves the address bar, is sent once, and the session survives a reload', { timeout: 120000 }, async () => {
  await withConsole({}, async ({ host, con, context }) => {
    const { page, rec } = await openPage(context, con.url);
    await waitBadge(page, ASKING);
    await waitBoxOpen(page);
    assert.equal(new URL(page.url()).hash, '', 'the fragment is gone from the address bar');
    assert.equal(page.url(), `${con.origin}/`);
    const entries = await page.evaluate(() => (window.navigation ? navigation.entries().map((e) => e.url) : [location.href]));
    assert.ok(entries.every((u) => !u.includes(con.bootstrap)), 'no session-history entry keeps the bootstrap');
    const stored = await page.evaluate(() => sessionStorage.getItem('kairomone-console-session'));
    assert.match(stored, /^[0-9a-f]{64}$/, 'the session secret is kept in sessionStorage');
    assert.equal(await page.evaluate(() => document.cookie), '', 'no cookie');
    const withBootstrap = rec.requests.filter((r) => r.bootstrap || r.url.includes(con.bootstrap) || (r.body || '').includes(con.bootstrap));
    assert.deepEqual(withBootstrap.map((r) => `${r.method} ${new URL(r.url).pathname}`), ['POST /session'], 'the bootstrap is sent exactly once, to POST /session');
    assert.equal(withBootstrap[0].bootstrap, con.bootstrap);
    assert.ok(rec.requests.filter((r) => r.session).every((r) => r.session === stored), 'every control request carries the stored session');

    await send(page, host, 'PLAIN hello <b>owner</b>');
    await waitFor('the assistant reply', async () => (await logTexts(page)).some((t) => t.startsWith('msg assistant') && t.includes('ASSISTANT-REPLY: hello <b>owner</b>')));
    assert.ok((await logTexts(page)).some((t) => t.startsWith('msg owner') && t.includes('PLAIN hello <b>owner</b>')), 'the owner message is rendered as text');
    await waitFor('the turn to end', async () => (await turnEnds(page)) === 1);
    const shown = await logTexts(page);

    await page.reload();
    await waitBadge(page, ASKING);
    await waitFor('the replay after reload', async () => (await logTexts(page)).length === shown.length);
    // The replay comes before the listing is read; the headers name the Kairomone once it is,
    // and the box opens only after that.
    await waitBoxOpen(page);
    assert.deepEqual(await logTexts(page), shown, 'a reload replays the same session events');
    assert.equal(await page.evaluate(() => document.getElementById('gate').hidden), true, 'no gate after reload');
    await send(page, host, 'PLAIN after reload');
    assert.equal(new URL(page.url()).hash, '');

    const second = await openPage(context, con.url);
    await waitFor('the spent-URL gate in a second tab', () => second.page.evaluate(() => !document.getElementById('gate').hidden));
    assert.match(await second.page.locator('#gate').textContent(), /もう使えません/, 'a second tab is told the URL is spent');
    assert.equal(await second.page.evaluate(() => sessionStorage.getItem('kairomone-console-session')), null);
    assert.equal(await second.page.evaluate(() => document.getElementById('message').disabled), true);
    assert.equal((await badge(second.page)).text, UNKNOWN);

    await assertCleanPage(page, rec, con.origin);
    await assertCleanPage(second.page, second.rec, con.origin);
  });
});

test('the mode badge stays unknown and the message box closed until the CLI echoes the asking word', { timeout: 120000 }, async () => {
  await withConsole({ prepare: (host) => setFlag(host, 'hold_mode_1') }, async ({ host, con, context }) => {
    const { page, rec } = await openPage(context, con.url);
    await waitFor('the child start line', async () => (await logTexts(page)).some((t) => t.includes('Claude Code を起動しました')));
    await waitFor('the fake to hold the first mode answer', async () => (await jsonl(host, 'held.jsonl')).length === 1);
    await sleep(800);
    assert.deepEqual(await badge(page), { text: UNKNOWN, cls: 'mode-badge unknown' }, 'unknown before the echo');
    const closed = await page.evaluate(() => ({
      message: document.getElementById('message').disabled, send: document.getElementById('send').disabled,
      // A request button is turned off by its look, aria-disabled (design 2026-12-17 §5), not by the disabled attribute.
      auto: document.getElementById('auto-switch').disabled, quick: Array.from(document.querySelectorAll('button.q')).map((b) => b.getAttribute('aria-disabled') === 'true'),
      reason: document.getElementById('reason').textContent,
    }));
    assert.deepEqual(closed, { message: true, send: true, auto: true, quick: [true, true, true, true, true], reason: closed.reason });
    assert.match(closed.reason, /確認あり/, 'the reason names the asking mode');
    await page.keyboard.press('Control+Enter');
    await page.locator('#send').dispatchEvent('click');
    await sleep(300);
    assert.equal(rec.requests.filter((r) => r.url.endsWith('/message')).length, 0, 'nothing is posted before the echo');
    assert.deepEqual(await userLines(host), [], 'no message reaches the child before the echo');

    // A non-asking word from the CLI is shown as its own word, as not asking, and the box stays closed.
    await setFlag(host, 'echo_word_1', 'acceptEdits');
    await setFlag(host, 'release_mode_1');
    await waitBadge(page, '確認なし（acceptEdits）');
    assert.equal((await badge(page)).cls, 'mode-badge not-asking');
    await sleep(500);
    assert.equal(await boxOpen(page), false, 'a non-asking echo does not open the box');
    assert.ok((await logTexts(page)).some((t) => t.startsWith('line not-asking') && t.includes('acceptEdits')));

    // Back to asking through the page: unchecking asks for manual, and only the CLI's echo and status move the badge.
    assert.equal(await page.isChecked('#auto-switch'), true, 'a non-asking word shows the switch as not asking');
    await page.uncheck('#auto-switch');
    await waitBadge(page, ASKING);
    await waitBoxOpen(page);
    assert.deepEqual(await modeRequests(host), ['manual', 'manual']);
    assert.deepEqual(rec.dialogs, [], 'going back to asking needs no confirmation');
    await assertCleanPage(page, rec, con.origin);
  });
});

test('a permission request shows its full input; Allow carries exactly that input once; Deny works; reload keeps it pending', { timeout: 120000 }, async () => {
  await withConsole({}, async ({ host, con, context }) => {
    const { page, rec } = await openPage(context, con.url);
    await waitBoxOpen(page);
    const input = { command: "printf '%s\\n' \"a b\" && echo 'ok' # 確認", description: 'Print two lines', timeout: 120000,
                    nested: { list: [1, 2.5, true, null, 'x'], 'key with spaces': '値', empty: {} } };
    await send(page, host, `ASKJSON ${JSON.stringify({ tool: 'Bash', description: 'Print two lines', input })}`);
    const asked = await nextRequest(host, 0);
    const card = cardFor(page, asked.request_id);
    await card.waitFor();
    assert.equal(await card.locator('.tool-name').textContent(), 'Bash');
    assert.equal(await card.locator('.request-desc').textContent(), 'Print two lines');
    assert.equal(await card.locator('pre.cmd').textContent(), input.command, 'the command is shown verbatim');
    assert.equal(await card.locator('details pre').textContent(), JSON.stringify(input, null, 2), 'the full input is shown');
    assert.equal(await card.locator('details').evaluate((d) => d.open), true, 'the input is open on the request');
    assert.equal(await page.locator('#pending').isVisible(), true);

    await sleep(2500);
    assert.deepEqual(await answersFor(host, asked.request_id), [], 'nothing is answered while the owner waits');
    await page.reload();
    await cardFor(page, asked.request_id).waitFor();
    const again = cardFor(page, asked.request_id);
    assert.equal(await again.locator('details pre').textContent(), JSON.stringify(input, null, 2), 'the pending request survives a reload');

    const buttons = await again.elementHandle();
    await again.locator('button.allow').click();
    await buttons.evaluate((root) => root.querySelectorAll('button').forEach((b) => b.dispatchEvent(new MouseEvent('click', { bubbles: true }))));
    const answer = await waitFor('the allow to reach the child', async () => (await answersFor(host, asked.request_id))[0]);
    assert.equal(answer.response.response.behavior, 'allow');
    assert.deepEqual(answer.response.response.updatedInput, input, 'Allow carries back exactly the input shown');
    await sleep(800);
    assert.equal((await answersFor(host, asked.request_id)).length, 1, 'a second click sends nothing');
    const posts = rec.requests.filter((r) => r.url.endsWith(`/permission/${asked.request_id}`));
    assert.deepEqual(posts.map((r) => JSON.parse(r.body)), [{ decision: 'allow' }], 'the page posts the decision only, once');
    await waitFor('the result on the tool card', async () => (await page.locator('#log li.tool .badge').first().textContent()) === '結果');
    const tool = page.locator('#log li.tool').first();
    assert.match(await tool.textContent(), /この画面での答えです。/);
    assert.match(await tool.textContent(), /user_temporary/);
    await waitFor('the turn to end', async () => (await turnEnds(page)) === 1);

    await waitBoxOpen(page);
    await send(page, host, `ASKJSON ${JSON.stringify({ tool: 'Bash', description: 'Create a file', input: { command: 'touch ./x', description: 'Create a file' } })}`);
    const denied = await nextRequest(host, 1);
    await cardFor(page, denied.request_id).locator('button.deny').click();
    const no = await waitFor('the deny to reach the child', async () => (await answersFor(host, denied.request_id))[0]);
    assert.equal(no.response.response.behavior, 'deny');
    await waitFor('the denied tool card', async () => (await page.locator('#log li.tool .badge').nth(1).textContent()) === '拒否');
    assert.match(await page.locator('#log li.tool').nth(1).textContent(), /この画面での答えです。/);
    await waitFor('the pending list to empty', async () => page.locator('#pending').isHidden());
    await assertCleanPage(page, rec, con.origin);
  });
});

test('a permission request without a preceding tool_use keeps its input on the tool card after the answer and across a reload', { timeout: 120000 }, async () => {
  await withConsole({}, async ({ host, con, context }) => {
    const { page, rec } = await openPage(context, con.url);
    await waitBoxOpen(page);
    const input = { command: 'ls -la', description: 'List the folder' };
    await send(page, host, `ASKJSON ${JSON.stringify({ tool: 'Bash', description: 'List the folder', input, quiet: true })}`);
    const asked = await nextRequest(host, 0);
    await cardFor(page, asked.request_id).waitFor();
    const shownInput = (card) => card.locator('.tool-input details pre');
    const tool = page.locator('#log li.tool').first();
    assert.equal(await tool.locator('.tool-name').textContent(), 'Bash');
    assert.equal(await shownInput(tool).count(), 1, 'the tool card shows the request input while it waits');
    assert.equal(await shownInput(tool).textContent(), JSON.stringify(input, null, 2));
    await cardFor(page, asked.request_id).locator('button.allow').click();
    await waitFor('the allow to reach the child', async () => (await answersFor(host, asked.request_id))[0]);
    await waitFor('the pending list to empty', async () => page.locator('#pending').isHidden());
    await waitFor('the turn to end', async () => (await turnEnds(page)) === 1);
    assert.equal(await shownInput(tool).count(), 1, 'the input stays on the tool card after the answer');
    assert.equal(await shownInput(tool).textContent(), JSON.stringify(input, null, 2));
    assert.equal(await tool.locator('pre.cmd').textContent(), input.command, 'the command stays shown');
    await page.reload();
    await waitFor('the replayed tool card', async () => (await page.locator('#log li.tool').count()) === 1);
    const replayed = page.locator('#log li.tool').first();
    assert.equal(await shownInput(replayed).count(), 1, 'the input is shown again after a reload');
    assert.equal(await shownInput(replayed).textContent(), JSON.stringify(input, null, 2));
    assert.equal(await page.locator('#pending-list article.request').count(), 0, 'nothing is pending after the answer');
    await assertCleanPage(page, rec, con.origin);
  });
});

test('a double-click on Allow cannot answer a request that appears under the pointer', { timeout: 120000 }, async () => {
  await withConsole({}, async ({ host, con, context }) => {
    const { page, rec } = await openPage(context, con.url);
    await waitBoxOpen(page);
    // B is asked as soon as A is answered (the CLI's next tool use). B differs from A in
    // size and content: with one card showing, the pending list sits on the composer,
    // so every card's Allow button lands at the same place.
    const first = { tool: 'Bash', description: 'Show the date', input: { command: 'date', description: 'Show the date' }, label: 'A' };
    const other = { tool: 'Bash', description: 'List the build folders and their sizes before the next step of the task',
                    input: { command: 'ls -la ./build ./dist && du -sh ./build ./dist && wc -l ./build/*.log',
                             description: 'List the build folders and their sizes before the next step of the task' }, label: 'B' };
    await send(page, host, `ASKJSON ${JSON.stringify({ ...first, then: other })}`);
    const a = await nextRequest(host, 0);
    const allowA = cardFor(page, a.request_id).locator('button.allow');
    await allowA.waitFor();
    await sleep(600); // the owner has read A
    const box = await allowA.boundingBox();
    const x = box.x + box.width / 2;
    const y = box.y + box.height / 2;
    const started = Date.now();
    await page.mouse.click(x, y); // first click of a double-click, on A
    // The moment the next request's card is on the page in A's place:
    await page.waitForFunction((id) => {
      const cards = Array.from(document.querySelectorAll('#pending-list article.request'));
      return cards.length > 0 && cards.every((c) => !c.textContent.includes(`依頼 ID: ${id}`));
    }, a.request_id, { polling: 'raf', timeout: 3000 });
    const bBox = await page.locator('#pending-list article.request button.allow').first().boundingBox();
    assert.ok(bBox && x >= bBox.x && x <= bBox.x + bBox.width && y >= bBox.y && y <= bBox.y + bBox.height,
      'fixture: B took A\'s place, its Allow is under the pointer');
    await page.mouse.click(x, y, { clickCount: 2 }); // the second click of the same double-click
    const elapsed = Date.now() - started;
    assert.ok(elapsed < 500, `fixture: the second click came ${elapsed} ms after the first, within a double-click`);
    const b = await nextRequest(host, 1);
    await sleep(1000);
    assert.equal((await answersFor(host, a.request_id)).length, 1, 'A is answered once');
    assert.deepEqual((await answersFor(host, b.request_id)).map((m) => m.response.response.behavior), [],
      `B appeared under the pointer and the second click of a double-click (${elapsed} ms after the first) must not answer it`);
    assert.equal(rec.requests.filter((r) => r.url.endsWith(`/permission/${b.request_id}`)).length, 0, 'no answer to B is posted');
    await assertCleanPage(page, rec, con.origin);
  });
});

// Three columns from 1280 x 721 up, one column at every other size (assets/console.html's two media rules,
// the second the negation of the first). The one-column list begins with the sizes just under each floor.
const THREE_COLUMNS = [[1280, 721], [1280, 800], [1280, 900], [1366, 768], [1440, 900], [1512, 830], [1512, 860], [1512, 900], [1512, 982], [1728, 1117], [1920, 1080]];
const ONE_COLUMN = [[1279, 900], [1512, 720], [1240, 800], [1181, 721], [1180, 900], [1366, 650], [1024, 768], [900, 900], [768, 1024], [480, 800], [375, 667], [320, 568]];
const LOW_WINDOWS = [[800, 480], [667, 375], [568, 320]];
const ANSWERS = ['#pending-list article.request button.allow', '#pending-list article.request button.deny'];
// The second pair of Interrupt and Stop, in the held box's head (2026-12-24): one column only.
const HELD_TURN = ['#held-interrupt', '#held-stop'];
// A request whose card is taller than the room the page can give it at most sizes.
const TALL = { command: 'ls -la ./build ./dist && du -sh ./build ./dist && wc -l ./build/*.log',
               description: 'List the build folders and their sizes before the next step of the task',
               nested: { list: Array.from({ length: 14 }, (_, i) => `item ${i}`) } };

// The page has been laid out and painted as it now is: two animation frames, not a guessed wait.
const painted = (page) => page.evaluate(() => new Promise((resolve) => requestAnimationFrame(() => requestAnimationFrame(resolve))));
// The page has not scrolled for 0.6 s: a move of its own is over, and so is the hold after it (ARM_MS is 0.4 s).
const pageStill = async (page) => {
  for (let at = await page.evaluate(() => scrollY), since = Date.now(); Date.now() - since < 600;) {
    await sleep(50);
    const now = await page.evaluate(() => scrollY);
    if (now !== at) { at = now; since = Date.now(); }
  }
};
// The window takes a size and the page is laid out at it. => how many columns the layout then has.
async function sized(page, width, height) {
  await page.setViewportSize({ width, height });
  await page.waitForFunction(([w, h]) => innerWidth === w && innerHeight === h, [width, height]);
  await painted(page);
  return page.evaluate(() => getComputedStyle(document.querySelector('.layout')).gridTemplateColumns.split(' ').length);
}
// => what is wrong with each named control: outside the window, or something else is on top of it.
// The points tested lie inside a pill-shaped button: its centre, the middle of its upper and lower edges and
// the centres of its two round ends (the corners of its box are outside the shape, and a hit test there
// finds what is behind it). A control may reach past the window's edge by less than one pixel: a scrolled
// page rests on whole device pixels, not on the control's own edge.
const blocked = (page, selectors) => page.evaluate((list) => list.map((selector) => {
  const node = document.querySelector(selector);
  if (!node) return `${selector} is not on the page`;
  const r = node.getBoundingClientRect();
  const cx = r.left + r.width / 2, cy = r.top + r.height / 2, end = Math.min(r.width, r.height) / 2;
  const points = [[cx, cy], [cx, r.top + 2], [cx, r.bottom - 2], [r.left + end, cy], [r.right - end, cy]];
  const inside = r.width > 0 && r.height > 0 && r.left > -1 && r.top > -1 && r.right < innerWidth + 1 && r.bottom < innerHeight + 1;
  const onTop = points.every(([x, y]) => { const at = document.elementFromPoint(x, y); return at === node || node.contains(at); });
  return inside && onTop ? null : `${selector} ${inside ? 'is covered' : 'is outside the window'} (${r.left.toFixed(1)},${r.top.toFixed(1)} ${r.width.toFixed(1)}x${r.height.toFixed(1)})`;
}).filter(Boolean), selectors);

for (const usual of [false, true]) test(`with a request waiting, its Allow and Deny are in the window and uncovered at every window size (${usual ? 'the usual view' : 'the detailed view'})`, { timeout: 180000 }, async () => {
  await withConsole({ context: { usual } }, async ({ host, con, context }) => {
    const { page, rec } = await openPage(context, con.url);
    await waitBoxOpen(page);
    assert.equal(await page.locator('#view').getAttribute('class'), usual ? 'view usual' : 'view', 'fixture: the view under test');
    await send(page, host, `ASKJSON ${JSON.stringify({ tool: 'Bash', description: TALL.description, input: TALL })}`);
    const asked = await nextRequest(host, 0);
    await cardFor(page, asked.request_id).waitFor();
    for (const [width, height] of THREE_COLUMNS) {
      assert.equal(await sized(page, width, height), 3, `three columns at ${width}x${height}`);
      // Three columns: nothing scrolls the page, so the turn's controls are in the window too.
      assert.deepEqual(await blocked(page, [...ANSWERS, '#interrupt', '#stop']), [], `three columns at ${width}x${height}`);
      assert.equal(await page.evaluate(() => document.documentElement.scrollHeight <= innerHeight), true, `the page does not scroll at ${width}x${height}`);
      assert.equal(await page.locator('.held-turn').isVisible(), false, `the pair beside Send is in view: no second one at ${width}x${height}`);
    }
    for (const [width, height] of [...ONE_COLUMN, ...LOW_WINDOWS]) {
      assert.equal(await sized(page, width, height), 1, `one column at ${width}x${height}`);
      // The box may cover the pair beside Send: its own pair is in the window and uncovered wherever the page and the box
      // itself are scrolled, with the request's answers.
      for (const [page_, box] of [[0, 0], [1, 1], [0, 1], [1, 0]]) {
        await page.evaluate(([a, b]) => {
          window.scrollTo(0, a * document.documentElement.scrollHeight);
          document.getElementById('pending').scrollTop = b * document.getElementById('pending').scrollHeight;
        }, [page_, box]);
        await painted(page);
        assert.deepEqual(await blocked(page, [...HELD_TURN, ...ANSWERS]), [], `one column at ${width}x${height}, the page at its ${page_ ? 'end' : 'top'}, the box at its ${box ? 'end' : 'top'}`);
      }
      await page.evaluate(() => { document.getElementById('pending').scrollTop = 0; });
      if (height <= 480) continue; // the pair beside Send is not promised here: that the box's own can be pressed is the point
      // One column: the page scrolls, and the request is held at the window's lower edge wherever the page is.
      assert.equal(await page.evaluate(() => getComputedStyle(document.getElementById('interrupt')).scrollMarginTop), '0px', `while a request waits nothing keeps room for the hero at ${width}x${height}`);
      await page.evaluate(() => window.scrollTo(0, 0));
      await painted(page);
      assert.deepEqual(await blocked(page, ANSWERS), [], `one column at ${width}x${height}, page at its top`);
      await page.evaluate(() => window.scrollTo(0, document.documentElement.scrollHeight));
      await painted(page);
      assert.deepEqual(await blocked(page, ANSWERS), [], `one column at ${width}x${height}, page at its end`);
      // The turn's controls can be brought clear of the held request.
      await page.evaluate(() => document.getElementById('interrupt').scrollIntoView({ block: 'start' }));
      await painted(page);
      assert.deepEqual(await blocked(page, ['#interrupt', '#stop']), [], `one column at ${width}x${height}, the turn's controls scrolled into view`);
      assert.equal(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth), true, `no sideways scroll at ${width}x${height}`);
    }
    // And the button under the pointer answers: Deny, at the smallest size.
    assert.equal(await sized(page, 320, 568), 1);
    await page.locator(ANSWERS[1]).click();
    const no = await waitFor('the deny to reach the child', async () => (await answersFor(host, asked.request_id))[0]);
    assert.equal(no.response.response.behavior, 'deny');
    await assertCleanPage(page, rec, con.origin);
  });
});

// The conversation column has least room while a reply is being made in the detailed view: every row of the composer and
// the strip under the log are laid out. On 2026-12-24 the mode row with the two selects was 153px high at 1280x721 and
// Stop ended below the window; before them the row was 90px.
// Since the additions of 2026-12-24 a creation draft waits here as well, its boxes held by the console.
// (Changed in the fix pass of the same day, L1: until then the line under the 返事 row stood through the turn, alone
// under the empty row, as one more line of the composer. It stands only under the draft's creation answer now and
// never while a turn is open, so the composer is no higher here for the draft that waits. The case after this one has
// the answer and the line.)
test('with a turn running, Interrupt and Stop are in the window and uncovered at every three-column size, in both views, also while a change of the mode is said; the mode row keeps to its height at every width', { timeout: 180000 }, async () => {
  await withConsole({ steps: { kind: 'animal', level: 10 }, prepare: (host) => draftOn(host) }, async ({ host, con, context }) => {
    const { page, rec } = await openPage(context, con.url);
    await waitBoxOpen(page);
    // Level 10: a drawing and the first profession are due, so the row of requests is as high as it gets.
    await waitFor('the requests for a drawing and a profession that are due, and the boxes of the waiting draft', async () =>
      (await page.locator('#q-draw').isVisible()) && (await page.locator('#q-offer').isVisible()) && (await draftBoxes(page)).length === 3);
    assert.equal(await page.locator('#reply-says').isVisible(), false, 'the 返事 row is empty: no line under it, though the console holds the draft\'s boxes (L1)');
    await send(page, host, 'HOLD');
    await waitFor('the box to close for the turn', async () => !(await boxOpen(page)));
    assert.equal(await page.locator('#thinking').isVisible(), true, 'fixture: the strip that says a reply is being made');
    assert.equal(await page.locator('#pending').isHidden(), true, 'fixture: nothing waits');
    const row = () => page.evaluate(() => Math.round(document.getElementById('mode-row').getBoundingClientRect().height));
    const lineHigh = () => page.evaluate(() => document.getElementById('reply-says').getBoundingClientRect().height);
    for (const cls of ['view', 'view usual']) {
      if (await page.locator('#view').getAttribute('class') !== cls) await page.click('#view-toggle');
      assert.equal(await page.locator('#view').getAttribute('class'), cls, 'fixture: the view under test');
      for (const [width, height] of THREE_COLUMNS) {
        assert.equal(await sized(page, width, height), 3, `three columns at ${width}x${height}`);
        // (Moved, L1: until the fix pass the line was laid out through the turn, and this read "> 0".)
        assert.equal(await lineHigh(), 0, `no line of the waiting draft's boxes is laid out while a turn is open (${cls} at ${width}x${height})`);
        assert.deepEqual(await blocked(page, ['#interrupt', '#stop']), [], `${cls} at ${width}x${height}`);
        const at = await row();
        assert.ok(at <= 105, `${cls} at ${width}x${height}: the mode row is ${at}px high`);
      }
      for (const [width, height, most] of [[1240, 800, 112], [820, 1180, 112], [600, 900, 130], [390, 844, 195], [360, 640, 195]]) {
        assert.equal(await sized(page, width, height), 1, `one column at ${width}x${height}`);
        const at = await row();
        assert.ok(at <= most, `${cls} at ${width}x${height}: the mode row is ${at}px high`);
        // The card is not clipped here: what lies at its corners is rounded with them (2026-12-24).
        const corners = await page.evaluate(() => {
          const card = document.querySelector('.convo').getBoundingClientRect();
          return ['mode-row', 'composer'].map((c) => document.querySelector(`.${c}`)).flatMap((n) => {
            const r = n.getBoundingClientRect(), s = getComputedStyle(n);
            return [r.top - card.top < 3 ? ['top', s.borderTopLeftRadius, s.borderTopRightRadius] : null, card.bottom - r.bottom < 3 ? ['bottom', s.borderBottomLeftRadius, s.borderBottomRightRadius] : null].filter(Boolean);
          });
        });
        assert.deepEqual(corners, (cls === 'view' ? ['top', 'bottom'] : ['bottom']).map((end) => [end, '13px', '13px']), `${cls} at ${width}x${height}`);
        assert.equal(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth), true, `no sideways scroll at ${width}x${height}`);
      }
      await sized(page, 1280, 721);
    }
    // The row grows by a line while a change of the mode is on its way or was refused.
    await page.click('#view-toggle');
    assert.equal(await page.locator('#view').getAttribute('class'), 'view', 'fixture: the detailed view');
    await page.evaluate(() => { const note = document.getElementById('mode-note'); note.textContent = '切り替えを受け付けました。表示は Claude Code の報告で変わります。'; note.hidden = false; });
    await painted(page);
    assert.deepEqual(await blocked(page, ['#interrupt', '#stop']), [], 'with the line that says a change was taken');
    // A request waiting in three columns: the 返事 row gives its room to the request, and a rule of the layout takes the
    // line under it away with the row. In one column nothing is taken away.
    // (Changed in the fix pass, L1: the script lays the line out only between turns, where no request waits, so this
    // rule no longer meets a line by itself. The row and the line are laid out by hand here, for as long as the
    // measuring takes, so that the rule alone is read. Until then the line stood here by itself, with its words.)
    await page.click('#interrupt');
    await waitBoxOpen(page);
    await send(page, host, `ASKJSON ${JSON.stringify({ tool: 'Bash', description: TALL.description, input: TALL })}`);
    const asked = await nextRequest(host, 0);
    await cardFor(page, asked.request_id).waitFor();
    assert.equal(await page.locator('#reply-says').isHidden(), true, 'a turn is open: the script lays no line out');
    const heights = () => page.evaluate(() => {
      const row = document.getElementById('reply-row'), line = document.getElementById('reply-says'), was = [row.hidden, line.hidden, line.textContent];
      row.hidden = false;
      line.hidden = false;
      line.textContent = '受け入れると、あいさつ・日記・散歩がオンになります。「新しい Kairomone」の欄で選べます。';
      const high = [row, line].map((node) => Math.round(node.getBoundingClientRect().height));
      row.hidden = was[0];
      line.hidden = was[1];
      line.textContent = was[2];
      return high;
    });
    assert.equal(await sized(page, 1280, 721), 3);
    assert.deepEqual(await heights(), [0, 0], 'with a request waiting neither the row nor a line under it has any height');
    assert.deepEqual(await blocked(page, [...ANSWERS, '#interrupt', '#stop']), [], 'and the request\'s answers are in the window');
    assert.equal(await sized(page, 1240, 800), 1);
    assert.ok((await heights())[1] > 0, 'one column takes nothing away: a line there is laid out beside the held box');
    await page.locator(ANSWERS[1]).click();
    await waitFor('the deny to reach the child', async () => (await answersFor(host, asked.request_id))[0]);
    await assertCleanPage(page, rec, con.origin);
  });
});

// With the box open the row of Send, Interrupt and Stop must never lie over the line being typed: the browser takes a
// line under it for visible and does not scroll the column to it (2026-12-24, a review finding: the row rested at the
// column's edge at all times). The composer is highest at level 10 with an answer in the 返事 row: since the additions of
// 2026-12-24 the creation draft's, whose line under the row (what its boxes start) is one more line of the composer.
test('with nothing running, every line typed into the message box can be read as it is typed, at the lowest three-column sizes in both views, with every row of the composer laid out that the page lays out there; the row of Send rests at the edge only while a turn runs', { timeout: 120000 }, async () => {
  await withConsole({ steps: { kind: 'animal', level: 10 }, prepare: (host) => rubyStep(host, 'items.rb', ITEMS_RB, []) }, async ({ host, con, context }) => {
    const items = JSON.parse(await fs.readFile(path.join(host.reports, 'items.json'), 'utf8'));
    const { page, rec } = await openPage(context, con.url);
    await waitBoxOpen(page);
    const rests = () => page.evaluate(() => getComputedStyle(document.querySelector('.composer-row')).position);
    await send(page, host, `RESULT ${JSON.stringify({ tool: `${KC_TOOL}kairomone_create`, input: { command: 'propose', kairomone: 'popo' }, text: items.drafted })}`);
    await waitFor('the turn to end', async () => (await turnEnds(page)) === 1);
    await waitBoxOpen(page);
    await waitFor('the creation answer in the 返事 row, its line, and the two requests that are due', async () => (await page.locator('#reply-row button.answer').isVisible()) &&
      (await page.locator('#reply-says').isVisible()) && (await page.locator('#q-draw').isVisible()) && (await page.locator('#q-offer').isVisible()));
    assert.deepEqual(await page.locator('#reply-row button.answer').allTextContents(), ['この案で「ポポ」を作る'], 'fixture: the answer is the creation draft\'s');
    // Is the middle of the last line, where the caret is, inside the window with nothing over it?
    const caretLine = () => page.evaluate(() => {
      const box = document.getElementById('message'), r = box.getBoundingClientRect(), style = getComputedStyle(box);
      const lines = box.value.split('\n').length, high = parseFloat(style.lineHeight) || (box.scrollHeight - parseFloat(style.paddingTop) - parseFloat(style.paddingBottom)) / Math.max(lines, box.rows);
      const y = r.top + box.clientTop + parseFloat(style.paddingTop) + (lines - 0.5) * high - box.scrollTop;
      const at = document.elementFromPoint(r.left + 24, y);
      return at === box ? null : `line ${lines} at ${Math.round(y)} is under ${at ? at.className || at.tagName : 'the window\'s edge'}`;
    });
    for (const cls of ['view', 'view usual']) {
      if (await page.locator('#view').getAttribute('class') !== cls) await page.click('#view-toggle');
      for (const [width, height] of [[1280, 721], [1300, 740], [1366, 768]]) {
        assert.equal(await sized(page, width, height), 3, `three columns at ${width}x${height}`);
        const [answer, line] = await page.evaluate(() => ['reply-row', 'reply-says'].map((id) => document.getElementById(id).getBoundingClientRect().height));
        assert.ok(answer > 0 && line > 0, `fixture: the creation answer and its line are laid out (${cls} at ${width}x${height})`);
        // With all three ticked the sentence is at its longest, and it takes one line of this column: each line of the
        // composer is one the conversation gives up.
        assert.ok(line < 24, `the line under the row is one line high (${line}px, ${cls} at ${width}x${height})`);
        assert.equal(await rests(), 'static', 'nothing runs: the row stands where it is in the composer');
        await page.fill('#message', '');
        await page.evaluate(() => { document.activeElement.blur(); document.querySelector('.convo').scrollTop = 0; });
        await page.focus('#message');
        for (let line = 1; line <= 7; line += 1) {
          await page.keyboard.type(`line ${line}`);
          await painted(page);
          assert.equal(await caretLine(), null, `${cls} at ${width}x${height}`);
          if (line < 7) await page.keyboard.press('Enter');
        }
      }
    }
    await send(page, host, 'HOLD');
    await waitFor('the box to close for the turn', async () => !(await boxOpen(page)));
    assert.equal(await rests(), 'sticky', 'while a turn runs the row rests at the edge, and nothing can be typed');
    await assertCleanPage(page, rec, con.origin);
  });
});

// A small laptop's window (2026-12-24): at 1280x721 the conversation had room for three lines, under more than 480px of
// buttons, message box, hint and mode row. In a low window of three columns the usual view gives these less room; one
// column, where the page scrolls, had enough, and a higher window and the detailed view stay as they were.
test('in a small laptop\'s window the usual view leaves the conversation room for a reply, at least 220px at 1280x721 and at 1366x650: the buttons run on in two lines, the message box is two lines high and grows with what is typed, and what each mode means is left to the detailed view; a waiting answer or request still takes the quick requests away; in a higher window, in one column and in the detailed view nothing of this holds', { timeout: 180000 }, async () => {
  await withConsole({ steps: { kind: 'animal', level: 5 }, context: { usual: true } }, async ({ host, con, context }) => {
    const { page, rec } = await openPage(context, con.url);
    await waitBoxOpen(page);
    await figureShown(page);
    for (let i = 0; i < 2; i += 1) {
      await send(page, host, `PLAIN ${i} ${'ことば'.repeat(40)}`);
      await waitFor('the turn to end', async () => (await turnEnds(page)) === i + 1);
      await waitBoxOpen(page);
    }
    const view = async (usual) => { if ((await page.locator('#view').getAttribute('class') === 'view usual') !== usual) await page.click('#view-toggle'); await painted(page); };
    const read = () => page.evaluate(() => {
      const box = (selector) => document.querySelector(selector).getBoundingClientRect(), text = document.getElementById('message'), style = getComputedStyle(text);
      const buttons = Array.from(document.querySelectorAll('.composer .quick:not(.reply) button')).map((b) => b.getBoundingClientRect()).filter((r) => r.height > 0);
      const lines = [...new Set(buttons.map((r) => Math.round(r.top)))].length, hero = box('#hero');
      const stuck = getComputedStyle(document.getElementById('hero')).position === 'sticky' ? hero.bottom : 0;
      return { log: Math.round(box('#log').height), inSight: Math.round(Math.min(innerHeight, box('#log').bottom) - Math.max(stuck, 0, box('#log').top)), lines,
               box: Math.round((box('#message').height - 2 - parseFloat(style.paddingTop) - parseFloat(style.paddingBottom)) / parseFloat(style.lineHeight) * 10) / 10,
               help: box('.mode-help').height > 0, reports: ['mode-detail', 'choice-detail'].every((id) => box(`#${id}`).height > 0) };
    });
    // Low and three columns: the usual view alone.
    const LOW_ONES = [[1280, 721], [1300, 740], [1366, 768], [1440, 788], [1280, 800]];
    for (const [width, height] of LOW_ONES) {
      assert.equal(await sized(page, width, height), 3, `three columns at ${width}x${height}`);
      await view(true);
      const at = await read();
      assert.ok(at.log >= 220 && at.inSight === at.log, `the conversation is ${at.log}px high at ${width}x${height} (${JSON.stringify(at)})`);
      assert.ok(at.lines <= 2 && at.box >= 1.9 && at.box <= 2.1, `two lines of buttons at most, and an empty message box of two lines, at ${width}x${height} (${JSON.stringify(at)})`);
      assert.deepEqual([at.help, at.reports], [false, true], `the two reports without the explanation at ${width}x${height}`);
      await view(false);
      const full = await read();
      assert.ok(full.box > 2.9 && full.help, `the detailed view is as it was at ${width}x${height} (${JSON.stringify(full)})`);
    }
    await view(true);
    // The box grows as the owner writes, and is two lines again once it is empty.
    assert.equal(await sized(page, 1280, 721), 3);
    await page.fill('#message', Array.from({ length: 5 }, (_, i) => `line ${i}`).join('\n'));
    await painted(page);
    const five = await read();
    assert.ok(five.box >= 4.9 && five.box <= 5.1 && five.log >= 120, `five lines stand in the box, and the conversation gives way (${JSON.stringify(five)})`);
    assert.deepEqual(await blocked(page, ['#message', '#send', '#interrupt', '#stop']), [], 'and all of it is in the window with the row of Send');
    await page.fill('#message', '');
    await painted(page);
    assert.ok((await read()).box <= 2.1, 'empty again');
    // However long the text, the row of Send and the mode row stay where they are: they went down by 113px with twelve
    // lines, and came back under the pointer once the text was sent (2026-12-24, the last look).
    const rows = () => page.evaluate(() => ['send', 'mode-row', 'effort-select'].map((id) => Math.round(document.getElementById(id).getBoundingClientRect().top)));
    for (const [width, height] of [[1280, 721], [1366, 768], [1280, 800]]) {
      await sized(page, width, height);
      const empty = await rows();
      for (const lines of [6, 12, 20]) {
        await page.fill('#message', Array.from({ length: lines }, (_, i) => `line ${i}`).join('\n'));
        await painted(page);
        assert.deepEqual(await rows(), empty, `${lines} lines move no row under the box at ${width}x${height}`);
      }
      assert.deepEqual(await blocked(page, ['#message', '#send', '#interrupt', '#stop']), [], `all of it in the window at ${width}x${height}`);
      await page.fill('#message', '');
      await painted(page);
    }
    // One column: a 1366 x 768 laptop's window. The page scrolls; as it stands after a message, that much is in sight.
    for (const [width, height, columns] of [[1366, 650, 1], [1280, 720, 1], [1280, 801, 3], [1440, 900, 3]]) {
      assert.equal(await sized(page, width, height), columns, `${width}x${height}`);
      if (columns === 1) await page.evaluate(() => document.getElementById('message').scrollIntoView({ block: 'end' }));
      await painted(page);
      const at = await read();
      assert.ok(at.log >= 220 || height === 801, `the conversation is ${at.log}px high at ${width}x${height}`);
      if (height === 650) assert.ok(at.inSight >= 220, `${at.inSight}px of it in sight above the message box at ${width}x${height}`);
      assert.ok(at.box > 2.9 && at.help && at.reports, `the box and the mode row as they were at ${width}x${height} (${JSON.stringify(at)})`);
      const apart = await page.evaluate(() => document.getElementById('q-status').getBoundingClientRect().top - document.getElementById('q-learn').getBoundingClientRect().bottom);
      assert.ok(apart > 0, `the buttons that send in a row of their own at ${width}x${height}`);
    }
    // What waits still goes first: the requests give their room to an answer, and both rows to a permission request.
    assert.equal(await sized(page, 1280, 721), 3);
    const laid = () => page.evaluate(() => ['q-learn', 'q-status', 'q-recent', 'q-backup'].filter((id) => document.getElementById(id).getBoundingClientRect().height > 0));
    assert.deepEqual(await laid(), ['q-learn', 'q-status', 'q-recent', 'q-backup']);
    await page.evaluate(() => { document.getElementById('reply-row').hidden = false; });
    assert.deepEqual(await laid(), ['q-learn'], 'an answer to give');
    await page.evaluate(() => { document.getElementById('reply-row').hidden = true; });
    await send(page, host, `ASKJSON ${JSON.stringify({ tool: 'Bash', description: TALL.description, input: TALL })}`);
    const asked = await nextRequest(host, 0);
    await cardFor(page, asked.request_id).waitFor();
    await painted(page);
    assert.deepEqual(await laid(), [], 'a request');
    assert.deepEqual(await blocked(page, [...ANSWERS, '#interrupt', '#stop']), []);
    // The time in the request's head is as small as the other times (it was 16px).
    assert.deepEqual(await page.evaluate(() => ['#pending-list .request-top .at', '#log .who .at'].map((s) => getComputedStyle(document.querySelector(s)).fontSize)), ['12px', '12px']);
    await page.locator(ANSWERS[1]).click();
    await waitFor('the deny to reach the child', async () => (await answersFor(host, asked.request_id))[0]);
    // Since the additions of 2026-12-24 a creation draft's answer in the 返事 row has one line under it, which says what
    // the draft's boxes start. That line is all the conversation gives up for it: one line of small print and its
    // margin, 30px at most (25 in Chromium), never a second line.
    // (Changed in the fix pass of the same day, L1: until then the line also stood alone, under an empty row, as soon as
    // a draft waited, and cost the conversation its 25px there. A draft that waits with nothing in the row costs the
    // conversation nothing now.)
    await waitBoxOpen(page);
    await painted(page);
    const before = await read();
    const { drafted } = await draftOn(host);
    await refreshStatus(page);
    await waitFor('the boxes of the waiting draft', async () => (await draftBoxes(page)).length === 3);
    await painted(page);
    const alone = await read();
    assert.deepEqual([await page.locator('#reply-says').isVisible(), alone.log, alone.inSight], [false, before.log, before.log],
                     `a draft waits and the row is empty: no line, and the conversation is as high as without the draft (${JSON.stringify(alone)})`);
    const ends = await turnEnds(page);
    await send(page, host, `RESULT ${JSON.stringify({ tool: `${KC_TOOL}kairomone_create`, input: { command: 'propose', kairomone: 'popo' }, text: drafted })}`);
    await waitFor('the turn to end', async () => (await turnEnds(page)) === ends + 1);
    await waitBoxOpen(page);
    await waitFor('the creation answer and its line', async () => (await page.locator('#reply-row button.answer').isVisible()) && (await page.locator('#reply-says').isVisible()));
    await painted(page);
    const answered = await read();
    assert.ok(before.log - answered.log <= 30 && answered.inSight === answered.log,
              `with the creation answer and its line the conversation is ${answered.log}px high at 1280x721, ${before.log} without them (${JSON.stringify(answered)})`);
    await assertCleanPage(page, rec, con.origin);
  });
});

// The small findings of the picture page of 2026-12-24: lines that broke inside a bracket or before a count, and small
// print 4px under a button.
test('the hero\'s lines break between their pieces, and small print keeps off the button above it: the bracket under the name and each kind that waits stand whole on one line at 1440x900, 1280x721 and 390x844; at 320 px the hero is no line higher for it', { timeout: 120000 }, async () => {
  await withConsole({ steps: { kind: 'animal', level: 5, propose_art: true }, context: { usual: true } }, async ({ con, context }) => {
    const { page, rec } = await openPage(context, con.url);
    await waitBoxOpen(page);
    await statusQuiet(page, rec);
    await page.evaluate(() => { document.getElementById('acts').open = true; });
    const lines = (selector) => page.evaluate((s) => Array.from(document.querySelectorAll(s)).map((n) => [n.textContent, Math.round(n.getBoundingClientRect().height / parseFloat(getComputedStyle(n).lineHeight))]), selector);
    for (const [width, height, columns] of [[1440, 900, 3], [1280, 721, 3], [390, 844, 1]]) {
      assert.equal(await sized(page, width, height), columns);
      assert.deepEqual(await lines('#st-form .whole'), [['（まだ受け入れた絵はありません）', 1]], `the bracket at ${width}x${height}`);
      assert.deepEqual(await lines('#wait-note .whole'), [['絵が 1 件', 1]], `the kind that waits at ${width}x${height}`);
      assert.equal(await page.evaluate(() => { const n = document.getElementById('wait-note'), s = getComputedStyle(n); return n.textContent === '返事を待っている案: 絵が 1 件' && n.clientHeight - parseFloat(s.paddingTop) - parseFloat(s.paddingBottom) < 1.5 * parseFloat(s.lineHeight); }), true,
                   `one kind: the whole line is one, at ${width}x${height}`);
      // From the lower edge of what holds the button to the first line of small print laid out under it.
      const gaps = await page.evaluate(() => ['#learn-start', '#learn-stop', '#every-start'].map((selector) => {
        const button = document.querySelector(selector), row = button.parentNode.matches('.learn-row') ? button.parentNode : button;
        let print = row.nextElementSibling;
        while (print && print.getBoundingClientRect().height === 0) print = print.nextElementSibling;
        return [print.matches('p.caption'), Math.round(print.getBoundingClientRect().top - row.getBoundingClientRect().bottom)];
      }));
      assert.deepEqual(gaps, Array(3).fill([true, 10]), `as far as a button keeps off what stands above it, at ${width}x${height}`);
    }
    // The sentence that comes between a button and its small print keeps off the button as well.
    await looksOn(page, '#learn-start');
    await page.fill('#learn-cycles', '0');
    await page.click('#learn-start');
    assert.deepEqual(await page.evaluate(() => { const said = document.getElementById('learn-msg'); return [said.textContent.slice(0, 5), Math.round(said.getBoundingClientRect().top - said.previousElementSibling.getBoundingClientRect().bottom)]; }), ['回数は 1', 10]);
    // Where the bracket is wider than its line it breaks where it did.
    assert.equal(await sized(page, 320, 568), 1);
    const form = () => page.evaluate(() => document.getElementById('st-form').getBoundingClientRect().height);
    const now = await form();
    await page.evaluate(() => { const n = document.getElementById('st-form'); n.textContent = String(n.textContent); });
    assert.equal(await form(), now, 'as high as the same words in one piece');
    assert.equal(await noSideways(page), true);
    await assertCleanPage(page, rec, con.origin);
  });
});

// The usual view in one column keeps the hero at the window's top while nothing waits and it holds no warning
// (design log/kairomone_owner_page_20261130, §4). What it must never cost: the turn's controls and the message
// box can always be brought clear of it. In a window at most 480px high the hero is in the flow, so nothing
// of the window is taken from the conversation there.
test('the usual view, nothing waiting, a turn running: the hero at the window\'s top never covers Interrupt, Stop, the message box or Send once they are scrolled into view, and in a low window it is in the flow', { timeout: 180000 }, async () => {
  await withConsole({ context: { usual: true } }, async ({ host, con, context }) => {
    const { page, rec } = await openPage(context, con.url);
    await waitBoxOpen(page);
    assert.equal(await page.locator('#view').getAttribute('class'), 'view usual', 'fixture: the usual view');
    await waitFor('the status', async () => (await page.locator('#st-at').textContent()).startsWith('取得'));
    // Enough conversation that the page scrolls at every size, then a turn that is held.
    for (let i = 0; i < 3; i += 1) {
      await send(page, host, `PLAIN ${i}`);
      await waitFor('the turn to end', async () => (await turnEnds(page)) === i + 1);
      await waitBoxOpen(page);
    }
    await send(page, host, 'HOLD');
    await waitFor('the box to close for the turn', async () => !(await boxOpen(page)));
    assert.equal(await page.locator('#pending').isHidden(), true, 'fixture: nothing waits');
    assert.equal(await page.locator('#hero').getAttribute('class'), 'card hero', 'fixture: the hero holds no warning');
    const hero = () => page.evaluate(() => {
      const node = document.getElementById('hero'), r = node.getBoundingClientRect();
      return { position: getComputedStyle(node).position, top: Math.round(r.top), bottom: Math.round(r.bottom), height: Math.round(r.height), scrollY: Math.round(scrollY), vh: innerHeight };
    });
    for (const [width, height] of [...ONE_COLUMN, ...LOW_WINDOWS]) {
      assert.equal(await sized(page, width, height), 1, `one column at ${width}x${height}`);
      await page.evaluate(() => window.scrollTo(0, document.documentElement.scrollHeight));
      await painted(page);
      const end = await hero();
      if (height > 480) {
        assert.equal(end.position, 'sticky', `the hero stays at the window's top at ${width}x${height}`);
        assert.ok(end.scrollY > end.height && end.top === 0, `fixture: the page is scrolled past the hero, which is at the top, at ${width}x${height} (${JSON.stringify(end)})`);
        assert.ok(end.height <= Math.ceil(end.vh / 2) + 1, `the hero takes at most half the window at ${width}x${height} (${JSON.stringify(end)})`);
      } else {
        assert.equal(end.position, 'static', `the hero is in the flow in a low window, ${width}x${height}`);
        assert.ok(end.bottom <= 0, `and scrolls away with the page at ${width}x${height} (${JSON.stringify(end)})`);
      }
      // jp-line-breaks: the stage chips share one top and one height, 「つぎ」 hangs whole under its chip, clear of the
      // chip's dashed border (its ink starts about half a pixel above its box), and above the one line, and the page's
      // own words in that line are each on one line.
      const row = await page.evaluate(() => {
        const r1 = (n) => Math.round(n * 10) / 10;
        const spread = (list) => r1(Math.max(...list) - Math.min(...list));
        const chips = Array.from(document.querySelectorAll('#st-stages li.stage')).map((li) => li.getBoundingClientRect());
        const label = document.querySelector('#st-stages .stage-next'), brief = document.getElementById('st-brief');
        if (!label) return null;
        const chip = label.parentNode.getBoundingClientRect(), mark = label.getBoundingClientRect();
        return { tops: spread(chips.map((c) => c.top)), heights: spread(chips.map((c) => c.height)), under: r1(mark.top - chip.bottom),
                 above: brief.hidden ? null : r1(brief.getBoundingClientRect().top - mark.bottom),
                 oneLine: mark.height < 1.5 * parseFloat(getComputedStyle(label).lineHeight),
                 words: Array.from(brief.querySelectorAll('.whole')).map((s) => s.getClientRects().length) };
      });
      assert.ok(row && row.tops <= 0.5 && row.heights <= 0.5 && row.under >= 2.5 && (row.above === null || row.above >= 0) && row.oneLine && row.words.every((n) => n === 1),
        `the stage chips share one top and one height, and つぎ sits whole under its chip, clear of its border, and above the one line at ${width}x${height}: ${JSON.stringify(row)}`);
      for (const [id, pair] of [['interrupt', ['#interrupt', '#stop']], ['message', ['#message']], ['send', ['#send']]]) {
        await page.evaluate(() => window.scrollTo(0, document.documentElement.scrollHeight));
        await page.evaluate((target) => document.getElementById(target).scrollIntoView({ block: 'start' }), id);
        await painted(page);
        assert.deepEqual(await blocked(page, pair), [], `${pair.join(' and ')} scrolled into view at ${width}x${height}`);
      }
      assert.equal(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth), true, `no sideways scroll at ${width}x${height}`);
    }
    // Whatever the browser brings into view comes to rest below the hero: a control the keyboard moved the focus to,
    // and a card a jump lands on. The room is a scroll margin on everything under the hero's ancestors, not on a
    // list of elements.
    await page.emulateMedia({ reducedMotion: 'reduce' });
    const below = (selector) => page.evaluate((sel) => {
      let node = sel === ':focus' ? document.activeElement : document.querySelector(sel);
      if (node.getBoundingClientRect().height < 4 && node.closest('label')) node = node.closest('label');
      const r = node.getBoundingClientRect(), h = document.getElementById('hero').getBoundingClientRect();
      const stuck = getComputedStyle(document.getElementById('hero')).position === 'sticky';
      return { ok: r.height > 0 && r.bottom <= innerHeight + 1 && r.top >= (stuck ? h.bottom : 0) - 1, top: Math.round(r.top), bottom: Math.round(r.bottom), hero: Math.round(h.bottom), stuck, vh: innerHeight };
    }, selector);
    for (const [width, height] of [[390, 844], [320, 568], [1200, 700]]) {
      assert.equal(await sized(page, width, height), 1, `one column at ${width}x${height}`);
      assert.deepEqual(await page.evaluate(() => ['learn-topic', 'message', 'interrupt', 'wait-note'].map((id) => getComputedStyle(document.getElementById(id)).scrollMarginTop)),
                       [`${height / 2}px`, `${height / 2}px`, `${height / 2}px`, '0px'], `whatever is under the hero keeps half the window clear, and what is in the hero keeps none, at ${width}x${height}`);
      for (const id of ['learn-topic', 'learn-cycles', 'auto-switch']) {
        await page.evaluate(() => window.scrollTo(0, document.documentElement.scrollHeight));
        await painted(page);
        await page.evaluate((target) => document.getElementById(target).focus(), id);
        await painted(page);
        assert.equal(await page.evaluate(() => document.activeElement && document.activeElement.id), id, `fixture: #${id} took the focus`);
        const at = await below(':focus');
        assert.ok(at.ok && at.stuck, `#${id}, focused from the page's end, is in the window and below the hero at ${width}x${height} (${JSON.stringify(at)})`);
      }
      await page.evaluate(() => window.scrollTo(0, 0));
      await page.click('#q-learn');
      await painted(page);
      const landed = await below('#learn-title');
      assert.ok(landed.ok, `the jump lands the learn card's heading in the window and below the hero at ${width}x${height} (${JSON.stringify(landed)})`);
      // (2026-12-25) The jump is the page's own move: while it lasts, and until the page has stood still for the hold, the page
      // takes no pointer, and what is scrolled meanwhile counts as that move. What follows here scrolls by script at once.
      await pageStill(page);
    }
    // The console's own status answer, passed on with a warning or with a long name of the form.
    const tweak = { notice: false, form: false };
    const isStatus = (url) => url.pathname === '/status';
    await page.route(isStatus, async (route) => {
      const response = await route.fetch();
      const data = await response.json();
      if (tweak.notice) data.notice = 'nobody_here is not listed on this host; showing console_dot';
      if (tweak.form && data.waiting && data.waiting.art) Object.assign(data.waiting.art, { shown: 'drawing', form: 'とても長い姿の名前'.repeat(30) });
      await route.fulfill({ response, json: data });
    });
    const refresh = () => page.evaluate(() => document.getElementById('status-refresh').click());
    // A hero that holds a warning is in the flow, whole.
    assert.equal(await sized(page, 390, 844), 1);
    tweak.notice = true;
    await refresh();
    await waitFor('the hero to hold a warning', async () => (await page.locator('#hero').getAttribute('class')) === 'card hero alert');
    const ink = await page.evaluate(() => ['#st-name', '#st-brief', '#hero .caption', 'html', '#sec-lean .caption']
      .map((selector) => getComputedStyle(document.querySelector(selector)).color));
    assert.deepEqual(ink.slice(0, 3), [ink[3], ink[3], ink[4]],
      `a hero that holds a warning keeps its name and level line in the page's ink and its captions in a caption's colour (${JSON.stringify(ink)})`);
    await page.evaluate(() => window.scrollTo(0, document.documentElement.scrollHeight));
    await painted(page);
    const warned = await hero();
    assert.deepEqual([warned.position, warned.bottom <= 0], ['static', true], `a hero that holds a warning is in the flow and scrolls away (${JSON.stringify(warned)})`);
    tweak.notice = false;
    await refresh();
    await waitFor('the warning to go', async () => (await page.locator('#hero').getAttribute('class')) === 'card hero');
    // A hero whose content is taller than half the window is held to that half, and the controls still come clear.
    tweak.form = true;
    await refresh();
    await waitFor('the long form line', async () => (await page.locator('#st-form').textContent()).length > 200);
    for (const [width, height] of [[320, 568], [390, 844]]) {
      assert.equal(await sized(page, width, height), 1);
      await page.evaluate(() => window.scrollTo(0, document.documentElement.scrollHeight));
      await painted(page);
      const tall = await page.evaluate(() => {
        const node = document.getElementById('hero'), r = node.getBoundingClientRect();
        return { position: getComputedStyle(node).position, top: Math.round(r.top), height: Math.round(r.height), content: node.scrollHeight, vh: innerHeight };
      });
      assert.ok(tall.content > tall.vh / 2 + 20, `fixture: the hero's content is taller than half the window at ${width}x${height} (${JSON.stringify(tall)})`);
      assert.ok(tall.position === 'sticky' && tall.top === 0 && tall.height <= Math.ceil(tall.vh / 2) + 1, `the hero is held to half the window at ${width}x${height} (${JSON.stringify(tall)})`);
      for (const [id, pair] of [['interrupt', ['#interrupt', '#stop']], ['message', ['#message']], ['send', ['#send']]]) {
        await page.evaluate(() => window.scrollTo(0, document.documentElement.scrollHeight));
        await page.evaluate((target) => document.getElementById(target).scrollIntoView({ block: 'start' }), id);
        await painted(page);
        assert.deepEqual(await blocked(page, pair), [], `${pair.join(' and ')} scrolled into view under the tallest hero at ${width}x${height}`);
      }
    }
    tweak.form = false;
    await refresh();
    await waitFor('the form line as it was', async () => (await page.locator('#st-form').textContent()).length < 100);
    await page.unroute(isStatus);
    assert.equal(await sized(page, 568, 320), 1);
    // And the control under the pointer acts: Interrupt, at the last and lowest size.
    await page.evaluate(() => document.getElementById('interrupt').scrollIntoView({ block: 'start' }));
    await painted(page);
    await page.click('#interrupt');
    await waitFor('the interrupt to reach the child', async () => (await stdinOf(host)).some((m) => m.type === 'control_request' && m.request?.subtype === 'interrupt'));
    await waitBoxOpen(page);
    await assertCleanPage(page, rec, con.origin);
  });
});

test('an answer the console could not take is said beside the buttons, in view, and the request can be answered again', { timeout: 180000 }, async () => {
  await withConsole({}, async ({ host, con, context }) => {
    const { page, rec } = await openPage(context, con.url);
    await waitBoxOpen(page);
    await send(page, host, `ASKJSON ${JSON.stringify({ tool: 'Bash', description: TALL.description, input: TALL })}`);
    const asked = await nextRequest(host, 0);
    const card = cardFor(page, asked.request_id);
    await card.waitFor();
    // The console's answer to this one POST is replaced by a failure: nothing reaches the console or the child.
    const failing = `${con.origin}/permission/${encodeURIComponent(asked.request_id)}`;
    await page.route(failing, (route) => route.fulfill({ status: 500, contentType: 'application/json', body: '{"error":"stand-in failure"}' }));
    await card.locator('button.allow').click();
    const said = '#pending-list article.request .request-msg';
    await waitFor('the failure to be said on the card', async () => (await page.locator(said).textContent()) === '送れませんでした（500）。もう一度試せます。');
    assert.deepEqual(await answersFor(host, asked.request_id), [], 'fixture: the failed answer reached nobody');
    for (const [width, height] of THREE_COLUMNS) {
      assert.equal(await sized(page, width, height), 3, `three columns at ${width}x${height}`);
      assert.deepEqual(await blocked(page, [said, ...ANSWERS]), [], `what became of the answer, and the buttons, at ${width}x${height}`);
    }
    for (const [width, height] of ONE_COLUMN) {
      assert.equal(await sized(page, width, height), 1, `one column at ${width}x${height}`);
      assert.deepEqual(await blocked(page, [said, ...ANSWERS]), [], `what became of the answer, and the buttons, at ${width}x${height}`);
    }
    await page.unroute(failing);
    await page.locator(ANSWERS[1]).click();
    const no = await waitFor('the deny to reach the child', async () => (await answersFor(host, asked.request_id))[0]);
    assert.equal(no.response.response.behavior, 'deny');
    await assertCleanPage(page, rec, con.origin);
  });
});

test('auto asks for confirmation and the badge moves only when the CLI reports the mode', { timeout: 120000 }, async () => {
  await withConsole({ prepare: (host) => setFlag(host, 'hold_mode_2') }, async ({ host, con, context }) => {
    const { page, rec } = await openPage(context, con.url);
    await waitBadge(page, ASKING);
    await waitBoxOpen(page);

    rec.answers.push('dismiss');
    await page.click('#auto-switch');
    await waitFor('the confirmation', () => rec.dialogs.length === 1);
    assert.equal(rec.dialogs[0].type, 'confirm');
    assert.match(rec.dialogs[0].message, /Claude Code が自動で判断します/, 'the confirmation says Claude Code decides');
    assert.match(rec.dialogs[0].message, /あなたに確認することはありません/, 'the confirmation says nothing asks the owner');
    await sleep(500);
    assert.equal(await page.isChecked('#auto-switch'), false, 'a dismissed confirmation leaves the switch off');
    assert.equal(rec.requests.filter((r) => r.url.endsWith('/mode')).length, 0, 'nothing is posted when dismissed');
    assert.deepEqual(await modeRequests(host), ['manual']);

    rec.answers.push('accept');
    await page.click('#auto-switch');
    await waitFor('the fake to hold the auto answer', async () => (await jsonl(host, 'held.jsonl')).length === 1);
    assert.deepEqual(await modeRequests(host), ['manual', 'auto']);
    assert.deepEqual(rec.requests.filter((r) => r.url.endsWith('/mode')).map((r) => JSON.parse(r.body)), [{ mode: 'auto' }]);
    await sleep(1200);
    assert.deepEqual(await badge(page), { text: ASKING, cls: 'mode-badge asking' }, 'the badge waits for the CLI');
    await setFlag(host, 'release_mode_2');
    await waitBadge(page, '確認なし（auto）');
    assert.equal((await badge(page)).cls, 'mode-badge not-asking');
    assert.equal(await page.isChecked('#auto-switch'), true);

    await page.click('#auto-switch'); // back to asking: no confirmation needed
    await waitBadge(page, ASKING);
    await waitBoxOpen(page);
    assert.equal(rec.dialogs.length, 2, 'only turning auto on asks');
    assert.deepEqual(await modeRequests(host), ['manual', 'auto', 'manual']);
    await assertCleanPage(page, rec, con.origin);
  });
});

// Design 2026-12-20 (log/kairomone_model_effort_20261220/design_v0_1.md): the console's start options, the selects, and
// what reaches the CLI. The fake answers as Claude Code 2.1.353 did, and records every request it gets in choices.jsonl.
test('2026-12-20: the model and effort start as given, a choice reaches the CLI as its word alone, and the row shows what the CLI named', { timeout: 120000 }, async () => {
  await withConsole({ args: ['--ask', '--effort', 'medium'] }, async ({ host, con, context }) => {
    const { page, rec } = await openPage(context, con.url);
    await waitBadge(page, ASKING);
    await waitBoxOpen(page);
    const shown = () => page.evaluate(() => ['model-select', 'effort-select', 'choice-detail', 'choice-note'].map((id) => {
      const node = document.getElementById(id);
      return node.tagName === 'SELECT' ? node.value : node.hidden ? '' : node.textContent;
    }));
    await waitFor('the selects to show the start values', async () => (await shown()).slice(0, 2).join() === 'opus,medium');
    assert.deepEqual(await shown(), ['opus', 'medium', 'いま: Opus・medium', ''], 'the start values; nothing to say yet');

    await page.selectOption('#model-select', 'haiku');
    await waitFor('the row to show the model the CLI named', async () => (await shown())[2] === 'いま: Haiku（claude-haiku-5-5）・medium');
    assert.deepEqual(await jsonl(host, 'choices.jsonl'), [{ subtype: 'set_model', model: 'haiku' }], 'the word alone reached the CLI');
    await page.selectOption('#effort-select', 'high');
    await waitFor('the row to show the effort the CLI reported', async () => (await shown())[2] === 'いま: Haiku（claude-haiku-5-5）・high');
    assert.deepEqual((await jsonl(host, 'choices.jsonl')).slice(1), [{ subtype: 'apply_flag_settings', settings: { effortLevel: 'high' } }, { subtype: 'get_settings' }],
                     'the effort goes in a settings change of that one key, then it is read back');
    const lines = await logTexts(page);
    assert.ok(lines.some((t) => t.includes('モデル: Haiku（claude-haiku-5-5） — 切り替えへの応答')), lines.join('\n'));
    assert.ok(lines.some((t) => t.includes('考える深さ（effort）: high — 切り替えへの応答')), lines.join('\n'));

    await setFlag(host, 'choice_error');
    await page.selectOption('#model-select', 'fable');
    await waitFor('the refusal to be said', async () => (await shown())[3] === 'Claude Code が切り替えを受け付けませんでした。前の値のままです。');
    assert.deepEqual((await shown()).slice(0, 3), ['haiku', 'high', 'いま: Haiku（claude-haiku-5-5）・high'], 'the value running stays');
    await assertCleanPage(page, rec, con.origin);
  });
});

// The turns the console starts (2026-12-24): 「自分からすること」 in the learn card. One closed line until it is opened;
// opened, nothing in it is wider than the window at the smallest phone, in the wide layout and in either view; a switch
// is the console's word and is there after a reload; and the request for learning at intervals leaves as the owner's.
test('2026-12-24: 「自分からすること」 is one closed line, fits every window when open, keeps a switch through a reload and in a second page, and asks for learning at intervals in one request', { timeout: 150000 }, async () => {
  await withConsole({ args: [], context: { usual: true } }, async ({ host, con, context }) => {
    const { page, rec } = await openPage(context, con.url);
    await waitBadge(page, '確認なし（auto）');
    await waitBoxOpen(page);
    await waitFor('the console to say what it does by itself', async () => (await page.locator('#act-greet-said').textContent()) === '前回: まだありません');
    const all = await page.evaluate(() => Array.from(document.querySelectorAll('#acts input, #acts button')).map((n) => n.id));
    assert.deepEqual(all, ['act-greet', 'act-diary', 'act-walk', 'walk-now', 'every-minutes', 'every-times', 'every-end', 'every-start', 'every-stop']);
    for (const [width, height] of [[360, 640], [1280, 721]]) {
      await page.setViewportSize({ width, height });
      if (await page.evaluate(() => document.getElementById('acts').open)) await page.click('#acts > summary');
      const closed = await page.evaluate(() => document.getElementById('acts').getBoundingClientRect().height);
      assert.ok(closed >= 44 && closed <= 64 && !(await page.locator('#act-greet').isVisible()), `one line while closed at ${width}x${height} (${closed})`);
      await page.click('#acts > summary');
      assert.equal(await noSideways(page), true, `no sideways scroll at ${width}x${height}`);
      const out = await page.evaluate(() => {
        const card = document.getElementById('sec-learn').getBoundingClientRect();
        return Array.from(document.querySelectorAll('#acts input, #acts button, #acts label, #acts p')).filter((n) => {
          const r = n.getBoundingClientRect();
          return r.width > 0 && (r.left < card.left || r.right > card.right + 0.5 || n.scrollWidth > n.clientWidth + 1 && n.tagName !== 'INPUT' ||
                                 (n.matches('button, .learn-row input, label.switch') && r.height < 43.5));
        }).map((n) => n.id || n.textContent);
      });
      assert.deepEqual(out, [], `everything is inside the card and large enough to press at ${width}x${height}`);
    }
    // The switch: pressed by its words, shown as the console's event says it, kept in the file, and there for every page.
    await page.click('#act-walk-row label');
    await waitFor('the switch to be the console\'s word', async () => page.evaluate(() => document.getElementById('act-walk').checked && !document.getElementById('act-walk').disabled));
    const kept = JSON.parse(await fs.readFile(path.join(host.data, 'run', 'kairomone_console_acts.json'), 'utf8'));
    const [[id, acts]] = Object.entries(kept.kairomones);
    assert.deepEqual(acts, { walk: { on: true, last: null } });
    const second = await context.newPage();
    await second.addInitScript(([key, value]) => sessionStorage.setItem(key, value), ['kairomone-console-session', await page.evaluate(() => sessionStorage.getItem('kairomone-console-session'))]);
    await second.goto(`${con.origin}/`);
    for (const one of [second, page]) {
      if (one === page) await page.reload();
      await waitFor('the switch after a replay', async () => one.evaluate(() => document.getElementById('act-walk').checked && !document.getElementById('act-greet').checked));
    }
    await second.close();
    // The request: one message of the owner's, which arms the signals; this CLI starts no run, and the page says so.
    await waitBoxOpen(page);
    await page.click('#acts > summary');
    await page.fill('#every-minutes', '10');
    await page.fill('#every-times', '1');
    // An hour that is not near: a time that has no room before its end is refused.
    const hour = new Date().getHours() < 20 ? '22' : '12';
    await page.fill('#every-end', `${hour}:00`);
    await looksOn(page, '#every-start');
    const lines = (await userLines(host)).length;
    await page.click('#every-start');
    const asked = textOfLine(await waitFor('the child to receive the request', async () => (await userLines(host))[lines]));
    assert.match(asked, new RegExp(`^\\[Kairomone: ${id}\\]\\nKairomone「[^」]+」（識別子: ${id}）に、10分おきに1回、\\d+月\\d+日${hour}時00分（\\d{4}-\\d\\d-\\d\\dT${hour}:00:00[+-]\\d\\d:\\d\\d）まで学習させて$`));
    await waitFor('the page to say that no run began', async () => (await page.locator('#every-state').textContent()) === '頼んだ学習が始まっていないので、合図は送りません。');
    assert.equal(await page.locator('#every-stop').isVisible(), false);
    await assertCleanPage(page, rec, con.origin);
  });
});

test('a request button sends its sentence at once with the ID line, and with the owner\'s words in the box it places and sends nothing', { timeout: 120000 }, async () => {
  await withConsole({}, async ({ host, con, context }) => {
    const { page, rec } = await openPage(context, con.url);
    await waitBoxOpen(page);
    assert.deepEqual(await page.locator('button.q').allTextContents(), QUICK, 'the request buttons');
    for (const text of await page.locator('button.q').allTextContents()) {
      assert.doesNotMatch(text, /許可|承認|同意|保存|復元|restore|approve|consent/i, 'no consent, approval, save or restore wording');
    }
    await waitFor('the status', async () => (await page.locator('#kairomone-id').textContent()) === 'console_dot');
    const posted = () => rec.requests.filter((r) => r.url.endsWith('/message')).map((r) => JSON.parse(r.body).text);
    // The owner's words are in the box: the press places its sentence after them, says so, and sends nothing.
    await page.fill('#message', '書きかけ');
    await page.click('#q-status');
    assert.equal(await page.inputValue('#message'), `書きかけ\n${WHO}のいまの状態を教えて`, 'the sentence is placed after the owner\'s words');
    assert.equal(await page.locator('#send-msg').textContent(), '入力欄に書きかけの文があるので、送らずに置きました。確かめてから「送信」を押してください。');
    assert.equal(await page.evaluate(() => document.activeElement && document.activeElement.id), 'message', 'the box is given to the owner');
    // A second press finds the same words: still nothing is sent.
    await page.click('#q-recent');
    assert.equal(await page.inputValue('#message'), `書きかけ\n${WHO}が最近覚えたことを見せて`, 'a placed text the owner left is replaced; the owner\'s words stay');
    await sleep(500);
    assert.deepEqual([posted(), await userLines(host)], [[], []], 'no press sent the owner\'s words');
    // An empty box: the press sends its sentence at once, and the box does not take the focus.
    await page.fill('#message', '');
    await page.evaluate(() => document.activeElement && document.activeElement.blur());
    await page.click('#q-status');
    const sent = await waitFor('the child to receive the request', async () => (await userLines(host))[0]);
    assert.equal(textOfLine(sent), `${ID_LINE}\n${WHO}のいまの状態を教えて`, 'the ID line, then the button\'s sentence');
    assert.deepEqual(posted(), [`${ID_LINE}\n${WHO}のいまの状態を教えて`], 'one message, sent by the one press');
    assert.notEqual(await page.evaluate(() => document.activeElement && document.activeElement.id), 'message', 'a press that sends does not focus the box');
    await waitFor('the turn to end', async () => (await turnEnds(page)) === 1);
    await waitBoxOpen(page);
    assert.equal(await page.inputValue('#message'), '', 'the sent sentence left the box');
    assert.match(await page.locator('#log li.msg.owner .body').textContent(), /のいまの状態を教えて$/, 'and stands in the conversation as the owner\'s message');
    // While a turn runs every request button is off.
    await send(page, host, 'HOLD');
    await waitFor('the request buttons to close', () => page.locator('#q-status').isDisabled());
    assert.equal(await page.locator('#learn-start').isDisabled(), true);
    await page.click('#interrupt');
    await waitBoxOpen(page);
    await assertCleanPage(page, rec, con.origin);
  });
});

// U3 (design 2026-11-30) as a property of the real page, whatever moves a button: once the page has moved one request
// button, none of them can be pressed for a moment, unless the owner scrolled or resized in between. A place is
// where a button stands and, for a button of the wait card, the item it asks for.
// A sampler in the page reads, at every frame, where each request button stands and whether it can be pressed. The
// case then makes the page move its buttons in the ways the reviews named: the end of a turn, a status answer that
// shows a button, one that puts another item at a place, a status read that fails, a history answer, a lost and
// found connection, and each layout.
const HOLD_MS = 350; // the page's ARM_MS is 400: a frame and the page's own timer lie between a move and a reading
const SAMPLER = (holdMs) => {
  // q-offer and the answer buttons (design 2026-12-17 V1, V7) are request buttons for the hold as well.
  const ids = ['q-status', 'q-recent', 'q-backup', 'q-draw', 'q-offer', 'learn-start', 'learn-stop', 'lean-clear', 'create-place', 'export-place', 'skill-place'];
  const last = new Map();
  const log = { moves: [], bad: [], frames: 0, last, movedAt: -Infinity };
  // What the owner's own scrolling and resizing change: the scroll offsets of the node's scrollers, and the window's size.
  const viewOf = (node) => {
    let x = scrollX, y = scrollY;
    for (let n = node.parentElement; n; n = n.parentElement) { x += n.scrollLeft; y += n.scrollTop; }
    return [x, y, innerWidth, innerHeight].join(',');
  };
  const tick = () => {
    const t = performance.now();
    log.frames += 1;
    const nodes = ids.map((id) => [id, document.getElementById(id)])
      .concat(Array.from(document.querySelectorAll('button.place')).map((b, i) => [`place:${i}`, b]))
      .concat(Array.from(document.querySelectorAll('button.answer')).map((b, i) => [`answer:${i}`, b]));
    const on = [];
    for (const [key, node] of nodes) {
      if (!node) continue;
      const r = node.getBoundingClientRect();
      const laid = r.width > 0 && r.height > 0;
      const at = laid ? [r.left, r.top, r.width, r.height].map(Math.round).join(',') + '=' + (node.getAttribute('data-asks') || '') : '-';
      const view = viewOf(node);
      const was = last.get(key);
      // The first sight of a button made after the sampler began is a move; so is another place in the same view.
      // on: whether the button could be pressed just before it moved.
      if (was ? was.at !== at && was.view === view : log.frames > 1) {
        log.movedAt = t;
        log.moves.push({ t: Math.round(t), key, from: was ? was.at : null, to: at, on: was ? was.on : false });
      }
      // Off is the button's look, aria-disabled (design 2026-12-17 §5): a press on it reaches the page and sends nothing.
      const off = node.getAttribute('aria-disabled') === 'true';
      if (laid && !off) on.push([key, at]);
      last.set(key, { at, view, on: laid && !off });
    }
    // The rule is one for all of them: whichever button the page moved, none can be pressed for the hold.
    for (const [key, at] of on) if (t - log.movedAt < holdMs) log.bad.push({ t: Math.round(t), key, at, since: Math.round(t - log.movedAt) });
    requestAnimationFrame(tick);
  };
  window.__hold = log;
  requestAnimationFrame(tick);
};
// What the sampler saw since it was last asked: the moves, the readings that broke the rule, and how many frames it read.
const holdLog = (page) => page.evaluate(() => {
  const l = window.__hold;
  const out = { moves: l.moves.slice(), bad: l.bad.slice(), frames: l.frames - (l.read || 0), places: Object.fromEntries(Array.from(l.last).map(([k, v]) => [k, v.at])) };
  l.moves.length = 0;
  l.bad.length = 0;
  l.read = l.frames;
  return out;
});
const HELD_NOTE = '入力欄に書きかけの文があるので、送らずに置きました。確かめてから「送信」を押してください。';
const IMAGE_LAG_MS = 60; // an image's load event may come after the frame that first draws its new size
for (const [width, height, columns] of [[1280, 720, 1], [390, 844, 1], [1440, 900, 3]]) {
  test(`a press counts on a request button that stood still, as a property of the real page at ${width}x${height}: through the end of a turn, a status answer that shows a button, a failed status read, a history answer and a lost connection, no request button can be pressed within ${HOLD_MS} ms of the page moving it; a press made the moment a button appears sends nothing; and the buttons come back`, { timeout: 240000 }, async () => {
    await withConsole({ context: { usual: true } }, async ({ host, con, context }) => {
      const { page, rec } = await openPage(context, null);
      await page.setViewportSize({ width, height });
      await page.goto(con.url);
      await waitBoxOpen(page);
      await waitFor('the status', async () => (await page.locator('#st-at').textContent()).startsWith('取得'));
      assert.equal(await sized(page, width, height), columns, `fixture: ${columns} column(s)`);
      // A browser may keep what is in view in its place when the page above it changes height, by scrolling the page
      // itself (scroll anchoring: the Chromium and WebKit builds this driver runs both do, measured 2026-11-30). A
      // browser without it shows each such change as a move of the buttons under the pointer. The page is followed
      // as such a browser would lay it out: anchoring is switched off for this document by the driver, and a block
      // put above what is in view shows that it is off.
      const anchors = await page.evaluate(() => {
        document.documentElement.style.overflowAnchor = 'none';
        document.body.style.overflowAnchor = 'none';
        const probe = document.createElement('div');
        probe.style.height = '300px';
        window.scrollTo(0, 200);
        const from = scrollY;
        document.body.insertBefore(probe, document.body.firstChild);
        probe.getBoundingClientRect();
        const to = scrollY;
        probe.remove();
        window.scrollTo(0, 0);
        return to !== from;
      });
      assert.equal(anchors, false, 'fixture: this document does not anchor its scroll');
      const posted = () => rec.requests.filter((r) => r.url.endsWith('/message')).map((r) => JSON.parse(r.body).text);
      await waitFor('the request buttons to be on after the page\'s first drawings', async () => !(await page.locator('#q-status').isDisabled()));
      await page.evaluate(SAMPLER, HOLD_MS);
      // moved: the step is one in which the page moved one of these buttons; on: and that button could be pressed
      // just before, so a page that held nothing there would be caught by this step alone.
      // lag: for that many milliseconds after the move a button may still be on (the step of an image alone, below).
      const quiet = async (what, { moved, on, lag = -1 } = {}) => {
        await sleep(700);
        const got = await holdLog(page);
        assert.ok(got.frames > 10, `fixture: the sampler ran (${got.frames} frames, ${what})`);
        assert.deepEqual(got.bad.filter((b) => b.since > lag), [], `${what}: no request button could be pressed within ${HOLD_MS} ms of the page moving one (moves: ${JSON.stringify(got.moves.slice(0, 6))})`);
        const hits = moved ? got.moves.filter((m) => moved.includes(m.key)) : [];
        if (moved) assert.ok(hits.length > 0, `fixture, ${what}: the page moved ${moved.join(' or ')} (moves: ${JSON.stringify(got.moves.slice(0, 8))}; ${got.frames} frames; places: ${JSON.stringify(got.places)})`);
        if (on) assert.ok(hits.some((m) => m.on), `fixture, ${what}: a button that could be pressed just before was moved (moves: ${JSON.stringify(hits.slice(0, 8))})`);
        return got;
      };
      const tweak = { due: false, fail: false, drawing: false, lean: false, item: null, art: null };
      const picture = (w, h) => 'data:image/svg+xml;base64,' + Buffer.from(`<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 ${w} ${h}"><title>Kairomone</title><rect width="${w}" height="${h}" fill="#dfe7d0"/></svg>`).toString('base64');
      // Two proposals that differ in their numbers only: listed one for the other, nothing in the window moves.
      const item = (n) => ({ kind: 'profile', name: '星の好きな子', proposal: n.repeat(64), sha256: n.repeat(64) });
      const NEW_DIGEST = 'f'.repeat(64);
      await page.route((url) => url.pathname === '/status', async (route) => {
        if (tweak.fail) { await route.fulfill({ status: 500, contentType: 'application/json', body: '{"error":"stand-in failure"}' }); return; }
        const response = await route.fetch();
        const data = await response.json();
        if (tweak.due && data.waiting && data.waiting.art) Object.assign(data.waiting.art, { due: true, waiting: [], waiting_more: false });
        if (tweak.item && data.waiting) data.waiting.proposals = [item(tweak.item)];
        if (tweak.lean) data.lean = { subjects: [{ en: 'Stars', ja: '星' }], owner_words: '星の話を多めに' };
        if (tweak.art && data.waiting && data.waiting.art) Object.assign(data.waiting.art, { shown: 'drawing', form: null, data_uri: tweak.art });
        if (tweak.drawing) data.art_history = { digest: NEW_DIGEST, count: 1 };
        await route.fulfill({ response, json: data });
      });
      await page.route((url) => url.pathname === '/art-history', async (route) => {
        if (!tweak.drawing) { await route.continue(); return; }
        // A drawing the album cannot find is listed as a box of its own size, with no picture to load: the album
        // grows in the step that draws the answer, so the move is the history answer's own and not an image's.
        await route.fulfill({ status: 200, contentType: 'application/json', body: JSON.stringify({ shown: 'console_dot', digest: NEW_DIGEST, drawings: [
          { sha256: '2'.repeat(64), stage: 'hatchling', stage_name: { en: 'Hatchling', ja: '幼体' }, form: null, present: false, valid: false, missing: true }] }) });
      });
      const refresh = () => page.evaluate(() => document.getElementById('status-refresh').click());
      const read = async () => {
        const seen = page.waitForResponse((r) => new URL(r.url()).pathname === '/status', { timeout: 20000 });
        await refresh();
        await seen;
      };

      // 1. The end of a turn: the batch that turns the request buttons on also moves them (the thinking strip above
      // the composer goes, and in one column the rows come up with it).
      // Enough conversation first that the log is as tall as it gets: a log with room to spare takes the strip's
      // place itself and the rows stay.
      for (let i = 0; i < 4; i += 1) {
        await send(page, host, `PLAIN ${i} ${'ことば'.repeat(40)}`);
        await waitFor('the turn to end', async () => (await turnEnds(page)) === i + 1);
        await waitBoxOpen(page);
      }
      await quiet('four turns');
      await send(page, host, 'HOLD');
      await waitFor('the box to close for the turn', async () => !(await boxOpen(page)));
      await quiet('the start of a turn');
      await page.evaluate(() => document.getElementById('interrupt').click());
      await waitBoxOpen(page);
      await quiet('the end of a turn', columns === 1 ? { moved: ['q-status'] } : {});

      // 2. A status answer that changes nothing moves no button: a press right after it acts.
      // (Typing takes the composer's last sentence away, which moves the cards under it: that hold is let pass.)
      await page.fill('#message', '書きかけ');
      await quiet('the owner typing');
      const pressOnceRead = (selectors) => page.evaluate((targets) => new Promise((resolve) => {
        const at = document.getElementById('st-at');
        let reading = at.textContent === '読み込んでいます…';
        const seen = new MutationObserver(() => {
          if (at.textContent === '読み込んでいます…') { reading = true; return; }
          if (!reading) return;
          seen.disconnect();
          resolve(targets.map((selector) => { const b = document.querySelector(selector); const off = b.getAttribute('aria-disabled') === 'true'; b.click(); return off; }));
        });
        seen.observe(at, { childList: true, characterData: true, subtree: true });
      }), selectors);
      let pressed = pressOnceRead(['#q-status']);
      await refresh();
      assert.deepEqual(await pressed, [false], 'no button moved: the request button is on in the step the answer was drawn');
      assert.deepEqual([await page.inputValue('#message'), await page.locator('#send-msg').textContent()], [`書きかけ\n${WHO}のいまの状態を教えて`, HELD_NOTE],
                       'and the press acts (with the owner\'s words in the box it places, and sends nothing)');
      await page.fill('#message', '');
      await quiet('a status answer that changed nothing');

      // 3. A status answer that shows the drawing request: neither it nor a button that was there before can be
      // pressed in the step it appears, and a moment later the press sends.
      tweak.due = true;
      const before = posted().length;
      pressed = pressOnceRead(['#q-draw', '#q-status', '#learn-start']);
      await refresh();
      assert.deepEqual(await pressed, [true, true, true], 'the request buttons are off in the step a button appeared');
      await sleep(250);
      assert.deepEqual([posted().length, await page.inputValue('#message')], [before, ''], 'the presses made in that step sent nothing and placed nothing');
      assert.equal(await page.locator('#q-draw').isDisabled(), true, 'and the buttons are still off a quarter of a second later');
      await quiet('a status answer that showed a button', { moved: ['q-draw'] });
      assert.equal(await page.locator('#q-draw').isDisabled(), false, 'the buttons come back on their own');
      tweak.due = false;
      await read();
      await quiet('the status answer that took the button away', { moved: ['q-draw'] });

      // The same place asking for another item. The wait card is drawn anew with every status answer: a proposal
      // waits and its button stands at one place; the next answer lists another proposal there. Nothing moves in
      // the window, and the button under the pointer now asks for the other item: it cannot be pressed in that step.
      tweak.item = 'a';
      await read();
      await waitFor('the wait card to show the proposal', async () => (await page.locator('#wait-list button.place').count()) === 1);
      await quiet('a status answer that brought a waiting proposal', { moved: ['place:0'] });
      await read();
      await quiet('the same proposal listed again');
      tweak.item = 'b';
      const unswapped = posted().length;
      pressed = pressOnceRead(['#wait-list button.place']);
      await refresh();
      assert.deepEqual(await pressed, [true], 'the button is off in the step its place came to ask for another item');
      await sleep(250);
      assert.deepEqual([posted().length, await page.inputValue('#message')], [unswapped, ''], 'the press made in that step sent nothing and placed nothing');
      const swap = await quiet('a status answer that put another item at the same place', { moved: ['place:0'], on: true });
      const swapped = swap.moves.filter((m) => m.key === 'place:0');
      assert.ok(swapped.every((m) => m.from.split('=')[0] === m.to.split('=')[0]), `fixture: the button stood where it was, and only what it asks for changed (${JSON.stringify(swapped)})`);
      assert.equal(await page.locator('#wait-list button.place').isDisabled(), false, 'the button comes back on its own');
      tweak.item = null;
      await read();
      await quiet('the status answer that took the proposal away');

      // 4. A status read that fails: what the record card shows is then older than now, and the card says so.
      tweak.fail = true;
      await read();
      await waitFor('the page to say the read failed', async () => /読み込めませんでした/.test(await page.locator('#st-at').textContent()));
      assert.equal(await page.locator('#sec-record').getAttribute('class'), 'card', 'the record card is laid out in the usual view after a failed read');
      // (On this host a failed read lays out the record card, which stands under every request button that is laid
      // out, so no request button moves here: the step shows only that nothing breaks.)
      await quiet('a status read that failed');
      tweak.fail = false;
      await read();
      await waitFor('the page to have read the status again', async () => (await page.locator('#st-at').textContent()).startsWith('取得'));
      await quiet('the status read after it');

      // 5. A history answer, in the detailed view: the album takes a drawing, and the cards under it move.
      await page.click('#view-toggle');
      assert.equal(await page.locator('#view').getAttribute('class'), 'view');
      await quiet('the owner\'s switch to the detailed view');
      // A lean is in force, so that the button that clears it can be pressed: in one column it stands under the
      // album, and a page that held nothing there would let it be pressed as the album's drawing moved it. (In
      // three columns the step names no button that must move: what stands under the album there is not pinned,
      // and the one rule is read for whatever does move.)
      tweak.lean = true;
      await read();
      await waitFor('the button that clears the lean to be on', async () => !(await page.locator('#lean-clear').isDisabled()));
      await quiet('a status answer that brought a lean');
      tweak.drawing = true;
      const history = page.waitForResponse((r) => new URL(r.url()).pathname === '/art-history', { timeout: 20000 });
      await refresh();
      await history;
      await waitFor('the album to list the drawing', async () => (await page.locator('#history-list li.drawn').count()) === 1);
      await quiet('a history answer', columns === 1 ? { moved: ['lean-clear'], on: true } : {});

      // An image alone. The status answer gives the hero a drawing, and the next one the same drawing in a taller
      // shape: that answer changes one attribute, the picture's source, and moves nothing in the step that sets it
      // (the picture takes its new size once it has loaded). The only sign of the move is the image's own event,
      // which an element sends to the document and never to the window. That event comes a moment after the frame
      // that first draws the new size (measured in Chromium): for that frame, and no longer, a moved button can
      // still be pressed.
      tweak.art = picture(120, 120);
      await read();
      await waitFor('the hero to show the drawing', async () => (await page.locator('#art').evaluate((n) => !n.hidden && n.naturalWidth > 0 && n.naturalHeight === n.naturalWidth)));
      await quiet('a status answer that gave the hero a drawing');
      tweak.art = picture(120, 300);
      await read();
      await waitFor('the hero to show the taller drawing', async () => (await page.locator('#art').evaluate((n) => n.naturalHeight > 2 * n.naturalWidth)));
      const pictured = await quiet('the hero\'s drawing grown taller by its image alone', columns === 1 ? { moved: ['q-status'], on: true, lag: IMAGE_LAG_MS } : { lag: IMAGE_LAG_MS });
      if (columns === 1) assert.ok(pictured.moves.length > 0 && !(await page.locator('#q-status').isDisabled()), 'and the buttons come back');
      await page.click('#view-toggle');
      await quiet('the owner\'s switch back');

      // A change of one attribute alone moves the rows as well: the observer watches attributes too. Here the driver
      // gives the log a margin through its style, which changes that one attribute and nothing else in the document.
      await page.evaluate(() => window.scrollTo(0, 0));
      await quiet('the driver\'s scroll to the top');
      await page.evaluate(() => { document.getElementById('log').style.marginBottom = '60px'; });
      await quiet('one attribute changed alone', columns === 1 ? { moved: ['q-status'] } : {});
      await page.evaluate(() => { document.getElementById('log').style.marginBottom = ''; });
      await quiet('the attribute set back', columns === 1 ? { moved: ['q-status'] } : {});

      // 6. A lost and found connection: the header's connection sentence changes on its own. The buttons are on, so
      // a press sends; its events end the poll in flight, and the next poll finds the console gone.
      const lost = (url) => url.pathname === '/events';
      await page.route(lost, (route) => route.abort('failed'));
      const lines = (await userLines(host)).length, said = await page.locator('#log > li.msg.owner').count();
      await page.click('#q-status');
      const sent = await waitFor('the child to receive the request', async () => (await userLines(host))[lines]);
      assert.equal(textOfLine(sent), `${ID_LINE}\n${WHO}のいまの状態を教えて`, 'the buttons were on again: the press sent');
      await waitFor('the page to say it is reconnecting', async () => /再接続/.test(await page.locator('#conn').textContent()), { timeout: 40000 });
      await quiet('a lost connection');
      await page.unroute(lost);
      await waitFor('the page to say it is connected', async () => !/再接続/.test(await page.locator('#conn').textContent()), { timeout: 40000 });
      await waitFor('the press to stand in the conversation', async () => (await page.locator('#log > li.msg.owner').count()) === said + 1);
      await waitBoxOpen(page);
      await quiet('a connection found again');
      await page.unrouteAll({ behavior: 'ignoreErrors' });
      await assertCleanPage(page, rec, con.origin);
    });
  });
}

// U2 in a browser: what the owner must not miss stands in the usual view's log. A notice, a line that warns, a turn
// Claude Code marked as an error and one that only did not end as a success are laid out; a plain turn end is not.
test('the usual view lays out a notice, a line that warns, a turn marked as an error and a turn that did not end as a success, and leaves out a plain turn end', { timeout: 150000 }, async () => {
  await withConsole({ context: { usual: true } }, async ({ host, con, context }) => {
    const { page, rec } = await openPage(context, con.url);
    await waitBoxOpen(page);
    assert.equal(await page.locator('#view').getAttribute('class'), 'view usual');
    const shown = (selector) => page.evaluate((sel) => Array.from(document.querySelectorAll(sel)).map((li) => {
      const r = li.getBoundingClientRect();
      return [li.textContent.slice(0, 60), getComputedStyle(li).display !== 'none' && r.width > 40 && r.height > 12];
    }), selector);
    // An event without a number, as a broken stream would bring it: the page says so in a line that warns. The
    // console's own answers are passed on from here, so that the poll in flight when the event is added is one
    // this case answers. A poll the page itself ended (typing began: noteTyping) is answered to nobody, so the event is
    // kept for the one after it.
    let inject = false;
    const isEvents = (url) => url.pathname === '/events';
    await page.route(isEvents, async (route) => {
      try {
        const response = await route.fetch();
        const data = await response.json();
        if (inject && !route.request().failure() && Array.isArray(data.events) && data.events.length) { inject = false; data.events.push({ kind: 'notice', text: 'an event with no number' }); }
        await route.fulfill({ response, json: data });
      } catch { /* the page is gone: nothing to answer */ }
    });
    await send(page, host, 'PLAIN fine');
    await waitFor('the turn to end', async () => (await turnEnds(page)) === 1);
    await waitBoxOpen(page);
    assert.deepEqual((await shown('#log > li.turn-end')).map(([, laid]) => laid), [false], 'a plain turn end is not laid out');
    inject = true;
    await send(page, host, 'FAIL');
    await waitFor('the turn to end', async () => (await turnEnds(page)) === 2);
    await waitBoxOpen(page);
    await page.unroute(isEvents);
    const notices = await shown('#log > li.notice');
    assert.ok(notices.length >= 1 && notices.every(([, laid]) => laid), `a notice is laid out (${JSON.stringify(notices)})`);
    const warns = await shown('#log > li.line.warn');
    assert.ok(warns.length >= 1 && warns.every(([, laid]) => laid), `a line that warns is laid out (${JSON.stringify(warns)})`);
    assert.deepEqual((await shown('#log > li.turn-end.bad')).map(([, laid]) => laid), [true], 'a turn Claude Code marked as an error is laid out');
    await send(page, host, 'CUT');
    await waitFor('the turn to end', async () => (await turnEnds(page)) === 3);
    await waitBoxOpen(page);
    const cut = await shown('#log > li.turn-end.keep');
    assert.deepEqual(cut.map(([, laid]) => laid), [true], `a turn that did not end as a success is laid out, whatever is_error says (${JSON.stringify(cut)})`);
    assert.match(cut[0][0], /error_max_turns|続き/, 'and says how it ended');
    assert.equal(await page.locator('#log > li.msg.assistant').last().isVisible(), true);
    await page.unrouteAll({ behavior: 'ignoreErrors' });
    assert.deepEqual(rec.errors, [], 'no page error');
  });
});

test('the box stays closed while Claude is answering, and interrupt ends the turn', { timeout: 120000 }, async () => {
  await withConsole({}, async ({ host, con, context }) => {
    const { page, rec } = await openPage(context, con.url);
    await waitBoxOpen(page);
    await send(page, host, 'HOLD');
    await waitFor('the box to close for the turn', async () => !(await boxOpen(page)));
    assert.match(await page.locator('#reason').textContent(), /応答しています/, 'the reason says Claude is answering');
    assert.equal(await page.locator('button.q').first().isDisabled(), true, 'quick requests are off during a turn');
    await page.click('#interrupt');
    await waitFor('the interrupt to reach the child', async () => (await stdinOf(host)).some((m) => m.type === 'control_request' && m.request?.subtype === 'interrupt'));
    await waitBoxOpen(page);
    await assertCleanPage(page, rec, con.origin);
  });
});

test('markup, entities and bidirectional text from the stream and the CLI are shown as text', { timeout: 120000 }, async () => {
  await withConsole({ prepare: (host) => setFlag(host, 'echo_word_2', PAYLOAD) }, async ({ host, con, context }) => {
    const { page, rec } = await openPage(context, con.url);
    await waitBoxOpen(page);
    await send(page, host, `XSS ${PAYLOAD}`);
    const asked = await nextRequest(host, 0);
    const card = cardFor(page, asked.request_id);
    await card.waitFor();
    await waitFor('both notices', async () => (await page.locator('#log li.notice').count()) >= 2);

    const has = (texts, needle) => texts.some((t) => t.includes(needle));
    const texts = await page.evaluate(() => Array.from(document.querySelectorAll('#log > li')).map((li) => li.textContent));
    assert.ok(has(texts, `XSS ${PAYLOAD}`), 'owner message as text');
    assert.ok((await page.locator('#log li.msg.assistant .body').allTextContents()).includes(PAYLOAD), 'assistant text verbatim');
    assert.ok(has(await page.locator('#log li.notice').allTextContents(), `Claude Code: ${PAYLOAD}`), 'informational notice as text');
    assert.ok(has(await page.locator('#log li.notice').allTextContents(), `Claude Code (stderr): ${PAYLOAD}`), 'stderr notice as text');
    const read = page.locator('#log li.tool').first();
    assert.equal(await read.locator('.input-view details pre').textContent(), JSON.stringify({ file_path: PAYLOAD, nested: [PAYLOAD, { k: PAYLOAD }] }, null, 2), 'tool input verbatim');
    assert.equal(await read.locator('.tool-result pre').textContent(), PAYLOAD, 'tool result verbatim');
    assert.match(await read.textContent(), /この画面の判断ではありません。/, 'a decision the page did not make is marked');
    assert.match(await read.textContent(), /出所: config/);
    assert.equal(await card.locator('.request-desc').textContent(), PAYLOAD, 'request description verbatim');
    assert.equal(await card.locator('.caption').first().textContent(), `表示名: ${PAYLOAD}`, 'display name verbatim');
    assert.equal(await card.locator('pre.cmd').textContent(), `echo ${PAYLOAD}`, 'command verbatim');
    assert.equal(await card.locator('details pre').textContent(), JSON.stringify({ command: `echo ${PAYLOAD}`, description: PAYLOAD }, null, 2));

    await card.locator('button.deny').click();
    await waitFor('the turn to end', async () => (await turnEnds(page)) === 1);
    await waitBoxOpen(page);
    await send(page, host, 'FOREIGN');
    await waitFor('the foreign alert', async () => (await page.locator('#log li.alert').count()) === 1);
    const alert = page.locator('#log li.alert').first();
    assert.equal(await alert.locator('.body').textContent(), PAYLOAD, 'foreign turn verbatim');
    assert.equal(await alert.locator('.caption').textContent(), `出所: ${JSON.stringify({ kind: 'peer', name: PAYLOAD }, null, 2)}`);
    const look = await alert.evaluate((li) => [getComputedStyle(li).color, getComputedStyle(li.querySelector('.caption')).color,
      getComputedStyle(li).borderTopStyle, getComputedStyle(document.documentElement).color]);
    assert.ok(look[0] === look[1] && look[0] !== look[3] && look[2] === 'solid', `a log alert keeps a warning's look (${JSON.stringify(look)})`);

    // The CLI's own mode word is shown as its word, as not asking.
    await waitFor('the switch to be usable', () => page.evaluate(() => !document.getElementById('auto-switch').disabled));
    rec.answers.push('accept');
    await page.click('#auto-switch');
    await waitBadge(page, `確認なし（${PAYLOAD}）`);
    assert.equal((await badge(page)).cls, 'mode-badge not-asking');
    assert.equal(await page.evaluate(() => document.getElementById('mode-detail').textContent.includes('</script>')), true);

    // The one image the page itself puts in the log is the drawing beside a reply: the first
    // child of the reply's item, its source the checked data: drawing the left column shows.
    // Any other element of these kinds, an image anywhere else included, came from stream text.
    const injected = await page.evaluate(() => {
      const drawing = document.getElementById('art').getAttribute('src');
      const shape = /^data:image\/svg\+xml;base64,[A-Za-z0-9+/]+={0,2}$/;
      const own = (n) => n.tagName === 'IMG' && n.className === 'avatar' && n.parentNode.matches('#log > li.msg.assistant') &&
        n.parentNode.firstElementChild === n && Array.from(n.attributes).every((a) => ['class', 'alt', 'src', 'hidden'].includes(a.name)) &&
        n.getAttribute('alt') === '' &&
        (n.hasAttribute('src') ? shape.test(n.getAttribute('src')) && n.getAttribute('src') === drawing : n.hidden);
      return Array.from(document.querySelectorAll('#log *, #pending-list *, .badges *, .mode-row *'))
        .filter((n) => ['IMG', 'SCRIPT', 'IFRAME', 'SVG', 'svg', 'OBJECT', 'EMBED', 'A', 'B', 'I', 'FORM'].includes(n.tagName) && !own(n)).map((n) => n.outerHTML);
    });
    assert.deepEqual(injected, [], 'no element was created from stream text');
    assert.equal(await page.locator('#log img').count(), await page.locator('#log > li.msg.assistant').count(), 'one drawing per reply, and no other image');
    await sleep(500);
    await assertCleanPage(page, rec, con.origin);
  });
});

test('a growth claim request says the attempt is spent and names its 15-minute lease', { timeout: 120000 }, async () => {
  await withConsole({}, async ({ host, con, context }) => {
    const { page, rec } = await openPage(context, con.url);
    await waitBoxOpen(page);
    const input = { command: 'claim', worker_id: 'console-1', lease_seconds: 900 };
    await send(page, host, `ASKJSON ${JSON.stringify({ tool: 'mcp__kairos-chain__kairomone_growth', display_name: 'Kairomone Growth', input })}`);
    const asked = await nextRequest(host, 0);
    const card = cardFor(page, asked.request_id);
    await card.waitFor();
    const note = await card.locator('.claim-note').textContent();
    assert.match(note, /1 回/, 'one attempt is spent once allowed');
    assert.match(note, /15 分/, 'the lease runs 15 minutes');
    assert.equal(await card.locator('details pre').textContent(), JSON.stringify(input, null, 2));
    await card.locator('button.deny').click();
    await waitFor('the deny', async () => (await answersFor(host, asked.request_id)).length === 1);
    await assertCleanPage(page, rec, con.origin);
  });
});

test('a growth claim without lease_seconds names the lease the tool will actually grant (300 s, not 15 minutes)', { timeout: 120000 }, async () => {
  await withConsole({}, async ({ host, con, context }) => {
    const { page, rec } = await openPage(context, con.url);
    await waitBoxOpen(page);
    // kairomone_growth claim defaults to lease_seconds 300 (tools/kairomone_tools.rb, docs/bounded-growth.md).
    const input = { command: 'claim', worker_id: 'console-1' };
    await send(page, host, `ASKJSON ${JSON.stringify({ tool: 'mcp__kairos-chain__kairomone_growth', display_name: 'Kairomone Growth', input })}`);
    const asked = await nextRequest(host, 0);
    const card = cardFor(page, asked.request_id);
    await card.waitFor();
    const note = await card.locator('.claim-note').textContent();
    assert.match(note, /1 回/, 'one attempt is spent once allowed');
    assert.match(note, /(?<![0-9])(300|5\s*分)/, `the note must name the 300-second (5-minute) lease this claim gets; it says: ${note}`);
    await card.locator('button.deny').click();
    await waitFor('the deny', async () => (await answersFor(host, asked.request_id)).length === 1);
    await assertCleanPage(page, rec, con.origin);
  });
});

// Where the hero's name block starts, from the hero's own left edge: an empty picture column adds about 100 px.
const headOffset = (page) => page.evaluate(() => document.querySelector('#hero > .hero-head').getBoundingClientRect().left - document.getElementById('hero').getBoundingClientRect().left);
test('the status panel names the Kairomone ID and data directory and shows unknown counts as unknown', { timeout: 120000 }, async () => {
  const facts = (page) => page.evaluate(() => Object.fromEntries(Array.from(document.querySelectorAll('.facts dd, .small-facts dd, .paths dd'))
    .map((dd) => [dd.id, dd.textContent])));
  await withConsole({}, async ({ host, con, context }) => {
    // Before the first status answer no picture is shown. A host with an individual keeps the picture column, so
    // the name block does not jump when the picture comes: the status read is held while that is measured.
    const { page, rec } = await openPage(context, null);
    let release = null;
    const held = new Promise((resolve) => { release = resolve; });
    await page.route(`${con.origin}/status**`, async (route) => { await held; await route.continue(); });
    await page.goto(con.url);
    await waitFor('the first status read to be asked', () => rec.requests.some((r) => r.url.startsWith(`${con.origin}/status`)));
    assert.equal(await sized(page, 390, 844), 1, 'one column at 390x844');
    assert.equal(await page.locator('#art').getAttribute('hidden'), '', 'fixture: no picture before the first status answer');
    assert.ok(await headOffset(page) > 80, 'a host with an individual, before the first status answer: the name stays where it sits beside the picture');
    release();
    await waitFor('the status', async () => (await page.locator('#kairomone-id').textContent()) === 'console_dot');
    assert.equal(await page.locator('#data-dir').textContent(), host.data);
    const shown = await facts(page);
    assert.equal(shown['st-kairomone-id'], 'console_dot');
    assert.equal(shown['st-data-dir'], host.data);
    assert.equal(shown['st-root'], path.join(host.data, 'kairomones', 'console_dot'), 'the instance root');
    assert.equal(await page.locator('#st-integrity').textContent(), '記録帳に食い違いはありません');
    assert.equal(shown['st-l1'], '0', 'a readable empty store is a known zero');
    assert.equal(shown['st-used'], '—', 'without a live run there are no run counts');
    assert.equal(await page.locator('#art').getAttribute('hidden'), null, 'the drawing (the egg) is shown as an image');
    assert.ok(await headOffset(page) > 80, 'with a picture shown, the name stays beside it');
    await assertCleanPage(page, rec, con.origin);
  });
  await withConsole({ init: false }, async ({ host, con, context }) => {
    const { page, rec } = await openPage(context, con.url);
    await waitFor('the status', async () => (await page.locator('#st-at').textContent()).startsWith('取得'));
    const shown = await facts(page);
    // An empty host was read, and there is nobody: 「まだいません」, no ID to be unsure of, and nothing to warn of
    // (2026-12-24; until then the switcher and the ID said 「未確認」 and a pink alert said there was no profile yet).
    assert.equal(await page.locator('#kairomone-select').textContent(), 'まだいません');
    assert.equal(await page.locator('#kairomone-id').textContent(), '—', 'no ID before a Kairomone exists');
    assert.equal(shown['st-data-dir'], host.data);
    for (const id of ['st-level', 'st-xp', 'st-l1', 'st-l2', 'st-blocks', 'st-pending', 'st-used', 'st-max', 'st-remaining']) {
      assert.equal(shown[id], '—', `${id} is unknown, not zero`);
    }
    assert.deepEqual(await page.locator('#st-warn').evaluate((n) => [n.hidden, n.textContent]), [true, '']);
    assert.equal(await page.locator('#q-create').isVisible(), true, 'the way to the first one is offered');
    // Nobody listed: the hero names the card where the first one is made, the card is laid out, no empty picture column.
    assert.equal(await page.locator('#st-first').isVisible(), true, 'the hero says where the first one is made');
    assert.match(await page.locator('#log-empty').textContent(), /「新しい Kairomone」の欄/, 'and so does the conversation');
    // The detailed view lays the start's lines out under it, in a log that is low in a low window: they do not scroll it away.
    await sized(page, 1280, 721);
    await waitFor('the start\'s line', async () => (await page.locator('#log > li.line').count()) > 0);
    await painted(page);
    assert.ok(await page.evaluate(() => document.getElementById('log-empty').getBoundingClientRect().top >= document.getElementById('log').getBoundingClientRect().top), 'the conversation\'s first sentence is in sight from its first line');
    assert.equal(await sized(page, 390, 844), 1, 'one column at 390x844');
    assert.ok(await headOffset(page) < 40, 'detailed view, nobody listed, no picture: no empty picture column');
    const wide = await page.evaluate(() => [document.querySelector('#hero > .hero-head'), document.getElementById('hero')].map((n) => n.getBoundingClientRect().width));
    assert.ok(wide[0] > wide[1] - 50, `and the name block takes the hero's width (${wide})`);
    await sized(page, 1280, 900);
    assert.ok(await page.evaluate(() => document.getElementById('sec-create').getBoundingClientRect().bottom < document.getElementById('sec-learn').getBoundingClientRect().top), 'the detailed view has every card, the one that makes the first one at the head');
    await sized(page, 390, 844);
    await page.click('#view-toggle');
    await painted(page);
    assert.ok(await headOffset(page) < 40, 'usual view, nobody listed, no picture: no empty picture column');
    // The first thing to do stands first, open, and what has nothing to say yet is not there (2026-12-24).
    for (const [width, height, columns] of [[390, 844, 1], [1366, 650, 1], [1280, 800, 3], [1440, 900, 3]]) {
      assert.equal(await sized(page, width, height), columns);
      assert.equal(await page.locator('#sec-create').isVisible(), true, `the card both sentences name is laid out in the usual view at ${width}x${height}`);
      assert.deepEqual([await page.locator('#sec-learn').isVisible(), await page.locator('#st-stages').isVisible(), await page.locator('#create-place').isVisible()], [false, false, true], `at ${width}x${height}`);
      const first = await page.evaluate(() => ['.side', '.convo', '#sec-create', '#create-kinds'].map((s) => { const r = document.querySelector(s).getBoundingClientRect(); return [r.top, r.bottom].map(Math.round); }));
      if (columns === 3) assert.ok(first[2][0] === first[0][0] && first[3][1] <= height, `the card heads its column, open, with its first question in sight at ${width}x${height} (${JSON.stringify(first)})`);
      else assert.ok(first[2][0] - first[1][1] <= 20 && first[2][0] >= first[1][1], `the card follows the conversation at ${width}x${height} (${JSON.stringify(first)})`);
      assert.equal(await noSideways(page), true, `no sideways scroll at ${width}x${height}`);
    }
    await assertCleanPage(page, rec, con.origin);
  });
});

test('stop asks for confirmation, then pending requests are denied and the page reports the end', { timeout: 120000 }, async () => {
  await withConsole({}, async ({ host, con, context }) => {
    const { page, rec } = await openPage(context, con.url);
    await waitBoxOpen(page);
    await send(page, host, `ASKJSON ${JSON.stringify({ tool: 'Bash', description: 'Waits', input: { command: 'sleep 1', description: 'Waits' } })}`);
    const asked = await nextRequest(host, 0);
    await cardFor(page, asked.request_id).waitFor();

    rec.answers.push('dismiss');
    await page.click('#stop');
    await waitFor('the stop confirmation', () => rec.dialogs.length === 1);
    assert.match(rec.dialogs[0].message, /拒否/, 'the confirmation says pending requests are denied');
    await sleep(800);
    assert.equal(rec.requests.filter((r) => r.url.endsWith('/stop')).length, 0, 'a dismissed stop posts nothing');
    assert.equal(con.alive(), true);

    rec.answers.push('accept');
    await page.click('#stop');
    await waitFor('the console to end', () => !con.alive(), { timeout: 30000 });
    await waitFor('the page to report the end', async () => (await page.locator('#conn').textContent()) === 'コンソールは停止しました', { timeout: 20000 });
    assert.match(await page.locator('#gate').textContent(), /停止しました/);
    assert.equal(await page.locator('#gate').isVisible(), true);
    const denial = await waitFor('the pending request to be denied', async () => (await answersFor(host, asked.request_id))[0], { timeout: 10000 });
    assert.equal(denial.response.response.behavior, 'deny');
    assert.match(await page.locator('#log li.tool').first().textContent(), /コンソールの停止による/, 'the page shows the stop denied it');
    const controls = await page.evaluate(() => ['message', 'send', 'interrupt', 'stop', 'auto-switch'].map((id) => document.getElementById(id).disabled));
    assert.deepEqual(controls, [true, true, true, true, true], 'every control is off after the end');
    await assertCleanPage(page, rec, con.origin);
  });
});

test('a fresh URL opened in the tab that already shows the console is exchanged and leaves the address bar', { timeout: 120000 }, async () => {
  await withConsole({}, async ({ host, con, context }) => {
    const { page, rec } = await openPage(context, con.url);
    await waitBoxOpen(page);
    con.pressEnter();
    const fresh = await waitFor('a fresh URL handed to the opener', () => con.urls()[1]);
    // The owner opens the fresh URL where the console already is (only the fragment differs).
    await page.goto(fresh.url);
    await sleep(2000);
    assert.equal(new URL(page.url()).hash, '', 'the fresh bootstrap must leave the address bar');
    assert.equal(rec.requests.filter((r) => r.bootstrap === fresh.bootstrap).length, 1, 'the fresh bootstrap is exchanged');
    assert.equal(await page.evaluate(() => document.getElementById('gate').hidden), true, 'the tab is signed in again');
    await waitBoxOpen(page);
    await send(page, host, 'PLAIN with the fresh session');
    await assertCleanPage(page, rec, con.origin);
  });
});

test('a revoked tab learns it is signed out, and a new tab replays the pending request and the last mode', { timeout: 120000 }, async () => {
  await withConsole({}, async ({ host, con, context }) => {
    const old = await openPage(context, con.url);
    await waitBoxOpen(old.page);
    await send(old.page, host, `ASKJSON ${JSON.stringify({ tool: 'Bash', description: 'List', input: { command: 'ls', description: 'List' } })}`);
    const asked = await nextRequest(host, 0);
    await cardFor(old.page, asked.request_id).waitFor();
    old.rec.answers.push('accept');
    await old.page.click('#auto-switch');
    await waitBadge(old.page, '確認なし（auto）');
    con.pressEnter();
    const fresh = await waitFor('a fresh URL handed to the opener', () => con.urls()[1]);
    await old.page.click('#status-refresh');
    await waitFor('the revoked tab to show the gate', () => old.page.evaluate(() => !document.getElementById('gate').hidden));
    assert.match(await old.page.locator('#gate').textContent(), /無効/);
    assert.equal(await old.page.evaluate(() => sessionStorage.getItem('kairomone-console-session')), null, 'the revoked session is forgotten');
    assert.equal(await cardFor(old.page, asked.request_id).locator('button.allow').isDisabled(), true, 'the revoked tab cannot answer');

    const next = await openPage(context, fresh.url);
    await waitBadge(next.page, '確認なし（auto）');
    assert.equal(await next.page.isChecked('#auto-switch'), true, 'the new tab shows the last reported mode');
    const card = cardFor(next.page, asked.request_id);
    await card.waitFor();
    await card.locator('button.allow').click();
    const answer = await waitFor('the allow from the new tab', async () => (await answersFor(host, asked.request_id))[0]);
    assert.deepEqual(answer.response.response.updatedInput, { command: 'ls', description: 'List' });
    await assertCleanPage(old.page, old.rec, con.origin);
    await assertCleanPage(next.page, next.rec, con.origin);
  });
});

test('every message the page sends begins with the line naming the Kairomone shown, and replies carry its drawing', { timeout: 120000 }, async () => {
  await withConsole({}, async ({ host, con, context }) => {
    const { page, rec } = await openPage(context, con.url);
    await waitBoxOpen(page);
    assert.equal(await page.locator('#send-to').textContent(), '先頭に「[Kairomone: console_dot]」の 1 行が付き、Console fixture（console_dot）へのメッセージとして送られます。');
    await send(page, host, 'PLAIN こんにちは');
    const [sent] = await userLines(host);
    const content = sent.message.content;
    const textOf = typeof content === 'string' ? content : content.map((b) => b.text).join('');
    assert.equal(textOf, '[Kairomone: console_dot]\nPLAIN こんにちは', 'the ID line, then the box as typed');
    assert.deepEqual(await jsonl(host, 'to.jsonl'), [{ to: 'console_dot' }]);
    await waitFor('the reply', async () => (await page.locator('#log li.msg.assistant').count()) === 1);
    assert.match(await page.locator('#log li.msg.owner .to').textContent(), /^宛先: Console fixture（console_dot）$/);
    assert.equal(await page.locator('#log li.msg.owner .body').textContent(), 'PLAIN こんにちは', 'the line is shown apart from the words');
    const avatar = page.locator('#log li.msg.assistant img.avatar');
    assert.match(await avatar.getAttribute('src'), /^data:image\/svg\+xml;base64,/, 'the reply has the drawing (the egg) beside it');
    assert.equal(await avatar.isVisible(), true);
    const posted = rec.requests.filter((r) => r.url.endsWith('/message')).map((r) => JSON.parse(r.body).text);
    assert.deepEqual(posted, ['[Kairomone: console_dot]\nPLAIN こんにちは']);
    await assertCleanPage(page, rec, con.origin);
  });
});

test('the learn card sends its request at a press, with the topic the owner wrote, an invalid count sends nothing, and the history is read once per change', { timeout: 120000 }, async () => {
  await withConsole({}, async ({ host, con, context }) => {
    const { page, rec } = await openPage(context, con.url);
    await waitBoxOpen(page);
    await waitFor('the status', async () => (await page.locator('#kairomone-id').textContent()) === 'console_dot');
    assert.equal(await page.locator('#st-profession').textContent(), 'まだ職業はない');
    assert.equal(await page.locator('#lean-subjects').textContent(), '傾きはありません');
    assert.equal(await page.locator('#lean-clear').isDisabled(), true, 'no lean to clear');
    assert.equal(await page.locator('#skill-list').textContent(), 'まだスキルはありません');
    assert.equal(await page.locator('#skill-room').textContent(), '受け入れたスキルは 0／2 です。次の成長段階になると、この上限が上がります。', 'the limit as the real console reads it');
    assert.equal(await page.locator('#skill-place').isDisabled(), true, 'no own growth entry yet');
    assert.equal(await page.locator('#st-lifetime').textContent(), '0 回');
    assert.equal(await page.locator('#st-policy').isHidden(), true, 'no operator limit is declared here');
    await waitFor('the history', async () => (await page.locator('#history-list').textContent()).startsWith('まだ受け入れた絵はありません'));
    // No run is live on this host, so there is nothing to stop: the stop control is off.
    assert.equal(await page.locator('#st-growth').textContent(), 'いま動いている学習はありません');
    assert.equal(await page.locator('#learn-stop').isDisabled(), true, 'no live run to stop');
    await page.fill('#learn-cycles', '0');
    await page.click('#learn-start');
    assert.match(await page.locator('#learn-msg').textContent(), /1 から 999/);
    await sleep(500);
    assert.deepEqual(await userLines(host), [], 'an invalid count sends nothing');
    assert.equal(await page.inputValue('#message'), '', 'and places nothing');
    // The field keeps a topic to 120 characters (what the script does with a longer one is driven in test_console_logic.mjs).
    await page.fill('#learn-cycles', '4');
    await page.fill('#learn-topic', 'あ'.repeat(121));
    assert.equal((await page.inputValue('#learn-topic')).length, 120, 'the topic field takes 120 characters');
    // A topic and a count: one press sends the request, the topic set in marks it cannot close.
    await page.fill('#learn-topic', '庭の「苔」');
    await page.click('#learn-start');
    const first = await waitFor('the child to receive the request', async () => (await userLines(host))[0]);
    assert.equal(textOfLine(first), `${ID_LINE}\n${WHO}に「庭の 苔」について 4回学習させて`);
    await waitFor('the turn to end', async () => (await turnEnds(page)) === 1);
    await waitBoxOpen(page);
    // No topic: the count alone.
    await page.fill('#learn-topic', '');
    await page.click('#learn-start');
    const second = await waitFor('the child to receive the second request', async () => (await userLines(host))[1]);
    assert.equal(textOfLine(second), `${ID_LINE}\n${WHO}、4回学習して`);
    await waitFor('the turn to end', async () => (await turnEnds(page)) === 2);
    await waitBoxOpen(page);
    const histories = () => rec.requests.filter((r) => new URL(r.url).pathname === '/art-history').length;
    assert.equal(histories(), 1, 'the history is read once on load');
    await page.click('#status-refresh');
    await waitFor('the refresh', async () => (await page.locator('#st-at').textContent()).startsWith('取得'));
    await sleep(500);
    assert.equal(histories(), 1, 'and not again while its digest holds');
    assert.equal(rec.requests.filter((r) => r.url.endsWith('/message')).length, 2, 'two presses, two messages');
    await assertCleanPage(page, rec, con.origin);
  });
});

test('the default start: the console asks for auto first, the page opens in the usual view, and what the usual view leaves out is one press away', { timeout: 150000 }, async () => {
  await withConsole({ args: [], context: { usual: true } }, async ({ host, con, context }) => {
    const { page, rec } = await openPage(context, con.url);
    await waitBadge(page, '確認なし（auto）');
    await waitBoxOpen(page);
    assert.deepEqual(await modeRequests(host), ['auto'], 'one request, for auto, and none for the asking mode');
    assert.deepEqual(rec.dialogs, [], 'the start asks the owner nothing');
    await waitFor('the status', async () => (await page.locator('#st-at').textContent()).startsWith('取得'));
    // The usual view: the individual, the conversation and the learn card; the mode row at the conversation's foot.
    assert.equal(await page.locator('#view').getAttribute('class'), 'view usual');
    const visible = (ids) => Promise.all(ids.map((id) => page.locator(`#${id}`).isVisible()));
    assert.deepEqual(await visible(['hero', 'log', 'message', 'send', 'interrupt', 'stop', 'auto-switch', 'mode-badge', 'sec-learn', 'learn-start', 'q-status', 'view-toggle']),
                     Array(12).fill(true), 'what the usual view lays out');
    assert.equal(await page.locator('.mode-help').isVisible(), true, 'the mode\'s explanation is laid out');
    assert.deepEqual(await visible(['sec-lean', 'sec-skills', 'sec-album', 'sec-export', 'sec-notes', 'sec-create', 'sec-wait', 'kairomone-id']),
                     Array(8).fill(false), 'what it leaves out: nothing waits, and somebody is listed');
    // The record card is laid out unless all of it is known to be fine: here it follows what the card itself says.
    const record = await page.evaluate(() => ({ cls: document.getElementById('sec-record').className, integrity: document.getElementById('st-integrity').textContent,
                                                 pending: document.getElementById('st-pending').textContent, l0: document.getElementById('st-l0').textContent }));
    const fine = record.integrity === '記録帳に食い違いはありません' && record.pending === '0' && record.l0 === '変化なし';
    assert.equal(record.cls, fine ? 'card fine' : 'card', `the record card's mark follows its facts (${JSON.stringify(record)})`);
    assert.equal(await page.locator('#sec-record').isVisible(), !fine, 'and so does its place in the usual view');
    const order = await page.evaluate(() => {
      const top = (sel) => document.querySelector(sel).getBoundingClientRect().top;
      return top('.mode-row') > top('.composer');
    });
    assert.equal(order, true, 'the mode row is at the foot of the conversation');
    // The machinery of the log is not laid out, and is in the page.
    const lines = await page.evaluate(() => Array.from(document.querySelectorAll('#log > li.line')).map((li) => [li.textContent.length > 0, getComputedStyle(li).display]));
    assert.ok(lines.length >= 2 && lines.every(([has, display]) => has && display === 'none'), `the start and mode lines are in the page and not laid out (${JSON.stringify(lines)})`);
    // The log's first sentence stays, first and laid out, exactly while nothing else in the log is laid out. The rule is
    // checked, not a fixed value: where organization-managed Claude Code settings exist, the console gives a notice at
    // start (scripts/kairomone_console.rb), and that notice takes the sentence.
    const opening = () => page.evaluate(() => {
      const n = document.getElementById('log-empty');
      const others = Array.from(document.querySelectorAll('#log > li')).some((li) => li !== n && li.getBoundingClientRect().height > 0);
      return { sentence: n ? [n === document.getElementById('log').firstElementChild, n.getBoundingClientRect().height > 0] : null, others };
    });
    const opened = await opening();
    assert.deepEqual(opened.sentence, opened.others ? null : [true, true], `the log keeps its first sentence until something the usual view lays out arrives (${JSON.stringify(opened)})`);
    // One press shows everything, and sends nothing; one more goes back.
    const before = rec.requests.length;
    await page.click('#view-toggle');
    assert.equal(await page.locator('#view').getAttribute('class'), 'view');
    assert.deepEqual((await opening()).sentence, opened.sentence, 'the switch to the detailed view neither takes it nor brings it back');
    assert.deepEqual(await visible(['sec-lean', 'sec-skills', 'sec-album', 'sec-export', 'sec-notes', 'sec-create', 'sec-record', 'sec-wait', 'kairomone-id']), Array(9).fill(true),
                     'the detailed view lays out every card');
    assert.equal(await page.evaluate((key) => sessionStorage.getItem(key), VIEW_KEY), 'full');
    await page.click('#view-toggle');
    assert.equal(await page.locator('#view').getAttribute('class'), 'view usual');
    assert.equal(await page.evaluate((key) => sessionStorage.getItem(key), VIEW_KEY), null);
    assert.equal(rec.requests.slice(before).filter((r) => r.method !== 'GET').length, 0, 'switching the view sends nothing');
    // Nothing the companion says is inside a work group, and the group's closed line is laid out.
    await send(page, host, `RESULT ${JSON.stringify({ tool: 'Bash', input: { command: 'date' }, text: 'ok' })}`);
    await waitFor('the turn to end', async () => (await turnEnds(page)) === 1);
    assert.equal((await opening()).sentence, null, 'the owner\'s message takes it');
    assert.equal(await page.locator('#log li.work li.msg').count(), 0, 'no reply is inside a work group');
    assert.equal(await page.locator('#log > li.msg.assistant').first().isVisible(), true);
    assert.equal(await page.locator('#log > li.work').first().isVisible(), true, 'the work group\'s closed line is laid out');
    assert.equal(await page.locator('#log > li.turn-end').first().isVisible(), false, 'a plain turn end is not');
    await assertCleanPage(page, rec, con.origin);
  });
});

test('three columns on a wide window, one on a narrow one', { timeout: 120000 }, async () => {
  await withConsole({}, async ({ con, context }) => {
    const { page, rec } = await openPage(context, null);
    await page.setViewportSize({ width: 1440, height: 900 });
    await page.goto(con.url);
    await waitBoxOpen(page);
    const boxes = () => page.evaluate(() => ['.left', '.convo', '.side'].map((sel) => {
      const r = document.querySelector(sel).getBoundingClientRect();
      return { x: Math.round(r.x), y: Math.round(r.y), w: Math.round(r.width) };
    }));
    const [left, convo, side] = await boxes();
    assert.ok(left.x < convo.x && convo.x < side.x && left.y === convo.y && convo.y === side.y, `side by side: ${JSON.stringify([left, convo, side])}`);
    // Changed for the garden page (design log/kairomone_garden_20261123/garden_page_design_20261125.md §3.1, §9.1):
    // one column takes the garden order (the drawing, the conversation, what waits, learning, the album, then the
    // lean, the skills and the record, the notes last), and neither column takes a box of its own there: each card
    // is placed one by one. The property kept: three columns side by side on a wide window; one column on a narrow
    // one, in a fixed order, every card on one left edge.
    await page.setViewportSize({ width: 900, height: 900 });
    await sleep(200);
    const ORDER = ['.hero', 'section.convo', '#sec-wait', '#sec-learn', '#sec-album', '#sec-lean', '#sec-skills', '#sec-record', '#sec-notes'];
    const stacked = await page.evaluate((list) => list.map((sel) => {
      const node = document.querySelector(sel);
      if (!node) return { sel, missing: true };
      const box = node.matches('section.convo') ? node : (node.closest('.card') || node);
      const r = box.getBoundingClientRect();
      return { sel, x: Math.round(r.x), y: Math.round(r.y), w: Math.round(r.width) };
    }), ORDER);
    assert.deepEqual(stacked.filter((b) => b.missing).map((b) => b.sel), [], 'every card of the garden order is on the page');
    for (let i = 1; i < stacked.length; i += 1) {
      assert.ok(stacked[i - 1].y < stacked[i].y && stacked[i - 1].x === stacked[i].x, `stacked in the garden order: ${JSON.stringify(stacked)}`);
    }
    assert.deepEqual(await page.evaluate(() => ['.left', '.side'].map((sel) => getComputedStyle(document.querySelector(sel)).display)), ['contents', 'contents'],
                     'neither column is a box of its own in one column');
    await assertCleanPage(page, rec, con.origin);
  });
});

test('framing, cross-origin and rebound pages cannot use the console or spend its URL', { timeout: 120000 }, async () => {
  const host = await makeHost();
  let attacker;
  let context;
  try {
    const con = await startConsole(host, ['--ask']);
    const html = `<!doctype html><meta charset="utf-8"><title>another origin</title>
<iframe id="frame" src="${con.url}"></iframe><iframe name="sink"></iframe>
<form id="post" method="POST" action="${con.origin}/stop" target="sink" enctype="text/plain"><input name='{"x":"' value='"}'></form>
<script>
window.__qa = {};
fetch('${con.origin}/events?after=0').then((r) => { __qa.events = r.status; }, () => { __qa.events = 'blocked'; });
fetch('${con.origin}/message', { method: 'POST', mode: 'no-cors', body: JSON.stringify({ text: 'PLAIN from another origin' }) })
  .then((r) => { __qa.message = r.type; }, () => { __qa.message = 'blocked'; });
navigator.sendBeacon('${con.origin}/message', JSON.stringify({ text: 'PLAIN by beacon' }));
document.getElementById('post').submit();
</script>`;
    attacker = await new Promise((resolve) => {
      const server = http.createServer((req, res) => { res.writeHead(200, { 'Content-Type': 'text/html; charset=utf-8' }); res.end(html); });
      server.listen(0, '127.0.0.1', () => resolve({ server, origin: `http://127.0.0.1:${server.address().port}` }));
    });
    const rebound = `http://rebind.test:${con.port}`;
    context = await newContext([con.origin, attacker.origin, rebound]);
    const all = [];
    context.on('request', (r) => all.push({ method: r.method(), url: r.url(), frame: r.frame()?.url() }));
    const evil = await openPage(context, `${attacker.origin}/`);
    await waitFor('the other-origin page to finish its attempts', () => evil.page.evaluate(() => window.__qa.events !== undefined && window.__qa.message !== undefined));
    await sleep(1500);
    assert.equal(all.filter((r) => r.method === 'POST' && r.url === `${con.origin}/session`).length, 0, 'a framed console runs no script and spends no bootstrap');
    for (const frame of evil.page.frames().filter((f) => f.url().startsWith(con.origin))) {
      assert.equal(await frame.evaluate(() => !!document.getElementById('mode-badge')).catch(() => false), false, 'the framed console never renders');
    }
    assert.deepEqual(await userLines(host), [], 'no message from another origin reaches the child');
    assert.equal(con.alive(), true, 'a cross-origin POST /stop is refused');

    const rebind = await openPage(context);
    const res = await rebind.page.goto(`${rebound}/#${con.bootstrap}`);
    assert.equal(res.status(), 403, 'a DNS-rebound name is refused');

    const { page, rec } = await openPage(context, con.url);
    await waitBadge(page, ASKING);
    assert.equal(rec.requests.filter((r) => r.bootstrap === con.bootstrap).length, 1);
    await waitBoxOpen(page);
    await assertCleanPage(page, rec, con.origin);
  } finally {
    if (context) await context.close().catch(() => {});
    if (attacker) attacker.server.close();
    await cleanupHost(host);
  }
});

// --- the garden page (design log/kairomone_garden_20261123/garden_page_design_20261125.md §3, §5.6, §6, §8, §9.3) ---
// Written from the design memo, not from the page.

const PHONES = [[360, 640], [390, 844], [430, 932]];
const STARTERS = path.join(PACKAGE, 'templates', 'starters');
const dataUri = (file) => `data:image/svg+xml;base64,${fsSync.readFileSync(file).toString('base64')}`;
const DATA_SVG = /^data:image\/svg\+xml;base64,[A-Za-z0-9+/]+={0,2}$/;
// A row's sentence from the page's own table (the logic suite judges the table; this suite, where it lands).
function plainSentence(id) {
  const section = fsSync.readFileSync(path.join(ASSETS, 'console.html'), 'utf8').match(/\/\/ plain-table:begin([\s\S]*?)\/\/ plain-table:end/);
  assert.ok(section, 'the page has its plain table');
  const at = section[1].search(/\bvar PLAIN\s*=\s*\[/);
  let depth = 0;
  let quoted = false;
  let escaped = false;
  const start = section[1].indexOf('[', at);
  for (let i = start; i < section[1].length; i += 1) {
    const c = section[1][i];
    if (quoted) {
      if (escaped) escaped = false;
      else if (c === '\\') escaped = true;
      else if (c === '"') quoted = false;
    } else if (c === '"') quoted = true;
    else if (c === '[' || c === '{') depth += 1;
    else if (c === ']' || c === '}') {
      depth -= 1;
      if (depth === 0) return JSON.parse(section[1].slice(start, i + 1)).find((row) => row[0] === id)[4];
    }
  }
  throw new Error('the plain table does not close');
}
const jumpButton = (page, target) => page.locator(`header button.jump[data-jump="${target}"]`);
// #message is wholly inside the window, and above the held box when one is shown.
const messageReached = (page) => page.evaluate(() => {
  const box = document.getElementById('message').getBoundingClientRect();
  const held = document.getElementById('pending');
  const inside = box.top >= -0.5 && box.bottom <= innerHeight + 0.5;
  const clear = held.hidden || box.bottom <= held.getBoundingClientRect().top + 0.5;
  return inside && clear ? true : null;
});
const noSideways = (page) => page.evaluate(() => document.documentElement.scrollWidth <= innerWidth);
const figureShown = (page) => waitFor('the layered figure', () => page.evaluate(() => {
  const fig = document.getElementById('figure');
  return fig && !fig.hidden && fig.querySelectorAll('img.layer').length >= 3;
}));
async function acceptDrawing(host) {
  const script = path.join(host.root, 'accept.rb');
  await fs.writeFile(script, ACCEPT_RB);
  const proposal = (await fs.readFile(path.join(host.reports, 'proposal.txt'), 'utf8')).trim();
  await run(RUBY, [script, CORE_LIB, PACKAGE, host.data, proposal]);
}

// What the usual page got from the night of 2026-12-09 (ported on 2026-12-24), as a browser lays it out: the wait card's two
// kinds of buttons, a waiting drawing seen large in a layer that takes no room, and the learn card's topic line.
const PICTURE = `data:image/svg+xml;base64,${Buffer.from('<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 200 200"><title>Kairomone</title><rect width="200" height="200" fill="#dfe7d0"/></svg>').toString('base64')}`;
test('the wait card\'s buttons are 44 px and tell asking from accepting; a press on a waiting drawing\'s picture shows it large in a layer that moves no button and lies under a waiting request, closed by a press or Escape; and a topic that comes with a status read moves no button under it', { timeout: 240000 }, async () => {
  await withConsole({ context: { usual: true } }, async ({ host, con, context }) => {
    const { page, rec } = await openPage(context, null);
    let growth = null;
    await page.route((url) => url.pathname === '/status', async (route) => {
      const response = await route.fetch();
      const data = await response.json();
      if (data.waiting && data.waiting.art) data.waiting.art.waiting = [{ proposal: 'a'.repeat(64), sha256: 'b'.repeat(64), stage: 'hatchling', data_uri: PICTURE }];
      if (data.waiting) data.waiting.proposals = [{ kind: 'skill', name: 'とても長い名前のスキル'.repeat(4), proposal: 'c'.repeat(64), sha256: 'd'.repeat(64) }];
      if (growth) data.status.autonomy = { ...data.status.autonomy, ...growth(data.status.generated_at) };
      await route.fulfill({ response, json: data });
    });
    await page.goto(con.url);
    await waitBoxOpen(page);
    await waitFor('the waiting drawing', () => page.evaluate(() => document.querySelectorAll('#wait-list button.cell').length === 2));
    await waitFor('the status answer that follows the child\'s start to be drawn', async () =>
      rec.requests.filter((r) => new URL(r.url).pathname === '/status').length >= 2 && await page.evaluate(() => document.getElementById('st-at').textContent.startsWith('取得')));
    await waitFor('the hold to have passed', () => page.evaluate(() => document.querySelector('#wait-list button.answer').getAttribute('aria-disabled') === 'false'));
    const buttons = () => page.evaluate(() => Array.from(document.querySelectorAll('#wait-list button.place, #wait-list button.answer')).map((b) => {
      const r = b.getBoundingClientRect(), card = b.closest('.card').getBoundingClientRect();
      return { label: b.textContent.slice(0, 12), at: [r.left, r.top, r.width, r.height].map(Math.round), inside: r.left >= card.left && r.right <= card.right, ground: getComputedStyle(b).backgroundColor };
    }));
    const layer = () => page.evaluate(() => {
      const node = document.getElementById('zoom'), img = node.querySelector('img');
      return node.hidden ? null : { img: img.getBoundingClientRect().toJSON(), focus: document.activeElement === node };
    });
    const messages = () => rec.requests.filter((r) => new URL(r.url).pathname === '/message').length;
    const picture = page.locator('#wait-list button.cell').nth(1);
    for (const [width, height, columns] of [[390, 844, 1], [820, 1180, 1], [1280, 800, 3]]) {
      const where = `at ${width}x${height}`;
      assert.equal(await sized(page, width, height), columns, `fixture: ${columns} column(s) ${where}`);
      await picture.scrollIntoViewIfNeeded();
      await painted(page);
      const before = await buttons();
      assert.deepEqual([before.length, before.every((b) => b.at[3] >= 44 && b.inside)], [4, true], `the wait card's buttons are 44 px high or more and inside the card ${where} (${JSON.stringify(before)})`);
      assert.ok(before[0].ground !== before[1].ground && before[0].ground === before[2].ground && before[1].ground === before[3].ground, `asking and accepting look different ${where}`);
      await picture.click();
      await painted(page);
      const large = await layer();
      assert.ok(large && large.focus && large.img.width >= 300 && large.img.left >= 0 && large.img.right <= width && large.img.top >= 0 && large.img.bottom <= height, `the picture is large and whole in the window ${where} (${JSON.stringify(large)})`);
      assert.deepEqual(await buttons(), before, `no button moved under it ${where}`);
      assert.equal((await blocked(page, ['#wait-list button.answer'])).length, 1, `and none can be pressed through it ${where}`);
      // Nor while the page moves itself to the conversation (carriedHold), when it takes the pointer from nearly everything.
      const moving = (on) => page.evaluate((word) => document.getElementById('app').setAttribute('data-moving', word), String(on));
      await moving(true);
      assert.equal((await blocked(page, ['#wait-list button.answer'])).length, 1, `nor through it during the page's own move ${where}`);
      await moving(false);
      assert.equal(await noSideways(page), true, `no sideways scroll ${where}`);
      if (width === 820) await page.keyboard.press('Escape');
      else await page.mouse.click(5, 5);
      await painted(page);
      assert.equal(await layer(), null, `closed ${where}`);
      assert.deepEqual((await buttons()).map((b) => b.at), before.map((b) => b.at), `and no button has moved ${where}`);
      assert.equal(await page.evaluate(() => document.activeElement === document.querySelectorAll('#wait-list button.cell')[1]), true, `the keyboard is back on the picture ${where}`);
    }
    // A quick pair of presses on the picture leaves it large; Enter on the focused picture opens it too.
    await picture.dblclick();
    await painted(page);
    assert.ok(await layer(), 'a double press shows it, and does not close it at once');
    await page.keyboard.press('Escape');
    await page.keyboard.press('Enter');
    await painted(page);
    assert.ok(await layer(), 'Enter on the picture shows it');
    await page.keyboard.press('Escape');
    assert.equal(messages(), 0, 'no press sent a message');
    // The keyboard moving on from the layer never presses unseen: the layer closes as soon as something it hides has the
    // keyboard, and what it uncovers is held.
    await picture.focus();
    await page.keyboard.press('Enter');
    await painted(page);
    assert.ok(await layer(), 'fixture: large again');
    for (let i = 0; i < 40; i += 1) {
      await page.keyboard.press('Shift+Tab');
      const at = await page.evaluate(() => ({ large: !document.getElementById('zoom').hidden, on: document.activeElement.id, page: document.activeElement !== document.body, answer: document.activeElement.matches('#wait-list button.answer') }));
      assert.ok(!at.large || !at.page || at.on === 'zoom', `nothing under the layer has the keyboard while it is open (${JSON.stringify(at)})`);
      if (!at.large) break;
    }
    assert.equal(await layer(), null, 'the keyboard moved on, and the layer closed');
    assert.equal(messages(), 0, 'and nothing was sent');
    // The topic: a status read that brings a run's topic, or takes it, leaves the learn card as high as it was, so no
    // button under it moves. It starts with nothing to say (a claim whose lease has passed): the line is empty then.
    const learn = () => page.evaluate(() => { const r = document.getElementById('sec-learn').getBoundingClientRect(), n = document.getElementById('st-topic').getBoundingClientRect(); return { card: Math.round(r.height), line: Math.round(n.height), under: Math.round(r.bottom - n.bottom) }; });
    const topic = '気孔と蒸散の関係を、葉の裏側の観察と昼夜の違いから、できるだけ多くの資料で調べる'.repeat(3);
    // Its worker was heard of: with a silent one and no reply here, the line does not call the topic learned now.
    const claimed = (ms) => (at) => ({ live: true, used_cycles: 0, max_cycles: 3, remaining_cycles: 3, queue: null, worker_online: true, active_claim: { request_id: 'r1', topic, expires_at: new Date(Date.parse(at) + ms).toISOString() } });
    // Asked by the page's own button, pressed by script: 更新 stands in the detailed view only.
    const readTopic = async (what, answer, said) => {
      growth = answer;
      await page.evaluate(() => document.getElementById('status-refresh').click());
      await waitFor(what, () => page.evaluate((s) => /^(学習|次の回)/.test(document.getElementById('st-growth').textContent) && document.getElementById('st-topic').textContent === s, said));
      await painted(page);
    };
    await readTopic('the run with no topic to say', claimed(-1000), '');
    const still = await learn();
    assert.ok(still.line >= 20, `the empty line keeps its room (${JSON.stringify(still)})`);
    await readTopic('a run with nothing queued', () => ({ live: true, used_cycles: 0, max_cycles: 3, remaining_cycles: 3, queue: null, active_claim: null }), '次の話題はまだありません');
    assert.deepEqual(await learn(), still, 'the words came into the room kept for them');
    await readTopic('the topic', claimed(600000), `学習中の話題: ${topic}`);
    assert.deepEqual(await learn(), still, 'and so did the topic');
    assert.ok(await page.evaluate(() => { const n = document.getElementById('st-topic'); return n.getClientRects().length === 1 && n.scrollWidth > n.clientWidth; }), 'on one line, cut at its end');
    // The strip under the conversation names it too while a reply is made, and is as high as without it.
    const strips = async () => {
      const highs = [];
      for (const [width, height] of [[320, 640], [1280, 800]]) {
        await sized(page, width, height);
        highs.push(await page.evaluate(() => Math.round(document.getElementById('thinking').getBoundingClientRect().height)));
        assert.equal(await noSideways(page), true, `no sideways scroll at ${width}x${height}`);
      }
      return highs;
    };
    await readTopic('no topic again', claimed(-1000), '');
    await send(page, host, 'HOLD');
    await waitFor('the strip', () => page.evaluate(() => !document.getElementById('thinking').hidden && document.getElementById('thinking-topic').hidden));
    const bare = await strips();
    await readTopic('the topic during a reply', claimed(600000), `学習中の話題: ${topic}`);
    assert.equal(await page.locator('#thinking-topic').textContent(), `学習中: 「${topic}」`, 'the strip names it as what is being learned');
    assert.deepEqual(await strips(), bare, 'on one line: a long topic leaves the strip as high as it was');
    await page.click('#interrupt');
    await waitFor('the turn to end', async () => (await turnEnds(page)) === 1);
    // The picture large, and a request waiting: its answers stay in the window and over the layer.
    await send(page, host, `ASKJSON ${JSON.stringify({ tool: 'Bash', description: 'Create a file', input: { command: 'touch ./x', description: 'Create a file' } })}`);
    const asked = await nextRequest(host, 0);
    await cardFor(page, asked.request_id).waitFor();
    for (const [width, height] of [[390, 844], [820, 1180], [1280, 800], [1280, 721]]) {
      await sized(page, width, height);
      await page.evaluate(() => document.querySelectorAll('#wait-list button.cell')[1].click());
      await painted(page);
      const large = await layer();
      assert.ok(large && large.img.height > 100, `fixture: large at ${width}x${height}`);
      assert.deepEqual(await blocked(page, ANSWERS), [], `Allow and Deny are over the layer at ${width}x${height}`);
      if (width < 1280) {
        const box = await page.evaluate(() => document.getElementById('pending').getBoundingClientRect().top);
        assert.ok(large.img.bottom <= box, `and the picture keeps clear of their box at ${width}x${height} (${large.img.bottom}, ${box})`);
      }
      await page.keyboard.press('Escape');
      assert.equal(await layer(), null);
    }
    await page.locator(ANSWERS[1]).click();
    const no = await waitFor('the deny to reach the child', async () => (await answersFor(host, asked.request_id))[0]);
    assert.equal(no.response.response.behavior, 'deny');
    await assertCleanPage(page, rec, con.origin);
  });
});

// The log that follows its end (night candidate log-follows-end, ported on 2026-12-24), in a browser: the page's own events
// pass, and the case adds replies of the companion between them, so that none of them comes with a message of the owner.
test('the log follows its newest line, also when its box gets smaller; an opened detail stays where the owner reads it when a reply comes, and a scroll to the end follows again', { timeout: 150000 }, async () => {
  await withConsole({ context: { usual: true } }, async ({ host, con, context }) => {
    const { page, rec } = await openPage(context, null);
    let hand = null;
    let next = new Promise((resolve) => { hand = resolve; });
    let ended = false;
    await page.route((url) => url.pathname === '/events', async (route) => {
      const after = Number(new URL(route.request().url()).searchParams.get('after'));
      const real = route.fetch({ timeout: 0 }).then((response) => ({ response }), () => null);
      const got = await Promise.race([real, next.then((text) => ({ text }))]);
      if (ended || !got) { await route.abort().catch(() => {}); return; }
      if (got.response) { await route.fulfill({ response: got.response }).catch(() => {}); return; }
      next = new Promise((resolve) => { hand = resolve; });
      await route.fulfill({ status: 200, contentType: 'application/json; charset=utf-8', body: JSON.stringify({ events: [{ seq: after + 1, kind: 'assistant_text', text: got.text, at: new Date().toISOString() }] }) });
    });
    await page.goto(con.url);
    await waitBoxOpen(page);
    await sized(page, 1280, 800);
    const where = () => page.evaluate(() => { const log = document.getElementById('log'); return { top: Math.round(log.scrollTop), away: Math.round(log.scrollHeight - log.scrollTop - log.clientHeight), over: log.scrollHeight - log.clientHeight }; });
    await send(page, host, `RESULT ${JSON.stringify({ tool: 'Bash', input: { command: 'date' }, text: Array.from({ length: 20 }, (_, i) => `line ${i}`).join('\n') })}`);
    await waitFor('the turn to end', async () => (await turnEnds(page)) === 1);
    const say = async (text) => {
      const before = await page.locator('#log li.msg.assistant').count();
      hand(text);
      await waitFor('the added reply', async () => (await page.locator('#log li.msg.assistant').count()) === before + 1);
      await painted(page);
    };
    await say('一つ目の返事です。\n\n二行目。\n\n三行目。\n\n四行目。\n\n五行目。\n\n六行目。\n\n七行目。');
    assert.ok((await where()).away <= 1 && (await where()).over > 120, `the log is at its end (${JSON.stringify(await where())})`);
    // Read two frames after the box shrank, so that it is the size observer's doing: the next batch pins the log too.
    const shrunk = await page.evaluate(async () => {
      const log = document.getElementById('log'), before = log.clientHeight;
      document.querySelector('.composer textarea').style.height = '260px';
      await new Promise((resolve) => requestAnimationFrame(() => requestAnimationFrame(resolve)));
      return { less: before - log.clientHeight, away: log.scrollHeight - log.scrollTop - log.clientHeight };
    });
    assert.ok(shrunk.less > 20 && shrunk.away <= 1, `the log at its end in a smaller box, before any batch (${JSON.stringify(shrunk)})`);
    // The owner opens the work group, opens and closes its card's input, and reads there: the group is still open.
    await page.evaluate(() => { document.getElementById('log').scrollTop = 0; });
    await page.locator('#log li.work summary').first().click();
    const card = page.locator('#log li.work details.work-box details').first();
    for (const open of [true, false]) {
      await card.locator('summary').first().click();
      await waitFor('the card\'s own detail', async () => (await card.evaluate((d) => d.open)) === open);
      await painted(page);
    }
    await page.evaluate(() => { const log = document.getElementById('log'); log.scrollTop = log.scrollHeight - log.clientHeight - 60; });
    await painted(page);
    const read = await where();
    assert.ok(read.away >= 40 && read.away <= 80, `fixture: reading 60 px from the end, a detail open (${JSON.stringify(read)})`);
    await say('二つ目の返事です。');
    assert.equal((await where()).top, read.top, 'a reply does not pull the log from under the open detail');
    await page.evaluate(() => { const log = document.getElementById('log'); log.scrollTop = log.scrollHeight; });
    await painted(page);
    await say('三つ目の返事です。');
    assert.ok((await where()).away <= 1, 'scrolled to the end, it follows again');
    ended = true;
    hand('');
    await assertCleanPage(page, rec, con.origin);
  });
});

for (const usual of [false, true]) test(`on a phone: no sideways scroll, the jump row is one row, 会話 brings the box above a held request, and what waits is in the first screen (${usual ? 'the usual view' : 'the detailed view'})`, { timeout: 240000 }, async () => {
  await withConsole({ steps: { propose_art: true }, context: { usual } }, async ({ host, con, context }) => {
    const { page, rec } = await openPage(context, null);
    await page.setViewportSize({ width: 360, height: 640 });
    await page.goto(con.url);
    await waitBoxOpen(page);
    await waitFor('the waiting note', () => page.evaluate(() => !document.getElementById('wait-note').hidden));
    for (const [width, height] of PHONES) {
      assert.equal(await sized(page, width, height), 1, `one column at ${width}x${height}`);
      await page.evaluate(() => window.scrollTo(0, 0));
      await painted(page);
      assert.equal(await noSideways(page), true, `no sideways scroll at ${width}x${height}`);
      const row = await page.evaluate(() => Array.from(document.querySelectorAll('header button.jump')).map((b) => {
        const r = b.getBoundingClientRect();
        return { top: r.top, bottom: r.bottom, height: r.height, visible: r.width > 0 && r.height > 0 };
      }));
      assert.equal(row.length, 4, 'four jump buttons');
      assert.ok(row.every((b) => b.visible && b.height >= 44), `each is shown and at least 44 px high at ${width}x${height}`);
      assert.ok(Math.max(...row.map((b) => b.top)) - Math.min(...row.map((b) => b.top)) < 1, `the four sit on one row at ${width}x${height}`);
      assert.ok(Math.max(...row.map((b) => b.bottom)) - Math.min(...row.map((b) => b.top)) < 88, `the jump row is under 88 px high at ${width}x${height}`);
      if (width === 360) {
        const note = await page.evaluate(() => { const r = document.getElementById('wait-note').getBoundingClientRect(); return { top: r.top, bottom: r.bottom }; });
        assert.ok(note.top >= 0 && note.bottom <= height, `what waits is said in the first screen at 360x640 (${JSON.stringify(note)})`);
      }
      await jumpButton(page, 'convo').click();
      await waitFor(`the box in view after 会話 at ${width}x${height}`, () => messageReached(page), { timeout: 5000 });
      assert.notEqual(await page.evaluate(() => document.activeElement && document.activeElement.id), 'message', 'focus does not go into the box (no phone keyboard)');
    }
    await page.evaluate(() => window.scrollTo(0, 0));
    await send(page, host, `ASKJSON ${JSON.stringify({ tool: 'Bash', description: TALL.description, input: TALL })}`);
    const asked = await nextRequest(host, 0);
    await cardFor(page, asked.request_id).waitFor();
    for (const [width, height] of PHONES) {
      assert.equal(await sized(page, width, height), 1, `one column at ${width}x${height}`);
      await page.evaluate(() => window.scrollTo(0, 0));
      await painted(page);
      assert.deepEqual(await blocked(page, ANSWERS), [], `Allow and Deny at the page top at ${width}x${height}`);
      await page.evaluate(() => window.scrollTo(0, document.documentElement.scrollHeight));
      await painted(page);
      assert.deepEqual(await blocked(page, ANSWERS), [], `Allow and Deny at the page end at ${width}x${height}`);
      await page.evaluate(() => window.scrollTo(0, 0));
      await painted(page);
      await jumpButton(page, 'convo').click();
      await waitFor(`the box above the held request after 会話 at ${width}x${height}`, () => messageReached(page), { timeout: 5000 });
      assert.equal(await noSideways(page), true, `no sideways scroll with a request at ${width}x${height}`);
    }
    await page.locator(ANSWERS[1]).click();
    await waitFor('the deny to reach the child', async () => (await answersFor(host, asked.request_id))[0]);
    await assertCleanPage(page, rec, con.origin);
  });
});

// A 1366 x 768 laptop screen leaves the browser a window under 721 px high: 1366 x 650 inside, the size the
// one-column list above already holds. A 1366 x 768 window itself is in the three-column list.
test('a 1366 x 768 laptop\'s window (1366 x 650) takes one column, every card at most 760 px wide, and the held box spans the window', { timeout: 120000 }, async () => {
  await withConsole({}, async ({ host, con, context }) => {
    const { page, rec } = await openPage(context, null);
    await page.setViewportSize({ width: 1366, height: 650 });
    await page.goto(con.url);
    await waitBoxOpen(page);
    assert.equal(await sized(page, 1366, 650), 1, 'a window under 721 px high is one column');
    const wide = await page.evaluate(() => Array.from(document.querySelectorAll('.card')).map((c) => Math.round(c.getBoundingClientRect().width * 10) / 10));
    assert.ok(wide.length > 0 && wide.every((w) => w <= 760.5), `every card is at most 760 px wide: ${JSON.stringify(wide)}`);
    await send(page, host, `ASKJSON ${JSON.stringify({ tool: 'Bash', description: 'Show the date', input: { command: 'date', description: 'Show the date' } })}`);
    const asked = await nextRequest(host, 0);
    await cardFor(page, asked.request_id).waitFor();
    const held = await page.evaluate(() => {
      const r = document.getElementById('pending').getBoundingClientRect();
      return { left: r.left, right: r.right, width: document.documentElement.clientWidth };
    });
    assert.ok(held.left <= 0.5 && held.right >= held.width - 0.5, `the held box spans the window: ${JSON.stringify(held)}`);
    assert.deepEqual(await blocked(page, ANSWERS), [], 'and its Allow and Deny are clear');
    await page.locator(ANSWERS[1]).click();
    await waitFor('the deny to reach the child', async () => (await answersFor(host, asked.request_id))[0]);
    await assertCleanPage(page, rec, con.origin);
  });
});

test('a hatchling with no drawing shows its layered starter, and #art keeps the flat starter the replies carry', { timeout: 120000 }, async () => {
  await withConsole({ steps: { kind: 'animal', level: 5 } }, async ({ host, con, context }) => {
    const { page, rec } = await openPage(context, con.url);
    await waitBoxOpen(page);
    await figureShown(page);
    const shown = await page.evaluate(() => {
      const fig = document.getElementById('figure');
      const art = document.getElementById('art');
      return { layers: Array.from(fig.querySelectorAll('img.layer')).map((i) => i.getAttribute('src')), size: fig.getBoundingClientRect().width,
               artHidden: art.hidden, artSrc: art.getAttribute('src'), kind: fig.className };
    });
    assert.ok(shown.layers.filter((src) => DATA_SVG.test(src)).length >= 3, `at least three data: SVG layers (${shown.layers.length})`);
    assert.ok(shown.layers.every((src) => DATA_SVG.test(src)), 'and only data: SVG images');
    assert.ok(shown.size > 0, 'the figure is laid out');
    assert.match(shown.kind, /\bk-animal\b/, 'the kind class gives the moving part its pivot');
    assert.equal(shown.artHidden, true, '#art is hidden while the figure shows');
    assert.equal(shown.artSrc, dataUri(path.join(STARTERS, 'animal.svg')), '#art holds the flat starter');
    await send(page, host, 'PLAIN こんにちは');
    await waitFor('the reply', async () => (await page.locator('#log li.msg.assistant').count()) === 1);
    assert.equal(await page.locator('#log li.msg.assistant img.avatar').getAttribute('src'), shown.artSrc, 'the reply carries the flat image #art holds');
    await assertCleanPage(page, rec, con.origin);
  });
});

test('the wardrobe: an item shows, なし hides it, a reload keeps the look, nothing is sent or stored for good, and an accepted drawing ends it', { timeout: 180000 }, async () => {
  await withConsole({ steps: { kind: 'animal', level: 5, propose_art: true } }, async ({ host, con, context }) => {
    const { page, rec } = await openPage(context, con.url);
    await waitBoxOpen(page);
    await figureShown(page);
    const flower = dataUri(path.join(STARTERS, 'shared', 'wear', 'head-flower.svg'));
    const radio = (group, value) => page.locator(`#${group} input[type=radio][value="${value}"], #${group} input[type=radio][value="${group.replace('wear-', '')}-${value}"]`).first();
    const flowerDisplay = () => page.evaluate((uri) => {
      const img = Array.from(document.querySelectorAll('#figure img.wear')).find((i) => i.getAttribute('src') === uri);
      return img ? getComputedStyle(img).display : 'absent';
    }, flower);
    await page.locator('#wardrobe > summary').click();
    assert.equal(await flowerDisplay(), 'none', 'nothing is worn at first');
    await radio('wear-head', 'flower').evaluate((el) => el.click());
    await waitFor('the flower to show', async () => (await flowerDisplay()) !== 'none' && (await flowerDisplay()) !== 'absent');
    assert.deepEqual(JSON.parse(await page.evaluate(() => sessionStorage.getItem('kairomone-wear:console_dot'))), { v: 1, head: 'flower', neck: 'none', tint: 'moss' },
                     'the look is kept in this tab, under the listing ID');
    await radio('wear-head', 'none').evaluate((el) => el.click());
    await waitFor('なし to hide the flower', async () => (await flowerDisplay()) === 'none');
    await radio('wear-head', 'flower').evaluate((el) => el.click());
    await waitFor('the flower again', async () => (await flowerDisplay()) !== 'none');
    await page.reload();
    await waitBoxOpen(page);
    await figureShown(page);
    await waitFor('the look after a reload', async () => (await flowerDisplay()) !== 'none' && (await flowerDisplay()) !== 'absent');
    assert.equal(await radio('wear-head', 'flower').isChecked(), true, 'and its choice is checked');
    assert.deepEqual(rec.requests.filter((r) => r.method === 'POST' && !r.url.endsWith('/session')).map((r) => r.url), [], 'the wardrobe sends nothing');
    assert.deepEqual(await page.evaluate(() => [localStorage.length, document.cookie]), [0, ''], 'nothing is stored beyond the tab');
    await acceptDrawing(host);
    await page.click('#status-refresh');
    await waitFor('the drawing to replace the figure', () => page.evaluate(() => document.getElementById('figure').hidden));
    const after = await page.evaluate(() => ({
      wardrobe: document.getElementById('wardrobe').hidden, key: sessionStorage.getItem('kairomone-wear:console_dot'),
      art: document.getElementById('art').hidden, layers: document.querySelectorAll('#figure img').length
    }));
    assert.deepEqual(after, { wardrobe: true, key: null, art: false, layers: 0 }, 'an accepted drawing ends the figure, the wardrobe and the stored look');
    await assertCleanPage(page, rec, con.origin);
  });
});

// 2026-12-24: the usual view in one column lays out no wardrobe, so the note on accepting a drawing must not name it there.
test('the note on accepting a drawing names the wardrobe where the wardrobe is laid out and nowhere else, in one sentence at every size and view; the fold 記録の番号 is high enough to press', { timeout: 120000 }, async () => {
  await withConsole({ steps: { kind: 'animal', level: 5, propose_art: true }, context: { usual: true } }, async ({ con, context }) => {
    const { page, rec } = await openPage(context, con.url);
    await waitBoxOpen(page);
    await figureShown(page);
    await waitFor('the waiting drawing', async () => (await page.locator('#wait-list li.drawing').count()) === 1);
    const seen = () => page.evaluate(() => {
      const shown = (node) => node.getClientRects().length > 0;
      const fold = document.querySelector('#wait-list li.drawing .hash-box > summary').getBoundingClientRect();
      return { wardrobe: shown(document.getElementById('wardrobe')), notes: Array.from(document.querySelectorAll('#wait-list .accept-note')).filter(shown).map((n) => n.textContent.includes('着せ替え')), fold: fold.height >= 44 };
    });
    for (const [width, height, usual, laidOut] of [[1280, 800, true, true], [820, 1180, true, false], [390, 844, true, false], [390, 844, false, true], [820, 1180, false, true], [1280, 800, false, true]]) {
      if ((await page.locator('#view').getAttribute('class') === 'view usual') !== usual) await page.click('#view-toggle');
      await sized(page, width, height);
      assert.deepEqual(await seen(), { wardrobe: laidOut, notes: [laidOut], fold: true }, `${usual ? 'the usual' : 'the detailed'} view at ${width}x${height}`);
    }
    await assertCleanPage(page, rec, con.origin);
  });
});

test('under reduced motion nothing in the figure animates', { timeout: 120000 }, async () => {
  await withConsole({ steps: { kind: 'animal', level: 5 } }, async ({ con, context }) => {
    const { page, rec } = await openPage(context, con.url);
    await waitBoxOpen(page);
    await figureShown(page);
    const names = () => page.evaluate(() => ['#figure .sway', '#figure .wiggle', '#art'].map((sel) => {
      const node = document.querySelector(sel);
      return node ? getComputedStyle(node).animationName : 'absent';
    }));
    const [sway, wiggle] = await names();
    assert.deepEqual([sway, wiggle], ['sway', 'wag'], 'fixture: with motion allowed the body sways and the animal\'s tail wags');
    await page.emulateMedia({ reducedMotion: 'reduce' });
    await painted(page);
    assert.deepEqual(await names(), ['none', 'none', 'none'], 'the owner\'s setting stops every animation');
    await assertCleanPage(page, rec, con.origin);
  });
});

// An individual born with the picture library (2026-12-24). The value is fixed, so its figure is the same at every run.
const LOOK = '0123456789abcdef'.repeat(4);
// Raises the level to 10 and leaves a second drawing waiting beside the accepted one, which answers no milestone.
const SECOND_DRAWING_RB = String.raw`
core, pkg, data = ARGV
$LOAD_PATH.unshift(core)
$LOAD_PATH.unshift(File.join(pkg, 'lib'))
require 'kairomone'
KairosMcp.data_dir = data
store = Kairomone::Instance.new(host_root: data, kairomone: 'console_dot')
n = 0
n += 1 while store.progression_status[:level] < 10 && store.create_knowledge(id: "second_#{n}", title: "Second #{n}", content: "Distinct second #{n}")
store.propose_art(svg: Kairomone::Art::EGG.sub('Kairomone egg', 'A second drawing'), form: 'A larger fox')
`;
const libraryLook = (page) => page.evaluate(() => {
  const fig = document.getElementById('figure'), part = fig.querySelector('.wiggle');
  const box = fig.getBoundingClientRect(), style = getComputedStyle(part);
  const at = style.transformOrigin.split(' ').map((v) => parseFloat(v));
  return { cls: fig.className, faces: Array.from(fig.querySelectorAll('img.face')).map((i) => getComputedStyle(i).display !== 'none'),
           point: [Math.round((at[0] / box.width) * 100), Math.round((at[1] / box.height) * 100)], motion: style.animationName, width: Math.round(box.width) };
});

test('a figure of the picture library at 1280x800 and 390x844: one face, a moving part that turns about its own point, a surprised face as it hatches, and no motion under reduced motion', { timeout: 180000 }, async () => {
  await withConsole({ steps: { kind: 'animal', level: 1, look: LOOK }, context: { usual: true } }, async ({ host, con, context }) => {
    const { page, rec } = await openPage(context, con.url);
    await waitBoxOpen(page);
    await statusQuiet(page, rec);
    assert.equal(await page.evaluate(() => document.getElementById('art').className.includes('egg')), true, 'fixture: an egg');
    await growTo(host, 5);
    await refreshStatus(page);
    await figureShown(page);
    assert.deepEqual((await libraryLook(page)).faces, [false, false, false, false, true, false], 'the fifth face, surprised, while the scene plays');
    await waitFor('the scene to end', () => page.evaluate(() => document.getElementById('moment').hidden));
    for (const [width, height, wide] of [[1280, 800, 220], [390, 844, 88]]) {
      await sized(page, width, height);
      const seen = await libraryLook(page);
      const [, x, y] = /^figure looks px-(\d+) py-(\d+)$/.exec(seen.cls) || assert.fail(`the figure's classes at ${width}x${height}: ${seen.cls}`);
      assert.deepEqual(seen, { cls: seen.cls, faces: [true, false, false, false, false, false], point: [Number(x), Number(y)], motion: 'flutter', width: wide }, `${width}x${height}`);
      assert.equal(await noSideways(page), true, `no sideways scroll at ${width}x${height}`);
    }
    await page.emulateMedia({ reducedMotion: 'reduce' });
    await painted(page);
    assert.equal((await libraryLook(page)).motion, 'none', 'the owner\'s setting stops it');
    await assertCleanPage(page, rec, con.origin);
  });
});

test('beside an accepted drawing a library figure stays one press away: 姿 brings it back with its wardrobe, a reload keeps it, 絵 shows the drawing, and with both switches what waits is in the first screen at 360x640', { timeout: 180000 }, async () => {
  await withConsole({ steps: { kind: 'animal', level: 5, propose_art: true, look: LOOK } }, async ({ host, con, context }) => {
    const { page, rec } = await openPage(context, con.url);
    await waitBoxOpen(page);
    await figureShown(page);
    assert.equal(await page.locator('#picture-switch').isVisible(), false, 'no switch before a drawing is accepted');
    // The usual view of a phone lays no wardrobe out, so the note beside the waiting drawing promises none there.
    await page.click('#view-toggle');
    await sized(page, 390, 844);
    assert.equal(await page.locator('#wardrobe').isVisible(), false, 'fixture: no wardrobe in this view');
    const note = page.locator('#wait-list .accept-note');
    assert.equal(await note.isVisible(), true);
    assert.match(await note.textContent(), /絵の下に出る「姿」のボタン/);
    assert.doesNotMatch(await note.textContent(), /着せ替え/, 'nothing is promised that this view does not offer');
    await page.click('#view-toggle');
    await sized(page, 1280, 900);
    await acceptDrawing(host);
    await rubyStep(host, 'second.rb', SECOND_DRAWING_RB, []);
    await refreshStatus(page);
    await page.locator('#picture-switch').waitFor();
    const seen = () => page.evaluate(() => ['art', 'figure', 'wardrobe', 'wear-hint'].filter((id) => document.getElementById(id).getBoundingClientRect().height > 0));
    assert.deepEqual([await seen(), await page.locator('#st-form').textContent()], [['art', 'wear-hint'], 'いまの絵: A small round fox'], 'the drawing first');
    const since = rec.requests.length;
    await page.click('#picture-figure');
    assert.deepEqual([await seen(), await page.locator('#st-form').textContent()], [['figure', 'wardrobe'], 'いまは「コアラ」の姿を借りています'],
                     'the figure LOOK draws, borrowed: the library has none that the fixture\'s kind_label, Fox, names');
    await page.locator('#wardrobe > summary').click();
    await page.locator('#wear-neck input[value=bow]').evaluate((el) => el.click());
    assert.equal(await page.locator('#figure img.wear:visible').count(), 1, 'dressed after the drawing was accepted');
    assert.deepEqual(postedSince(rec, since), [], 'nothing is sent');
    await page.reload();
    await waitBoxOpen(page);
    await figureShown(page);
    assert.equal(await page.locator('#figure img.wear:visible').count(), 1, 'a reload keeps 姿 and what it wears');
    await page.click('#picture-drawing');
    assert.deepEqual(await seen(), ['art', 'wear-hint']);
    // Neither press moves the switch, in either view, also with the wardrobe left open and with a long form line: until the
    // fixes of 2026-12-24 the 効果音 switch came under the pointer, and a double-click on 絵 turned the sound off.
    await page.route((url) => url.pathname === '/status', async (route) => {
      const response = await route.fetch(), data = await response.json();
      if (data.waiting && data.waiting.art) data.waiting.art.form = 'とても長い姿の名前'.repeat(4);
      await route.fulfill({ response, json: data });
    });
    await refreshStatus(page);
    await waitFor('the long form line', async () => (await page.locator('#st-form').textContent()).length > 30);
    const top = (id) => page.evaluate((n) => { const r = document.getElementById(n).getBoundingClientRect(); return [r.left, r.top].map(Math.round); }, id);
    const sound = () => page.locator('#sound-switch').getAttribute('aria-pressed');
    const was = await sound();
    for (const cls of ['view', 'view usual']) {
      if (await page.locator('#view').getAttribute('class') !== cls) await page.click('#view-toggle');
      for (const [width, height] of [[1440, 900], [1280, 721], [820, 1180], [390, 844], [360, 640]]) {
        await sized(page, width, height);
        await page.click('#picture-figure');
        await page.evaluate(() => { document.getElementById('wardrobe').open = true; window.scrollTo(0, 0); });
        await painted(page);
        const on = await top('picture-switch');
        const at = await page.locator('#picture-drawing').boundingBox(), x = at.x + at.width / 2, y = at.y + at.height / 2;
        await page.mouse.click(x, y);
        await painted(page);
        assert.deepEqual(await top('picture-switch'), on, `絵 leaves the switch where it was (${cls} at ${width}x${height})`);
        await sleep(120);
        await page.mouse.click(x, y);
        assert.deepEqual([await sound(), await page.locator('#picture-drawing').getAttribute('aria-pressed')], [was, 'true'], `a double-click on 絵 presses nothing else (${cls} at ${width}x${height})`);
        await page.click('#picture-figure');
        await painted(page);
        assert.deepEqual(await top('picture-switch'), on, `nor does 姿 move it (${cls} at ${width}x${height})`);
        await page.click('#picture-drawing');
      }
    }
    await page.click('#picture-figure');
    await page.evaluate(() => { document.getElementById('wardrobe').open = false; });
    await page.unrouteAll({ behavior: 'ignoreErrors' });
    await refreshStatus(page);
    await sized(page, 1280, 900);
    await page.click('#picture-drawing');
    await page.click('#view-toggle');
    // Both switches and a waiting line on the smallest phone, in the usual view.
    await page.click('#view-toggle');
    await sized(page, 360, 640);
    for (const which of ['#picture-drawing', '#picture-figure']) {
      await page.click(which);
      await page.evaluate(() => window.scrollTo(0, 0));
      await painted(page);
      const at = await page.evaluate(() => {
        const box = (id) => { const r = document.getElementById(id).getBoundingClientRect(); return [r.left, r.top, r.right, r.bottom].map(Math.round); };
        return { note: box('wait-note'), sound: box('sound-switch'), picture: box('picture-switch'), column: box('figure-frame') };
      });
      assert.ok(at.note[3] > at.note[1] && at.note[1] >= 0 && at.note[3] <= 640, `what waits is said in the first screen (${JSON.stringify(at)})`);
      assert.ok(at.picture[1] >= at.column[3] - 1, `the switch stands under the picture, as the note said (${JSON.stringify(at)})`);
      assert.ok(at.picture[1] >= at.sound[3] && at.picture[0] >= at.column[0] - 1 && at.picture[2] <= at.column[2] + 1, `the switches stand under each other, inside the picture's column (${JSON.stringify(at)})`);
      assert.equal(await noSideways(page), true, 'no sideways scroll');
    }
    await assertCleanPage(page, rec, con.origin);
  });
});

// The egg is drawn at about three quarters of the room the hatched figure takes (night run 2026-12-09), so that what
// hatches never looks smaller than its egg; and the copy a transformation glows over starts exactly where the egg stood,
// at its size, though the frame has grown to the hatched figure's. Growth is real: the host gains L1 entries.
test('the egg stands centred at 73% of the frame at 1280x900, 1024x768 and 390x844, and as it hatches its copy starts at the same place and size', { timeout: 180000 }, async () => {
  const boxes = (page) => page.evaluate(() => {
    const box = (node) => { const r = node.getBoundingClientRect(); return { x: r.left, y: r.top, w: r.width, h: r.height }; };
    return { frame: box(document.getElementById('figure-frame')), art: box(document.getElementById('art')) };
  });
  // The motion that turns the egg about its foot is stood still for the reading: a turned box is a larger box.
  const stand = (page) => page.evaluate(() => document.getElementById('art').getAnimations().forEach((a) => { a.pause(); a.currentTime = a.effect.getTiming().duration / 4; }));
  await withConsole({ steps: { kind: 'animal', level: 1 }, context: { usual: true } }, async ({ host, con, context }) => {
    const { page, rec } = await openPage(context, con.url);
    await waitBoxOpen(page);
    await statusQuiet(page, rec);
    let egg = null;
    for (const [width, height, column] of [[1280, 900, 220], [1024, 768, 88], [390, 844, 88]]) {
      const what = `${width}x${height}`;
      await sized(page, width, height);
      await stand(page);
      await painted(page);
      egg = await boxes(page);
      assert.ok(Math.abs(egg.frame.w - column) < 1, `fixture, ${what}: the picture's column (${JSON.stringify(egg)})`);
      assert.ok(Math.abs(egg.art.w / egg.frame.w - 0.73) < 0.01, `${what}: the egg takes 73% of the frame's width (${JSON.stringify(egg)})`);
      assert.ok(Math.abs((egg.art.x + egg.art.w / 2) - (egg.frame.x + egg.frame.w / 2)) < 1, `${what}: and stands in its middle (${JSON.stringify(egg)})`);
      assert.ok(egg.art.h < egg.frame.w * 0.9, `${what}: it is less tall than the hatched figure's frame (${JSON.stringify(egg)})`);
    }
    await sized(page, 1280, 900);
    await stand(page);
    await painted(page);
    egg = await boxes(page);
    await growTo(host, 5);
    // Read in the step the copy is put up, before any of the scene's own motion.
    await page.evaluate(() => {
      const layer = document.getElementById('moment');
      new MutationObserver((_, watch) => {
        const img = layer.querySelector('.moment-figure > img');
        if (!img) return;
        watch.disconnect();
        layer.getAnimations({ subtree: true }).forEach((a) => { a.pause(); a.currentTime = 0; });
        const r = img.getBoundingClientRect(), f = document.getElementById('figure-frame').getBoundingClientRect();
        const own = getComputedStyle(layer);
        window.__copy = { x: r.left, y: r.top, w: r.width, h: r.height, frame: [f.width, f.height], ground: [own.backgroundColor, own.borderTopWidth, own.paddingTop] };
      }).observe(layer, { childList: true, subtree: true });
    });
    await refreshStatus(page);
    const copy = await waitFor('the egg to hatch', () => page.evaluate(() => window.__copy));
    await figureShown(page);
    assert.ok(copy.frame[1] > egg.frame.h + 10, `fixture: the frame has grown to the figure's (${JSON.stringify([copy, egg])})`);
    // The scene's layer has no ground of its own: once the copy is gone the hatched figure underneath is seen (it was
    // not until 2026-12-24: the stepper's .stage rule gave the layer its ground, a line and a padding).
    assert.deepEqual(copy.ground, ['rgba(0, 0, 0, 0)', '0px', '0px'], 'the scene lies over the new figure without a ground of its own');
    for (const [key, was] of Object.entries(egg.art)) {
      assert.ok(Math.abs(copy[key] - was) < 1, `the copy's ${key} is the egg's (${JSON.stringify([copy, egg.art])})`);
    }
    await assertCleanPage(page, rec, con.origin);
  });
});

// The layered starter's size per stage (night run 2026-12-09).
// A scaled box changes no layout box, but a scroll container counts its descendants' scaled boxes: the grown figure
// clips its own overflow just past its frame, so that neither the left column (three columns), the usual view's hero
// (one column) nor the page scrolls sideways. Every animation inside the figure is paused at phases the test sets,
// never by time: the sway or the bob at i/4 and every other at j/4 (i, j = 0..3), which reaches every extreme of
// their keyframes.
test('the layered starter grows with its stage, and the grown figure makes no column, hero or page scroll sideways', { timeout: 180000 }, async () => {
  await withConsole({ steps: { kind: 'animal', level: 20 }, context: { usual: true } }, async ({ con, context }) => {
    const { page, rec } = await openPage(context, con.url);
    await waitBoxOpen(page);
    await figureShown(page);
    assert.equal(await sized(page, 1280, 900), 3, 'fixture: three columns');
    const look = () => page.evaluate(() => {
      const fig = document.getElementById('figure');
      const sway = document.querySelector('#figure > .sway');
      const ground = document.querySelector('#figure > img.layer');
      return { cls: fig.className.split(/\s+/).filter((c) => c.startsWith('grown-')), overflow: getComputedStyle(fig).overflow,
               scale: getComputedStyle(sway).scale, motion: getComputedStyle(sway).animationName, ground: getComputedStyle(ground).scale };
    });
    assert.deepEqual(await look(), { cls: ['grown-young'], overflow: 'clip', scale: '1.06', motion: 'sway', ground: 'none' },
                     'young (Lv 21 by distinct L1 entries): the sway group is scaled, the still ground is not, and the figure clips past its frame');
    const grid = async (measure) => {
      const found = [];
      for (let i = 0; i < 4; i += 1) {
        for (let j = 0; j < 4; j += 1) {
          const names = await page.evaluate(([a, b]) => {
            const fig = document.getElementById('figure');
            const inside = document.getAnimations().filter((x) => x.effect && x.effect.target && fig.contains(x.effect.target));
            inside.forEach((x) => {
              x.pause();
              x.currentTime = (['sway', 'bob'].includes(x.animationName) ? a / 4 : b / 4) * x.effect.getComputedTiming().duration;
            });
            return inside.map((x) => x.animationName).sort();
          }, [i, j]);
          assert.deepEqual(names, ['sway', 'wag'], 'fixture: the body sways and the animal\'s tail wags, both paused by the test');
          await painted(page);
          const over = await page.evaluate(measure);
          if (over.some((v) => v > 0)) found.push(`${i}/4 ${j}/4: ${over.join(' ')}`);
        }
      }
      return found;
    };
    assert.deepEqual(await grid(() => {
      const left = document.querySelector('.left');
      return [left.scrollWidth - left.clientWidth];
    }), [], 'three columns: the left column never scrolls sideways');
    assert.equal(await sized(page, 390, 844), 1, 'fixture: one column');
    assert.equal(await page.evaluate(() => getComputedStyle(document.getElementById('hero')).overflowY), 'auto', 'fixture: the usual view\'s hero scrolls inside itself');
    assert.deepEqual(await grid(() => {
      const hero = document.getElementById('hero');
      return [hero.scrollWidth - hero.clientWidth, document.documentElement.scrollWidth - innerWidth];
    }), [], 'one column: neither the hero nor the page scrolls sideways');
    assert.equal(await noSideways(page), true);
    await page.emulateMedia({ reducedMotion: 'reduce' });
    await painted(page);
    assert.deepEqual(await look(), { cls: ['grown-young'], overflow: 'clip', scale: '1.06', motion: 'none', ground: 'none' },
                     'under reduced motion the size stays and nothing animates');
    await assertCleanPage(page, rec, con.origin);
  });
});

// Night run 2026-12-09: a reply to the individual shown hops its picture once, by a class the page
// puts on and takes off; a page that has closed stands its picture still, as under reduced motion, also under a press or
// a drag. The egg, one flat image, hops by rules of its own, so it is watched on a host of its own.
test('a fresh reply hops the picture shown once, and a closed page stands it still', { timeout: 150000 }, async () => {
  // The harness's own observer, not the page's: each class the picture takes, with the animations of what moves then.
  const hopSeen = async (page, host, id, moving) => {
    await page.evaluate(([shown, moves]) => {
      const node = document.getElementById(shown);
      window.__qaHop = [];
      new MutationObserver(() => {
        const part = document.querySelector(moves);
        window.__qaHop.push([node.className, part ? getComputedStyle(part).animationName : 'absent']);
      }).observe(node, { attributes: true, attributeFilter: ['class'] });
    }, [id, moving]);
    await send(page, host, 'HELLO');
    await waitFor('the reply', async () => (await logTexts(page)).some((t) => t.startsWith('msg assistant') && t.includes('unknown HELLO')));
    const hopped = await waitFor('the picture to take the hop class', async () => (await page.evaluate(() => window.__qaHop)).filter(([cls]) => /\bhop\b/.test(cls)));
    for (const [cls, names] of hopped) assert.match(names, /^(sway|bob), hop$/, `while the class is on, ${moving} runs the hop beside its own motion (${cls}: ${names})`);
    await waitFor('the hop class to go', async () => !/\bhop\b/.test(await page.evaluate((shown) => document.getElementById(shown).className, id)));
  };
  await withConsole({}, async ({ host, con, context }) => {
    const { page, rec } = await openPage(context, con.url);
    await waitBoxOpen(page);
    await waitFor('the egg on #art', () => page.evaluate(() => !document.getElementById('art').hidden && document.getElementById('art').classList.contains('egg')));
    await hopSeen(page, host, 'art', '#art');
    await assertCleanPage(page, rec, con.origin);
  });
  await withConsole({ steps: { kind: 'animal', level: 5 } }, async ({ host, con, context }) => {
    const { page, rec } = await openPage(context, con.url);
    await waitBoxOpen(page);
    await figureShown(page);
    await hopSeen(page, host, 'figure', '#figure .sway');
    rec.answers.push('accept');
    await page.click('#stop');
    await waitFor('the console to end', () => !con.alive(), { timeout: 30000 });
    await waitFor('the page to report the end', async () => (await page.locator('#conn').textContent()) === 'コンソールは停止しました', { timeout: 20000 });
    assert.equal(await page.locator('#gate').isVisible(), true);
    await painted(page);
    const names = await page.evaluate(() => ['#figure .sway', '#figure .wiggle', '#art'].map((sel) => {
      const node = document.querySelector(sel);
      return node ? getComputedStyle(node).animationName : 'absent';
    }));
    assert.deepEqual(names, ['none', 'none', 'none'], 'the closed page stands the picture still');
    // The closing brings the gate into view: the picture is brought back under the pointer for a press and a drag.
    await page.evaluate(() => document.getElementById('figure').scrollIntoView({ block: 'center' }));
    await painted(page);
    const at = await centreOf(page, '#figure');
    await page.mouse.click(at.x, at.y);
    const pressed = await turnOf(page, SWAY);
    await page.mouse.down();
    await page.mouse.move(at.x + 66, at.y, { steps: 6 });
    const dragged = await turnOf(page, SWAY);
    await page.mouse.up();
    assert.deepEqual([pressed.cls, pressed.rotate, dragged.cls, dragged.rotate], ['sway', 'none', 'sway', 'none'], 'and neither a press nor a drag moves it');
    assert.deepEqual(await page.evaluate(() => [getComputedStyle(document.getElementById('figure')).cursor, document.getElementById('figure').getAttribute('title')]), ['auto', null], 'nor is a turn offered');
    await assertCleanPage(page, rec, con.origin);
  });
});

// A press on the companion (night run 2026-12-09), in the usual view, the owner's default. It rocks it in three class steps and back. Each step is its own task, so an observer of
// the class attribute sees every step even where a loaded machine draws fewer frames than one per step; a sampler reads at
// every frame whether the companion turned, whether a request button was held and whether any request button moved. The
// press is raw input at the centre of the pressed element's box (a click that waits for a still box never comes: the
// companion sways). The detailed view runs the same script and is not pressed here.
const POKE_WATCH = ({ watched, rest }) => {
  const ids = ['q-status', 'q-recent', 'q-backup', 'q-draw', 'learn-start', 'learn-stop', 'lean-clear', 'create-place', 'export-place', 'skill-place'];
  const rects = () => ids.map((id) => document.getElementById(id)).concat(Array.from(document.querySelectorAll('button.place'))).map((node) => {
    if (!node) return 'absent';
    const r = node.getBoundingClientRect();
    return [r.left, r.top, r.width, r.height].map(Math.round).join(',');
  }).join(' ');
  const w = { log: [], turned: false, held: false, moved: false, frames: 0, first: rects(), on: true };
  const figure = watched === '#figure .sway';
  // #figure's own class is written by refreshControls and renderFigure: only the sway group's records are kept.
  w.observer = new MutationObserver((records) => {
    for (const r of records) if (r.target.classList && r.target.classList.contains(rest)) w.log.push(r.target.className);
  });
  w.observer.observe(document.getElementById(figure ? 'figure' : 'art'), { attributeFilter: ['class'], subtree: figure });
  const tick = () => {
    if (!w.on) return;
    w.frames += 1;
    const node = document.querySelector(watched); // read anew: a rebuilt figure has a new sway group
    if (node && getComputedStyle(node).rotate !== 'none') w.turned = true;
    if (document.getElementById('q-status').getAttribute('aria-disabled') === 'true') w.held = true;
    if (rects() !== w.first) w.moved = true;
    requestAnimationFrame(tick);
  };
  window.__poke = w;
  requestAnimationFrame(tick);
};
const POKE_READ = () => {
  const w = window.__poke;
  w.on = false;
  w.observer.disconnect();
  return { log: w.log.slice(), turned: w.turned, held: w.held, moved: w.moved, frames: w.frames };
};
test('a press on the companion, in the usual view at 1280x900 and 390x844, on a host with a layered starter and on a host with an egg: a press rocks the companion in three class steps and back, holds no request button, moves none, sends and keeps nothing, and under reduced motion moves nothing', { timeout: 240000 }, async () => {
  // The last field is the watched node's class at rest. On the egg host #art at rest
  // also carries the class of the egg's size; the fourth stays the one class the observer reads records by.
  const HOSTS = [
    ['the layered starter host', { steps: { kind: 'animal', level: 5 }, context: { usual: true } }, '#figure', '#figure .sway', 'sway', 'sway'],
    ['the egg host', { context: { usual: true } }, '#art', '#art', 'creature', 'creature egg']
  ];
  for (const [hostName, options, pressed, watched, rest, atRest] of HOSTS) {
    await withConsole(options, async ({ con, context }) => {
      const { page, rec } = await openPage(context, con.url);
      await waitBoxOpen(page);
      const opening = `the usual view, 1280x900, ${hostName}`;
      assert.equal(await page.locator('#view').getAttribute('class'), 'view usual', `fixture, ${opening}: the page opens in the usual view`);
      if (rest === 'sway') await figureShown(page);
      else await waitFor(`the egg on #art, ${opening}`, () => page.evaluate(() => !document.getElementById('art').hidden));
      assert.deepEqual(await page.evaluate(() => [document.getElementById('art').hidden, document.getElementById('figure').hidden]),
                       rest === 'sway' ? [true, false] : [false, true],
                       `fixture, ${opening}: ${rest === 'sway' ? '#figure shown and #art hidden' : '#art shown and #figure hidden'}`);
      const posts = () => rec.requests.filter((r) => r.method === 'POST' && !r.url.endsWith('/session')).map((r) => `POST ${new URL(r.url).pathname}`);
      const keys = () => page.evaluate(() => Array.from({ length: sessionStorage.length }, (_, i) => sessionStorage.key(i)).sort());
      const centre = async (where) => {
        const box = await page.locator(pressed).boundingBox();
        assert.ok(box && box.width > 0 && box.height > 0, `fixture, ${where}: ${pressed} is laid out`);
        const point = { x: box.x + box.width / 2, y: box.y + box.height / 2 };
        const size = page.viewportSize();
        assert.ok(point.x > 0 && point.x < size.width && point.y > 0 && point.y < size.height, `fixture, ${where}: the centre of ${pressed} is in the window (${JSON.stringify(point)})`);
        return point;
      };
      const isPoke = (c) => /\bpoke-\d\b/.test(c);
      for (const [width, height, columns] of [[1280, 900, 3], [390, 844, 1]]) {
        const where = `the usual view, ${width}x${height}, ${hostName}`;
        assert.equal(await sized(page, width, height), columns, `fixture, ${where}: ${columns} column(s)`);
        await waitFor(`the request buttons to be on, ${where}`, async () => (await page.locator('#q-status').getAttribute('aria-disabled')) === 'false');
        await sleep(500);
        const postsBefore = posts();
        const keysBefore = await keys();
        await page.evaluate(POKE_WATCH, { watched, rest });
        const point = await centre(where);
        await page.mouse.click(point.x, point.y);
        await waitFor(`the class of ${watched} back at rest after a step, ${where}`, () => page.evaluate(({ watched: sel, atRest: still }) => {
          const node = document.querySelector(sel);
          return window.__poke.log.some((c) => /\bpoke-\d\b/.test(c)) && node && node.className === still;
        }, { watched, atRest }), { timeout: 5000 });
        await sleep(300); // the transition back to rest, and a few more frames for the sampler
        const seen = await page.evaluate(POKE_READ);
        const first = seen.log.findIndex(isPoke);
        const steps = (first < 0 ? [] : seen.log.slice(first)).filter((c, i, all) => i === 0 || c !== all[i - 1]);
        assert.deepEqual(steps, [`${atRest} poke-1`, `${atRest} poke-2`, `${atRest} poke-3`, atRest],
                         `${where}: a press steps ${watched} three times and back to rest (log: ${JSON.stringify(seen.log)})`);
        assert.ok(seen.frames > 5, `fixture, ${where}: the sampler ran (${seen.frames} frames)`);
        assert.equal(seen.turned, true, `${where}: the companion turned (its computed rotate left none)`);
        assert.equal(seen.held, false, `${where}: no request button was held (#q-status stayed on)`);
        assert.equal(seen.moved, false, `${where}: no request button moved`);
        assert.deepEqual(posts(), postsBefore, `${where}: the press sent nothing`);
        assert.deepEqual(await keys(), keysBefore, `${where}: the press kept nothing in the tab`);
        // Under reduced motion a press moves nothing: its rule stops transitions, so the page starts no step.
        await page.emulateMedia({ reducedMotion: 'reduce' });
        await painted(page);
        await page.evaluate(POKE_WATCH, { watched, rest });
        const still = await centre(`${where}, reduced motion`);
        await page.mouse.click(still.x, still.y);
        await sleep(600);
        const calm = await page.evaluate(POKE_READ);
        assert.deepEqual(calm.log.filter(isPoke), [], `${where}, reduced motion: a press steps no class (log: ${JSON.stringify(calm.log)})`);
        assert.ok(calm.frames > 5, `fixture, ${where}, reduced motion: the sampler ran (${calm.frames} frames)`);
        assert.equal(calm.turned, false, `${where}, reduced motion: the companion's computed rotate stays none`);
        await page.emulateMedia({ reducedMotion: 'no-preference' });
        await painted(page);
      }
      await assertCleanPage(page, rec, con.origin);
    });
  }
});

// The operator's wish of 2026-11-30 (night run 2026-12-09): a sideways drag on the companion turns it
// by its classes alone. What a turn must never cost: a request button moved or held, a press made by the release that
// ends it, anything sent or kept. The page does nothing to stop the click that follows a drag: where Chromium sends
// that click (to the element that holds the pointer) is what keeps a release over a button from pressing it, and these
// two cases guard against that changing.
const sessionKept = (page) => page.evaluate(() => {
  const out = {};
  for (let i = 0; i < sessionStorage.length; i += 1) { const key = sessionStorage.key(i); out[key] = sessionStorage.getItem(key); }
  return out;
});
// The page has stood still for longer than ARM_MS + 20 ms: one reading of the sampler, 600 ms after the last, saw no move.
const stoodStill = (page) => waitFor('the page to stand still', async () => { await sleep(600); return (await holdLog(page)).moves.length === 0; }, { timeout: 30000 });
const centreOf = async (page, selector) => {
  const box = await page.locator(selector).first().boundingBox();
  assert.ok(box && box.width > 0 && box.height > 0, `fixture: ${selector} is laid out`);
  const size = page.viewportSize();
  const at = { x: box.x + box.width / 2, y: box.y + box.height / 2 };
  assert.ok(at.x > 0 && at.y > 0 && at.x < size.width && at.y < size.height, `fixture: the centre of ${selector} is in the window (${JSON.stringify(at)})`);
  return at;
};
const turnOf = (page, selector) => page.evaluate((sel) => {
  const node = document.querySelector(sel);
  const style = getComputedStyle(node);
  return { cls: node.className, rotate: style.rotate, duration: style.transitionDuration, figure: document.getElementById('figure').className };
}, selector);
const postedSince = (rec, since) => rec.requests.slice(since).filter((r) => r.method === 'POST' && !r.url.endsWith('/session')).map((r) => r.url);
const SWAY = '#figure div.sway';
// A release past half a turn turns the companion on
// round, to 360 degrees, and the turn's classes go 320 ms later (the page's SPIN_BACK_MS). the press's .11s rotate
// transition stays on the picture, so unless that write is instant (the page's .spun step) the companion turns a whole
// turn backwards in sight. A recorder of the test's own: the node's class after each write, and at every write that
// leaves it without .spinning, the rotate transitions running on it. getAnimations brings the style up to date first,
// so a transition that the write started is among them without waiting for a frame. turnBackSeen stops it and reads it.
const watchTurnBack = (page, selector) => page.evaluate((sel) => {
  const node = document.querySelector(sel);
  const seen = { trail: [node.className], ran: [] };
  const observer = new MutationObserver(() => {
    seen.trail.push(node.className);
    if (/(?:^| )spinning(?: |$)/.test(node.className)) return;
    node.getAnimations().filter((a) => a.transitionProperty === 'rotate').forEach((a) => {
      seen.ran.push({ cls: node.className, rotate: a.effect.getKeyframes().map((k) => k.rotate), ms: a.effect.getTiming().duration });
    });
  });
  observer.observe(node, { attributes: true, attributeFilter: ['class'] });
  window.__turnBack = { seen, stop: () => observer.disconnect() };
}, selector);
const turnBackSeen = (page) => page.evaluate(() => { window.__turnBack.stop(); return window.__turnBack.seen; });
const trailOf = (seen) => seen.trail.filter((cls, i, all) => i === 0 || cls !== all[i - 1]).join(' > ');

test('the detailed view: a drag turns the companion by its classes and back on release; a release over a request button or over an armed Allow presses nothing; under reduced motion nothing turns; an accepted drawing turns as one image; no request button moves or is held and nothing is sent or kept', { timeout: 240000 }, async () => {
  await withConsole({ steps: { kind: 'animal', level: 5, propose_art: true } }, async ({ host, con, context }) => {
    const { page, rec } = await openPage(context, con.url);
    await waitBoxOpen(page);
    await figureShown(page);
    assert.equal(await page.locator('#view').getAttribute('class'), 'view', 'fixture: the detailed view');
    assert.equal(await sized(page, 1280, 900), 3, 'fixture: three columns');
    await waitFor('the state request to be on', async () => (await page.locator('#q-status').getAttribute('aria-disabled')) === 'false');
    await page.evaluate(SAMPLER, HOLD_MS);
    await stoodStill(page);
    const figureClass = (await turnOf(page, SWAY)).figure;

    // 1. A real drag of 66 px: step 5 (66 lies mid-step, so a pointer position that is rounded gives the same step).
    let since = rec.requests.length;
    let kept = await sessionKept(page);
    const fig = await centreOf(page, '#figure');
    await page.mouse.move(fig.x, fig.y);
    await page.mouse.down();
    await page.mouse.move(fig.x + 66, fig.y, { steps: 6 });
    await waitFor('the sway group at step 5', async () => (await turnOf(page, SWAY)).cls === 'sway spinning spin-5');
    await waitFor('the turn to show', async () => (await turnOf(page, SWAY)).rotate !== 'none');
    assert.equal((await turnOf(page, SWAY)).figure, figureClass, 'the figure\'s own box keeps its class: only its sway group turns');
    await page.mouse.up();
    await waitFor('the sway group back to its own class', async () => (await turnOf(page, SWAY)).cls === 'sway');
    let log = await holdLog(page);
    assert.deepEqual([log.moves, log.bad], [[], []], 'the turn moved no request button and held none');
    assert.deepEqual(postedSince(rec, since), [], 'the drag sent nothing');
    assert.deepEqual(await sessionKept(page), kept, 'and kept nothing');

    // 2. A release over 「いまの状態を教えて」, a request button that sends at once when it is pressed. The drag there
    // passes half a turn, so the release turns the companion on round, and once its turn's classes go it stands at its
    // front at once (watchTurnBack).
    since = rec.requests.length;
    kept = await sessionKept(page);
    const draft = await page.locator('#message').inputValue();
    const status = await centreOf(page, '#q-status');
    await watchTurnBack(page, SWAY);
    await page.mouse.move(fig.x, fig.y);
    await page.mouse.down();
    await page.mouse.move(status.x, status.y, { steps: 12 });
    assert.equal(await page.locator('#q-status').getAttribute('aria-disabled'), 'false', 'fixture: the request button under the pointer could be pressed');
    await page.mouse.up();
    await sleep(1000);
    assert.deepEqual(postedSince(rec, since), [], 'a release over a request button sends nothing');
    assert.equal(await page.locator('#message').inputValue(), draft, 'and places nothing');
    await waitFor('the sway group back to its own class', async () => (await turnOf(page, SWAY)).cls === 'sway');
    assert.deepEqual(await sessionKept(page), kept, 'and kept nothing');
    const back = await turnBackSeen(page);
    assert.ok(back.trail.includes('sway spinning spin-18'), `fixture: the release turned the companion on round (${trailOf(back)})`);
    assert.deepEqual(back.ran, [], 'a turn released on round stands at its front at once: once its classes go, no rotate transition runs');

    // 3. A release over an armed Allow (enableBox turns it on only once ARM_MS has passed, so on means armed).
    await send(page, host, `ASKJSON ${JSON.stringify({ tool: 'Bash', description: 'Show the date', input: { command: 'date', description: 'Show the date' } })}`);
    const asked = await nextRequest(host, 0);
    const allow = cardFor(page, asked.request_id).locator('button.allow');
    await allow.waitFor();
    await waitFor('the Allow to be armed', async () => !(await allow.isDisabled()));
    since = rec.requests.length;
    kept = await sessionKept(page);
    const from = await centreOf(page, '#figure');
    const target = await centreOf(page, `#pending-list article.request button.allow`);
    await page.mouse.move(from.x, from.y);
    await page.mouse.down();
    await page.mouse.move(target.x, target.y, { steps: 12 });
    assert.equal(await allow.isDisabled(), false, 'fixture: the Allow under the pointer was armed');
    await page.mouse.up();
    await sleep(1000);
    assert.deepEqual(postedSince(rec, since), [], 'a release over an armed Allow posts no answer');
    assert.deepEqual(await answersFor(host, asked.request_id), [], 'and the child is answered nothing');
    await waitFor('the sway group back to its own class', async () => (await turnOf(page, SWAY)).cls === 'sway');
    assert.deepEqual(await sessionKept(page), kept, 'and kept nothing');
    await cardFor(page, asked.request_id).locator('button.deny').click();
    const no = await waitFor('the deny to reach the child', async () => (await answersFor(host, asked.request_id))[0]);
    assert.equal(no.response.response.behavior, 'deny', 'the card was live: its Deny answers it');
    await waitBoxOpen(page);

    // 4. The turn is offered only where it happens: the grab hand and the tooltip, and under reduced motion neither, nor
    // any turn. The setting is changed while the page is open, and followed as the pointer comes to the picture.
    const offered = () => page.evaluate(() => {
      const node = document.getElementById('figure'), style = getComputedStyle(node);
      return [style.cursor, style.touchAction, (node.getAttribute('title') || '').includes('ドラッグ')];
    });
    assert.deepEqual(await offered(), ['grab', 'pan-y pinch-zoom', true], 'the grab hand, the sideways drag and the words go together');
    await page.mouse.move(2, 2);
    await page.emulateMedia({ reducedMotion: 'reduce' });
    await painted(page);
    since = rec.requests.length;
    kept = await sessionKept(page);
    const still = await centreOf(page, '#figure');
    await page.mouse.move(still.x, still.y);
    await waitFor('the page to take the offer back', async () => (await offered())[0] !== 'grab');
    assert.deepEqual(await offered(), ['auto', 'auto', false], 'under reduced motion none of the three is there');
    await page.mouse.down();
    await page.mouse.move(still.x + 150, still.y, { steps: 10 });
    await painted(page);
    const held = await turnOf(page, SWAY);
    assert.deepEqual([held.cls, held.rotate, held.duration], ['sway', 'none', '0s'], 'and a drag turns nothing');
    await page.mouse.up();
    await page.mouse.move(2, 2);
    await page.emulateMedia({ reducedMotion: 'no-preference' });
    assert.deepEqual(postedSince(rec, since), [], 'the drag sent nothing');
    assert.deepEqual(await sessionKept(page), kept, 'and kept nothing');

    // 5. An accepted drawing: #art turns as one image, a leftward drag as a rightward one does. 更新 is pressed through
    // the DOM: Playwright's click scrolls its target into view, and 更新 stands at the foot of the left column, so that
    // scroll would take #art out of the window. The 150 px drag passes half a turn: once the turn's classes go, the
    // drawing too stands at its front at once (watchTurnBack).
    await acceptDrawing(host);
    await page.evaluate(() => document.getElementById('status-refresh').click());
    await waitFor('the drawing shown as one image', () => page.evaluate(() => !document.getElementById('art').hidden && document.getElementById('figure').hidden));
    await stoodStill(page);
    since = rec.requests.length;
    kept = await sessionKept(page);
    const art = await centreOf(page, '#art');
    assert.ok(art.x - 150 > 0, `fixture: room for a leftward drag (${art.x})`);
    await watchTurnBack(page, '#art');
    await page.mouse.move(art.x, art.y);
    await page.mouse.down();
    await page.mouse.move(art.x - 150, art.y, { steps: 10 });
    await waitFor('#art at step 12', async () => (await turnOf(page, '#art')).cls === 'creature spinning spin-12');
    await page.mouse.up();
    await waitFor('#art back to its own class', async () => (await turnOf(page, '#art')).cls === 'creature');
    const backArt = await turnBackSeen(page);
    assert.ok(backArt.trail.includes('creature spinning spin-18'), `fixture: the release turned the drawing on round (${trailOf(backArt)})`);
    assert.deepEqual(backArt.ran, [], 'the drawing released on round stands at its front at once too: once its classes go, no rotate transition runs');
    log = await holdLog(page);
    assert.deepEqual([log.moves, log.bad], [[], []], 'the drawing\'s turn moved no request button and held none');
    assert.deepEqual(postedSince(rec, since), [], 'the drag sent nothing');
    assert.deepEqual(await sessionKept(page), kept, 'and kept nothing');
    assert.deepEqual(await page.evaluate(() => [localStorage.length, document.cookie]), [0, ''], 'nothing is stored beyond the tab');
    await assertCleanPage(page, rec, con.origin);
  });
});

test('a drag on the companion in the usual view on a phone (390x844): while the companion turns, the hero held at the window\'s top keeps its scroll sizes, nothing scrolls sideways, and the state request stays on in every frame of the drag', { timeout: 120000 }, async () => {
  await withConsole({ steps: { kind: 'animal', level: 5, propose_art: true }, context: { usual: true } }, async ({ con, context }) => {
    const { page, rec } = await openPage(context, null);
    await page.setViewportSize({ width: 390, height: 844 });
    await page.goto(con.url);
    await waitBoxOpen(page);
    await figureShown(page);
    assert.equal(await page.locator('#view').getAttribute('class'), 'view usual', 'fixture: the usual view');
    await waitFor('the state request to be on', async () => (await page.locator('#q-status').getAttribute('aria-disabled')) === 'false');
    await page.evaluate(SAMPLER, HOLD_MS);
    await stoodStill(page);
    const hero = () => page.evaluate(() => {
      const node = document.getElementById('hero');
      const style = getComputedStyle(node);
      return { scrollHeight: node.scrollHeight, scrollWidth: node.scrollWidth, position: style.position, overflowY: style.overflowY };
    });
    const before = await hero();
    assert.deepEqual([before.position, before.overflowY], ['sticky', 'auto'], 'fixture: the hero is held at the window\'s top, its own scroller');
    const since = rec.requests.length;
    const kept = await sessionKept(page);
    // A recorder of the test's own: whether the state request could be pressed, at every frame of the drag.
    await page.evaluate(() => {
      const node = document.getElementById('q-status');
      window.__spinFrames = [];
      const tick = () => { if (!window.__spinFrames) return; window.__spinFrames.push(node.getAttribute('aria-disabled') === 'true'); requestAnimationFrame(tick); };
      requestAnimationFrame(tick);
    });
    const fig = await centreOf(page, '#figure');
    await page.mouse.move(fig.x, fig.y);
    await page.mouse.down();
    await page.mouse.move(fig.x + 66, fig.y, { steps: 6 });
    await waitFor('the sway group at step 5', async () => (await turnOf(page, SWAY)).cls === 'sway spinning spin-5');
    await waitFor('the turn to show', async () => (await turnOf(page, SWAY)).rotate !== 'none');
    const during = await hero();
    assert.deepEqual([during.scrollHeight, during.scrollWidth], [before.scrollHeight, before.scrollWidth], 'the held hero gains no scroll while the companion turns');
    assert.equal(await noSideways(page), true, 'nothing scrolls sideways');
    await page.mouse.up();
    await waitFor('the sway group back to its own class', async () => (await turnOf(page, SWAY)).cls === 'sway');
    const frames = await page.evaluate(() => { const seen = window.__spinFrames; window.__spinFrames = null; return seen; });
    assert.ok(frames.length > 0, `fixture: the recorder saw the drag (${frames.length} frames)`);
    assert.equal(frames.filter(Boolean).length, 0, `the state request could be pressed in every frame of the drag (${frames.length} frames)`);
    const log = await holdLog(page);
    assert.deepEqual([log.moves, log.bad], [[], []], 'the turn moved no request button and held none');
    assert.deepEqual(postedSince(rec, since), [], 'the drag sent nothing');
    assert.deepEqual(await sessionKept(page), kept, 'and kept nothing');
    await assertCleanPage(page, rec, con.origin);
  });
});
test('a console notice and a Kairomone tool\'s answer are said in plain Japanese before the original, which stays in view', { timeout: 120000 }, async () => {
  await withConsole({}, async ({ host, con, context }) => {
    const { page, rec } = await openPage(context, con.url);
    await waitBoxOpen(page);
    await send(page, host, 'NOECHO');
    const notice = page.locator('#log li.notice', { hasText: 'without echoing the message back' });
    await notice.waitFor();
    const said = await notice.evaluate((li) => {
      const block = li.querySelector('div.plain');
      const original = li.querySelector('.text');
      return { tag: block && block.querySelector('.plain-tag').textContent, sentence: block && block.querySelector('p').textContent,
               before: !!(block && original && (block.compareDocumentPosition(original) & Node.DOCUMENT_POSITION_FOLLOWING)),
               original: original && original.textContent, shown: !!(original && original.getClientRects().length), details: li.querySelectorAll('details').length };
    });
    assert.deepEqual(said, { tag: 'お知らせ', sentence: plainSentence('N17'), before: true,
                             original: 'Claude Code ended a turn without echoing the message back; the console counts that message as answered.', shown: true, details: 0 },
                     'the console\'s notice: お知らせ, the sentence, then the original in view, nothing folded');
    await waitFor('the turn to end', async () => (await turnEnds(page)) === 1);
    await waitBoxOpen(page);
    const error = 'The ledger record could not be confirmed; nothing that depends on it was done';
    const body = JSON.stringify({ success: false, error });
    await send(page, host, `RESULT ${JSON.stringify({ tool: 'mcp__kairos-chain__kairomone_growth', input: { command: 'commit' }, text: body })}`);
    const card = page.locator('#log li.tool', { hasText: error });
    await card.waitFor({ state: 'attached' });
    // Tool cards sit in the turn's work box, closed by default as before; the owner opens it to read them.
    await page.locator('#log li.work', { has: page.locator('li.tool', { hasText: error }) }).locator('details.work-box > summary').click();
    await card.waitFor();
    const shown = await card.evaluate((li) => {
      const block = li.querySelector('div.plain');
      const pre = li.querySelector('.tool-result pre');
      return { tag: block && block.querySelector('.plain-tag').textContent, badges: Array.from(li.querySelectorAll('.badge')).map((b) => b.textContent),
               before: !!(block && pre && (block.compareDocumentPosition(pre) & Node.DOCUMENT_POSITION_FOLLOWING)),
               original: pre && pre.textContent, pres: li.querySelectorAll('.tool-result pre').length };
    });
    assert.deepEqual(shown, { tag: '記録を確かめてください', badges: ['要確認'], before: true, original: body, pres: 1 },
                     'a written-pending answer: its tag, the card\'s badges as before, then the original');
    await assertCleanPage(page, rec, con.origin);
  });
});

// --- implementation review round 1 (design memo, last section "Implementation review round 1 (2026-11-26): the rules
// now in force", R7-R9, read with Inv 8 and §6) ---
// Written from those rules, not from the page.

// Makes the host's one Kairomone under the display name held in a file (kairomone_init takes at most 256 bytes) and
// leaves one drawing waiting.
const NAMED_RB = String.raw`
core, pkg, data, name_file = ARGV
$LOAD_PATH.unshift(core)
$LOAD_PATH.unshift(File.join(pkg, 'lib'))
require 'kairomone'
KairosMcp.data_dir = data
name = File.read(name_file, encoding: 'UTF-8')
Kairomone::Instance.new(host_root: data, bind: false).init(kairomone_id: 'console_dot', display_name: name)
store = Kairomone::Instance.new(host_root: data, kairomone: 'console_dot')
abort("fixture: the name kept is #{store.name.bytesize} bytes, not the #{name.bytesize} given") unless store.name == name
store.propose_art(svg: Kairomone::Art::EGG.sub('Kairomone egg', 'A first drawing'), form: 'A small round fox')
`;
// Leaves COUNT more drawings waiting, each its own file (titled "Drawing <n>", n from START).
const PROPOSE_RB = String.raw`
core, pkg, data, count, start = ARGV
$LOAD_PATH.unshift(core)
$LOAD_PATH.unshift(File.join(pkg, 'lib'))
require 'kairomone'
KairosMcp.data_dir = data
store = Kairomone::Instance.new(host_root: data, kairomone: 'console_dot')
Integer(count).times do |n|
  store.propose_art(svg: Kairomone::Art::EGG.sub('Kairomone egg', "Drawing #{Integer(start) + n}"), form: 'A small round fox')
end
`;
async function rubyStep(host, name, source, args) {
  const script = path.join(host.root, name);
  await fs.writeFile(script, source);
  return run(RUBY, [script, CORE_LIB, PACKAGE, host.data, ...args]);
}
// A port nothing listens on now, for a console started twice on the same --port.
const freePort = () => new Promise((resolve, reject) => {
  const server = http.createServer();
  server.on('error', reject);
  server.listen(0, '127.0.0.1', () => { const { port } = server.address(); server.close(() => resolve(port)); });
});
// Chooses in the wardrobe by the word §6 gives the choice (なし, 花, 星, リボン, 鈴, こけ, もも, そら).
async function pickWear(page, group, word) {
  await page.locator(`#${group} label`, { hasText: word }).locator('input[type=radio]').evaluate((input) => input.click());
  await painted(page);
}
// => the computed display of the worn flower's image, or 'absent' when the figure has none.
const flowerDisplay = (page) => page.evaluate((uri) => {
  const img = Array.from(document.querySelectorAll('#figure img.wear')).find((i) => i.getAttribute('src') === uri);
  return img ? getComputedStyle(img).display : 'absent';
}, dataUri(path.join(STARTERS, 'shared', 'wear', 'head-flower.svg')));
const flowerShown = async (page) => !['none', 'absent'].includes(await flowerDisplay(page));
// => every look this tab keeps, as [key, value] pairs.
const keptLooks = (page) => page.evaluate(() => {
  const found = [];
  for (let i = 0; i < sessionStorage.length; i += 1) {
    const key = sessionStorage.key(i);
    if (key.startsWith('kairomone-wear:')) found.push([key, JSON.parse(sessionStorage.getItem(key))]);
  }
  return found.sort();
});

// R7: the two name headings show at most two lines, so a display name of 256 bytes cannot push what waits for the
// owner out of the first screen (Inv 8); the full name stays in #send-to, the switcher's option and the reply headers.
const LONG_NAMES = [
  ['ASCII without spaces', 'MossLanternFox_'.repeat(18).slice(0, 256)],
  ['Japanese', `${'苔の庭で静かに学ぶ小さな狐と春を待つ灯りの番人'.repeat(4).slice(0, 85)}2`],
];
// => how many lines tall a heading is: its content box over its line height.
const linesTall = (page, id) => page.evaluate((nodeId) => {
  const node = document.getElementById(nodeId);
  const style = getComputedStyle(node);
  const box = node.getBoundingClientRect();
  let line = parseFloat(style.lineHeight);
  if (!Number.isFinite(line)) line = parseFloat(style.fontSize) * 1.2;
  const inner = box.height - ['paddingTop', 'paddingBottom', 'borderTopWidth', 'borderBottomWidth'].reduce((sum, key) => sum + parseFloat(style[key]), 0);
  return { lines: Math.round((inner / line) * 100) / 100, height: Math.round(box.height * 10) / 10, line, shown: box.width > 0 && box.height > 0 };
}, id);

test('a display name of 256 bytes, ASCII without spaces and Japanese: each name heading is at most two lines, what waits is in the first screen at every phone size, nothing scrolls sideways, and the full name stays in the page', { timeout: 300000 }, async () => {
  for (const [label, name] of LONG_NAMES) {
    assert.equal(Buffer.byteLength(name, 'utf8'), 256, `fixture: the ${label} name is exactly 256 bytes`);
    assert.doesNotMatch(name, /\s/, `fixture: the ${label} name has no space`);
    const prepare = async (host) => {
      const file = path.join(host.root, 'name.txt');
      await fs.writeFile(file, name);
      await rubyStep(host, 'named.rb', NAMED_RB, [file]);
    };
    await withConsole({ init: false, prepare }, async ({ host, con, context }) => {
      const { page, rec } = await openPage(context, null);
      await page.setViewportSize({ width: 360, height: 640 });
      await page.goto(con.url);
      await waitBoxOpen(page);
      await waitFor('the status', async () => (await page.locator('#kairomone-id').textContent()) === 'console_dot');
      await waitFor('the waiting note', () => page.evaluate(() => !document.getElementById('wait-note').hidden));
      for (const [width, height] of PHONES) {
        assert.equal(await sized(page, width, height), 1, `one column at ${width}x${height}`);
        await page.evaluate(() => window.scrollTo(0, 0));
        await painted(page);
        for (const id of ['kairomone-name', 'st-name']) {
          const tall = await linesTall(page, id);
          assert.ok(tall.shown && Math.round(tall.lines) >= 1 && Math.round(tall.lines) <= 2,
            `#${id} is at most two lines tall with the ${label} name at ${width}x${height}: ${JSON.stringify(tall)}`);
        }
        const note = await page.evaluate(() => {
          const node = document.getElementById('wait-note');
          const r = node.getBoundingClientRect();
          return { hidden: node.hidden, top: Math.round(r.top * 10) / 10, bottom: Math.round(r.bottom * 10) / 10, height: Math.round(r.height), screen: innerHeight };
        });
        assert.ok(!note.hidden && note.height > 0 && note.top >= 0 && note.bottom <= note.screen,
          `what waits is said in the first screen with the ${label} name at ${width}x${height}: ${JSON.stringify(note)}`);
        assert.equal(await noSideways(page), true, `no sideways scroll with the ${label} name at ${width}x${height}`);
      }
      assert.ok((await page.locator('#send-to').textContent()).includes(`${name}（console_dot）`), `the full ${label} name stays in the line naming whom a message is for`);
      assert.ok((await page.locator('#kairomone-select option').allTextContents()).some((text) => text.includes(name)), `the full ${label} name stays in the switcher's option`);
      await send(page, host, 'PLAIN こんにちは');
      await waitFor('the owner message', async () => (await page.locator('#log li.msg.owner .to').count()) === 1);
      assert.equal(await page.locator('#log li.msg.owner .to').textContent(), `宛先: ${name}（console_dot）`, `the full ${label} name stays in the reply header`);
      await assertCleanPage(page, rec, con.origin);
    });
  }
});

// R7: the written_pending tag's class is check, never pending, which is the held permission box's (200 px tall on wide
// windows, fixed to the window's bottom in one column).
test('a written-pending tag takes the class check, never the held box\'s pending: on a wide window and on a phone it is small, in the flow and inside its card', { timeout: 120000 }, async () => {
  await withConsole({}, async ({ host, con, context }) => {
    const { page, rec } = await openPage(context, null);
    await page.setViewportSize({ width: 1440, height: 900 });
    await page.goto(con.url);
    await waitBoxOpen(page);
    // Written-pending by structure (§8): the flags decide it, whatever the text says.
    const marker = 'stopped before its record was read back';
    const body = JSON.stringify({ success: false, error: `The growth step ${marker}`, pending: true });
    await send(page, host, `RESULT ${JSON.stringify({ tool: 'mcp__kairos-chain__kairomone_growth', input: { command: 'commit' }, text: body })}`);
    const card = page.locator('#log li.tool', { hasText: marker });
    await card.waitFor({ state: 'attached' });
    await page.locator('#log li.work', { has: page.locator('li.tool', { hasText: marker }) }).locator('details.work-box > summary').click();
    await card.waitFor();
    const tag = await card.evaluate((li) => {
      const node = li.querySelector('div.plain span.plain-tag');
      return node && { text: node.textContent, classes: node.className.split(/\s+/).filter(Boolean) };
    });
    assert.ok(tag, 'the written-pending answer has its plain block and tag');
    assert.equal(tag.text, '記録を確かめてください');
    assert.ok(tag.classes.includes('check'), `the tag has the class check: "${tag.classes.join(' ')}"`);
    assert.ok(!tag.classes.includes('pending'), `the tag never has the held box's class pending: "${tag.classes.join(' ')}"`);
    for (const [width, height, columns] of [[1440, 900, 3], [360, 640, 1]]) {
      assert.equal(await sized(page, width, height), columns, `${columns} column(s) at ${width}x${height}`);
      await card.scrollIntoViewIfNeeded();
      await painted(page);
      const geo = await card.evaluate((li) => {
        const node = li.querySelector('div.plain span.plain-tag');
        const t = node.getBoundingClientRect();
        const c = li.getBoundingClientRect();
        const round = (r) => [r.left, r.top, r.width, r.height].map((v) => Math.round(v * 10) / 10);
        return { position: getComputedStyle(node).position, height: t.height, tag: round(t), card: round(c),
                 inside: t.left >= c.left - 0.5 && t.right <= c.right + 0.5 && t.top >= c.top - 0.5 && t.bottom <= c.bottom + 0.5 };
      });
      assert.notEqual(geo.position, 'fixed', `the tag is not fixed to the window at ${width}x${height}`);
      assert.ok(geo.height > 0 && geo.height < 40, `the tag is under 40 px tall at ${width}x${height}: ${JSON.stringify(geo)}`);
      assert.ok(geo.inside, `the tag lies inside its card at ${width}x${height}: ${JSON.stringify(geo)}`);
    }
    await assertCleanPage(page, rec, con.origin);
  });
});

// R9: もも is sepia(1) hue-rotate(-54deg) saturate(2.2) brightness(.95) on the wear images (outline #b26168 and fill
// #f2c3cb, as measured in Chromium); §6: a colour is on the wear images only, never on the body; §5.5 rule 5: wear is
// drawn in moss tones, fill #b8cb9d and outline #54714d.
const MOSS_FILL = [0xb8, 0xcb, 0x9d];
const MOSS_LINE = [0x54, 0x71, 0x4d];
const PEACH_FILTER = ['sepia', 1, 'hue-rotate', -54, 'saturate', 2.2, 'brightness', 0.95];
const filterParts = (value) => [...String(value).matchAll(/([a-z-]+)\(\s*(-?[\d.]+)/g)].flatMap((m) => [m[1], Number(m[2])]);
const { inflateSync } = createRequire(import.meta.url)('node:zlib');
// A PNG as Playwright takes it (8-bit RGB or RGBA, not interlaced) => its size and the [r, g, b] at a pixel.
function decodePng(png) {
  assert.equal(png.toString('latin1', 1, 4), 'PNG', 'a PNG picture');
  let at = 8, width = 0, height = 0, depth = 0, type = 0, interlace = 0;
  const parts = [];
  while (at < png.length) {
    const length = png.readUInt32BE(at);
    const kind = png.toString('latin1', at + 4, at + 8);
    const data = png.subarray(at + 8, at + 8 + length);
    if (kind === 'IHDR') { width = data.readUInt32BE(0); height = data.readUInt32BE(4); depth = data[8]; type = data[9]; interlace = data[12]; }
    else if (kind === 'IDAT') parts.push(data);
    else if (kind === 'IEND') break;
    at += 12 + length;
  }
  assert.ok(depth === 8 && (type === 2 || type === 6) && interlace === 0, `a picture this reader takes (depth ${depth}, colour type ${type}, interlace ${interlace})`);
  const bpp = type === 6 ? 4 : 3, stride = width * bpp, raw = inflateSync(Buffer.concat(parts)), out = Buffer.alloc(stride * height);
  for (let y = 0; y < height; y += 1) {
    const filter = raw[y * (stride + 1)], from = y * (stride + 1) + 1, row = y * stride;
    for (let x = 0; x < stride; x += 1) {
      const left = x >= bpp ? out[row + x - bpp] : 0, up = y ? out[row - stride + x] : 0, corner = x >= bpp && y ? out[row - stride + x - bpp] : 0;
      let add = 0;
      if (filter === 1) add = left;
      else if (filter === 2) add = up;
      else if (filter === 3) add = (left + up) >> 1;
      else if (filter === 4) {
        const p = left + up - corner, pa = Math.abs(p - left), pb = Math.abs(p - up), pc = Math.abs(p - corner);
        add = pa <= pb && pa <= pc ? left : pb <= pc ? up : corner;
      } else if (filter !== 0) throw new Error(`PNG row filter ${filter}`);
      out[row + x] = (raw[from + x] + add) & 255;
    }
  }
  return { width, height, pixel: (x, y) => { const i = y * stride + x * bpp; return [out[i], out[i + 1], out[i + 2]]; } };
}

test('もも colours the worn items pink: the wear images take R9\'s filter and the body none, and their fill and outline on the screen are pink, not brown', { timeout: 150000 }, async () => {
  await withConsole({ steps: { kind: 'animal', level: 5 }, context: { deviceScaleFactor: 2 } }, async ({ con, context }) => {
    const { page, rec } = await openPage(context, con.url);
    await waitBoxOpen(page);
    await figureShown(page);
    // The figure stands still (the owner's reduced motion), so three pictures of it line up pixel for pixel.
    await page.emulateMedia({ reducedMotion: 'reduce' });
    await page.locator('#wardrobe > summary').click();
    const picture = async () => {
      await painted(page);
      return decodePng(await page.locator('#figure').screenshot({ animations: 'disabled' }));
    };
    const bare = await picture();
    await pickWear(page, 'wear-head', '花');
    await pickWear(page, 'wear-neck', 'リボン');
    const moss = await picture();
    await pickWear(page, 'wear-tint', 'もも');
    const images = await page.evaluate(() => Array.from(document.querySelectorAll('#figure img')).map((img) => ({
      wear: img.classList.contains('wear'), shown: !img.hidden && getComputedStyle(img).display !== 'none', filter: getComputedStyle(img).filter,
    })));
    const worn = images.filter((i) => i.wear && i.shown);
    assert.equal(worn.length, 2, `fixture: the flower and the ribbon are worn (${JSON.stringify(images)})`);
    for (const image of worn) assert.deepEqual(filterParts(image.filter), PEACH_FILTER, `a worn item in もも takes R9's filter, not "${image.filter}"`);
    assert.deepEqual(images.filter((i) => !i.wear).map((i) => i.filter).filter((f) => f !== 'none'), [], 'the body\'s layers take no filter');
    const peach = await picture();
    assert.deepEqual([moss.width, moss.height, peach.width, peach.height], [bare.width, bare.height, bare.width, bare.height], 'fixture: three pictures of one size');
    // A worn item's pixels are those that wearing it changed; in moss its fill and outline are the drawing's own colours.
    const near = (p, q, tolerance) => p.every((v, i) => Math.abs(v - q[i]) <= tolerance);
    const fill = [];
    const line = [];
    for (let y = 0; y < bare.height; y += 1) {
      for (let x = 0; x < bare.width; x += 1) {
        const under = bare.pixel(x, y);
        const mossy = moss.pixel(x, y);
        if (near(under, mossy, 8)) continue;
        if (near(mossy, MOSS_FILL, 6)) fill.push(peach.pixel(x, y));
        else if (near(mossy, MOSS_LINE, 6)) line.push(peach.pixel(x, y));
      }
    }
    assert.ok(fill.length >= 20 && line.length >= 20, `fixture: the worn items' fill and outline are found on the screen (${fill.length} fill, ${line.length} outline pixels)`);
    const median = (list) => [0, 1, 2].map((c) => list.map((p) => p[c]).sort((a, b) => a - b)[Math.floor(list.length / 2)]);
    for (const [part, list] of [['fill', fill], ['outline', line]]) {
      const [r, g, b] = median(list);
      assert.ok(r > g && r > b, `the ${part} in もも is pinkish, red above green and blue: rgb(${r}, ${g}, ${b}) from ${list.length} pixels`);
      // R9's measured もも, fill #f2c3cb and outline #b26168, both have blue above green; a brown has green above blue.
      assert.ok(b >= g, `the ${part} in もも leans to rose, not to brown (blue at least green): rgb(${r}, ${g}, ${b})`);
    }
    await assertCleanPage(page, rec, con.origin);
  });
});

// R7 and §6: a reload that reuses the kept session keeps the looks; a session this tab gets through a fresh bootstrap
// starts with no look, every kairomone-wear: key removed before the first status is read.
test('a look survives a reload in the same tab, and a fresh address of the same console opened in that tab starts with no look', { timeout: 150000 }, async () => {
  await withConsole({ steps: { kind: 'animal', level: 5 } }, async ({ con, context }) => {
    const { page, rec } = await openPage(context, con.url);
    await waitBoxOpen(page);
    await figureShown(page);
    await page.locator('#wardrobe > summary').click();
    await pickWear(page, 'wear-head', '花');
    await waitFor('the flower to show', () => flowerShown(page));
    await page.reload();
    await waitBoxOpen(page);
    await figureShown(page);
    await waitFor('the look after a reload', () => flowerShown(page));
    assert.deepEqual(await keptLooks(page), [['kairomone-wear:console_dot', { v: 1, head: 'flower', neck: 'none', tint: 'moss' }]], 'a reload in the same tab keeps the look');
    // A look kept for another individual in this tab, as one the owner switched to would leave.
    await page.evaluate(() => sessionStorage.setItem('kairomone-wear:another_one', JSON.stringify({ v: 1, head: 'star', neck: 'none', tint: 'sky' })));
    con.pressEnter();
    const fresh = await waitFor('a fresh URL handed to the opener', () => con.urls()[1]);
    await page.goto(fresh.url);
    await waitFor('the fresh bootstrap to be exchanged', () => rec.requests.some((r) => r.bootstrap === fresh.bootstrap));
    await waitBoxOpen(page);
    await figureShown(page);
    await waitFor('the fresh session to show no look', async () => (await flowerDisplay(page)) === 'none');
    assert.deepEqual(await keptLooks(page), [], 'a fresh session in this tab keeps no look, for any individual');
    assert.equal(await page.locator('#wear-head label', { hasText: 'なし' }).locator('input[type=radio]').isChecked(), true, 'the head choice is back at なし');
    await assertCleanPage(page, rec, con.origin);
  });
});

// R7: "The caption is unchanged and now true on an explicit --port": the restart Codex named (medium 4).
test('a console started again on the same --port: its fresh address opened in the same tab starts with no look', { timeout: 180000 }, async () => {
  const port = await freePort();
  await withConsole({ steps: { kind: 'animal', level: 5 }, args: ['--port', String(port)] }, async ({ host, con, context }) => {
    assert.equal(con.port, port, 'fixture: the console listens on the port it was given');
    const { page, rec } = await openPage(context, con.url);
    await waitBoxOpen(page);
    await figureShown(page);
    await page.locator('#wardrobe > summary').click();
    await pickWear(page, 'wear-head', '花');
    await waitFor('the flower to show', () => flowerShown(page));
    assert.deepEqual(await keptLooks(page), [['kairomone-wear:console_dot', { v: 1, head: 'flower', neck: 'none', tint: 'moss' }]], 'fixture: the look is kept');
    await stopConsole(con);
    const again = await startConsole(host, ['--ask', '--port', String(port)]);
    assert.equal(again.origin, con.origin, 'fixture: the console started again has the same origin');
    await page.goto(again.url);
    await waitFor('the new console\'s bootstrap to be exchanged', () => rec.requests.some((r) => r.bootstrap === again.bootstrap));
    await waitBoxOpen(page);
    await figureShown(page);
    await waitFor('no look for the new console\'s session', async () => (await flowerDisplay(page)) === 'none');
    assert.deepEqual(await keptLooks(page), [], 'the look of the console that ended is gone');
    await assertCleanPage(page, rec, con.origin);
  });
});

// R7: art_page sends waiting_more when a drawing that passes the check waits beyond the newest three; the page then
// says the drawing count as a floor (the hero line 「絵 3 以上」, the 案 button 「案 N 以上」) and the wait card says
// that only the newest three are listed. With waiting_more false nothing changes.
test('more drawings waiting than the newest three: the hero line and the 案 button say 以上, and the wait card says only the newest are listed', { timeout: 150000 }, async () => {
  await withConsole({ prepare: (host) => rubyStep(host, 'propose.rb', PROPOSE_RB, ['3', '1']) }, async ({ host, con, context }) => {
    const { page, rec } = await openPage(context, null);
    await page.setViewportSize({ width: 390, height: 844 });
    await page.goto(con.url);
    await waitBoxOpen(page);
    await waitFor('the waiting note', () => page.evaluate(() => !document.getElementById('wait-note').hidden));
    const said = () => page.evaluate(() => {
      const items = Array.from(document.querySelectorAll('#wait-list > li'));
      return { note: document.getElementById('wait-note').textContent, button: document.querySelector('header button.jump[data-jump="wait"]').textContent,
               drawings: items.filter((li) => li.querySelector('img')).length, more: items.map((li) => li.textContent).filter((t) => t.startsWith('ほかにも')) };
    });
    assert.deepEqual(await said(), { note: '返事を待っている案: 絵が 3 件', button: '案 3', drawings: 3, more: [] },
                     'exactly three waiting: the count is the total, with no floor');
    await rubyStep(host, 'propose.rb', PROPOSE_RB, ['1', '4']);
    await page.click('#status-refresh');
    await waitFor('the status after the fourth drawing', async () => (await said()).note !== '返事を待っている案: 絵が 3 件', { timeout: 10000 }).catch(() => null);
    assert.deepEqual(await said(), { note: '返事を待っている案: 絵が 3 件以上', button: '案 3 以上', drawings: 3,
                                     more: ['ほかにも待っている絵の案があります（ここには新しいものから 3 枚だけを出しています）。'] },
                     'four waiting, three listed: the hero line and the 案 button say 以上, and the card says only the newest three are listed');
    await assertCleanPage(page, rec, con.origin);
  });
});

// R8: child_started names the one MCP server the child runs (.mcp.json), and the page reads a Kairomone tool's
// success:false body only when the name's server part equals it. Here .mcp.json names a server other than the
// harness's usual kairos-chain, so a page bound to a fixed name would fail one way or the other.
test('a Kairomone tool\'s answer is read only when its server is the console\'s own, the one child_started names', { timeout: 150000 }, async () => {
  const own = 'kc-own_2';
  const prepare = (host) => fs.writeFile(path.join(host.project, '.mcp.json'),
    JSON.stringify({ mcpServers: { [own]: { command: 'kairos-chain', args: ['--data-dir', host.data] } } }));
  await withConsole({ prepare }, async ({ host, con, context }) => {
    const { page, rec } = await openPage(context, null);
    const started = [];
    page.on('response', async (res) => {
      if (new URL(res.url()).pathname !== '/events') return;
      try { started.push(...((await res.json()).events || []).filter((e) => e.kind === 'child_started')); } catch { /* a poll cut short */ }
    });
    await page.goto(con.url);
    await waitBoxOpen(page);
    const named = await waitFor('the child start event', () => started[0]);
    assert.equal(named.mcp_server, own, 'child_started names the server .mcp.json runs');
    const error = 'The ledger record could not be confirmed; nothing that depends on it was done';
    const bodies = {};
    for (const [index, server] of ['kairos-chain', own].entries()) {
      bodies[server] = JSON.stringify({ success: false, error, server });
      await waitBoxOpen(page);
      await send(page, host, `RESULT ${JSON.stringify({ tool: `mcp__${server}__kairomone_growth`, input: { command: 'commit' }, text: bodies[server] })}`);
      await page.locator('#log li.tool', { hasText: bodies[server] }).waitFor({ state: 'attached' });
      await waitFor('the turn to end', async () => (await turnEnds(page)) === index + 1);
    }
    const read = (body) => page.locator('#log li.tool', { hasText: body }).evaluate((li) => {
      const block = li.querySelector('div.plain');
      return { blocks: li.querySelectorAll('div.plain').length, tag: block && block.querySelector('.plain-tag').textContent,
               sentence: block && block.querySelector('p').textContent, badges: Array.from(li.querySelectorAll('.badge')).map((b) => b.textContent),
               original: (li.querySelector('.tool-result pre') || {}).textContent };
    });
    assert.deepEqual(await read(bodies['kairos-chain']), { blocks: 0, tag: null, sentence: null, badges: ['要確認'], original: bodies['kairos-chain'] },
                     'a Kairomone tool of another server: its answer is not read, and the card is as it was before translation');
    assert.deepEqual(await read(bodies[own]), { blocks: 1, tag: '記録を確かめてください', sentence: plainSentence('P1'), badges: ['要確認'], original: bodies[own] },
                     'a Kairomone tool of the console\'s own server: its answer is said in plain Japanese');
    await assertCleanPage(page, rec, con.origin);
  });
});

// R11 (the memo's last section, "Implementation review round 2"): a stop with no answer is not a stop. The page's /stop
// request is cut off before it reaches the console (its fetch rejects, as when no answer comes), so the console runs on:
// the page does not end, says in view that the stop got no answer, and leaves Stop available. A stop that reaches the
// console afterwards ends the console, and then the page.
test('a stop whose request gets no answer does not end the page, and Stop stays available (R11)', { timeout: 150000 }, async () => {
  const UNANSWERED = '停止の頼みに返事がありませんでした。コンソールが止まったかどうかは分かりません。上の接続の表示を確かめてください。';
  await withConsole({}, async ({ host, con, context }) => {
    const { page, rec } = await openPage(context, con.url);
    await waitBoxOpen(page);
    await page.route('**/stop', (route) => route.abort('failed'));
    rec.answers.push('accept');
    await page.click('#stop');
    const line = page.getByText(UNANSWERED, { exact: true });
    await waitFor('the line about the stop that got no answer', () => line.isVisible());
    await sleep(1500); // time for a wrong ending to show
    assert.notEqual(await page.locator('#conn').textContent(), 'コンソールは停止しました', 'the connection line does not say the console stopped');
    assert.doesNotMatch(await page.locator('#gate').textContent(), /停止しました/, 'nor does the gate');
    assert.equal(await page.locator('#gate').isVisible(), false, 'the gate is not shown');
    assert.equal(await page.locator('#stop').isDisabled(), false, 'Stop stays available');
    assert.equal(await line.isVisible(), true, 'the line stays in view');
    assert.equal(con.alive(), true, 'fixture: the console never saw the stop');
    await waitBoxOpen(page);
    await send(page, host, 'PLAIN still live');
    await page.unroute('**/stop');
    rec.answers.push('accept');
    await page.click('#stop');
    await waitFor('the console to end', () => !con.alive(), { timeout: 30000 });
    await waitFor('the page to report the end', async () => (await page.locator('#conn').textContent()) === 'コンソールは停止しました', { timeout: 20000 });
    await assertCleanPage(page, rec, con.origin);
  });
});

// R11: a mode word is a non-empty string, and N12 offers a recovery the owner can take. The fake answers the console's
// first mode request with an empty word, and reports it on its status line too: no mode is reported, N12 is said, and
// the switch, disabled until a mode is known, stays so, which is why N12 names the restart.
test('an empty mode word in Claude Code\'s first answer reports no mode, N12 names the restart, and the switch stays off (R11)', { timeout: 120000 }, async () => {
  const N12 = 'Claude Code did not confirm the mode change; choose the mode again.';
  const SAYS = '確認あり／確認なしの切り替えを Claude Code が受け付けたかどうか、確かめられませんでした。いまのモードは確かめられていません。' +
               'スイッチが押せるときは、もう一度選んでください。押せないときは、コンソールを止めて起動し直してください。それまでメッセージは送れません。';
  await withConsole({ prepare: (host) => setFlag(host, 'echo_word_1', '') }, async ({ host, con, context }) => {
    const { page, rec } = await openPage(context, con.url);
    const notice = page.locator('#log li.notice', { hasText: N12 });
    await notice.waitFor({ state: 'attached', timeout: 20000 });
    assert.equal(await notice.locator('div.plain p').first().textContent(), SAYS, 'N12 as R11 gives it');
    await sleep(1500); // the fake's status line with the empty word follows its answer
    assert.equal((await badge(page)).text, UNKNOWN, 'no mode is reported');
    assert.equal(await page.locator('#auto-switch').isDisabled(), true, 'no mode is known, so the switch cannot be pressed');
    assert.equal(await boxOpen(page), false, 'nothing can be sent');
    assert.deepEqual((await logTexts(page)).filter((t) => t.includes('モード: ')), [], 'no mode line in the log');
    assert.deepEqual(await modeRequests(host), ['manual'], 'fixture: the console asked once, for the asking mode');
    await assertCleanPage(page, rec, con.origin);
  });
});

// --- implementation review round 3 (design memo, last section "Implementation review round 3 (2026-11-26): R12, the
// rules added", read with Inv 8) ---
// Written from those rules, not from the page.

// Inv 8 with R12's question: a display name of 256 bytes together with an accepted drawing whose form is 80 bytes of
// wide characters (art.rb:15 caps a form at 80 bytes, and #st-form has no line cap), one drawing waiting. The form is
// the longest an 80-byte form of wide characters can be: 24 of three bytes and 2 of four, 26 characters.
const FORM80 = '苔むす庭で春の灯りを守る小さな狐の姿になりました𠮷𩸽';
// Makes the host's one Kairomone under the display name held in a file, proposes a drawing with the form held in a
// second file and accepts it, then leaves one more drawing waiting. A drawing waits only when it answers a later
// milestone than the one shown, so the level is raised to 10 (by distinct L1 entries, as SETUP_RB does) first.
const ACCEPTED_FORM_RB = String.raw`
core, pkg, data, name_file, form_file = ARGV
$LOAD_PATH.unshift(core)
$LOAD_PATH.unshift(File.join(pkg, 'lib'))
require 'kairomone'
KairosMcp.data_dir = data
name = File.read(name_file, encoding: 'UTF-8')
form = File.read(form_file, encoding: 'UTF-8')
Kairomone::Instance.new(host_root: data, bind: false).init(kairomone_id: 'console_dot', display_name: name)
store = Kairomone::Instance.new(host_root: data, kairomone: 'console_dot')
abort("fixture: the name kept is #{store.name.bytesize} bytes, not the #{name.bytesize} given") unless store.name == name
drawn = store.propose_art(svg: Kairomone::Art::EGG.sub('Kairomone egg', 'The accepted drawing'), form: form)
abort("fixture: the form kept is #{drawn[:form].bytesize} bytes, not the #{form.bytesize} given") unless drawn[:form] == form
store.accept_art(proposal: drawn[:proposal])
n = 0
n += 1 while store.progression_status[:level] < 10 && store.create_knowledge(id: "seed_#{n}", title: "Seed #{n}", content: "Distinct seed #{n}")
abort("fixture: level 10 not reached") if store.progression_status[:level] < 10
store.propose_art(svg: Kairomone::Art::EGG.sub('Kairomone egg', 'A waiting drawing'), form: 'A small round fox')
`;

test('R12, Inv 8: a display name of 256 bytes and an accepted drawing whose form is 80 bytes of wide characters, one drawing waiting: what waits is said inside the first screen at every phone size', { timeout: 300000 }, async () => {
  assert.equal(Buffer.byteLength(FORM80, 'utf8'), 80, 'fixture: the form is exactly 80 bytes');
  assert.equal([...FORM80].length, 26, 'fixture: of 26 characters');
  assert.ok([...FORM80].every((c) => /[぀-ヿ一-鿿\u{20000}-\u{2fa1f}]/u.test(c)), 'fixture: every one of them wide (kana and CJK ideographs)');
  const measured = [];
  for (const [label, name] of LONG_NAMES) {
    const prepare = async (host) => {
      const nameFile = path.join(host.root, 'name.txt');
      const formFile = path.join(host.root, 'form.txt');
      await fs.writeFile(nameFile, name);
      await fs.writeFile(formFile, FORM80);
      await rubyStep(host, 'accepted_form.rb', ACCEPTED_FORM_RB, [nameFile, formFile]);
    };
    await withConsole({ init: false, prepare }, async ({ con, context }) => {
      const { page, rec } = await openPage(context, null);
      await page.setViewportSize({ width: 360, height: 640 });
      await page.goto(con.url);
      await waitBoxOpen(page);
      await waitFor('the status', async () => (await page.locator('#kairomone-id').textContent()) === 'console_dot');
      await waitFor('the waiting note', () => page.evaluate(() => !document.getElementById('wait-note').hidden));
      await waitFor('the accepted drawing\'s form', async () => (await page.locator('#st-form').textContent()) === `いまの姿: ${FORM80}`);
      for (const [width, height] of PHONES) {
        assert.equal(await sized(page, width, height), 1, `one column at ${width}x${height}`);
        await page.evaluate(() => window.scrollTo(0, 0));
        await painted(page);
        const at = await page.evaluate(() => {
          const box = (id) => {
            const r = document.getElementById(id).getBoundingClientRect();
            return { top: Math.round(r.top * 10) / 10, bottom: Math.round(r.bottom * 10) / 10, height: Math.round(r.height * 10) / 10 };
          };
          const note = document.getElementById('wait-note');
          return { note: box('wait-note'), noteShown: !note.hidden, said: note.textContent, form: box('st-form'), name: box('st-name'), screen: innerHeight };
        });
        measured.push({ label, size: `${width}x${height}`, ...at });
        assert.equal(await noSideways(page), true, `no sideways scroll with the ${label} name and the long form at ${width}x${height}`);
      }
      await assertCleanPage(page, rec, con.origin);
    });
  }
  for (const m of measured) {
    assert.ok(m.noteShown && m.note.height > 0 && m.note.top >= 0 && m.note.bottom <= m.screen,
      `what waits is said in the first screen with the ${m.label} name and the 80-byte form at ${m.size}: ${JSON.stringify(m)}`);
    assert.equal(m.said, '返事を待っている案: 絵が 1 件', `the note counts the one drawing waiting at ${m.size}`);
  }
});

// R12: nothing read is unknown, not none. The wait card's markup says 「未確認」 until the first status answer: while
// that answer is held back, and on a page whose session exchange fails (a spent bootstrap, an exchange cut off), which
// never reads a status.
test('R12: the wait card says 「未確認」 before the first status answer, and on a page whose session exchange fails', { timeout: 150000 }, async () => {
  const items = (page) => page.evaluate(() => Array.from(document.querySelectorAll('#wait-list > li')).map((li) => li.textContent));
  const statusReads = (rec) => rec.requests.filter((r) => new URL(r.url).pathname === '/status');
  await withConsole({}, async ({ con, context }) => {
    const { page, rec } = await openPage(context, null);
    const held = [];
    let holding = true;
    await page.route((url) => url.pathname === '/status', (route) => (holding ? held.push(route) : route.continue()));
    await page.goto(con.url);
    await waitFor('the first status request', () => held.length > 0);
    assert.ok(rec.requests.some((r) => r.method === 'POST' && new URL(r.url).pathname === '/session'), 'fixture: the bootstrap was exchanged');
    assert.deepEqual(await items(page), ['未確認'], 'before the first status answer the wait card says 「未確認」, and only that');
    holding = false;
    for (const route of held) await route.continue();
    await waitFor('the first status answer', async () => !(await items(page)).includes('未確認'));
    const others = [];
    try {
      // The same address again: its bootstrap is spent, so the console refuses the exchange.
      const second = await newContext([con.origin]);
      others.push(second);
      const spent = await openPage(second, con.url);
      await waitFor('the gate for a spent address', () => spent.page.locator('#gate').isVisible());
      assert.match(await spent.page.locator('#gate').textContent(), /もう使えません/, 'fixture: the exchange was refused');
      await sleep(500);
      assert.deepEqual(statusReads(spent.rec), [], 'fixture: no status is read');
      assert.deepEqual(await items(spent.page), ['未確認'], 'a refused exchange: the wait card says 「未確認」');
      // An exchange that never reaches the console.
      const third = await newContext([con.origin]);
      others.push(third);
      const cut = await openPage(third, null);
      await cut.page.route((url) => url.pathname === '/session', (route) => route.abort('failed'));
      await cut.page.goto(con.url);
      await waitFor('the gate for an unreachable console', () => cut.page.locator('#gate').isVisible());
      assert.match(await cut.page.locator('#gate').textContent(), /接続できません/, 'fixture: the exchange got no answer');
      await sleep(500);
      assert.deepEqual(statusReads(cut.rec), [], 'fixture: no status is read');
      assert.deepEqual(await items(cut.page), ['未確認'], 'an exchange cut off: the wait card says 「未確認」');
    } finally {
      for (const other of others) await other.close().catch(() => {});
    }
    await assertCleanPage(page, rec, con.origin);
  });
});

// R12: a mode request the console could not confirm is over for the page too. The fake refuses its second mode answer
// (the owner's switch to auto): the console says N12 and closes the request it named as unconfirmed, the switch shows
// the last reported mode, the mode note is empty, and the next press asks for auto again.
// Adjusted for the control-state design (console_control_state_design_20261126.md v0.8, §8): the console no longer
// emits mode_unconfirmed; its fact is mode_request_closed with outcome unconfirmed (§4). What the case asserts of the
// page is unchanged; its last check, that no event is shown as unknown, is now about mode_request and
// mode_request_closed.
test('R12: a switch Claude Code does not confirm is over for the page: the switch shows the last reported mode, the note is cleared, and the next press asks for the same mode', { timeout: 150000 }, async () => {
  const N12 = 'Claude Code did not confirm the mode change; choose the mode again.';
  await withConsole({ prepare: (host) => setFlag(host, 'echo_error_2') }, async ({ host, con, context }) => {
    const { page, rec } = await openPage(context, con.url);
    await waitBadge(page, ASKING);
    await waitBoxOpen(page);
    rec.answers.push('accept');
    await page.click('#auto-switch');
    await page.locator('#log li.notice', { hasText: N12 }).waitFor({ state: 'attached', timeout: 20000 });
    const switchShown = () => page.evaluate(() => {
      const box = document.getElementById('auto-switch');
      const note = document.getElementById('mode-note');
      return { checked: box.checked, disabled: box.disabled, note: note.textContent, noteHidden: note.hidden };
    });
    await waitFor('the switch to show the last reported mode', async () => (await switchShown()).checked === false, { timeout: 5000 }).catch(() => null);
    assert.deepEqual(await switchShown(), { checked: false, disabled: false, note: '', noteHidden: true },
                     'the switch shows the asking mode last reported, can be pressed, and the note is cleared');
    assert.equal((await badge(page)).text, ASKING, 'the badge still shows the last reported mode');
    assert.deepEqual(await modeRequests(host), ['manual', 'auto'], 'fixture: the console asked for the asking mode, then for auto');
    rec.answers.push('accept');
    await page.click('#auto-switch');
    await waitFor('the next mode request', async () => (await modeRequests(host)).length === 3);
    assert.deepEqual(await modeRequests(host), ['manual', 'auto', 'auto'], 'the next press asks for auto again');
    await waitBadge(page, '確認なし（auto）');
    assert.deepEqual((await logTexts(page)).filter((t) => t.includes('知らない種類の出来事')), [], 'mode_request and mode_request_closed are events the page knows');
    await assertCleanPage(page, rec, con.origin);
  });
});

// R12: only the console's own stop ends the page. When Claude Code exits, the session emits child_exited and then says
// stopped; the console runs on. A console then stopped from its terminal sends no new accepting event, so the page says
// it is reconnecting and Stop stays available; the page's own stop, answered with 202, still ends the page.
// Adjusted by the R13 test author (2026-11-26) where R13 changes what this case pinned: an exit now says child_exited,
// and a console then stopped from its terminal says stopped as a new reason, so the page ends then too, with the gate
// saying so. The exit itself still does not end the page, and the page's own stop answered 202 still ends it. That a
// poll failing after an exit is a lost connection is driven in test_console_logic.mjs (here it would take a 25 s poll).
test('R12 with R13: after Claude Code exits, a console stopped from its terminal ends the page (R13), and the page\'s own stop answered 202 still ends it', { timeout: 240000 }, async () => {
  const ENDED = 'コンソールは停止しました';
  const exitChild = async (page, host) => {
    const started = (await fs.readdir(host.reports)).filter((f) => /^started-\d+\.json$/.test(f));
    assert.equal(started.length, 1, 'fixture: one fake child runs');
    const { pid } = JSON.parse(await fs.readFile(path.join(host.reports, started[0]), 'utf8'));
    process.kill(pid, 'SIGTERM'); // the fake ends cleanly on TERM, as Claude Code would exit on its own
    await waitFor('the page to show the exit', async () => (await logTexts(page)).some((t) => t.includes('Claude Code が終了しました（終了の状態: 0）。')), { timeout: 20000 });
    await waitFor('the reason line', async () => (await page.locator('#reason').textContent()) === 'Claude Code は終了しています。');
    assert.notEqual(await page.locator('#conn').textContent(), ENDED, 'the exit itself does not end the page');
  };
  await withConsole({}, async ({ host, con, context }) => {
    const { page, rec } = await openPage(context, con.url);
    await waitBoxOpen(page);
    await exitChild(page, host);
    assert.equal(con.alive(), true, 'fixture: the console runs on after the exit');
    await stopConsole(con);
    assert.equal(con.alive(), false, 'fixture: the console was stopped from its terminal');
    await waitFor('the page to report the end', async () => (await page.locator('#conn').textContent()) === ENDED, { timeout: 20000 });
    assert.equal(await page.locator('#gate').isVisible(), true, 'the gate says that the console stopped (R13)');
    assert.match(await page.locator('#gate').textContent(), /コンソールは停止しました/, 'in its own words');
    await assertCleanPage(page, rec, con.origin);
  });
  await withConsole({}, async ({ host, con, context }) => {
    const { page, rec } = await openPage(context, con.url);
    await waitBoxOpen(page);
    await exitChild(page, host);
    rec.answers.push('accept');
    await page.click('#stop');
    await waitFor('the console to end', () => !con.alive(), { timeout: 30000 });
    await waitFor('the page to report the end', async () => (await page.locator('#conn').textContent()) === ENDED, { timeout: 20000 });
    assert.equal(await page.locator('#gate').isVisible(), true, 'and the gate says so');
    await assertCleanPage(page, rec, con.origin);
  });
});

// --- implementation review round 4 (design memo, last section "Implementation review round 4 (2026-11-26): R13,
// mechanisms instead of patches") ---
// Written from those rules, not from the page.

// Ends the one fake child as Claude Code would exit on its own (the fake ends cleanly on TERM), and waits for the page to
// show the exit.
async function exitTheChild(page, host) {
  const started = (await fs.readdir(host.reports)).filter((f) => /^started-\d+\.json$/.test(f));
  assert.equal(started.length, 1, 'fixture: one fake child runs');
  const { pid } = JSON.parse(await fs.readFile(path.join(host.reports, started[0]), 'utf8'));
  process.kill(pid, 'SIGTERM');
  await waitFor('the page to show the exit', async () => (await logTexts(page)).some((t) => t.includes('Claude Code が終了しました（終了の状態: 0）。')), { timeout: 20000 });
}

// R13: two words for two facts. A message and a mode change that reach the console after Claude Code exited are refused
// as child_exited, and the page says 「Claude Code は終了しています。」, never 「コンソールは停止しています。」; the console still
// runs and the page has not ended. Both requests leave the page before the exit (after it the box and the switch are
// closed) and are held until the page has shown the exit.
test('R13: a message and a mode change that reach the console after Claude Code exited are refused as child_exited, and the page says Claude Code exited, never that the console stopped', { timeout: 150000 }, async () => {
  // The words without their full stop: set inside brackets a sentence ends once, after the bracket (design 2026-11-30 §8).
  const EXITED_SAYS = 'Claude Code は終了しています';
  const STOPPED_SAYS = 'コンソールは停止しています';
  await withConsole({}, async ({ host, con, context }) => {
    const { page, rec } = await openPage(context, con.url);
    await waitBadge(page, ASKING);
    await waitBoxOpen(page);
    const held = [];
    await page.route((url) => url.pathname === '/message' || url.pathname === '/mode', (route) => { held.push(route); });
    await page.fill('#message', 'PLAIN held until Claude Code exited');
    await page.click('#send');
    rec.answers.push('accept');
    await page.click('#auto-switch');
    await waitFor('the message and the mode change to be held', () => held.length === 2);
    await exitTheChild(page, host);
    const answered = Promise.all(['/message', '/mode'].map((name) => page.waitForResponse((r) => new URL(r.url()).pathname === name, { timeout: 20000 })));
    for (const route of held) await route.continue();
    const answers = await Promise.all((await answered).map(async (r) => [new URL(r.url()).pathname, r.status(), (await r.json()).reason]));
    assert.deepEqual(answers, [['/message', 409, 'child_exited'], ['/mode', 409, 'child_exited']], 'the console refused both as child_exited');
    await waitFor('the send\'s line', async () => (await page.locator('#send-msg').textContent()).includes(EXITED_SAYS));
    await waitFor('the mode note', async () => (await page.locator('#mode-note').textContent()).includes(EXITED_SAYS));
    assert.equal(await page.locator('#send-msg').isVisible(), true, 'the send\'s line is in view');
    assert.equal(await page.locator('#mode-note').isVisible(), true, 'the mode note is in view');
    assert.equal(await page.evaluate((words) => document.body.innerText.includes(words), STOPPED_SAYS), false, `nothing in view says 「${STOPPED_SAYS}」`);
    assert.equal(con.alive(), true, 'fixture: the console still runs');
    assert.notEqual(await page.locator('#conn').textContent(), 'コンソールは停止しました', 'the page has not ended');
    assert.equal(await page.locator('#stop').isDisabled(), false, 'Stop stays available');
    assert.deepEqual(await modeRequests(host), ['manual'], 'the mode change never reached Claude Code');
    assert.deepEqual(await userLines(host), [], 'nor did the message');
    await assertCleanPage(page, rec, con.origin);
  });
});

// R13: a mode word has a letter, number, punctuation mark or symbol. The fake answers the console's first mode request
// with a zero-width space alone (U+200B) and reports it on its status line too: no mode is reported, N12 is said, the
// badge stays unknown, and, after the first request closed unconfirmed with no mode known yet, the composer says to stop
// the console and start it again, since the switch cannot be pressed (R13's composer bullet as amended, 2026-11-26). Brought
// into line with that amendment: this case had pinned the first draft's one sentence for every case.
// Adjusted for the control-state design (v0.8, §8): the console says the failed request with mode_request_closed (outcome
// unconfirmed), not mode_unconfirmed. §5 keeps this sentence for rest with no mode known, so the assertion is unchanged;
// only its words about the event are.
test('R13: a zero-width space alone as the mode word in Claude Code\'s first answer reports no mode: N12, the badge unknown, and the composer saying to restart the console', { timeout: 120000 }, async () => {
  const N12 = 'Claude Code did not confirm the mode change; choose the mode again.';
  const RESTART = 'モードが確かめられるまで、メッセージは送れません（スイッチが押せないので、コンソールを止めて起動し直してください）。';
  await withConsole({ prepare: (host) => setFlag(host, 'echo_word_1', '\u200B') }, async ({ host, con, context }) => {
    const { page, rec } = await openPage(context, con.url);
    await page.locator('#log li.notice', { hasText: N12 }).waitFor({ state: 'attached', timeout: 20000 });
    await sleep(1500); // the fake's status line with the same word follows its answer
    assert.deepEqual(await badge(page), { text: UNKNOWN, cls: 'mode-badge unknown' }, 'no mode is reported');
    assert.equal(await page.locator('#auto-switch').isDisabled(), true, 'no mode is known, so the switch cannot be pressed');
    assert.equal(await boxOpen(page), false, 'nothing can be sent');
    assert.deepEqual((await logTexts(page)).filter((t) => t.includes('モード: ')), [], 'no mode line in the log');
    assert.equal(await page.locator('#reason').textContent(), RESTART, 'after the first request closed unconfirmed with no mode known, the composer says to restart the console');
    assert.equal(await page.locator('#reason').isVisible(), true, 'in view');
    assert.deepEqual(await modeRequests(host), ['manual'], 'fixture: the console asked once, for the asking mode');
    await assertCleanPage(page, rec, con.origin);
  });
});

// R13: after the end, nothing but the end is said. A message, an interrupt, a mode change and the page's own stop are held
// in flight while the console is stopped from its terminal, so the page ends (the console said stopped, then a poll
// failed). The held requests are then answered late, the stop with 403: the gate and the connection line stay at the end
// (never 「接続は無効です」) and nothing is written beside it; the line about the stop in flight was cleared by the end.
test('R13: answers that arrive after the page ended, a 403 to the stop among them, leave the end as it is and write nothing beside it', { timeout: 150000 }, async () => {
  const ENDED = 'コンソールは停止しました';
  await withConsole({}, async ({ con, context }) => {
    const { page, rec } = await openPage(context, con.url);
    await waitBadge(page, ASKING);
    await waitBoxOpen(page);
    const held = new Map();
    for (const name of ['/message', '/interrupt', '/mode', '/stop']) await page.route((url) => url.pathname === name, (route) => { held.set(name, route); });
    await page.fill('#message', 'PLAIN held past the end');
    await page.click('#send');
    await page.click('#interrupt');
    rec.answers.push('accept');
    await page.click('#auto-switch');
    rec.answers.push('accept');
    await page.click('#stop');
    await waitFor('the four requests to be held', () => held.size === 4);
    await stopConsole(con);
    await waitFor('the page to report the end', async () => (await page.locator('#conn').textContent()) === ENDED, { timeout: 20000 });
    const shown = () => page.evaluate(() => Object.fromEntries(['conn', 'gate', 'reason', 'send-msg', 'mode-note']
      .map((id) => [id, [document.getElementById(id).textContent, document.getElementById(id).hidden]])));
    const ended = await shown();
    assert.equal(ended.gate[1], false, 'fixture: the gate is shown');
    assert.match(ended.gate[0], /コンソールは停止しました/, 'fixture: and says the console stopped');
    assert.deepEqual(ended['send-msg'], ['', true], 'the end cleared the line about the stop in flight');
    const json = (status, body) => ({ status, contentType: 'application/json; charset=utf-8', body: JSON.stringify(body) });
    await held.get('/message').fulfill(json(409, { error: 'not_accepting', reason: 'stopped' }));
    await held.get('/interrupt').fulfill(json(202, { sent: true }));
    await held.get('/mode').fulfill(json(500, { error: 'internal' }));
    await held.get('/stop').fulfill(json(403, { error: 'forbidden' }));
    await sleep(1000);
    assert.deepEqual(await shown(), ended, 'nothing the ended page shows changes');
    assert.equal(await page.locator('#conn').textContent(), ENDED, 'the connection line stays at the end, not 「接続は無効です」');
    await assertCleanPage(page, rec, con.origin);
  });
});

// R13 as amended (2026-11-26): the composer's reason while a mode is unconfirmed names what the page waits for, here with
// the console's own session and the fake Claude Code. While the owner's switch to auto is held unanswered it says the page
// waits for Claude Code to confirm auto. Once Claude Code's answer refuses it (N12, and the request closes unconfirmed),
// with the asking mode reported before, the console asks for nothing and the composer says what the switch can do. The
// next press is answered and reported, and the composer then says nothing. The console's first request is pinned by the
// mode badge case (memo §9.2), and the sentence at rest with no mode known by the zero-width space case above;
// test_console_logic.mjs drives every case.
// Adjusted for the control-state design (console_control_state_design_20261126.md v0.8, §8 and §5, Composer reason): at
// rest with the asking word as the last report, switching off would ask for nothing new, so the composer no longer says
// 「…（スイッチで選び直せます）。」 there. Before: it expected that choose-again sentence after the refused switch to auto.
// Now: 「モードが確かめられるまで、メッセージは送れません。スイッチで選べるのは「確認なし（auto）」だけです。「確認あり」で続けるには、
// コンソールを止めて起動し直してください。」. Everything else the case asserts is unchanged.
test('R13 as amended, adjusted for the control-state design: while the owner\'s switch to auto waits the composer says it waits for auto, and after Claude Code refuses it, with the asking mode reported, that the switch offers only auto', { timeout: 120000 }, async () => {
  const AUTO = '確認なし（auto）への切り替えを Claude Code が確かめるまで、メッセージは送れません。';
  // Design 2026-11-30 §5: a restart continues in the asking mode only with --ask.
  const ONLY_AUTO = 'モードが確かめられるまで、メッセージは送れません。スイッチで選べるのは「確認なし（auto）」だけです。「確認あり」で続けるには、コンソールを止めて、--ask を付けて起動し直してください。';
  const N12 = 'Claude Code did not confirm the mode change; choose the mode again.';
  await withConsole({ prepare: (host) => setFlag(host, 'hold_mode_2') }, async ({ host, con, context }) => {
    const { page, rec } = await openPage(context, con.url);
    const reason = () => page.evaluate(() => [document.getElementById('reason').textContent, document.getElementById('reason').hidden]);
    await waitBadge(page, ASKING);
    await waitBoxOpen(page);
    rec.answers.push('accept');
    await page.click('#auto-switch');
    await waitFor('the fake to hold the auto answer', async () => (await jsonl(host, 'held.jsonl')).length === 1);
    await waitFor('the composer to say it waits for auto', async () => (await reason())[0] === AUTO);
    assert.deepEqual(await reason(), [AUTO, false], 'while the switch to auto waits, the composer says so, in view');
    assert.equal(await boxOpen(page), false, 'nothing can be sent meanwhile');
    await setFlag(host, 'echo_error_2');
    await setFlag(host, 'release_mode_2');
    await page.locator('#log li.notice', { hasText: N12 }).waitFor({ state: 'attached', timeout: 20000 });
    await waitFor('the composer to say what the switch can do', async () => (await reason())[0] === ONLY_AUTO);
    assert.deepEqual(await reason(), [ONLY_AUTO, false], 'after Claude Code refused it, with the asking mode reported, the composer says the switch offers only auto and how to go on asking, in view');
    assert.deepEqual(await badge(page), { text: ASKING, cls: 'mode-badge asking' }, 'fixture: the badge still shows the last reported mode');
    assert.equal(await page.locator('#auto-switch').isDisabled(), false, 'and the switch can be pressed');
    assert.equal(await boxOpen(page), false, 'nothing can be sent');
    // The next press is answered and reported: the mode is confirmed, and the composer says nothing.
    rec.answers.push('accept');
    await page.click('#auto-switch');
    await waitBadge(page, '確認なし（auto）');
    await waitBoxOpen(page);
    assert.deepEqual(await reason(), ['', true], 'once the next report confirms the mode, the composer says nothing');
    assert.deepEqual(await modeRequests(host), ['manual', 'auto', 'auto'], 'fixture: the console asked for the asking mode, then auto twice');
    await assertCleanPage(page, rec, con.origin);
  });
});

// --- fixes after the owner's local check (design log/kairomone_check_fixes_20261216/check_fixes_design_v0.3_20261217.md:
// V1 and §4 Where, V3 and §5, V4 and §6, V5 and §7, V7, and its §10) ---
// The properties are the memo's; where they stand on the page (ids, classes) is the page's own.

const HOLD_SAID = '画面が動いた直後だったので、送りませんでした。いまそこにあるボタンを確かめてください。';
const TURN_SAID = 'Claude が応答しています。終わると次のメッセージを送れます（「中断」で止められます）。';
const SETTLING_SAID = '画面を整えています。少し待ってください。';
const ANSWER_HELD_SAID = '入力欄に書きかけの文があるので、この返事は送りませんでした。書きかけの文を送るか消してから、押してください。';
const KC_TOOL = 'mcp__kairos-chain__';
// Leaves two records waiting on the host, as the companion's two propose calls would: a profile proposal of the one
// listed, and a creation draft of the host (V2). What each call returned goes to reports/items.json as the tool's
// text, with the item's ID beside it.
const ITEMS_RB = String.raw`
core, pkg, data = ARGV
$LOAD_PATH.unshift(core)
$LOAD_PATH.unshift(File.join(pkg, 'lib'))
require 'json'
require 'kairomone'
KairosMcp.data_dir = data
fields = { 'name' => 'ポポ二世', 'kind' => 'animal', 'kind_label' => '子ぎつね', 'appearance' => 'A small round fox',
           'personality' => %w[curious], 'voice' => 'Soft', 'interests' => %w[stories] }
proposed = Kairomone::Instance.new(host_root: data, kairomone: 'console_dot').propose_profile(fields: fields)
drafted = Kairomone::Host.new(host_root: data).propose_creation(listing_id: 'popo', profile: fields.merge('name' => 'ポポ'), material_kind: 'none')
File.write(File.expand_path('../../reports/items.json', data),
           JSON.generate('proposal' => proposed[:proposal], 'proposed' => JSON.generate(proposed), 'draft' => drafted[:draft], 'drafted' => JSON.generate(drafted)))
`;
// Raises the one listed to at least LEVEL by distinct L1 entries, as learning does, while the console runs. Prints the
// level reached.
const GROW_RB = String.raw`
core, pkg, data, level = ARGV
$LOAD_PATH.unshift(core)
$LOAD_PATH.unshift(File.join(pkg, 'lib'))
require 'kairomone'
KairosMcp.data_dir = data
store = Kairomone::Instance.new(host_root: data, kairomone: 'console_dot')
n = 0
n += 1 while store.progression_status[:level] < Integer(level) &&
             store.create_knowledge(id: "grown_#{level}_#{n}", title: "Grown #{level} #{n}", content: "Distinct growth #{level} #{n}")
abort("fixture: level #{level} not reached") if store.progression_status[:level] < Integer(level)
print store.progression_status[:level]
`;
const growTo = async (host, level) => Number(await rubyStep(host, 'grow.rb', GROW_RB, [String(level)]));
const statusRead = (page) => waitFor('the status', async () => (await page.locator('#st-at').textContent()).startsWith('取得'));
// The page reads the status when it starts and again half a second after it has read that Claude Code started. A case
// that changes what the status says waits for both to be past: no status request for a second, and the last one drawn.
const statusQuiet = async (page, rec) => {
  const asked = () => rec.requests.filter((r) => new URL(r.url).pathname === '/status').length;
  for (let seen = -1; seen !== asked();) {
    seen = asked();
    await sleep(1000);
  }
  await statusRead(page);
};
const refreshStatus = async (page) => {
  const seen = page.waitForResponse((r) => new URL(r.url()).pathname === '/status', { timeout: 20000 });
  await page.evaluate(() => document.getElementById('status-refresh').click());
  await seen;
};
const looksOn = (page, selector) => waitFor(`${selector} to look on`, async () => (await page.locator(selector).first().getAttribute('aria-disabled')) === 'false');
// A press with the pointer on a button that looks on. A status read can move the page between the look and the press: the
// hold then takes the press, which sends nothing and says so, and the press is made again, as an owner told so would. A
// press the hold did not take is never made twice, whatever came of it.
async function pressUnheld(page, selector) {
  for (let tries = 0; tries < 5; tries += 1) {
    await looksOn(page, selector);
    // Read in the step of the click itself, after the page's own listener: the hold's note is gone 0.4 s later.
    await page.evaluate((held) => {
      window.__heldPress = null;
      window.addEventListener('click', () => { window.__heldPress = Array.from(document.querySelectorAll('p.press-note')).some((n) => held.includes(n.textContent)); }, { once: true });
    }, [HOLD_SAID, SETTLING_SAID]);
    await page.locator(selector).first().click();
    if (!(await page.evaluate(() => window.__heldPress))) return;
  }
  throw new Error(`five presses on ${selector} fell within the hold`);
}
const messagesPosted = (rec) => rec.requests.filter((r) => r.url.endsWith('/message')).map((r) => JSON.parse(r.body).text);

// V3 (§5) in a browser: a press is never silent. A press that lands on a button the page has just moved (U3's hold)
// sends nothing and says so right beside the pressed button: after the row a row's button stands in, after a button
// that stands alone, and inside the item for a button of the wait card, an answer button among them. The presses are
// made in the step the page draws a status answer that shows a button (the drawing request), as an owner's press lands
// on a page that moved under it. The note goes when the hold has passed, the buttons come back, and a press then sends.
// => for each selector, whether the button looked off (aria-disabled) when it was pressed
const pressAsRead = (page, selectors) => page.evaluate((targets) => new Promise((resolve) => {
  const at = document.getElementById('st-at');
  let reading = at.textContent === '読み込んでいます…';
  const seen = new MutationObserver(() => {
    if (at.textContent === '読み込んでいます…') { reading = true; return; }
    if (!reading) return;
    seen.disconnect();
    resolve(targets.map((selector) => { const b = document.querySelector(selector); const off = b.getAttribute('aria-disabled') === 'true'; b.click(); return off; }));
  });
  seen.observe(at, { childList: true, characterData: true, subtree: true });
}), selectors);
// => for each pressed button: the notes that stand right after its group (in an item of a list, at the item's end),
// with where they, the group and the button stand
const notesBeside = (page, selectors) => page.evaluate((targets) => targets.map((selector) => {
  const box = (node) => { const r = node.getBoundingClientRect(); return { left: r.left, top: r.top, right: r.right, bottom: r.bottom, width: r.width, height: r.height }; };
  const button = document.querySelector(selector), parent = button.parentElement, item = parent.tagName === 'LI';
  const group = item || parent.tagName === 'DIV' ? parent : button;
  const found = item ? Array.from(parent.children).filter((n) => n.matches('p.press-note')) :
    [group.nextElementSibling].filter((n) => n && n.matches('p.press-note'));
  return { selector, item, group: box(group), button: box(button), last: item ? parent.lastElementChild.matches('p.press-note') : true,
           notes: found.map((n) => {
             const r = n.getBoundingClientRect(), top = document.elementFromPoint(r.left + r.width / 2, r.top + r.height / 2);
             return { text: n.textContent, role: n.getAttribute('role'), ...box(n), inWindow: r.top >= 0 && r.bottom <= innerHeight && r.left >= 0 && r.right <= innerWidth,
                      onTop: top === n };
           }) };
}), selectors);

test('a press within the hold, in a browser at 390x844, 1280x720 and 1440x900: it sends nothing, places nothing, and says so right beside the pressed button (after its row, after the button, in its item of the wait card, an answer button too), never asking simply to press again; the note goes as the hold passes and a press then sends; a press by the pointer on a button that is off for a turn is said beside it as well', { timeout: 240000 }, async () => {
  await withConsole({ context: { usual: true }, prepare: (host) => rubyStep(host, 'items.rb', ITEMS_RB, []) }, async ({ host, con, context }) => {
    const { page, rec } = await openPage(context, null);
    await page.setViewportSize({ width: 390, height: 844 });
    await page.goto(con.url);
    await waitBoxOpen(page);
    await statusQuiet(page, rec);
    const tweak = { due: false };
    await page.route((url) => url.pathname === '/status', async (route) => {
      const response = await route.fetch();
      const data = await response.json();
      if (tweak.due && data.waiting && data.waiting.art) Object.assign(data.waiting.art, { due: true, waiting: [], waiting_more: false });
      await route.fulfill({ response, json: data });
    });
    const PRESSED = ['#q-status', '#learn-start', '#learn-stop', '#wait-list button.place', '#wait-list button.answer'];
    assert.deepEqual(await page.evaluate((list) => list.map((selector) => document.querySelectorAll(selector).length), PRESSED), [1, 1, 1, 1, 1],
                     'fixture: one of each button to press, a request and an answer of the wait card among them');
    for (const [width, height, columns] of [[390, 844, 1], [1280, 720, 1], [1440, 900, 3]]) {
      const size = `${width}x${height}`;
      assert.equal(await sized(page, width, height), columns, `fixture: ${columns} column(s) at ${size}`);
      await page.evaluate(() => document.getElementById('q-status').scrollIntoView({ block: 'center' }));
      await looksOn(page, '#q-status');
      await sleep(600); // the page stands still: the next move is the status answer's alone
      const before = messagesPosted(rec).length, lines = (await userLines(host)).length;
      // The status answer shows the drawing request, or takes it away: either way a request button moves.
      tweak.due = !tweak.due;
      const pressed = pressAsRead(page, PRESSED);
      await refreshStatus(page);
      assert.deepEqual(await pressed, [true, true, true, true, true], `every button looked off in the step the page moved one, at ${size}`);
      const beside = await notesBeside(page, PRESSED);
      for (const b of beside) {
        const where = `${b.selector} at ${size}`;
        // An item of the wait card holds one note for each of its two buttons pressed, at its end.
        assert.equal(b.notes.length, b.item ? 2 : 1, `${where}: the press left its own note right after its group (${JSON.stringify(b.notes.map((n) => n.text))})`);
        assert.equal(b.last, true, `${where}: the notes stand at the end of the item`);
        for (const note of b.notes) {
          assert.deepEqual([note.text, note.role], [HOLD_SAID, 'status'], `${where}: the note says the page moved under the press, as a status`);
          assert.doesNotMatch(note.text, /もう一度/, `${where}: it never asks simply to press again`);
          assert.ok(note.width > 40 && note.height > 8, `${where}: the note is laid out (${JSON.stringify(note)})`);
          if (b.item) {
            assert.ok(note.top >= b.button.bottom - 1 && note.bottom <= b.group.bottom + 1 && note.left >= b.group.left - 1 && note.right <= b.group.right + 1,
                      `${where}: the note stands in the item, under its buttons (${JSON.stringify([note, b.button, b.group])})`);
          } else {
            assert.ok(note.top >= b.group.bottom - 1 && note.top - b.group.bottom <= 24 && note.left < b.group.right && note.right > b.group.left,
                      `${where}: the note stands right under the pressed button's group (${JSON.stringify([note, b.group])})`);
          }
        }
      }
      // The button the driver brought to the middle of the window: its note is in the window too, and nothing covers it.
      assert.deepEqual([beside[0].notes[0].inWindow, beside[0].notes[0].onTop], [true, true], `the note beside #q-status is in view at ${size} (${JSON.stringify(beside[0].notes[0])})`);
      assert.equal(await noSideways(page), true, `no sideways scroll with the notes at ${size}`);
      await sleep(300);
      assert.deepEqual([messagesPosted(rec).length, (await userLines(host)).length, await page.inputValue('#message')], [before, lines, ''],
                       `the presses sent nothing and placed nothing at ${size}`);
      // The hold passes: its notes go with it, and the buttons come back once they stood still again.
      await waitFor(`the hold's notes to go at ${size}`, async () => (await page.locator('p.press-note').count()) === 0, { timeout: 5000 });
      await looksOn(page, '#q-status');
      assert.deepEqual([messagesPosted(rec).length, await page.inputValue('#message')], [before, ''], `nothing was sent meanwhile at ${size}`);
    }
    // And a press on a button that stood still sends at once.
    await page.click('#q-status');
    const sent = await waitFor('the child to receive the request', async () => (await userLines(host))[0]);
    assert.equal(textOfLine(sent), `${ID_LINE}\n${WHO}のいまの状態を教えて`, 'the buttons were on again: the press sent its sentence');
    await waitFor('the turn to end', async () => (await turnEnds(page)) === 1);
    await waitBoxOpen(page);
    // A press by the pointer itself on a button that is off for a turn under way: the page hears it (the button is
    // turned off by its look, not by the disabled attribute) and says why beside it.
    assert.equal(await sized(page, 390, 844), 1);
    await send(page, host, 'HOLD');
    await waitFor('the box to close for the turn', async () => !(await boxOpen(page)));
    await sleep(2200); // the view's move to the conversation (CARRY_MS) is past, and the scroll below is no part of it: what holds now is the turn
    await page.evaluate(() => document.getElementById('q-recent').scrollIntoView({ block: 'center' }));
    await painted(page);
    assert.deepEqual(await blocked(page, ['#q-recent']), [], 'fixture: the button is in the window and uncovered');
    assert.equal(await page.locator('#q-recent').getAttribute('aria-disabled'), 'true', 'fixture: the button looks off for the turn');
    const at = await page.locator('#q-recent').boundingBox();
    const posts = messagesPosted(rec).length;
    await page.mouse.click(at.x + at.width / 2, at.y + at.height / 2);
    await waitFor('the note beside the pressed button', async () => (await notesBeside(page, ['#q-recent']))[0].notes.length === 1);
    const turn = (await notesBeside(page, ['#q-recent']))[0];
    assert.equal(turn.notes[0].text, TURN_SAID, 'the press says the reason that holds: Claude is answering');
    assert.ok(turn.notes[0].top >= turn.group.bottom - 1 && turn.notes[0].top - turn.group.bottom <= 24, `right under the row the button stands in (${JSON.stringify([turn.notes[0], turn.group])})`);
    await sleep(300);
    assert.deepEqual([messagesPosted(rec).length, await page.inputValue('#message')], [posts, ''], 'and sends nothing');
    await page.click('#interrupt');
    await waitBoxOpen(page);
    await waitFor('the note to go with its reason', async () => (await page.locator('p.press-note').count()) === 0, { timeout: 5000 });
    await page.unrouteAll({ behavior: 'ignoreErrors' });
    await assertCleanPage(page, rec, con.origin);
  });
});

// 2026-12-24 (log/kairomone_update_20261224, the piece "page-press"): presses that were lost, doubled or went unseen. The
// status answers are the console's own with the list of what waits put in by the driver.
const waitingFor = async (page) => {
  const tweak = { items: [] };
  await page.route((url) => url.pathname === '/status', async (route) => {
    const response = await route.fetch();
    const data = await response.json();
    if (data.waiting) data.waiting.proposals = tweak.items;
    await route.fulfill({ response, json: data });
  });
  const show = async (...items) => { tweak.items = items; await refreshStatus(page); await statusRead(page); await painted(page); };
  return { show };
};
const proposal = (n, name) => ({ kind: 'profile', name, proposal: n.repeat(64), sha256: n.repeat(64) });
const answerFor = (item) => `#wait-list button.answer[data-asks$="${item.proposal}"]`;
const pressNotes = (page) => page.evaluate(() => Array.from(document.querySelectorAll('p.press-note')).filter((n) => n.getBoundingClientRect().height > 0).map((n) => n.textContent));

test('a press held down across a status read, by the pointer itself: on an item that stayed it sends that item and once; within the hold, or when the read moved the button from under the pointer or took it away, it sends nothing and says so in sight; the keyboard\'s focus stays on a button that stayed', { timeout: 180000 }, async () => {
  await withConsole({ context: { usual: true } }, async ({ host, con, context }) => {
    const { page, rec } = await openPage(context, null);
    await page.setViewportSize({ width: 1440, height: 900 });
    await page.goto(con.url);
    await waitBoxOpen(page);
    await statusQuiet(page, rec);
    await page.evaluate(() => document.querySelectorAll('*').forEach((n) => { n.style.overflowAnchor = 'none'; }));
    const { show } = await waitingFor(page);
    const [A, B, C] = [proposal('a', 'Alpha'), proposal('b', 'Beta'), proposal('c', 'Gamma')];
    let ends = 0;
    // from: what waits as the press begins on A; to: what the read under the press lists; wait: how long after it the
    // pointer goes up. => what was posted, and the notes in sight.
    const across = async (from, to, wait) => {
      await show(...from);
      await sleep(600);
      await page.locator(answerFor(A)).scrollIntoViewIfNeeded();
      await looksOn(page, answerFor(A));
      const at = await page.locator(answerFor(A)).boundingBox(), before = messagesPosted(rec).length;
      await page.mouse.move(at.x + at.width / 2, at.y + at.height / 2);
      await page.mouse.down();
      await show(...to);
      if (wait) await sleep(wait);
      await page.mouse.up();
      await sleep(150);
      const got = { posted: messagesPosted(rec).slice(before), notes: await pressNotes(page), beside: await page.locator('#send-msg').textContent() };
      if (got.posted.length) { ends += 1; await waitFor('the turn to end', async () => (await turnEnds(page)) === ends); await waitBoxOpen(page); await statusQuiet(page, rec); }
      return got;
    };
    const SENT = [`${ID_LINE}\nKairomone console_dot のプロフィールの案 ${A.proposal} を受け入れる`];
    const NOTHING = { posted: [], notes: [HOLD_SAID], beside: '' };
    assert.deepEqual(await across([A, B], [A, B], 0), { posted: SENT, notes: [], beside: '' }, 'the same list: sent once');
    assert.deepEqual(await across([A], [A, B], 700), { posted: SENT, notes: [], beside: '' }, 'an item added below, and the hold past: the button never moved, and its item is sent');
    assert.deepEqual(await across([A], [A, B], 0), NOTHING, 'an item added below, within the hold');
    await sleep(600);
    assert.deepEqual(await across([A, B], [C, A, B], 700), NOTHING, 'an item added above: another button is under the pointer, and nothing is sent, not even after the hold');
    assert.deepEqual(await across([A, B], [B], 700), NOTHING, 'the item gone, the next one in its place');
    // The one item that waited goes, and in the usual view its card with it: the place of the note is not laid out.
    const last = await across([A], [], 700);
    assert.equal(await page.locator('#sec-wait').isVisible(), false, 'fixture: the wait card is not laid out');
    assert.deepEqual(last, { posted: [], notes: [], beside: HOLD_SAID }, 'said beside Send');
    // Many items wait: the note is where the owner looks, in the window, at the three layouts and for the first, a middle
    // and the last item, whether the item goes or another comes above it. The room under the list is far away then.
    const many = ['1', '2', '3', '4', '5', '6', '7'].map((n) => proposal(n, `Item ${n}`));
    for (const [width, height] of [[1440, 900], [1280, 721], [390, 844]]) {
      await page.setViewportSize({ width, height });
      for (const [what, on, to] of [['the first goes', 0, many.slice(1)], ['one in the middle goes', 3, many.filter((_, i) => i !== 3)], ['the last goes', 6, many.slice(0, 6)],
                                    ['one comes above', 3, [C, ...many]]]) {
        await show(...many);
        await sleep(600);
        const button = page.locator(answerFor(many[on]));
        await button.evaluate((n) => n.scrollIntoView({ block: 'center' }));
        await looksOn(page, answerFor(many[on]));
        const at = await button.boundingBox(), before = messagesPosted(rec).length;
        await page.mouse.move(at.x + at.width / 2, at.y + at.height / 2);
        await page.mouse.down();
        await show(...to);
        await sleep(600);
        await page.mouse.up();
        await sleep(150);
        assert.equal(messagesPosted(rec).length, before, `${what}: nothing is sent at ${width}x${height}`);
        // Seen whole, and near the press: not cut by the window or the column, nothing over it.
        const seen = await page.evaluate((y) => Array.from(document.querySelectorAll('p.press-note')).map((n) => {
          const b = n.getBoundingClientRect(), on = [b.top + 2, b.bottom - 2].every((v) => document.elementFromPoint(b.left + b.width / 2, v) === n);
          return [n.textContent, on, Math.abs(b.top - y) < innerHeight / 2];
        }), at.y);
        assert.deepEqual(seen, [[HOLD_SAID, true, true]], `${what}: said in sight, near the press, at ${width}x${height}`);
      }
    }
    await page.setViewportSize({ width: 1440, height: 900 });
    // The keyboard's focus, across a read that adds above and below.
    await show(A);
    await page.locator(answerFor(A)).focus();
    await show(C, A, B);
    assert.equal(await page.evaluate(() => document.activeElement.getAttribute('data-asks')), `proposal console_dot プロフィール ${A.proposal}`, 'the focus stayed on its button');
    await page.unrouteAll({ behavior: 'ignoreErrors' });
    await assertCleanPage(page, rec, con.origin);
  });
});

// What lies under the pointer, frame by frame, for ms from now: every control that could be pressed there before it had stood
// still for the hold (window.__under.bad). Not the request buttons alone: Interrupt, Stop, Send, the mode, the selects and
// the buttons that move the page come with the view's own move too. A request button is timed by its own place; any other
// by the composer's, because the page takes the pointer from it meanwhile and it cannot be seen under the pointer.
const UNDER_WATCH = ([x, y, holdMs, ms]) => {
  const under = window.__under = { bad: [], frames: 0 }, from = performance.now(), composer = document.getElementById('interrupt');
  let last = null, since = -Infinity, stood = composer.getBoundingClientRect().top, moved = -Infinity;
  const tick = () => {
    const at = document.elementFromPoint(x, y), b = at && at.closest('button, select, input, summary, a, label'), now = performance.now();
    const top = composer.getBoundingClientRect().top, asks = b && b.hasAttribute('aria-disabled');
    if (top !== stood) { stood = top; moved = now; }
    const key = asks ? `${b.id || b.getAttribute('data-asks')}@${Math.round(b.getBoundingClientRect().top)}` : '';
    if (key !== last) { since = last === null ? -Infinity : now; last = key; }
    // A request button seen for the first time in this frame is held from the page's next step on.
    if (asks ? b.getAttribute('aria-disabled') === 'false' && now > since && now - since < holdMs : b && !b.disabled && now - moved < holdMs) {
      under.bad.push([b.id || b.textContent.trim().slice(0, 20), Math.round(now - from)]);
    }
    under.frames += 1;
    if (now - from < ms) requestAnimationFrame(tick);
  };
  tick();
};

test('in one column a press far from the conversation moves the view to it once the console has taken it: the message box and what was sent are in sight, nothing the move brought under the pointer can be pressed for the hold, a second fast press sends nothing, and a refused press stays where it was; three columns do not move, and only one column says so in the hint', { timeout: 180000 }, async () => {
  await withConsole({ context: { usual: true } }, async ({ host, con, context }) => {
    const { page, rec } = await openPage(context, null);
    await page.setViewportSize({ width: 390, height: 844 });
    // The page reads each event a while after the console's answer to the press, as over a slow connection: the second
    // press falls between the two.
    await page.route((url) => url.pathname === '/events', async (route) => {
      const response = await route.fetch();
      await sleep(300);
      await route.fulfill({ response });
    });
    await page.goto(con.url);
    await waitBoxOpen(page);
    await statusQuiet(page, rec);
    const { show } = await waitingFor(page);
    const A = proposal('a', 'Alpha');
    await show(A);
    let ends = 0;
    const inWindow = (selector) => page.evaluate((s) => { const all = document.querySelectorAll(s), r = all[all.length - 1].getBoundingClientRect(); return r.height > 0 && r.bottom > 0 && r.top < innerHeight; }, selector);
    for (const [width, height] of [[390, 844], [1280, 720]]) {
      const size = `${width}x${height}`;
      assert.equal(await sized(page, width, height), 1, `one column at ${size}`);
      assert.equal(await page.locator('.column-hint').isVisible(), true, `the hint says that the view moves, at ${size}`);
      // In the lower part of the window, clear of the hero at its top.
      await page.locator(answerFor(A)).evaluate((n) => window.scrollTo(0, scrollY + n.getBoundingClientRect().top - innerHeight * 0.7));
      await sleep(600);
      await looksOn(page, answerFor(A));
      const at = await page.locator(answerFor(A)).boundingBox(), before = messagesPosted(rec).length;
      const x = at.x + at.width / 2;
      // Refused: the note stays in sight beside the press, and the page where it was.
      await page.route((url) => url.pathname === '/message', (route) => route.fulfill({ status: 409, contentType: 'application/json', body: '{"error":"not_accepting","reason":"mode_change_pending"}' }), { times: 1 });
      await page.mouse.click(x, at.y + at.height / 2);
      await waitFor('the refusal beside the press', async () => (await pressNotes(page)).length === 1);
      await sleep(300);
      // (The sentence beside Send takes room above the card; the browser keeps in place what is in view.)
      const stays = await page.locator(answerFor(A)).boundingBox();
      assert.ok(Math.abs(stays.y - at.y) < 60, `refused: the view did not go to the conversation at ${size} (${JSON.stringify([at, stays])})`);
      await sleep(400);
      await looksOn(page, answerFor(A));
      const again = await page.locator(answerFor(A)).boundingBox(), y = again.y + again.height / 2;
      // Taken: a second click on the same place as soon as the console has answered the first.
      await page.evaluate(UNDER_WATCH, [x, y, HOLD_MS, 1800]);
      const taken = page.waitForResponse((r) => new URL(r.url()).pathname === '/message');
      await page.mouse.click(x, y);
      assert.equal((await taken).status(), 202);
      await page.mouse.click(x, y);
      await waitFor(`the message box in the window at ${size}`, () => page.evaluate(() => { const r = document.getElementById('message').getBoundingClientRect(); return r.top >= 0 && r.bottom <= innerHeight + 1; }), { timeout: 5000 });
      ends += 1;
      await waitFor('the turn to end', async () => (await turnEnds(page)) === ends);
      await sleep(1200);
      assert.equal(messagesPosted(rec).length, before + 2, `the refused press and one more: the second fast press posted nothing at ${size}`);
      // (The log grows with the reply, so the message box, in sight when the view had moved, may stand lower by now.)
      assert.equal(await inWindow('#log > li.msg.assistant'), true, `the reply is in sight at ${size}`);
      const under = await page.evaluate(() => window.__under);
      assert.ok(under.frames > 30, 'fixture: the watch ran');
      assert.deepEqual(under.bad, [], `nothing the move brought under the pointer could be pressed within ${HOLD_MS} ms at ${size}`);
      await waitBoxOpen(page);
      await statusQuiet(page, rec);
    }
    assert.equal(await sized(page, 1440, 900), 3);
    assert.equal(await page.locator('.column-hint').isVisible(), false, 'three columns: nothing moves, and the hint does not say so');
    // Where nothing moves and so nothing is held, a second press between the console's answer and the page's reading of the
    // message sends nothing either.
    await sleep(600);
    await looksOn(page, '#q-status');
    const before = messagesPosted(rec).length, taken = page.waitForResponse((r) => new URL(r.url()).pathname === '/message');
    await page.click('#q-status');
    assert.equal((await taken).status(), 202);
    await page.evaluate(() => document.getElementById('q-status').click());
    assert.deepEqual(await pressNotes(page), ['ひとつ前のメッセージを送っているところなので、送りませんでした。'], 'said beside the press');
    await waitFor('the turn to end', async () => (await turnEnds(page)) === ends + 1);
    assert.deepEqual([messagesPosted(rec).length, await page.inputValue('#message')], [before + 1, ''], 'one message, and nothing left in the box');
    await page.unrouteAll({ behavior: 'ignoreErrors' });
    await assertCleanPage(page, rec, con.origin);
  });
});

// The answer that one press sends is on its way when the view moves, and the second click of a double-click falls on what
// the move has brought there: at the columns where Interrupt, Stop and the selects stand in a phone's window.
test('a double-click on an answer in one column (390x844) never reaches Interrupt, Stop, the mode or a select that the view\'s own move brings under the pointer, whatever the time between the two clicks', { timeout: 180000 }, async () => {
  await withConsole({ context: { usual: true } }, async ({ host, con, context }) => {
    const { page, rec } = await openPage(context, null);
    await page.setViewportSize({ width: 390, height: 844 });
    await page.goto(con.url);
    await waitBoxOpen(page);
    await statusQuiet(page, rec);
    const { show } = await waitingFor(page);
    const A = proposal('a', 'A name long enough to make the answer as wide as the card');
    await show(A);
    await page.evaluate(() => {
      window.__acted = [];
      for (const type of ['mousedown', 'click', 'change']) document.addEventListener(type, (e) => {
        const c = e.target.closest && e.target.closest('#interrupt, #stop, #send, #auto-switch, .switch, select, .choice');
        if (c) window.__acted.push(`${type} ${c.id || c.className}`);
      }, true);
    });
    let ends = 0;
    const column = await page.evaluate(() => ['interrupt', 'stop'].map((id) => { const b = document.getElementById(id).getBoundingClientRect(); return b.left + b.width / 2; }));
    // (A control passes the pointer in some 50 ms, 200 to 350 ms after the first click; at 520 ms the move has just ended.)
    for (const [n, gap] of [220, 240, 260, 290, 310, 520].entries()) for (const place of [0.7, 0.9]) {
      await page.locator(answerFor(A)).evaluate((node, at) => window.scrollTo(0, scrollY + node.getBoundingClientRect().top - innerHeight * at), place);
      await sleep(600);
      await looksOn(page, answerFor(A));
      const at = await page.locator(answerFor(A)).boundingBox();
      const x = Math.min(column[(n + (place > 0.8 ? 1 : 0)) % 2], at.x + at.width - 6), y = at.y + at.height / 2, before = messagesPosted(rec).length;
      await page.evaluate(UNDER_WATCH, [x, y, HOLD_MS, 1800]);
      await page.mouse.click(x, y);
      await sleep(gap);
      await page.mouse.down({ clickCount: 2 });
      await page.mouse.up({ clickCount: 2 });
      ends += 1;
      await waitFor('the turn to end', async () => (await turnEnds(page)) === ends);
      await sleep(1000);
      const under = await page.evaluate(() => window.__under);
      assert.ok(under.frames > 30, 'fixture: the watch ran');
      assert.deepEqual(under.bad, [], `nothing the move brought under the pointer could be pressed within ${HOLD_MS} ms at ${place}, x ${Math.round(x)}`);
      assert.equal(messagesPosted(rec).length, before + 1, `one message after ${gap} ms at ${place}`);
      assert.deepEqual([await page.evaluate(() => window.__acted), rec.dialogs.length], [[], 0], `nothing else acted after ${gap} ms at ${place}, x ${Math.round(x)}`);
      await waitBoxOpen(page);
      await statusQuiet(page, rec);
    }
    // The hold is over: Interrupt takes a press again.
    await page.locator('#interrupt').scrollIntoViewIfNeeded();
    await page.click('#interrupt');
    await waitFor('the interrupt to reach the child', async () => (await stdinOf(host)).some((m) => m.type === 'control_request' && m.request?.subtype === 'interrupt'));
    await page.unrouteAll({ behavior: 'ignoreErrors' });
    await assertCleanPage(page, rec, con.origin);
  });
});

test('the held box\'s own Interrupt and Stop, pressed by the pointer on a phone (390x844) where the box covers the pair beside Send: neither can be pressed for the hold after the box comes, Interrupt reaches Claude Code and is said in the box, and Stop asks and ends the console', { timeout: 150000 }, async () => {
  await withConsole({ context: { usual: true } }, async ({ host, con, context }) => {
    const { page, rec } = await openPage(context, null);
    await page.setViewportSize({ width: 390, height: 844 });
    await page.goto(con.url);
    await waitBoxOpen(page);
    await statusQuiet(page, rec);
    // From the frame the box is laid out: when each of the two could first be pressed.
    await page.evaluate(() => {
      window.__pair = { came: null, on: null };
      const tick = () => {
        const b = document.getElementById('held-interrupt'), laid = b.getBoundingClientRect().height > 0, t = performance.now();
        if (laid && window.__pair.came === null) window.__pair.came = t;
        if (laid && !b.disabled && window.__pair.on === null) window.__pair.on = t;
        requestAnimationFrame(tick);
      };
      requestAnimationFrame(tick);
    });
    await send(page, host, `ASKJSON ${JSON.stringify({ tool: 'Bash', description: TALL.description, input: TALL })}`);
    const asked = await nextRequest(host, 0);
    await cardFor(page, asked.request_id).waitFor();
    await waitFor('the pair to be on', () => page.evaluate(() => window.__pair.on !== null));
    const pair = await page.evaluate(() => window.__pair);
    assert.ok(pair.on - pair.came >= HOLD_MS, `the pair waits before it can be pressed (${Math.round(pair.on - pair.came)} ms)`);
    await page.evaluate(() => document.getElementById('message').scrollIntoView({ block: 'end' }));
    await painted(page);
    assert.notDeepEqual(await blocked(page, ['#interrupt', '#stop']), [], 'fixture: with the message box brought into view the held box covers the pair beside Send');
    // With the box scrolled to its end and an interrupt that fails, the sentence is still in sight beside the pair: the box
    // covers the one beside Send. (The turn still runs, so nothing takes the sentence away.)
    await page.route((url) => url.pathname === '/interrupt', (route) => route.fulfill({ status: 500, contentType: 'application/json', body: '{}' }), { times: 1 });
    await page.evaluate(() => { document.getElementById('pending').scrollTop = 1e6; });
    await waitFor('the pair to be on for the failing press', async () => !(await page.locator('#held-interrupt').isDisabled()));
    await page.click('#held-interrupt');
    await waitFor('what became of it, in the box', async () => /中断の頼みがどうなったか分かりません/.test(await page.locator('#held-msg').textContent()));
    await page.evaluate(() => { document.getElementById('pending').scrollTop = 1e6; });
    await painted(page);
    assert.ok(await page.evaluate(() => document.getElementById('pending').scrollTop) > 30, 'fixture: the box is scrolled');
    assert.deepEqual(await blocked(page, ['#held-msg', ...HELD_TURN]), [], 'the sentence and the pair, with the box at its end');
    // What the box says of a press, whenever it says it: the sentence goes when the turn has ended.
    await page.evaluate(() => {
      const said = document.getElementById('held-msg');
      window.__held = [];
      new MutationObserver(() => { if (said.textContent && said.getBoundingClientRect().height > 0) window.__held.push(said.textContent); }).observe(said, { childList: true, characterData: true, subtree: true, attributes: true });
    });
    await waitFor('the pair to be on once more', async () => !(await page.locator('#held-interrupt').isDisabled()));
    await page.click('#held-interrupt');
    await waitFor('the interrupt to reach the child', async () => (await stdinOf(host)).some((m) => m.type === 'control_request' && m.request?.subtype === 'interrupt'));
    await waitFor('its answer in the box', () => page.evaluate(() => window.__held.includes('中断を受け付けました。')));
    // The scripted Claude Code ends the turn and leaves its request open, so the box stands on, and with it the pair.
    assert.equal(await page.locator('#pending').isVisible(), true, 'fixture: the request still waits');
    await waitFor('the pair to be on again', async () => !(await page.locator('#held-stop').isDisabled()));
    rec.answers.push('accept');
    await page.click('#held-stop');
    await waitFor('the page to say the console stopped', async () => /停止しました/.test(await page.locator('#conn').textContent()), { timeout: 20000 });
    assert.equal(rec.dialogs.length, 1, 'Stop asked once');
    await con.exited;
  });
});

// V5 (§7) in a browser: a growth moment is drawn on a layer over the hero's figure frame only. The layer takes no space
// and no press, covers no control and moves none, and lies under the held box. Growth is real here: the host gains L1
// entries while the console runs, and the page learns of it at its next status read.
// Follows the page frame by frame from now until a moment's layer has been shown and has gone again (or the time runs
// out), and keeps what it saw for momentSeen: every change of where the laid-out controls stand and of whether the layer
// is shown; when the layer was shown and went; what it held and how it, the figure frame, the words and the 効果音 switch
// stood at the first frame it was shown; and which controls it covered. The watch is set up in one step and read in
// another, so that it stands before the status is read.
const MOMENT_WATCH = (limitMs) => { window.__moment = new Promise((resolve) => {
  const started = performance.now();
  const box = (node) => { const r = node.getBoundingClientRect(); return [r.left, r.top, r.right, r.bottom].map((v) => Math.round(v * 10) / 10); };
  const laid = (node) => { const r = node.getBoundingClientRect(); return r.width > 0 && r.height > 0; };
  // Every control laid out, under a name that a card drawn anew keeps: its id, else what it is and asks for.
  const controls = () => {
    const seen = new Map(), out = {};
    for (const node of document.querySelectorAll('button, select, textarea, input, summary')) {
      if (!laid(node)) continue;
      const name = node.id ? `#${node.id}` : [node.tagName.toLowerCase(), node.getAttribute('data-asks') || node.getAttribute('data-jump') || node.getAttribute('name') || '',
                                               node.getAttribute('value') || node.textContent.trim().slice(0, 24)].join(':');
      const n = (seen.get(name) || 0) + 1;
      seen.set(name, n);
      out[n > 1 ? `${name}~${n}` : name] = box(node).join(',');
    }
    return out;
  };
  const layer = document.getElementById('moment'), sound = document.getElementById('sound-switch');
  const out = { changes: [], shownAt: null, goneAt: null, frames: 0, first: null, exact: { shown: null, gone: null } };
  // When the layer was shown and when it went, read at the change itself: a frame can come late after a read is drawn.
  const hiding = new MutationObserver(() => {
    const t = performance.now() - started;
    if (!layer.hidden && out.exact.shown === null) out.exact.shown = t;
    if (layer.hidden && out.exact.shown !== null && out.exact.gone === null) out.exact.gone = t;
  });
  hiding.observe(layer, { attributes: true, attributeFilter: ['hidden'] });
  let last = null, after = 0;
  const tick = () => {
    const t = performance.now() - started, shown = !layer.hidden, now = controls(), places = JSON.stringify(now);
    out.frames += 1;
    if (!last || last.shown !== shown || last.places !== places) { last = { t: Math.round(t), shown, places }; out.changes.push(last); }
    if (shown && out.shownAt === null) {
      out.shownAt = t;
      const style = getComputedStyle(layer), words = layer.querySelector('p.moment-words'), l = box(layer);
      const figure = ['figure', 'art'].map((id) => document.getElementById(id)).find((node) => !node.hidden);
      out.first = {
        cls: layer.className, kids: Array.from(layer.children).map((n) => `${n.tagName.toLowerCase()}.${n.className}`),
        sparks: layer.querySelectorAll('.moment-ring > span.spark').length,
        copied: Array.from(layer.querySelectorAll('.moment-copy img')).map((img) => /^data:image\/svg\+xml;base64,/.test(img.getAttribute('src') || '')),
        words: words && words.textContent, wordsBox: words && box(words), ground: words && [getComputedStyle(words).backgroundColor, getComputedStyle(words).backgroundImage],
        said: document.getElementById('moment-said').textContent, saidRole: document.getElementById('moment-said').getAttribute('role'),
        style: [style.position, style.overflowX, style.overflowY, style.pointerEvents, style.zIndex],
        layer: l, frame: box(document.getElementById('figure-frame')), figure: figure ? box(figure) : null, sound: laid(sound) ? box(sound) : null,
        covered: Object.keys(now).filter((name) => {
          const [left, top, right, bottom] = now[name].split(',').map(Number);
          return Math.min(right, l[2]) - Math.max(left, l[0]) > 0.5 && Math.min(bottom, l[3]) - Math.max(top, l[1]) > 0.5;
        }),
      };
    }
    if (!shown && out.shownAt !== null && out.goneAt === null) out.goneAt = t;
    if (out.goneAt !== null) after += 1;
    if (after >= 20 || t > limitMs) { hiding.disconnect(); resolve(out); return; }
    requestAnimationFrame(tick);
  };
  requestAnimationFrame(tick);
}); };
const momentSeen = (page) => page.evaluate(() => window.__moment);
// What every moment that plays with motion allowed must show of its layer, whatever the layout.
// => where every control stood right before the read that brought the moment (before) and while its layer was shown (during)
function assertMoment(w, what, { words, stage }) {
  assert.ok(w.shownAt !== null && w.goneAt !== null && w.first && w.exact.shown !== null && w.exact.gone !== null,
            `${what}: fixture: the moment's layer was shown and went again (${JSON.stringify({ shownAt: w.shownAt, goneAt: w.goneAt, exact: w.exact, frames: w.frames })})`);
  const f = w.first, lasted = w.exact.gone - w.exact.shown;
  assert.deepEqual([f.words, f.said, f.saidRole], [words, words, 'status'], `${what}: its words stand on the layer and in the status region`);
  assert.equal(f.cls, stage ? 'moment stage' : 'moment', `${what}: the layer's kind`);
  if (stage) {
    assert.deepEqual(f.kids, ['div.moment-copy', 'div.moment-flash', 'div.moment-ring', 'p.moment-words'], `${what}: a transformation holds the copy, the flash, the ring and the words`);
    assert.ok(f.copied.length >= 1 && f.copied.every(Boolean) && f.sparks === 8, `${what}: the copy is the figure from before the read, in data: images, under a ring of eight sparkles (${JSON.stringify([f.copied, f.sparks])})`);
  } else {
    assert.deepEqual(f.kids, ['p.moment-words'], `${what}: a level-up is its words only`);
  }
  // Over the figure frame only, taking no space and no press, clipped to the frame, below the held box (z-index 10).
  assert.deepEqual(f.style, ['absolute', 'hidden', 'hidden', 'none', '1'], `${what}: the layer is out of the flow, clipped, takes no press and lies low`);
  assert.deepEqual(f.layer, f.frame, `${what}: the layer covers the figure frame exactly`);
  assert.deepEqual(f.frame, f.figure, `${what}: and the frame is the box of the figure shown`);
  assert.ok(f.wordsBox[0] >= f.layer[0] - 0.5 && f.wordsBox[1] >= f.layer[1] - 0.5 && f.wordsBox[2] <= f.layer[2] + 0.5 && f.wordsBox[3] <= f.layer[3] + 0.5,
            `${what}: the words are set within the frame (${JSON.stringify([f.wordsBox, f.layer])})`);
  // Their ground begins as nothing: it cut the figure's feet with a straight edge until 2026-12-24.
  assert.ok(f.ground[0] === 'rgba(0, 0, 0, 0)' && f.ground[1].startsWith('linear-gradient(rgba(255, 254, 251, 0), '), `${what}: the words' ground ends softly (${JSON.stringify(f.ground)})`);
  assert.deepEqual(f.covered, [], `${what}: the layer covers no control`);
  assert.ok(f.sound, `${what}: the 効果音 switch is laid out beside the frame`);
  // The scene ends by itself within three seconds (V5), and is a scene, not a blink.
  assert.ok(lasted <= 3000 && lasted >= 1000, `${what}: the scene ended by itself after ${Math.round(lasted)} ms`);
  // The layer coming, standing and going moves nothing: from the frame it is first shown to twenty frames after it went,
  // every control stands where it stood.
  const from = w.changes.findIndex((c) => c.shown);
  assert.ok(from > 0, `${what}: fixture: the watch stood before the read that brought the moment (${JSON.stringify(w.changes.map((c) => [c.t, c.shown]))})`);
  const stood = w.changes.slice(from).map((c) => JSON.parse(c.places));
  for (const name of ['#q-status', '#q-recent', '#q-backup', '#learn-start', '#sound-switch', '#send', '#interrupt', '#stop', '#message']) {
    assert.ok(name in stood[0], `${what}: fixture: ${name} is laid out and compared (${Object.keys(stood[0]).join(' ')})`);
  }
  for (const [i, places] of stood.entries()) {
    assert.deepEqual(places, stood[0], `${what}: no control moved while the layer was shown or as it went (change ${i} of ${stood.length}, ${w.changes[from + i].t} ms)`);
  }
  return { before: JSON.parse(w.changes[from - 1].places), during: stood[0] };
}
// The pixels of a picture that differ from another of the same size (-1 when the sizes differ).
function pixelsApart(a, b) {
  if (a.width !== b.width || a.height !== b.height) return -1;
  let n = 0;
  for (let y = 0; y < a.height; y += 1) {
    for (let x = 0; x < a.width; x += 1) {
      const p = a.pixel(x, y), q = b.pixel(x, y);
      if (p[0] !== q[0] || p[1] !== q[1] || p[2] !== q[2]) n += 1;
    }
  }
  return n;
}

// The bar to the next level and the words that count the levels gained (2026-12-24, piece "xp").
test('the bar to the next level on the smallest phone, in both views: a native bar with its name and value, on one line inside the hero, which stays within half the window while what waits is in the first screen; and the words of several levels gained stand on the small figure frame with no line broken inside a word', { timeout: 240000 }, async () => {
  await withConsole({ steps: { kind: 'animal', level: 2, propose_art: true }, context: { usual: true } }, async ({ host, con, context }) => {
    const { page, rec } = await openPage(context, null);
    await page.setViewportSize({ width: 360, height: 640 });
    await page.goto(con.url);
    await waitBoxOpen(page);
    await statusQuiet(page, rec);
    await waitFor('the waiting note', () => page.evaluate(() => !document.getElementById('wait-note').hidden));
    const bar = page.getByRole('progressbar', { name: '次のレベルまで' });
    const read = () => page.evaluate(() => {
      const box = (id) => { const r = document.getElementById(id).getBoundingClientRect(); return { left: r.left, top: r.top, right: r.right, bottom: r.bottom, width: r.width, height: r.height }; };
      const node = document.getElementById('st-progress');
      return { hero: box('hero'), row: box('st-next'), word: box('st-next-word'), bar: box('st-progress'), note: box('wait-note'), screen: innerHeight,
               value: node.value, max: node.max, said: node.getAttribute('aria-valuetext') };
    });
    for (const usual of [true, false]) {
      const what = usual ? 'the usual view' : 'the detailed view';
      assert.equal(await sized(page, 360, 640), 1);
      if (!usual) await page.click('#view-toggle');
      assert.equal(await page.locator('#view').getAttribute('class'), usual ? 'view usual' : 'view');
      await page.evaluate(() => window.scrollTo(0, 0));
      await painted(page);
      assert.equal(await bar.isVisible(), true, `${what}: the bar is there under its name`);
      const at = await read();
      assert.deepEqual([at.value, at.max, at.said], [50, 100, '100 のうち 50 まで来ました'], `${what}: one learning of 50 is level 3 and half of the next`);
      assert.ok(at.bar.width >= 60 && at.bar.height >= 6, `${what}: large enough to be read (${JSON.stringify(at.bar)})`);
      assert.ok(at.row.height < 24 && at.bar.left >= at.word.right, `${what}: beside its words, on one line (${JSON.stringify(at)})`);
      assert.ok(at.row.left >= at.hero.left && at.bar.right <= at.hero.right && at.row.bottom <= at.hero.bottom, `${what}: inside the hero`);
      if (usual) assert.ok(at.hero.height <= at.screen / 2 + 1, `the hero is at most half the window (${JSON.stringify(at.hero)})`);
      assert.ok(at.note.height > 0 && at.note.top >= 0 && at.note.bottom <= at.screen, `${what}: what waits is in the first screen (${JSON.stringify(at.note)})`);
      assert.equal(await noSideways(page), true, `${what}: no sideways scroll`);
    }
    await page.click('#view-toggle');
    // The fifty writes come before the watch: on a busy machine they alone can take as long as it lasts.
    assert.equal(await growTo(host, 105), 106);
    await sleep(500);
    await page.evaluate(MOMENT_WATCH, 12000);
    const lines = page.evaluate(() => new Promise((resolve) => {
      const layer = document.getElementById('moment');
      const look = () => {
        if (layer.hidden) { requestAnimationFrame(look); return; }
        const p = layer.querySelector('p.moment-words'), line = parseFloat(getComputedStyle(p).lineHeight);
        resolve(Array.from(p.children).map((n) => [n.textContent, Math.round(n.getBoundingClientRect().height / line)]));
      };
      look();
    }));
    lines.catch(() => {}); // a moment that never shows is told by assertMoment, not by this promise when the page closes
    await refreshStatus(page);
    assertMoment(await momentSeen(page), 'a hundred levels at once', { words: '103 レベル上がって、成体になりました', stage: true });
    assert.deepEqual(await lines, [['103 レベル', 1], ['上がって、', 1], ['成体に', 1], ['なりました', 1]], 'each piece stands on one line');
    await assertCleanPage(page, rec, con.origin);
  });
});

test('a growth moment in a browser: a transformation and level-ups, as the host really grows, are drawn on a layer over the figure frame only, which covers no control, moves no request button, 効果音 switch or any other control at 390x844, 1280x720 and 1440x900, in the usual and the detailed view, and ends by itself within three seconds or at a press on the figure; under reduced motion it is its words only; and it lies under the held box', { timeout: 300000 }, async () => {
  await withConsole({ steps: { kind: 'animal', level: 2 }, context: { usual: true } }, async ({ host, con, context }) => {
    const { page, rec } = await openPage(context, null);
    await page.setViewportSize({ width: 390, height: 844 });
    await page.goto(con.url);
    await waitBoxOpen(page);
    await statusQuiet(page, rec);
    const brief = () => page.locator('#st-brief').textContent();
    assert.match(await brief(), /^Lv 3・/, 'fixture: the one listed is at level 3, an egg');
    assert.equal(await page.locator('#art').isVisible(), true, 'fixture: the egg is shown as the flat image');
    assert.deepEqual(await page.evaluate(() => [document.getElementById('sound-switch').getAttribute('aria-pressed'), document.getElementById('moment').hidden]), ['true', true],
                     'the 効果音 switch starts on, and no moment plays at the first read');
    // One moment: the host grows, the page is watched, and the status is read.
    const moment = async (level) => {
      const reached = await growTo(host, level);
      await sleep(500); // the page stands still
      await page.evaluate(MOMENT_WATCH, 12000);
      await refreshStatus(page);
      return { reached, watched: momentSeen(page) };
    };

    // 1. A phone, the usual view: the egg becomes a hatchling. The read itself redraws the hero (the layered starter in
    // the egg's place), so the controls are compared from the frame the layer first shows.
    assert.equal(await sized(page, 390, 844), 1);
    let m = await moment(5);
    assert.equal(m.reached, 6, 'fixture: two L1 entries are level 6, a hatchling');
    assertMoment(await m.watched, 'the transformation on a phone', { words: '3 レベル上がって、幼体になりました', stage: true });
    await figureShown(page);
    assert.match(await brief(), /^Lv 6・/);
    assert.deepEqual(await page.evaluate(() => { const layer = document.getElementById('moment'); return [layer.hidden, layer.children.length]; }), [true, 0],
                     'the scene ended at its final state: the new figure stands alone, and nothing is left on the layer');
    assert.equal(await noSideways(page), true, 'no sideways scroll on a phone');

    // 2. A laptop's one column: a level-up. Nothing but the level changes at this read, so the controls stand during the
    // moment exactly where they stood before the read.
    assert.equal(await sized(page, 1280, 720), 1);
    m = await moment(7);
    assert.equal(m.reached, 8, 'fixture: three L1 entries are level 8');
    let stood = assertMoment(await m.watched, 'the level-up in a laptop\'s one column', { words: '2 レベル上がって、Lv 8 になりました', stage: false });
    assert.deepEqual(stood.during, stood.before, 'every request button, the 効果音 switch and every other control stand during the moment where they stood before the read');

    // 3. Three columns: a level-up that a press on the figure ends at once. The press is the pointer's own, at the middle
    // of the frame: the layer takes no press, so it reaches the figure under it. The level passed is one at which the
    // first branch opens, and the read says so (V7): the notice in the hero, as text, and the request last in its row.
    assert.equal(await sized(page, 1440, 900), 3);
    const frameAt = await page.locator('#figure-frame').boundingBox();
    const postsBefore = rec.requests.filter((r) => r.method !== 'GET').length;
    m = await moment(10);
    assert.equal(m.reached, 11, 'fixture: four L1 entries are level 11');
    await waitFor('the moment to show', () => page.evaluate(() => !document.getElementById('moment').hidden), { interval: 20, timeout: 10000 });
    await sleep(300);
    await page.mouse.click(frameAt.x + frameAt.width / 2, frameAt.y + frameAt.height / 2);
    const pressed = await m.watched;
    assert.ok(pressed.exact.shown !== null && pressed.exact.gone !== null && pressed.first, 'fixture: the level-up was shown and went');
    assert.deepEqual([pressed.first.words, pressed.first.kids, pressed.first.covered], ['3 レベル上がって、Lv 11 になりました', ['p.moment-words'], []]);
    assert.ok(pressed.exact.gone - pressed.exact.shown < 1000, `a press on the figure ends the scene at once, well before it would end by itself (${Math.round(pressed.exact.gone - pressed.exact.shown)} ms)`);
    const afterPress = pressed.changes.slice(pressed.changes.findIndex((c) => c.shown)).map((c) => c.places);
    assert.equal(new Set(afterPress).size, 1, 'and neither the layer nor the press moved a control');
    assert.equal(rec.requests.filter((r) => r.method !== 'GET').length, postsBefore, 'the press is taken from nothing else: nothing was sent');
    assert.deepEqual(await page.evaluate(() => { const n = document.getElementById('branch-note'); return [n.tagName, n.hidden, n.textContent, n.getBoundingClientRect().height > 0]; }),
                     ['P', false, '職業を選べるようになりました', true], 'a due branch is said in the hero, as text');
    assert.deepEqual((await page.evaluate(() => Array.from(document.querySelectorAll('button.q')).filter((b) => !b.hidden).map((b) => b.textContent))).slice(-1), ['職業の候補を出して'],
                     'and its request stands last in the row of requests');

    // 4. A phone, the detailed view, the wardrobe open: the figure's column spans the hero, with the wardrobe's choices
    // under it. A level-up moves and covers none of them.
    assert.equal(await sized(page, 390, 844), 1);
    await page.click('#view-toggle');
    assert.equal(await page.locator('#view').getAttribute('class'), 'view', 'fixture: the detailed view');
    await page.evaluate(() => window.scrollTo(0, 0));
    await page.locator('#wardrobe > summary').click();
    assert.equal(await page.locator('#wear-head input[type=radio]').first().isVisible(), true, 'fixture: the wardrobe is open under the figure');
    m = await moment(12);
    assert.equal(m.reached, 13, 'fixture: five L1 entries are level 13');
    stood = assertMoment(await m.watched, 'the level-up on a phone, the detailed view with the wardrobe open', { words: '2 レベル上がって、Lv 13 になりました', stage: false });
    assert.deepEqual(stood.during, stood.before, 'the wardrobe\'s choices and every other control stand where they stood before the read');
    assert.equal(await noSideways(page), true, 'no sideways scroll on a phone, the branch\'s notice in the hero');
    await page.click('#view-toggle');
    assert.equal(await page.locator('#view').getAttribute('class'), 'view usual');

    // 5. Under the held box, in a low window (a phone on its side), the owner asking for less motion. A request waits:
    // its box is held at the window's lower edge and reaches the figure frame. The hatchling becomes a young one; the
    // moment is its words only, and they stand in the part of the frame the held box covers. The picture of that part
    // is the same with the moment as before it. That the picture would show a layer above the box is shown by the driver
    // lifting the layer over the box for one picture, and taking the lift away.
    await page.emulateMedia({ reducedMotion: 'reduce' });
    assert.equal(await sized(page, 844, 390), 1);
    await send(page, host, `ASKJSON ${JSON.stringify({ tool: 'Bash', description: TALL.description, input: TALL })}`);
    const asked = await nextRequest(host, 0);
    await cardFor(page, asked.request_id).waitFor();
    await sleep(600); // the card's buttons are armed: the box looks as it will
    const boxes = () => page.evaluate(() => {
      const r = (id) => { const b = document.getElementById(id).getBoundingClientRect(); return { left: b.left, top: b.top, right: b.right, bottom: b.bottom, height: b.height }; };
      return { frame: r('figure-frame'), held: r('pending'), position: getComputedStyle(document.getElementById('pending')).position, z: getComputedStyle(document.getElementById('pending')).zIndex };
    });
    await page.evaluate(() => window.scrollTo(0, 0));
    await painted(page);
    let at = await boxes();
    // Three quarters of the frame under the box, when the page can be scrolled that far.
    await page.evaluate((y) => window.scrollTo(0, y), Math.max(0, Math.round(at.frame.top - (at.held.top - at.frame.height / 4))));
    await painted(page);
    at = await boxes();
    assert.deepEqual([at.position, at.z], ['fixed', '10'], 'fixture: the held box is fixed to the window, at z-index 10');
    const clip = { x: Math.ceil(Math.max(at.frame.left, at.held.left)) + 2, y: Math.ceil(Math.max(at.frame.top, at.held.top)) + 2 };
    clip.width = Math.floor(Math.min(at.frame.right, at.held.right)) - 2 - clip.x;
    clip.height = Math.floor(Math.min(at.frame.bottom, at.held.bottom)) - 2 - clip.y;
    assert.ok(clip.width >= 40 && clip.height >= 30, `fixture: the held box lies over a part of the figure frame (${JSON.stringify({ clip, at })})`);
    const picture = async () => decodePng(await page.screenshot({ clip }));
    const without = await picture();
    assert.equal(pixelsApart(without, await picture()), 0, 'fixture: two pictures of the held box over the frame, nothing playing, are the same');
    const reached = await growTo(host, 20);
    assert.equal(reached, 21, 'fixture: eight L1 entries are level 21, a young one');
    const shown = page.evaluate(() => new Promise((resolve) => {
      const layer = document.getElementById('moment');
      const look = () => (layer.hidden ? requestAnimationFrame(look) : resolve(true));
      look();
    }));
    await refreshStatus(page);
    await shown;
    const layerNow = () => page.evaluate(() => {
      const layer = document.getElementById('moment'), words = layer.querySelector('p.moment-words'), r = words && words.getBoundingClientRect();
      return { shown: !layer.hidden, kids: Array.from(layer.children).map((n) => `${n.tagName.toLowerCase()}.${n.className}`), words: words && words.textContent,
               motion: words && getComputedStyle(words).animationName, wordsBox: r && { left: r.left, top: r.top, right: r.right, bottom: r.bottom },
               said: document.getElementById('moment-said').textContent };
    });
    const first = await layerNow();
    assert.deepEqual([first.shown, first.kids, first.words, first.motion, first.said], [true, ['p.moment-words'], '8 レベル上がって、若者になりました', 'none', '8 レベル上がって、若者になりました'],
                     'under reduced motion the transformation is its words only, and nothing on the layer animates');
    assert.ok(first.wordsBox.bottom > clip.y + 4 && first.wordsBox.top < clip.y + clip.height && first.wordsBox.right > clip.x && first.wordsBox.left < clip.x + clip.width,
              `fixture: the words stand in the part of the frame the held box covers (${JSON.stringify({ words: first.wordsBox, clip })})`);
    const under = await picture();
    await page.evaluate(() => { document.getElementById('moment').style.zIndex = '20'; });
    await painted(page);
    const lifted = await picture();
    await page.evaluate(() => { document.getElementById('moment').removeAttribute('style'); });
    await painted(page);
    const again = await picture();
    assert.equal((await layerNow()).shown, true, 'fixture: the moment was still on the frame when the last picture was taken');
    assert.equal(pixelsApart(without, under), 0, 'the held box looks the same with the moment under it: the layer lies under the held box');
    assert.ok(pixelsApart(without, lifted) > 30, `fixture: lifted above the box by the driver, the moment would show there (${pixelsApart(without, lifted)} pixels differ)`);
    assert.equal(pixelsApart(without, again), 0, 'and with the lift taken away it is hidden again');
    await waitFor('the moment to end by itself', async () => !(await layerNow()).shown, { timeout: 5000 });
    await page.locator(ANSWERS[1]).click();
    await waitFor('the deny to reach the child', async () => (await answersFor(host, asked.request_id))[0]);
    await assertCleanPage(page, rec, con.origin);
  });
});

// V4 (§6) in a browser: the companion's words keep their markdown form, built of the page's own elements, and stay inert.
const MD_REPLY = [
  '## きょうのまとめ',
  '',
  '| 項目 | 内容 | 場所 | 回数 |',
  '|---|---|---|---:|',
  '| 学習 | **順調**に進みました | ~/kairomone/logs | 3 |',
  '| バックアップ | `verify` まで終わりました | ~/backups/popo-2026.json | 1 |',
  '',
  '3. `~/backups` を確かめる',
  '4. 3~5 回の学習を続ける',
  '10. 最後に [記録](https://example.com/a?b=1) を見る',
  '',
  '保存先は ~/backups/popo です。*/backups/*.json と ~/.kairos もそのままです。',
].join('\n');

test('a reply with a heading, a table, a numbered list and paths with ~ keeps its form in a browser: the table scrolls sideways in its own box on a phone (390x844) and the page does not, the numbered items show the numbers they were written with beside their text, every tilde and a path\'s asterisks stay, and a link is text; on a laptop the table needs no scrolling', { timeout: 150000 }, async () => {
  await withConsole({ context: { usual: true } }, async ({ host, con, context }) => {
    const { page, rec } = await openPage(context, null);
    await page.setViewportSize({ width: 390, height: 844 });
    await page.goto(con.url);
    await waitBoxOpen(page);
    await statusRead(page);
    await send(page, host, `SAY ${JSON.stringify(MD_REPLY)}`);
    await waitFor('the turn to end', async () => (await turnEnds(page)) === 1);
    const reply = page.locator('#log > li.msg.assistant').last();
    const body = reply.locator('.bubble > .body');
    assert.equal(await body.getAttribute('class'), 'body md', 'the reply is shown in its markdown form');
    const built = await body.evaluate((node) => ({
      blocks: Array.from(node.children).map((n) => n.tagName.toLowerCase() + (n.className ? `.${n.className}` : '')),
      heading: Array.from(node.querySelectorAll('h5')).map((n) => n.textContent),
      head: Array.from(node.querySelectorAll('.md-table thead th')).map((c) => c.textContent),
      rows: Array.from(node.querySelectorAll('.md-table tbody tr')).map((tr) => Array.from(tr.children).map((c) => `${c.tagName.toLowerCase()}:${c.textContent}`)),
      // (:scope: the conversation is itself a list, so a bare "ol code" would match the table's code as well)
      marks: [':scope .md-table strong', ':scope .md-table code', ':scope ol code'].map((selector) => Array.from(node.querySelectorAll(selector)).map((n) => n.textContent).join('|')),
      numbers: Array.from(node.querySelectorAll('ol > li > span.md-n')).map((n) => n.textContent),
      items: Array.from(node.querySelectorAll('ol > li')).map((li) => Array.from(li.children).filter((n) => !n.matches('span.md-n')).map((n) => n.textContent).join('|')),
      last: node.lastElementChild ? node.lastElementChild.textContent : null,
      made: Array.from(new Set(Array.from(node.querySelectorAll('*')).map((n) => n.tagName.toLowerCase()))).sort(),
      attributes: Array.from(node.querySelectorAll('*')).flatMap((n) => Array.from(n.attributes).map((a) => a.name)).filter((name) => name !== 'class'),
    }));
    assert.deepEqual(built.blocks, ['h5', 'div.md-table', 'ol', 'p'], 'a heading below the page\'s own levels, the table in its box, the list, the paragraph');
    assert.deepEqual(built.heading, ['きょうのまとめ']);
    assert.deepEqual(built.head, ['項目', '内容', '場所', '回数']);
    assert.deepEqual(built.rows, [['td:学習', 'td:順調に進みました', 'td:~/kairomone/logs', 'td:3'], ['td:バックアップ', 'td:verify まで終わりました', 'td:~/backups/popo-2026.json', 'td:1']]);
    assert.deepEqual(built.marks, ['順調', 'verify', '~/backups'], 'strong and code are the page\'s own elements');
    assert.deepEqual(built.numbers, ['3.', '4.', '10.'], 'each numbered item shows the number it was written with');
    assert.deepEqual(built.items, ['~/backups を確かめる', '3~5 回の学習を続ける', '最後に 記録（https://example.com/a?b=1） を見る'], 'a tilde between digits stays, and a link is its words and its address, as text');
    assert.equal(built.last, '保存先は ~/backups/popo です。*/backups/*.json と ~/.kairos もそのままです。', 'two paths with ~ in one paragraph strike nothing out, and a path\'s asterisks stay');
    assert.deepEqual(built.made, ['code', 'div', 'h5', 'li', 'ol', 'p', 'span', 'strong', 'table', 'tbody', 'td', 'th', 'thead', 'tr'], 'only these elements are made: no link, image or struck text');
    assert.deepEqual(built.attributes, [], 'and none carries an attribute but its class');

    const laidOut = () => body.evaluate((node) => {
      const box = node.querySelector('.md-table'), r = box.getBoundingClientRect(), bubble = node.closest('.bubble').getBoundingClientRect();
      const cells = Array.from(box.querySelectorAll('thead th')).map((c) => { const q = c.getBoundingClientRect(); return [q.left, q.right]; });
      return { overflowX: getComputedStyle(box).overflowX, scrollWidth: box.scrollWidth, clientWidth: box.clientWidth, scrollLeft: box.scrollLeft,
               box: [r.left, r.right], bubble: [bubble.left, bubble.right], cells, pageX: scrollX, vw: innerWidth,
               numbers: Array.from(node.querySelectorAll('ol > li')).map((li) => {
                 const n = li.querySelector('span.md-n').getBoundingClientRect(), t = li.querySelector('p').getBoundingClientRect();
                 return { beside: n.right <= t.left + 1 && n.width > 0, sameRow: Math.abs(n.top - t.top) < 4, inside: t.right <= bubble.right + 0.5 };
               }) };
    });
    // A phone: the table is wider than the reply, and its own box scrolls sideways; the page does not.
    assert.equal(await sized(page, 390, 844), 1);
    await sleep(2100); // the view's move to the conversation (CARRY_MS) is past: a scroll within it holds the pointer off the page
    await body.locator('.md-table').scrollIntoViewIfNeeded();
    await painted(page);
    const phone = await laidOut();
    assert.equal(phone.overflowX, 'auto', 'the table\'s box scrolls sideways');
    assert.ok(phone.scrollWidth > phone.clientWidth + 20, `fixture: on a phone the table is wider than its box (${JSON.stringify(phone)})`);
    assert.ok(phone.box[1] <= phone.bubble[1] + 0.5 && phone.bubble[1] <= phone.vw + 0.5, `the box stays inside the reply, and the reply inside the window (${JSON.stringify(phone)})`);
    assert.ok(phone.cells[3][1] > phone.box[1] + 1, `fixture: the last column is out of sight before the box is scrolled (${JSON.stringify(phone)})`);
    assert.equal(await noSideways(page), true, 'the page itself does not scroll sideways');
    assert.deepEqual(phone.numbers, Array(3).fill({ beside: true, sameRow: true, inside: true }), 'each number stands left of its text, on its row, inside the reply');
    // The owner scrolls the box: a wheel turned sideways over the table.
    const over = await body.locator('.md-table').boundingBox();
    assert.equal(await page.evaluate(([x, y]) => { const top = document.elementFromPoint(x, y); return !!(top && top.closest('.md-table')); }, [over.x + over.width / 2, over.y + over.height / 2]), true,
                 'fixture: the middle of the table is in the window, under the pointer');
    await page.mouse.move(over.x + over.width / 2, over.y + over.height / 2);
    await page.mouse.wheel(phone.scrollWidth, 0);
    await waitFor('the box to scroll to its end', async () => { const now = await laidOut(); return now.scrollLeft > 0 && now.scrollLeft >= now.scrollWidth - now.clientWidth - 1; }, { timeout: 5000 });
    const scrolled = await laidOut();
    assert.ok(scrolled.cells[3][1] <= scrolled.box[1] + 1 && scrolled.cells[0][0] < scrolled.box[0], `scrolled, the box shows the last column, the first gone to the left (${JSON.stringify(scrolled)})`);
    assert.deepEqual([scrolled.pageX, await noSideways(page)], [0, true], 'and the page stayed where it was');
    // A laptop: the same table fits its reply.
    for (const [width, height, columns] of [[1280, 720, 1], [1440, 900, 3]]) {
      assert.equal(await sized(page, width, height), columns);
      const wide = await laidOut();
      assert.ok(wide.scrollWidth <= wide.clientWidth + 1, `at ${width}x${height} the table needs no scrolling (${JSON.stringify(wide)})`);
      assert.deepEqual(wide.numbers, Array(3).fill({ beside: true, sameRow: true, inside: true }), `the numbers stand beside their text at ${width}x${height}`);
      assert.equal(await noSideways(page), true, `no sideways scroll at ${width}x${height}`);
    }
    await assertCleanPage(page, rec, con.origin);
  });
});

// A reply shown while it is written (2026-12-24), from Claude Code's own line to the screen: the pieces are those of a
// captured reply (fixtures/stream_lines.json) at the pace they were captured at. The page is read at every frame.
const TEA = JSON.parse(fsSync.readFileSync(path.join(ASSETS, 'fixtures', 'stream_lines.json'), 'utf8')).tea
  .map(([, line]) => line.event?.delta).filter((delta) => delta?.type === 'text_delta').map((delta) => delta.text);
test('a reply appears while it is written, in small steps and in one entry that keeps its place when it is finished; the log follows it, and an owner who scrolled up a little is left there; 中断 keeps what was written and raises no alert; a half reply survives a reload and stays on a page that closes', { timeout: 150000 }, async () => {
  await withConsole({ context: { usual: true } }, async ({ host, con, context }) => {
    const { page, rec } = await openPage(context, con.url);
    await waitBoxOpen(page);
    await send(page, host, `SAY ${JSON.stringify(Array.from({ length: 30 }, (_, i) => `${i} 行目`).join('\n'))}`);
    await waitFor('the first turn to end', async () => (await turnEnds(page)) === 1);
    const watch = () => page.evaluate(() => {
      const log = document.getElementById('log'), before = log.querySelectorAll('li.msg.assistant').length;
      const seen = window.__seen = [];
      const look = () => {
        const all = log.querySelectorAll('li.msg.assistant'), li = all.length > before ? all[all.length - 1] : null;
        if (li) {
          const body = li.querySelector('.body'), text = body.textContent;
          const last = seen[seen.length - 1];
          if (!last || last.text !== text || last.done !== !!li.querySelector('time')) {
            seen.push({ at: performance.now(), text, n: all.length - before, done: !!li.querySelector('time'), strip: document.getElementById('thinking-text').textContent,
                        gap: Math.round(log.scrollHeight - log.scrollTop - log.clientHeight), top: Math.round(li.getBoundingClientRect().top), height: Math.round(body.getBoundingClientRect().height) });
          }
        }
        window.__look = requestAnimationFrame(look);
      };
      look();
    });
    const seenAll = () => page.evaluate(() => { cancelAnimationFrame(window.__look); return window.__seen; });

    await watch();
    // Three steps apart: all the words, their finished text, the turn's end. The strip under the log goes at the end and
    // the log grows by its height then, which moves every entry and is no matter of the draft.
    await send(page, host, `WRITE ${JSON.stringify({ pieces: TEA, every: 0.021, steps: true })}`);
    await waitFor('the last words of it', () => page.evaluate(() => { const all = window.__seen; return all.length > 0 && all[all.length - 1].text.endsWith('高めの湯温で淹れるのが基本です。'); }));
    await setFlag(host, 'finish_2');
    await waitFor('the finished text', () => page.evaluate(() => { const all = window.__seen; return all.length > 0 && all[all.length - 1].done; }));
    await setFlag(host, 'end_2');
    await waitFor('the turn to end', async () => (await turnEnds(page)) === 2);
    await painted(page);
    const seen = await seenAll(), writing = seen.filter((s) => !s.done), done = seen[seen.length - 1];
    // (The steps themselves are timed in test_console_logic.mjs, on a clock of its own; these bounds leave a busy machine room.)
    assert.ok(writing.length >= 12, `the reply was seen in ${writing.length} states before it was finished`);
    assert.ok(seen.every((s) => s.n === 1), 'in one entry');
    assert.ok(writing.every((s) => s.strip === '返事を書いています'), 'and the strip says so');
    const jumps = writing.slice(1).map((s, i) => Math.abs(s.text.length - writing[i].text.length));
    assert.ok(Math.max(...jumps) < done.text.length / 4, `no step brings a heap of words at once (${Math.max(...jumps)})`);
    assert.ok(seen.every((s) => s.gap <= 1), 'the log keeps its end in view');
    assert.equal(done.done, true);
    const full = await page.evaluate(() => document.querySelector('#log > li.msg.assistant:nth-last-of-type(2) .md-table, #log .md-table') !== null);
    assert.equal(full, true, 'the table of the reply is a table');
    // The finished text is what was being written: with every word there already, nothing moves as it takes its place.
    const whole = writing[writing.length - 1];
    assert.equal(whole.text, done.text, 'fixture: every word stood there before the finished text came');
    assert.deepEqual([whole.top, whole.height], [done.top, done.height], 'the entry stays where it was');

    // The owner reads something further up while a reply is written: 60 px, less than what an event has always pulled back.
    await send(page, host, `WRITE ${JSON.stringify({ pieces: [...TEA, '\n\n', ...TEA], every: 0.021, hold: true })}`);
    await waitFor('the words to come', () => page.evaluate(() => (document.querySelector('#log > li.msg.assistant:last-child .body')?.textContent.length || 0) > 60 && document.getElementById('thinking-text').textContent === '返事を書いています'));
    const box = await page.locator('#log').boundingBox();
    await page.mouse.move(box.x + box.width / 2, box.y + box.height / 2);
    await page.mouse.wheel(0, -60);
    await sleep(150);
    const at = await page.evaluate(() => { const log = document.getElementById('log'); return { top: log.scrollTop, height: log.scrollHeight }; });
    await waitFor('more words', () => page.evaluate((h) => document.getElementById('log').scrollHeight > h + 80, at.height));
    assert.equal(await page.evaluate(() => document.getElementById('log').scrollTop), at.top, 'the words go on below, and the owner stays where they are');

    // A half reply, all of its pieces read, survives a reload.
    await waitFor('the last piece', async () => (await jsonl(host, 'written.jsonl')).length === 2);
    const half = () => page.evaluate(() => { const li = document.querySelector('#log > li.msg.assistant:last-child'); return li && !li.querySelector('time') ? li.querySelector('.body').textContent : null; });
    await waitFor('the last words', async () => (await half()) === done.text + done.text);
    const before = await half();
    await page.reload();
    await waitFor('the half reply after the reload', async () => (await half()) === before);

    // 中断: what was written is the reply; the page raises no alert, and the box opens again.
    await page.click('#interrupt');
    await waitFor('the interrupted turn to end', async () => (await turnEnds(page)) === 3);
    await waitBoxOpen(page);
    assert.equal(await page.locator('#log > li.alert').count(), 0, 'the owner\'s own 中断 is no conversation from elsewhere');
    assert.equal(await page.locator('#log > li.turn-end.bad').count(), 0, 'nor a fault');
    assert.match(await page.locator('#log > li.turn-end').last().innerText(), /^応答の終わり: あなたが中断しました。/, 'the line says who ended it');
    assert.equal(await page.evaluate(() => Array.from(document.querySelectorAll('#log > li.msg.assistant')).slice(-1)[0].querySelector('.body').textContent), before);
    assert.equal((await stdinOf(host)).filter((m) => m.request?.subtype === 'interrupt').length, 1, 'and one interrupt was sent');

    // A page that closes with a half reply keeps it and says that no more came.
    await send(page, host, `WRITE ${JSON.stringify({ pieces: TEA.slice(0, 20), hold: true })}`);
    await waitFor('the half reply', async () => ((await half()) || '').includes('紅茶は茶葉を揉んで'));
    const gap = () => page.evaluate(() => { const log = document.getElementById('log'); return Math.round(log.scrollHeight - log.scrollTop - log.clientHeight); });
    assert.ok(await gap() <= 1, 'fixture: the log stands at its end');
    con.pressEnter();
    await waitFor('the page to be signed out', async () => (await page.locator('#conn').getAttribute('class')) === 'conn lost');
    assert.match(await page.locator('#log > li.msg.assistant').last().textContent(), /紅茶は茶葉を揉んで[^]*この画面に届いたのは、ここまでです。$/);
    assert.equal(await page.locator('#thinking').isHidden(), true);
    assert.ok(await gap() <= 1, 'and that line is in view: the log stands at its end again');
    // The 403 a signed-out page is answered is written to the browser's console by the browser itself.
    assert.deepEqual([rec.errors, await page.evaluate(() => window.__qaCsp)], [[], []]);
  });
});

// V1 (§4 Where) in a browser, with the real console and its records: the 返事 row under the conversation holds an answer
// for an item the companion's latest reply created, and for nothing else. The scripted Claude Code reports the tool call
// and its result as the real one would (the result's text is what the tool returned when the fixture made the record);
// whether the item waits, its name and its identifiers are read from the host's records by the console's own /status.
// With it, V8 from the console's own vocabulary: the creation panel, laid out while a draft waits, names its traits in
// the owner's language.
test('the 返事 row in a browser, from the console\'s own events and the host\'s records: empty for items that only wait, and after a request the creation panel sent with its traits\' Japanese names; after a successful turn whose propose result named an item, its answer, labelled from the record, laid out at the head of the composer on a phone (390x844) and a laptop; a press sends its fixed words and identifiers at once and never through the box, and with the owner\'s words in the box sends nothing; nothing after an interrupted turn; and a reload builds the row again', { timeout: 240000 }, async () => {
  await withConsole({ context: { usual: true }, prepare: (host) => rubyStep(host, 'items.rb', ITEMS_RB, []) }, async ({ host, con, context }) => {
    const items = JSON.parse(await fs.readFile(path.join(host.reports, 'items.json'), 'utf8'));
    assert.match(items.proposal, /^[0-9a-f]{64}$/, 'fixture: a profile proposal waits');
    assert.match(items.draft, /^[0-9a-f]{64}$/, 'fixture: a creation draft waits');
    const { page, rec } = await openPage(context, null);
    await page.setViewportSize({ width: 390, height: 844 });
    await page.goto(con.url);
    await waitBoxOpen(page);
    await statusQuiet(page, rec);
    // Without the start of an ID since 2026-12-24: each waits alone of its kind.
    const PROFILE_LABEL = 'プロフィールの案「ポポ二世」を受け入れる';
    const DRAFT_LABEL = 'この案で「ポポ」を作る';
    const PROFILE_TEXT = `${ID_LINE}\nKairomone console_dot のプロフィールの案 ${items.proposal} を受け入れる`;
    const DRAFT_TEXT = `${ID_LINE}\n新しい Kairomone の案 ${items.draft}（識別子: popo）を受け入れて作って`;
    const row = () => page.evaluate(() => {
      const node = document.getElementById('reply-row');
      return { hidden: node.hidden, holds: Array.from(node.children).map((b) => `${b.tagName.toLowerCase()}.${b.className}:${b.textContent}`) };
    });
    const EMPTY = { hidden: true, holds: [] };
    let ends = 0;
    const ended = async () => { ends += 1; await waitFor('the turn to end', async () => (await turnEnds(page)) === ends); await waitBoxOpen(page); };
    // What the result says of the item beyond its identifiers is not what the row shows: its name here is not the record's.
    const resultOf = (text) => JSON.stringify({ ...JSON.parse(text), piece: { name: '結果にだけある名前' }, profile: { name: '結果にだけある名前' } });
    const proposeProfile = (more = {}) => `RESULT ${JSON.stringify({ tool: `${KC_TOOL}kairomone_profile`, input: { command: 'propose', kairomone: 'console_dot' }, text: resultOf(items.proposed), ...more })}`;
    const proposeDraft = (more = {}) => `RESULT ${JSON.stringify({ tool: `${KC_TOOL}kairomone_create`, input: { command: 'propose', kairomone: 'popo' }, text: resultOf(items.drafted), ...more })}`;

    // Both items wait and are answered where they are listed; no reply of this session made them, so the row is empty.
    assert.deepEqual(await page.locator('#wait-list button.answer').allTextContents(), [PROFILE_LABEL], 'the waiting proposal is answered in the wait card');
    assert.deepEqual(await page.locator('#create-draft button.answer').allTextContents(), [DRAFT_LABEL], 'the waiting creation draft is answered in the create card');
    assert.equal(await page.locator('#sec-create').isVisible(), true, 'which the usual view lays out while a draft waits');
    // 2026-12-24: the fox drafted here is none of the library's figures, and the owner reads so above the button.
    // (Read by its class since the additions of the same day: the item also holds the sentences under its boxes.)
    const told = page.locator('#create-draft p.find-note');
    assert.equal(await told.textContent(), 'この案に合う姿は用意がないので、卵からかえると、同じ種類のほかの姿を借ります。');
    assert.ok((await told.boundingBox()).y < (await page.locator('#create-draft button.answer').boundingBox()).y);
    assert.deepEqual(await row(), EMPTY, 'an item that only waits has no answer under the conversation');

    // The creation panel, from the console's own vocabulary (V8): every trait by its name in the owner's language, no
    // two alike, and the request sends the names. The scripted reply to it creates nothing, so the row stays empty.
    await page.locator('#create-fold > summary').click();
    const traits = await page.locator('#create-traits label').allTextContents();
    assert.ok(traits.length >= 10 && traits.every((name) => name.trim() !== '' && !/[A-Za-z]/.test(name)) && new Set(traits).size === traits.length,
              `the creation panel names each trait in Japanese, no two alike (${JSON.stringify(traits)})`);
    assert.equal(await noSideways(page), true, 'no sideways scroll with the creation panel open on a phone');
    for (const n of [0, 1]) await page.locator('#create-traits input[type=checkbox]').nth(n).check();
    await looksOn(page, '#create-place');
    await page.click('#create-place');
    const asked = await waitFor('the child to receive the creation request', async () => (await userLines(host))[0]);
    assert.equal(textOfLine(asked), `${ID_LINE}\n新しい Kairomone の案を作って。種類: おまかせ。性格・好きなこと: ${traits[0]}、${traits[1]}。識別子: あなたが決めて。ほかに: なし。プロフィールの案を全部見せて`,
                 'the creation request sends the names shown');
    await ended();
    assert.deepEqual(await row(), EMPTY, 'a reply that created nothing leaves the row empty');

    // A successful turn whose propose result names the proposal: its answer stands in the row, as the record names it.
    await send(page, host, proposeProfile());
    await ended();
    assert.deepEqual(await row(), { hidden: false, holds: [`button.answer:${PROFILE_LABEL}`] }, 'the row holds the answer for the item the reply created, and nothing else');
    const layout = () => page.evaluate(() => {
      const node = document.getElementById('reply-row'), composer = node.parentElement;
      const box = (n) => { const r = n.getBoundingClientRect(); return { left: r.left, top: r.top, right: r.right, bottom: r.bottom, height: r.height }; };
      const below = Array.from(composer.children).filter((n) => n !== node && n.matches('.quick') && n.getBoundingClientRect().height > 0);
      return { first: composer.firstElementChild === node, row: box(node), composer: box(composer), below: below.map(box),
               buttons: Array.from(node.children).map((b) => ({ ...box(b), clipped: b.scrollWidth > b.clientWidth + 1 })) };
    });
    const laidOutAt = async (width, height, columns) => {
      assert.equal(await sized(page, width, height), columns);
      const l = await layout(), size = `${width}x${height}`;
      assert.equal(l.first, true, `the row heads the composer at ${size}`);
      assert.ok(l.below.length === 2 && l.below.every((b) => b.top >= l.row.bottom - 1), `above the row of moves and the row of requests at ${size} (${JSON.stringify(l)})`);
      assert.ok(l.buttons.length === 1 && l.buttons.every((b) => b.height >= 44 && !b.clipped && b.left >= l.composer.left && b.right <= l.composer.right + 0.5),
                `its button is at least 44 px high, whole, and inside the composer at ${size} (${JSON.stringify(l)})`);
      assert.equal(await noSideways(page), true, `no sideways scroll at ${size}`);
    };
    await laidOutAt(390, 844, 1);
    await laidOutAt(1440, 900, 3);
    await laidOutAt(390, 844, 1);

    // The owner's words are in the box: the press sends nothing, leaves the box, and says so beside the row.
    await page.fill('#message', '書きかけ');
    const posts = messagesPosted(rec).length;
    await pressUnheld(page, '#reply-row button.answer');
    await waitFor('the note beside the row', async () => (await page.locator('#reply-row + p.press-note').count()) === 1);
    assert.equal(await page.locator('#reply-row + p.press-note').textContent(), ANSWER_HELD_SAID);
    await sleep(300);
    assert.deepEqual([messagesPosted(rec).length, await page.inputValue('#message')], [posts, '書きかけ'], 'nothing is sent and nothing is placed: an answer never joins the owner\'s words');
    // The box empty: one press sends the answer at once, its fixed words and identifiers after the ID line, and the box stays empty.
    await page.fill('#message', '');
    const lines = (await userLines(host)).length;
    await pressUnheld(page, '#reply-row button.answer');
    const accepted = await waitFor('the child to receive the answer', async () => (await userLines(host))[lines]);
    assert.equal(textOfLine(accepted), PROFILE_TEXT, 'the ID line, then the answer: identifiers only, no name');
    assert.deepEqual(messagesPosted(rec).slice(posts), [PROFILE_TEXT], 'one message, sent by the one press');
    assert.equal(await page.inputValue('#message'), '', 'the answer never passed through the box');
    // The scripted reply to it creates nothing: the row is empty with it, and the item, which still waits, stays answerable in its card.
    await ended();
    assert.deepEqual(await row(), EMPTY, 'a reply that created nothing leaves the row empty');
    assert.deepEqual(await page.locator('#wait-list button.answer').allTextContents(), [PROFILE_LABEL]);

    // The row holds an answer again; the owner's next message takes it away at once, whatever the turn then brings. That
    // turn is one the owner interrupts after its propose result arrived: it did not end as a success, so nothing stands
    // in the row after it either.
    await send(page, host, proposeProfile());
    await ended();
    assert.deepEqual(await row(), { hidden: false, holds: [`button.answer:${PROFILE_LABEL}`] }, 'fixture: the row holds the profile\'s answer again');
    await send(page, host, proposeDraft({ hold: true }));
    await waitFor('the result of the propose call', async () => (await page.locator('#log li.tool .badge').last().textContent()) === '結果');
    await waitFor('the box to close for the turn', async () => !(await boxOpen(page)));
    assert.deepEqual(await row(), EMPTY, 'the owner\'s next message took the row away, and nothing stands in it while the turn runs');
    await page.click('#interrupt');
    ends += 1;
    await waitFor('the turn to end', async () => (await turnEnds(page)) === ends);
    // (Until 2026-12-24 this line was marked as a fault, .bad; the owner's own 中断 is none.)
    assert.equal(await page.locator('#log > li.turn-end.keep').count(), 1, 'fixture: the interrupted turn did not end as a success');
    await waitBoxOpen(page);
    await statusRead(page);
    await sleep(900); // the status read that follows a Kairomone tool's result and the turn's end is drawn
    assert.deepEqual(await row(), EMPTY, 'after an interrupted turn the row is empty, though its result named the draft');
    assert.deepEqual(await page.locator('#create-draft button.answer').allTextContents(), [DRAFT_LABEL], 'the draft still waits and is answered in its card');

    // The same call in a turn that ends as a success: the draft's answer, which is the host's whoever is shown.
    await send(page, host, proposeDraft());
    await ended();
    assert.deepEqual(await row(), { hidden: false, holds: [`button.answer:${DRAFT_LABEL}`] }, 'the row holds the creation draft\'s answer, named from the record');
    // The row is read from the session's events: a reload builds it again once the status is read.
    await page.reload();
    await waitBoxOpen(page);
    await waitFor('the row after a reload', async () => !(await row()).hidden);
    assert.deepEqual(await row(), { hidden: false, holds: [`button.answer:${DRAFT_LABEL}`] }, 'a reload replays the session and the row stands as it did');
    const before = (await userLines(host)).length;
    await pressUnheld(page, '#reply-row button.answer');
    const made = await waitFor('the child to receive the creation answer', async () => (await userLines(host))[before]);
    assert.equal(textOfLine(made), DRAFT_TEXT, 'the creation answer names the draft and its listing ID');
    await ended();
    assert.deepEqual(await row(), EMPTY);
    await assertCleanPage(page, rec, con.origin);
  });
});

// The answer to a new draft is what the owner does next, and in a low window the reply pushed it under the lower edge
// after the view had moved to the conversation (2026-12-24, the first-hour review).
for (const [width, height] of [[1366, 650], [1180, 820], [390, 844]]) test(`in one column (${width}x${height}) the 返事 row comes into view when the turn of the owner's message brought it, and an owner who touched the page meanwhile is left where they are; a message from the box shows its reply, and the row of Send stays in the window while it runs`, { timeout: 240000 }, async () => {
  await withConsole({ context: { usual: true }, prepare: (host) => rubyStep(host, 'items.rb', ITEMS_RB, []) }, async ({ host, con, context }) => {
    const items = JSON.parse(await fs.readFile(path.join(host.reports, 'items.json'), 'utf8'));
    const { page, rec } = await openPage(context, con.url);
    await waitBoxOpen(page);
    await statusQuiet(page, rec);
    const propose = () => `RESULT ${JSON.stringify({ tool: `${KC_TOOL}kairomone_create`, input: { command: 'propose', kairomone: 'popo' }, text: items.drafted })}`;
    const inView = () => page.evaluate(() => { const r = document.getElementById('reply-row').getBoundingClientRect(); return r.height > 0 && r.top >= 0 && r.bottom <= innerHeight + 1; });
    let ends = 0;
    const ended = async () => { ends += 1; await waitFor('the turn to end', async () => (await turnEnds(page)) === ends, { timeout: 20000 }); await waitBoxOpen(page); };
    // The fake does what a message says, so what the page sends is replaced on its way to the console.
    // It is the first message, as a new owner's is: the log is low when the view moves and grows with the turn.
    const size = `${width}x${height}`;
    assert.equal(await sized(page, width, height), 1, size);
    await page.route((url) => url.pathname === '/message', (route) => route.continue({ postData: JSON.stringify({ text: `${ID_LINE}\n${propose()}` }) }), { times: 1 });
    // At one size the turn is over and read before the first move has ended; at the others, as with a real reply, the read
    // that names the draft comes long after it.
    let drafted = width === 1366;
    await page.route((url) => url.pathname === '/status', async (route) => {
      const response = await route.fetch(), data = await response.json();
      if (!drafted && await turnEnds(page) > 0) { await sleep(1500); drafted = true; }
      if (!drafted) data.creation_draft = null;
      await route.fulfill({ response, json: data });
    });
    await refreshStatus(page);
    const late = !drafted; // with nothing waiting the detailed view alone lays the create card out
    if (late) await page.click('#view-toggle');
    await page.locator('#create-fold > summary').click();
    await page.locator('#create-place').scrollIntoViewIfNeeded();
    await sleep(600);
    await pressUnheld(page, '#create-place');
    await ended();
    await waitFor(`the answer to the draft, in the window and uncovered at ${size}`, async () => {
      const wrong = await blocked(page, ['#reply-row button.answer']);
      if (wrong.length) throw new Error(wrong[0]);
      await sleep(700); // and it stays there: not only as the first move passes it
      return (await blocked(page, ['#reply-row button.answer'])).length === 0;
    }, { timeout: 6000 });
    if (late) await page.click('#view-toggle');
    // From the box, in the usual view: the head card at the window's top covers nothing of what is written.
    await page.route((url) => url.pathname === '/message', (route) => route.continue({ postData: JSON.stringify({ text: `${ID_LINE}\nWRITE ${JSON.stringify({ pieces: ['苔の', '話です。'], steps: true })}` }) }), { times: 1 });
    await page.fill('#message', 'こんにちは');
    await sleep(2100); // a scroll while the page's own move may still be under way is held as that move
    await page.evaluate(() => window.scrollBy({ top: document.getElementById('message').getBoundingClientRect().top - document.getElementById('hero').getBoundingClientRect().bottom - 8, behavior: 'instant' }));
    await painted(page);
    const button = await page.locator('#send').boundingBox();
    await page.mouse.click(button.x + 20, button.y + 20); // page.click would scroll the page first
    const n = await waitFor('the reply to be written', async () => { const all = await jsonl(host, 'written.jsonl'); return all.length ? all[all.length - 1].n : null; });
    await waitFor(`what is written in the window at ${size}`, () => page.evaluate(() => {
      const body = document.querySelector('#log > li.msg.assistant:last-child .body'), hero = document.getElementById('hero').getBoundingClientRect();
      if (!body || !body.textContent.includes('苔の話です。')) return false;
      const r = body.getBoundingClientRect(), log = document.getElementById('log').getBoundingClientRect();
      return r.bottom <= Math.min(innerHeight, log.bottom) + 1 && r.top >= (getComputedStyle(document.getElementById('hero')).position === 'sticky' ? hero.bottom : 0) - 1;
    }), { timeout: 6000 });
    await sleep(600);
    assert.deepEqual(await blocked(page, ['#interrupt', '#stop']), [], `Interrupt and Stop stay in the window while the turn runs at ${size}`);
    await setFlag(host, `finish_${n}`);
    await setFlag(host, `end_${n}`);
    await ended();
    await fs.writeFile(path.join(host.reports, 'written.jsonl'), '');
    // An owner who scrolled since the message was taken reads elsewhere: the row comes, the view stays. (What the page
    // reads of the turn is held until the scroll has ended.)
    let gate = null, release = null;
    await page.route((url) => url.pathname === '/events', async (route) => { const response = await route.fetch(); await gate; await route.fulfill({ response }).catch(() => {}); });
    for (const n of [1, 2]) { await send(page, host, `PLAIN ${n}`); await ended(); }
    gate = new Promise((resolve) => { release = resolve; });
    await send(page, host, propose());
    await sleep(1200);
    await page.evaluate(() => window.scrollTo(0, 0));
    await page.mouse.move(width / 2, height - 20);
    await page.mouse.wheel(0, 40);
    await sleep(600);
    const convo = () => page.evaluate(() => document.querySelector('.convo').getBoundingClientRect().top);
    const at = await convo();
    assert.equal(await page.locator('#reply-row button.answer').count(), 0, 'fixture: the row is not there yet');
    release();
    gate = null;
    await waitFor('the row', async () => (await page.locator('#reply-row button.answer').count()) === 1);
    await sleep(1500);
    assert.ok(Math.abs(await convo() - at) < 2, `the view stays where the owner took it (${at}, ${await convo()})`);
    assert.equal(await inView(), false, 'fixture: the row is out of the window there');
    await page.unrouteAll({ behavior: 'ignoreErrors' });
    await assertCleanPage(page, rec, con.origin);
  });
});

// --- the two additions of 2026-12-24 (log/kairomone_update_20261224/design/ADDITIONS.md) --------------------------------
// The boxes of a waiting creation draft, and how often a day by the console's column, with the real console.
// A creation draft is stored on the host as the companion's propose call stores it, and the draft that waits is made
// into a Kairomone as its create call makes it: the scripted Claude Code makes nothing itself, so both are steps beside
// the console (as ACCEPT_RB is for a drawing). What the propose call returned goes to reports/draft_<id>.json.
const DRAFT_RB = String.raw`
core, pkg, data, id, name = ARGV
$LOAD_PATH.unshift(core)
$LOAD_PATH.unshift(File.join(pkg, 'lib'))
require 'json'
require 'kairomone'
KairosMcp.data_dir = data
fields = { 'name' => name, 'kind' => 'animal', 'kind_label' => '子ぎつね', 'appearance' => 'A small round fox',
           'personality' => %w[curious], 'voice' => 'Soft', 'interests' => %w[stories] }
drafted = Kairomone::Host.new(host_root: data).propose_creation(listing_id: id, profile: fields, material_kind: 'none')
File.write(File.expand_path("../../reports/draft_#{id}.json", data), JSON.generate('draft' => drafted[:draft], 'drafted' => JSON.generate(drafted)))
`;
const CREATE_RB = String.raw`
core, pkg, data, draft = ARGV
$LOAD_PATH.unshift(core)
$LOAD_PATH.unshift(File.join(pkg, 'lib'))
require 'kairomone'
KairosMcp.data_dir = data
made = Kairomone::Host.new(host_root: data).create_from_draft(draft: draft)
abort("fixture: nothing was made from the draft: #{made.inspect}") unless made[:created]
`;
// => { draft, drafted }: the stored draft's ID, and the propose call's own answer as the tool would return it
const draftOn = async (host, id = 'popo', name = 'ポポ') => {
  await rubyStep(host, `draft_${id}.rb`, DRAFT_RB, [id, name]);
  return JSON.parse(await fs.readFile(path.join(host.reports, `draft_${id}.json`), 'utf8'));
};
const createFrom = (host, draft) => rubyStep(host, 'create.rb', CREATE_RB, [draft]);
// The boxes of the waiting draft as the owner sees them: [act, ticked, off] for each one that is laid out.
const draftBoxes = (page) => page.evaluate(() => Array.from(document.querySelectorAll('#create-draft .birth input[type=checkbox]'))
  .filter((box) => box.getBoundingClientRect().height > 0).map((box) => [box.getAttribute('data-act'), box.checked, box.disabled]));
const sameAs = (got, want) => { try { assert.deepEqual(got, want); return true; } catch { return false; } };
const waitBoxes = (page, want, what) => waitFor(what, async () => sameAs(await draftBoxes(page), want), { timeout: 20000 });
// The three switches of 「自分からすること」, as [on, off-looking], whether or not their fold is open.
const actSwitches = (page) => page.evaluate(() => ['greet', 'diary', 'walk'].map((act) => { const box = document.getElementById(`act-${act}`); return [box.checked, box.disabled]; }));
// What the console keeps of one Kairomone's switches, in its own file on the throwaway host: act => on; {} when it keeps none.
const keptSwitches = async (host, id) => {
  let text;
  try { text = await fs.readFile(path.join(host.data, 'run', 'kairomone_console_acts.json'), 'utf8'); } catch (error) { if (error.code === 'ENOENT') return {}; throw error; }
  return Object.fromEntries(Object.entries(JSON.parse(text).kairomones[id] || {}).map(([act, kept]) => [act, kept.on]));
};
const posted = (rec, pathname) => rec.requests.filter((r) => r.method === 'POST' && new URL(r.url).pathname === pathname).map((r) => JSON.parse(r.body));
const TICKED = [['greet', true, false], ['diary', true, false], ['walk', true, false]];
const WALK_OFF = [['greet', true, false], ['diary', true, false], ['walk', false, false]];
// (The fix pass of the same day reworded `later`, which said 「あとからは、学習の欄の「自分からすること」で切り替えられます。」 and so
// sent the owner to the switches of whoever was shown, and added `auto` after `when`, `turn` and `refused`.)
// (Moved in the second fix pass of the same day, N3: `when` said 「…この画面を開いているあいだだけ動き…」. An act comes only
// for the Kairomone the page shows, and after a second birth the page goes on showing the first one, so the sentence
// now names the one shown.)
const BOX_SAYS = {
  lead: '受け入れると、自分からすること:',
  what: 'あいさつは、相棒のほうから話しかけること。日記は、学んだことを相棒が自分で書くこと。散歩は、外のページを見に出かけて、見つけたものを持ち帰ることです。',
  when: 'どれも、コンソールが動いていて、この画面にその子を表示しているあいだだけ動き、あなたの Claude の利用枠を使います。',
  auto: '日記と散歩は、「確認なし（auto）」のときだけ動きます。',
  paid: '回数は、あいさつが1日3回まで、日記が1日1回と週のふりかえり、散歩が1日3回までです。',
  free: '回数は、どれも1日1回です。',
  later: 'あとからは、その子を表示して、学習の欄の「自分からすること」で切り替えられます。',
  turn: '返事の途中はチェックを変えられません。返事が終わってから選んでください。',
  refused: '返事の途中だったので、チェックを変えられませんでした。返事が終わってから選んでください。'
};
const startsOn = (...acts) => `受け入れると、${acts.join('・')}がオンになります。「新しい Kairomone」の欄で選べます。`;
// The sentences laid out in the boxes' block of the waiting draft, in order: the row's own (why the boxes are off while a
// turn is open), then the card's, then what became of a press.
const boxWords = (page) => page.evaluate(() => Array.from(document.querySelectorAll('#create-draft .birth p')).filter((n) => n.getBoundingClientRect().height > 0).map((n) => n.textContent));
const actCaption = (page, act) => page.locator(`#act-${act}-row > p.caption`).first().textContent();

// B1 to B3 end to end, where the first Kairomone is made: nobody is shown, so no switch of 「自分からすること」 can be pressed,
// and the usual view does not even lay the learn card out. The choice travels page, console, scheduler: the page posts
// one tick, and the message that begins the turn says nothing of it.
test('2026-12-24: on a host that lists nobody the waiting draft\'s three boxes stand ticked over its answer and can be pressed; an untick by the pointer is one tick posted to the console, which keeps it through a reload; a Kairomone made from the draft while a turn that a page message began is open starts with exactly the switches the boxes showed, in 「自分からすること」 and in the console\'s own file; a box\'s words are as high as a switch\'s and nothing leaves the card at 360x640 and 1280x721', { timeout: 240000 }, async () => {
  await withConsole({ init: false, context: { usual: true }, prepare: (host) => draftOn(host) }, async ({ host, con, context }) => {
    const { draft } = JSON.parse(await fs.readFile(path.join(host.reports, 'draft_popo.json'), 'utf8'));
    const { page, rec } = await openPage(context, con.url);
    await waitBoxOpen(page);
    await waitBoxes(page, TICKED, 'the three boxes, ticked and on');
    assert.deepEqual(await page.locator('#kairomone-select option').allTextContents(), ['まだいません'], 'fixture: the host lists nobody');
    assert.deepEqual([await page.locator('#sec-create').isVisible(), await page.locator('#sec-learn').isVisible()], [true, false],
                     'the usual view lays out the card with the boxes and not the learn card with its switches: the card says everything itself');
    assert.deepEqual(await actSwitches(page), [[false, true], [false, true], [false, true]], 'no switch of 「自分からすること」 has anybody to stand for');
    const card = () => page.evaluate(() => {
      const box = (n) => { const r = n.getBoundingClientRect(); return { left: r.left, top: r.top, right: r.right, bottom: r.bottom, height: r.height }; };
      const birth = document.querySelector('#create-draft .birth'), item = birth.parentElement;
      return { card: box(document.getElementById('sec-create')), lead: birth.querySelector('.birth-lead').textContent, order: Array.from(item.children).map((n) => n.className),
               labels: Array.from(birth.querySelectorAll('label.switch')).map((l) => ({ ...box(l), words: l.textContent, clipped: l.scrollWidth > l.clientWidth + 1 })),
               says: Array.from(birth.querySelectorAll('p')).filter((n) => n.getBoundingClientRect().height > 0).map((n) => ({ ...box(n), words: n.textContent, clipped: n.scrollWidth > n.clientWidth + 1 })),
               buttons: Array.from(item.querySelectorAll('button')).map((b) => ({ ...box(b), words: b.textContent })) };
    });
    for (const [width, height] of [[360, 640], [1280, 721]]) {
      await sized(page, width, height);
      const c = await card(), size = `${width}x${height}`;
      assert.deepEqual([c.lead, c.labels.map((l) => l.words), c.order], [BOX_SAYS.lead, ['あいさつ', '日記', '散歩'], ['', 'find-note', 'hash-box', 'birth', 'place', 'answer']], size);
      assert.ok(c.labels.every((l) => l.height >= 43.5 && !l.clipped && l.left >= c.card.left && l.right <= c.card.right + 0.5),
                `each box's words are as high as a switch's and inside the card at ${size} (${JSON.stringify(c.labels)})`);
      assert.equal(new Set(c.labels.map((l) => Math.round(l.top))).size, 1, `the three stand side by side at ${size}`);
      // No column is named for this console: the paid one holds, as on the owner's own machine.
      assert.deepEqual(c.says.map((n) => n.words), [BOX_SAYS.what, BOX_SAYS.when + BOX_SAYS.auto + BOX_SAYS.paid + BOX_SAYS.later],
                       `what the three are, when they run, that two of them run in auto only, how often a day, and where each is switched later (${size})`);
      assert.ok(c.says.every((n) => !n.clipped && n.left >= c.card.left && n.right <= c.card.right + 0.5), `the sentences stay inside the card at ${size}`);
      assert.deepEqual(c.buttons.map((b) => b.words), ['見せてもらう', 'この案で「ポポ」を作る'], size);
      assert.ok(c.labels.every((l) => l.bottom <= c.says[0].top + 1) && c.says.every((n) => n.bottom <= c.buttons[1].top + 1),
                `the boxes over their sentences, and both over the button that accepts, at ${size}`);
      assert.equal(await noSideways(page), true, `no sideways scroll at ${size}`);
    }
    // (Moved in the fix pass, L1: until then the line stood here, alone under the empty row, with all three acts, and
    // followed the untick below. Alone it names nothing, so it stands only under the draft's creation answer now: the
    // case of L1 further down reads it there, with a tick.)
    assert.deepEqual([await page.locator('#reply-row').isVisible(), await page.locator('#reply-says').isVisible(), await page.locator('#reply-says').textContent()],
                     [false, false, ''], 'no reply of this session made the draft: the 返事 row is empty, and no line stands under it');
    // An untick by the pointer: the page posts that one tick, and the box is the console's word again.
    await page.locator('#create-draft input[data-act="walk"]').click();
    await waitBoxes(page, WALK_OFF, 'the untick to be the console\'s word');
    assert.deepEqual([posted(rec, '/acts'), posted(rec, '/message')], [[{ act: 'walk', draft, on: false }], []], 'one tick went to the console, named by the draft, and no message');
    await page.reload();
    await waitBoxOpen(page);
    await waitBoxes(page, WALK_OFF, 'the boxes after a reload: as the owner left them');
    // A message from the page begins a turn, and while it is open the draft is made into a Kairomone on the host.
    await send(page, host, 'HOLD');
    await waitFor('the box to close for the turn', async () => !(await boxOpen(page)));
    // T1 of the fix pass: the ticks that count are those that stood when this message was taken. While its turn is
    // open the boxes are off, ticked as the owner left them, their row says why, and a press on one posts nothing.
    const OFF = WALK_OFF.map(([act, ticked]) => [act, ticked, true]);
    await waitBoxes(page, OFF, 'the boxes to be off for the turn, ticked as they were');
    assert.equal((await boxWords(page))[0], BOX_SAYS.turn, 'the row of the boxes says why they cannot be changed');
    // (The sentence's coming holds everything for 0.4 s, as any move does: the boxes are read again once that is over.)
    await sleep(700);
    assert.deepEqual(await draftBoxes(page), OFF, 'and they stay off for as long as the turn is open, not only through the hold of the sentence\'s coming');
    const off = page.locator('#create-draft input[data-act="greet"]');
    await off.scrollIntoViewIfNeeded();
    const spot = await off.boundingBox();
    await page.mouse.click(spot.x + spot.width / 2, spot.y + spot.height / 2);
    await sleep(300);
    assert.deepEqual([posted(rec, '/acts').length, (await draftBoxes(page))[0]], [1, ['greet', true, true]], 'a press on a box that is off posts nothing and changes nothing');
    await createFrom(host, draft);
    await waitFor('the console to give the new Kairomone its switches', async () => sameAs(await keptSwitches(host, 'popo'), { greet: true, diary: true, walk: false }), { timeout: 20000 });
    await page.click('#interrupt');
    await waitBoxOpen(page);
    await waitFor('the new Kairomone to be shown', async () => (await page.locator('#kairomone-id').textContent()) === 'popo', { timeout: 20000 });
    await waitFor('its switches as the boxes showed them', async () => sameAs(await actSwitches(page), [[true, false], [true, false], [false, false]]));
    assert.deepEqual([await draftBoxes(page), await page.locator('#create-draft').isVisible(), await page.locator('#reply-says').isVisible()], [[], false, false],
                     'the draft is made: its item, its boxes and the line are gone');
    assert.match(await actCaption(page, 'greet'), /^1日3回まで（朝・昼・夜に1回ずつ）、/, 'the switches\' captions say the column\'s numbers');
    assert.deepEqual([posted(rec, '/acts'), posted(rec, '/message').map((m) => m.text)], [[{ act: 'walk', draft, on: false }], ['[Kairomone: (none shown)]\nHOLD']],
                     'nothing but that one tick was ever posted of the boxes, and the message that began the turn says nothing of them');
    await assertCleanPage(page, rec, con.origin);
  });
});

// B2: the same step with no turn of the page open. The boxes stood ticked, and nobody answered them. This console runs
// in the free column, which the card and the captions say.
test('2026-12-24: a Kairomone made from the waiting draft while no turn of the page is open starts with every switch off, whatever its boxes showed; in the free column the card and the switches\' captions say one a day', { timeout: 180000 }, async () => {
  await withConsole({ init: false, row: 'free', context: { usual: true }, prepare: (host) => draftOn(host) }, async ({ host, con, context }) => {
    const { draft } = JSON.parse(await fs.readFile(path.join(host.reports, 'draft_popo.json'), 'utf8'));
    const { page, rec } = await openPage(context, con.url);
    await waitBoxOpen(page);
    await waitBoxes(page, TICKED, 'the three boxes, ticked and on');
    assert.deepEqual(await boxWords(page), [BOX_SAYS.what, BOX_SAYS.when + BOX_SAYS.auto + BOX_SAYS.free + BOX_SAYS.later], 'the free column\'s numbers');
    await createFrom(host, draft);
    await waitFor('the boxes to go: the console has seen the Kairomone listed', async () => (await draftBoxes(page)).length === 0, { timeout: 20000 });
    await refreshStatus(page);
    await waitFor('the new Kairomone to be shown', async () => (await page.locator('#kairomone-id').textContent()) === 'popo', { timeout: 20000 });
    await waitFor('the console\'s word on its switches', async () => (await page.locator('#act-greet-said').textContent()) === '前回: まだありません');
    assert.deepEqual([await actSwitches(page), await keptSwitches(host, 'popo')], [[[false, false], [false, false], [false, false]], {}],
                     'no turn of this page made it: no switch from its birth, on the page or in the console\'s file');
    assert.deepEqual([(await actCaption(page, 'greet')).slice(0, 5), (await actCaption(page, 'diary')).slice(0, 5), (await actCaption(page, 'walk')).slice(0, 5)], ['1日1回、', '1日1回、', '1日1回、']);
    assert.match(await actCaption(page, 'walk'), /あなたが頼んだ散歩も、この回数に数えます。回数を使ったあとは、頼んでも出かけません。$/, 'the free column binds a walk the owner asks for');
    assert.deepEqual(posted(rec, '/acts'), [], 'nothing was posted of the boxes');
    await assertCleanPage(page, rec, con.origin);
  });
});

// B5, the line under the 返事 row, where the page scrolls: the answer to a new draft is what the owner does next, and what
// it starts is read beside it. The console's word on the boxes (its acts event) follows the status answer that draws the
// row; in the second turn it is held back for a second on its way to the page.
for (const [width, height] of [[1366, 650], [1180, 820], [390, 844]]) test(`2026-12-24: in one column (${width}x${height}), after the turn that proposed a draft, the creation answer and the line under it that says what starts on are both whole in the window and uncovered, also when the console's word on the boxes comes a second after the status answer`, { timeout: 240000 }, async () => {
  await withConsole({ context: { usual: true } }, async ({ host, con, context }) => {
    const { page, rec } = await openPage(context, con.url);
    await waitBoxOpen(page);
    await statusQuiet(page, rec);
    const size = `${width}x${height}`, both = ['#reply-row button.answer', '#reply-says'];
    assert.equal(await sized(page, width, height), 1, size);
    let ends = 0, late = false, held = 0;
    const ended = async () => { ends += 1; await waitFor('the turn to end', async () => (await turnEnds(page)) === ends, { timeout: 20000 }); await waitBoxOpen(page); };
    await page.route((url) => url.pathname === '/events', async (route) => {
      const response = await route.fetch(), body = await response.text();
      if (late && /"kind":"acts"/.test(body) && /"birth":\{/.test(body)) { held += 1; await sleep(1000); }
      await route.fulfill({ response, body }).catch(() => {});
    });
    // The fake does what a message says, so what the press sends is replaced on its way by the propose call's result.
    const proposed = async (id, name) => {
      const { drafted } = await draftOn(host, id, name);
      const text = `${ID_LINE}\nRESULT ${JSON.stringify({ tool: `${KC_TOOL}kairomone_create`, input: { command: 'propose', kairomone: id }, text: drafted })}`;
      await page.route((url) => url.pathname === '/message', (route) => route.continue({ postData: JSON.stringify({ text }) }), { times: 1 });
      await pressUnheld(page, '#q-status');
      await ended();
    };
    const inWindow = (what) => waitFor(what, async () => {
      const wrong = await blocked(page, both);
      if (wrong.length) throw new Error(wrong[0]);
      await sleep(700); // and they stay there: not only as the page's own move passes them
      return (await blocked(page, both)).length === 0;
    }, { timeout: 8000 });
    await proposed('popo', 'ポポ');
    await inWindow(`the answer to the draft and its line, in the window and uncovered at ${size}`);
    assert.deepEqual([await page.locator(both[0]).allTextContents(), await page.locator(both[1]).textContent()], [['この案で「ポポ」を作る'], startsOn('あいさつ', '日記', '散歩')]);
    assert.equal(await page.evaluate(() => document.getElementById('reply-row').nextElementSibling.id), 'reply-says', 'the line is the element right after the row');
    // Once more, with another draft: the status answer draws the row, and the console's word comes a second later.
    late = true;
    await proposed('pipi', 'ピピ');
    await waitFor('the answer to the second draft', async () => sameAs(await page.locator(both[0]).allTextContents(), ['この案で「ピピ」を作る']));
    assert.equal(await page.locator(both[1]).isVisible(), false, 'fixture: the console\'s word on this draft\'s boxes is still on its way');
    await inWindow(`the answer and the line that came late, in the window and uncovered at ${size}`);
    assert.ok(held >= 1, 'fixture: the event that names the boxes was held back');
    assert.equal(await page.locator(both[1]).textContent(), startsOn('あいさつ', '日記', '散歩'));
    await page.unrouteAll({ behavior: 'ignoreErrors' });
    await assertCleanPage(page, rec, con.origin);
  });
});

// --- the fix pass of 2026-12-24 on the two additions --------------------------------------------------------------------
// T1: the ticks that count at a birth are those that stood when the owner's message was taken, so the console takes no
// tick from then until that turn has ended, and the page turns the boxes off for that time and says why in their row.
// Where each part stands as the sentence comes and goes: the three boxes, the sentence, the card's first sentence and
// the item's two buttons, each from the top of the draft's item down (so that no scrolling of the page or of its
// column counts), with its left and right edges in the window.
const birthPlaces = (page) => page.evaluate(() => {
  const birth = document.querySelector('#create-draft .birth'), line = birth.querySelector('.birth-turn'), item = birth.parentElement, from = item.getBoundingClientRect().top;
  const box = (n) => { const r = n.getBoundingClientRect(); return { left: r.left, right: r.right, top: Math.round(r.top - from), bottom: Math.round(r.bottom - from), height: Math.round(r.height) }; };
  return { card: box(document.getElementById('sec-create')), row: box(birth.querySelector('.birth-row')), boxes: Array.from(birth.querySelectorAll('label.switch')).map(box),
           turn: line.getBoundingClientRect().height > 0 ? { ...box(line), clipped: line.scrollWidth > line.clientWidth + 1 } : null,
           what: box(birth.querySelector('.birth-row + p')), buttons: Array.from(item.querySelectorAll('button')).map(box) };
});
test('2026-12-24, the fix pass, T1: a tick that reaches the console while a turn is open is refused there and said beside the boxes. Once the page knows of the turn the three boxes are off, ticked as they were, and one sentence in their row says why, inside the card at 1280x721, at 390x844 and at 1180x820. The sentence comes and goes under the boxes, which never move, and the item\'s two buttons, which it moves, are held when it goes, the boxes with them. After the turn a tick is taken again', { timeout: 240000 }, async () => {
  await withConsole({ init: false, context: { usual: true }, prepare: (host) => draftOn(host) }, async ({ host, con, context }) => {
    const { draft } = JSON.parse(await fs.readFile(path.join(host.reports, 'draft_popo.json'), 'utf8'));
    const { page, rec } = await openPage(context, con.url);
    await waitBoxOpen(page);
    await waitBoxes(page, TICKED, 'the three boxes, ticked and on');
    const CARD = [BOX_SAYS.what, BOX_SAYS.when + BOX_SAYS.auto + BOX_SAYS.paid + BOX_SAYS.later], OFF = TICKED.map(([act, ticked]) => [act, ticked, true]);
    assert.deepEqual(await boxWords(page), CARD, 'fixture: between turns nothing is said in the boxes\' row');
    const between = await birthPlaces(page);
    // The owner's message is taken, and what the console says of it is held back on its way: the page does not know of
    // the turn yet, its boxes are on, and a press on one reaches the console inside the turn.
    let gate = null, release = null;
    await page.route((url) => url.pathname === '/events', async (route) => { const response = await route.fetch(); await gate; await route.fulfill({ response }).catch(() => {}); });
    gate = new Promise((resolve) => { release = resolve; });
    await send(page, host, 'HOLD');
    assert.deepEqual(await draftBoxes(page), TICKED, 'fixture: the page has not read of the turn, and its boxes are on');
    const answered = page.waitForResponse((r) => new URL(r.url()).pathname === '/acts', { timeout: 20000 });
    await page.locator('#create-draft input[data-act="greet"]').click();
    const refusal = await answered;
    assert.deepEqual([refusal.status(), await refusal.json()], [409, { error: 'refused', reason: 'turn_in_progress' }], 'the console takes no tick while a turn is open');
    await waitFor('the refusal to be said beside the boxes', async () => sameAs(await boxWords(page), [...CARD, BOX_SAYS.refused]));
    // (The sentence's coming moved the item's two buttons: the boxes are off through that hold, as through any.)
    await waitBoxes(page, TICKED, 'the box to be the console\'s word again: still ticked');
    assert.deepEqual(posted(rec, '/acts'), [{ act: 'greet', draft, on: false }], 'one tick was posted');
    const told = await birthPlaces(page);
    assert.deepEqual(told.boxes.map((b) => b.top), between.boxes.map((b) => b.top), 'what the press was told stands under the card\'s sentences: no box moved');
    release();
    gate = null;
    // The page reads of the turn: the boxes are off, and their row says why.
    await waitFor('the box to close for the turn', async () => !(await boxOpen(page)));
    await waitBoxes(page, OFF, 'the three boxes off, ticked as they were');
    assert.deepEqual(await boxWords(page), [BOX_SAYS.turn, ...CARD, BOX_SAYS.refused], 'one sentence in the row says why, over the card\'s own and what the press was told');
    // (The sentence's coming holds everything for 0.4 s, as any move does: the boxes are read again once that is over.)
    await sleep(700);
    assert.deepEqual(await draftBoxes(page), OFF, 'and they stay off for as long as the turn is open, not only through the hold of the sentence\'s coming');
    // (Added in the third fix pass: 1180x820, one column, where the card is 736 px wide. At the two other sizes the card
    // is narrow, and the sentence wraps under the boxes whether or not its own rule gives it a line to itself: the
    // readers of the first pass took that rule out, and every suite stayed green.)
    for (const [width, height] of [[1280, 721], [390, 844], [1180, 820]]) {
      await sized(page, width, height);
      const now = await birthPlaces(page), size = `${width}x${height}`;
      assert.ok(now.turn && !now.turn.clipped && now.turn.left >= now.card.left && now.turn.right <= now.card.right + 0.5, `the sentence stands whole inside the card at ${size} (${JSON.stringify(now.turn)})`);
      assert.ok(now.boxes.every((b) => b.bottom <= now.turn.top + 1) && now.turn.bottom <= now.what.top + 1, `under the boxes and over the card's sentences at ${size}`);
    }
    await sized(page, 1280, 900);
    const open = await birthPlaces(page);
    assert.deepEqual(open.boxes.map((b) => b.top), between.boxes.map((b) => b.top), 'the sentence came under the boxes: none of them moved');
    const down = open.buttons.map((b, i) => b.top - told.buttons[i].top);
    assert.ok(down[0] === down[1] && down[0] >= open.turn.height && down[0] === open.row.height - told.row.height,
              `and the item's two buttons went down by what the row grew for it (${JSON.stringify(down)}, the sentence is ${open.turn.height}px high, the row grew by ${open.row.height - told.row.height}px)`);
    // The turn ends: the sentence goes, the two buttons come up, and nothing can be pressed where it has just moved.
    await page.evaluate(() => {
      const line = document.querySelector('#create-draft .birth-turn');
      const watch = new MutationObserver(() => {
        if (!line.hidden) return;
        watch.disconnect();
        window.__wentAt = { buttons: Array.from(document.querySelectorAll('#create-draft li button')).map((b) => b.getAttribute('aria-disabled')),
                            boxes: Array.from(document.querySelectorAll('#create-draft .birth input')).map((b) => b.disabled) };
      });
      watch.observe(document.body, { subtree: true, attributes: true, childList: true });
    });
    await page.click('#interrupt');
    const went = await waitFor('the sentence to go with the turn', () => page.evaluate(() => window.__wentAt));
    assert.deepEqual(went, { buttons: ['true', 'true'], boxes: [true, true, true] }, 'as the sentence goes the item\'s two buttons look off and the boxes are off: a press there would land on what has just moved');
    await waitBoxOpen(page);
    await waitBoxes(page, TICKED, 'the boxes on again once the hold has passed');
    await looksOn(page, '#create-draft button.answer');
    const after = await birthPlaces(page);
    assert.deepEqual([after.turn, after.boxes.map((b) => b.top), after.buttons.map((b) => b.top)], [null, told.boxes.map((b) => b.top), told.buttons.map((b) => b.top)],
                     'everything stands where it stood before the page knew of the turn');
    // Between turns the console takes a tick again, and its newer word takes away what the refused press was told.
    await page.locator('#create-draft input[data-act="walk"]').click();
    await waitBoxes(page, WALK_OFF, 'the untick to be the console\'s word');
    assert.deepEqual([await boxWords(page), posted(rec, '/acts')], [CARD, [{ act: 'greet', draft, on: false }, { act: 'walk', draft, on: false }]]);
    await page.unrouteAll({ behavior: 'ignoreErrors' });
    await assertCleanPage(page, rec, con.origin);
  });
});

// L1: the line under the 返事 row stands only under the creation answer of the draft whose boxes the console holds. The
// inside review found it under the answer to a profile proposal, where it read as that answer's small print: accepting
// this profile switches greeting, diary and walk on.
test('2026-12-24, the fix pass, L1: with a creation draft waiting and its boxes held, no line stands under an empty 返事 row, under the answer to a profile proposal of the one shown or under a walk\'s answers. Under the draft\'s own creation answer it stands, right under the row and whole in the window at 1280x721 and 390x844, and follows a tick. It goes with the answer at the owner\'s next message', { timeout: 240000 }, async () => {
  const prepare = async (host) => { await rubyStep(host, 'items.rb', ITEMS_RB, []); await rubyStep(host, 'walk.rb', WALK_RB, []); };
  await withConsole({ context: { usual: true }, steps: { kind: 'animal', level: 5 }, prepare }, async ({ host, con, context }) => {
    const items = JSON.parse(await fs.readFile(path.join(host.reports, 'items.json'), 'utf8')), walk = JSON.parse(await fs.readFile(path.join(host.reports, 'walk.json'), 'utf8'));
    const { page, rec } = await openPage(context, con.url);
    await waitBoxOpen(page);
    await statusQuiet(page, rec);
    await waitBoxes(page, TICKED, 'the boxes of the waiting draft, in the create card');
    const row = () => page.locator('#reply-row button.answer').allTextContents(), line = page.locator('#reply-says');
    let ends = 0;
    const turn = async (text) => { await send(page, host, text); ends += 1; await waitFor('the turn to end', async () => (await turnEnds(page)) === ends, { timeout: 20000 }); await waitBoxOpen(page); };
    const result = (tool, input, text) => `RESULT ${JSON.stringify({ tool: `${KC_TOOL}${tool}`, input, text })}`;
    assert.deepEqual([await row(), await line.isVisible()], [[], false], 'an empty row: no line under it');
    await turn(result('kairomone_profile', { command: 'propose', kairomone: 'console_dot' }, items.proposed));
    await waitFor('the answer to the profile proposal', async () => sameAs(await row(), ['プロフィールの案「ポポ二世」を受け入れる']));
    await sleep(900); // the console's word and the read after the turn have both come
    for (const [width, height] of [[1280, 721], [390, 844]]) {
      await sized(page, width, height);
      assert.deepEqual([await line.isVisible(), await line.textContent(), (await draftBoxes(page)).length], [false, '', 3],
                       `under the answer to a profile proposal no line stands at ${width}x${height}, though the draft's boxes are held`);
    }
    await sized(page, 1280, 900);
    await turn(result('kairomone_growth', { command: 'walk_finds', kairomone: 'console_dot' }, walk.brought));
    await waitFor('a walk\'s four answers', async () => (await row()).length === 4);
    await sleep(900);
    assert.deepEqual([await line.isVisible(), (await draftBoxes(page)).length], [false, 3], 'under a walk\'s answers no line stands');
    await turn(result('kairomone_create', { command: 'propose', kairomone: 'popo' }, items.drafted));
    await waitFor('the creation answer and the line under it', async () => sameAs(await row(), ['この案で「ポポ」を作る']) && (await line.isVisible()));
    assert.equal(await line.textContent(), startsOn('あいさつ', '日記', '散歩'));
    for (const [width, height] of [[1280, 721], [390, 844]]) {
      await sized(page, width, height);
      await line.evaluate((node) => node.scrollIntoView({ block: 'center' }));
      await painted(page);
      const gap = await page.evaluate(() => document.getElementById('reply-says').getBoundingClientRect().top - document.getElementById('reply-row').getBoundingClientRect().bottom);
      assert.ok(gap >= 0 && gap <= 6, `the line stands right under the row at ${width}x${height} (${gap}px under it)`);
      assert.deepEqual(await blocked(page, ['#reply-row button.answer', '#reply-says']), [], `the answer and its line, whole in the window at ${width}x${height}`);
    }
    await sized(page, 1280, 900);
    // The boxes are in the create card: a tick there is what the line says at once.
    await page.locator('#create-draft input[data-act="walk"]').click();
    await waitBoxes(page, WALK_OFF, 'the untick to be the console\'s word');
    assert.equal(await line.textContent(), startsOn('あいさつ', '日記'), 'the line follows the tick');
    await turn('PLAIN あとで決めます');
    assert.deepEqual([await row(), await line.isVisible(), (await draftBoxes(page)).length], [[], false, 3], 'the owner\'s next message empties the row, and the line goes with its answer');
    await assertCleanPage(page, rec, con.origin);
  });
});

// L2: with the creation answer in the 返事 row and the line under it the composer is as high as the additions make it.
// The inside review measured the line alone under an empty row at level 10, where three lines of requests stood beside
// it: Send, 中断 and 停止 were cut at the column's edge in the detailed view, and six typed lines moved the rows under the
// box by 19px in the usual view. L1 took that state away. Measured here is the state that is left (Chromium, 2026-12-24):
// the requests give their room to the answer, the conversation keeps 120px in the detailed view and 224px in the usual
// view at 1280x721, and nothing is cut or moves. No rule was added for it.
test('2026-12-24, the fix pass, L2: with the creation answer in the 返事 row and the line under it, for a Kairomone at level 10 with a drawing and a profession due, Send, 中断 and 停止 are whole inside the window at 1280x721, 1280x748 and 1280x800 in both views, six lines typed into the message box can each be read as it is typed, and however long the text no row under the box moves, so nothing jumps when it is sent', { timeout: 240000 }, async () => {
  await withConsole({ steps: { kind: 'animal', level: 10 }, prepare: (host) => rubyStep(host, 'items.rb', ITEMS_RB, []) }, async ({ host, con, context }) => {
    const items = JSON.parse(await fs.readFile(path.join(host.reports, 'items.json'), 'utf8'));
    const { page, rec } = await openPage(context, con.url);
    await waitBoxOpen(page);
    await send(page, host, `RESULT ${JSON.stringify({ tool: `${KC_TOOL}kairomone_create`, input: { command: 'propose', kairomone: 'popo' }, text: items.drafted })}`);
    await waitFor('the turn to end', async () => (await turnEnds(page)) === 1);
    await waitBoxOpen(page);
    await waitFor('the creation answer in the 返事 row, its line, and the two requests that are due', async () => (await page.locator('#reply-row button.answer').isVisible()) &&
      (await page.locator('#reply-says').isVisible()) && (await page.locator('#q-draw').isVisible()) && (await page.locator('#q-offer').isVisible()));
    assert.deepEqual([await page.locator('#reply-row button.answer').allTextContents(), await page.locator('#reply-says').textContent()],
                     [['この案で「ポポ」を作る'], startsOn('あいさつ', '日記', '散歩')], 'fixture: the creation answer, and the line at its longest');
    const rows = () => page.evaluate(() => ['send', 'mode-row', 'effort-select'].map((id) => Math.round(document.getElementById(id).getBoundingClientRect().top)));
    const high = () => page.evaluate(() => ({ log: Math.round(document.getElementById('log').getBoundingClientRect().height), line: document.getElementById('reply-says').getBoundingClientRect().height,
                                              answer: document.getElementById('reply-row').getBoundingClientRect().height }));
    // Is the middle of the last line, where the caret is, inside the window with nothing over it?
    const caretLine = () => page.evaluate(() => {
      const box = document.getElementById('message'), r = box.getBoundingClientRect(), style = getComputedStyle(box);
      const lines = box.value.split('\n').length, tall = parseFloat(style.lineHeight) || (box.scrollHeight - parseFloat(style.paddingTop) - parseFloat(style.paddingBottom)) / Math.max(lines, box.rows);
      const y = r.top + box.clientTop + parseFloat(style.paddingTop) + (lines - 0.5) * tall - box.scrollTop;
      const at = document.elementFromPoint(r.left + 24, y);
      return at === box ? null : `line ${lines} at ${Math.round(y)} is under ${at ? at.className || at.tagName : 'the window\'s edge'}`;
    });
    for (const cls of ['view', 'view usual']) {
      if (await page.locator('#view').getAttribute('class') !== cls) await page.click('#view-toggle');
      for (const height of [721, 748, 800]) {
        const at = `${cls} at 1280x${height}`;
        assert.equal(await sized(page, 1280, height), 3, `three columns: ${at}`);
        await page.fill('#message', '');
        await page.evaluate(() => { document.activeElement.blur(); document.querySelector('.convo').scrollTop = 0; });
        await painted(page);
        const empty = await rows(), laid = await high();
        assert.ok(laid.answer > 0 && laid.line > 0 && laid.line < 24, `fixture: the answer and its line of one line are laid out (${JSON.stringify(laid)}, ${at})`);
        assert.ok(laid.log >= 120, `the conversation keeps its least height (${laid.log}px, ${at})`);
        assert.deepEqual(await blocked(page, ['#send', '#interrupt', '#stop']), [], `Send, Interrupt and Stop are whole inside the window: ${at}`);
        await page.focus('#message');
        for (let line = 1; line <= 6; line += 1) {
          await page.keyboard.type(`line ${line}`);
          await painted(page);
          assert.equal(await caretLine(), null, at);
          if (line < 6) await page.keyboard.press('Enter');
        }
        assert.deepEqual([await rows(), await blocked(page, ['#message', '#send', '#interrupt', '#stop'])], [empty, []], `six typed lines move no row under the box, and all of it is in the window: ${at}`);
        for (const lines of [12, 20]) {
          await page.fill('#message', Array.from({ length: lines }, (_, i) => `line ${i}`).join('\n'));
          await painted(page);
          assert.deepEqual(await rows(), empty, `${lines} lines move no row under the box: ${at}`);
        }
        assert.deepEqual(await blocked(page, ['#send', '#interrupt', '#stop']), [], `with twenty lines in the box: ${at}`);
      }
    }
    await page.fill('#message', '');
    await assertCleanPage(page, rec, con.origin);
  });
});

// The inside review's finding "the answer before the boxes": a turn that stores a draft and then writes its reply, as a
// real model's does. The page reads the status inside the turn (after the tool's result) and lists the draft, the console
// takes no boxes while the turn is open, and the answer drawn at the turn's end looked on about 0.1 s before the boxes
// came: a press there made a Kairomone with no switch, and nothing said so. The read after the turn goes at once now.
test('2026-12-24, the fix pass: at the end of a turn that stored a creation draft and then wrote its reply, the status is read at once, and the draft\'s boxes and the line under its answer stand before that answer can be pressed, in the 返事 row and in the create card', { timeout: 240000 }, async () => {
  await withConsole({ init: false, context: { usual: true } }, async ({ host, con, context }) => {
    const { page, rec } = await openPage(context, con.url);
    await waitBoxOpen(page);
    await statusQuiet(page, rec);
    // When each of these first held, on the page's own clock, read after every change of the document.
    await page.evaluate(() => {
      const seen = {}, answer = (list) => document.querySelector(`#${list} button.answer`);
      const holds = {
        turnEnd: () => document.querySelectorAll('#log > li.turn-end').length > 0,
        rowOn: () => !!answer('reply-row') && !document.getElementById('reply-row').hidden && answer('reply-row').getAttribute('aria-disabled') === 'false',
        cardOn: () => !!answer('create-draft') && answer('create-draft').getAttribute('aria-disabled') === 'false',
        boxes: () => { const box = document.querySelector('#create-draft .birth input'); return !!box && box.getBoundingClientRect().height > 0; },
        line: () => !document.getElementById('reply-says').hidden
      };
      new MutationObserver(() => { for (const name of Object.keys(holds)) if (!(name in seen) && holds[name]()) seen[name] = performance.now(); })
        .observe(document.body, { childList: true, subtree: true, attributes: true, characterData: true });
      window.__seen = seen;
    });
    const { drafted } = await draftOn(host);
    const text = `[Kairomone: (none shown)]\nRESULT ${JSON.stringify({ tool: `${KC_TOOL}kairomone_create`, input: { command: 'propose', kairomone: 'popo' }, text: drafted, until: 'reply_written' })}`;
    await page.route((url) => url.pathname === '/message', (route) => route.continue({ postData: JSON.stringify({ text }) }), { times: 1 });
    await send(page, host, '新しい子を作って');
    // Inside the turn: the read after the tool's result lists the draft in the card, and no box stands.
    await waitFor('the draft in the create card while its turn is open', async () => (await page.locator('#create-draft li.draft button.answer').count()) === 1, { timeout: 20000 });
    assert.deepEqual([await boxOpen(page), (await draftBoxes(page)).length, await page.locator('#reply-row').isVisible()], [false, 0, false],
                     'fixture: the turn is open, the console has taken no boxes, and the row is empty');
    await setFlag(host, 'reply_written');
    await waitFor('the turn to end', async () => (await turnEnds(page)) === 1, { timeout: 20000 });
    await waitBoxes(page, TICKED, 'the three boxes, ticked and on');
    await looksOn(page, '#reply-row button.answer');
    await looksOn(page, '#create-draft button.answer');
    const seen = await page.evaluate(() => window.__seen);
    const reads = await page.evaluate(() => performance.getEntriesByType('resource').filter((e) => new URL(e.name).pathname === '/status').map((e) => e.startTime));
    const after = reads.filter((at) => at >= seen.turnEnd - 20).map((at) => Math.round(at - seen.turnEnd)), ms = Object.fromEntries(Object.entries(seen).map(([name, at]) => [name, Math.round(at - seen.turnEnd)]));
    assert.ok(after.length && after[0] <= 250, `the status is read at once after the turn's end, not half a second later (read ${JSON.stringify(after)} ms after it)`);
    assert.ok(seen.boxes <= seen.rowOn && seen.boxes <= seen.cardOn && seen.line <= seen.rowOn,
              `the boxes and the line stood before either answer looked on (ms after the turn's end: ${JSON.stringify(ms)}, status read ${JSON.stringify(after)})`);
    assert.deepEqual([await page.locator('#reply-row button.answer').allTextContents(), await page.locator('#reply-says').textContent()], [['この案で「ポポ」を作る'], startsOn('あいさつ', '日記', '散歩')]);
    await assertCleanPage(page, rec, con.origin);
  });
});

// --- the second fix pass of 2026-12-24 ----------------------------------------------------------------------------------
// N4: the hero's waiting line spoke of a creation draft only on a host that lists nobody. With somebody listed nothing
// on the first screen led to the card with the draft's boxes, though the line under the 返事 row names that card: the
// inside review measured the boxes 1945px below that line at 390x844, more than two windows. The hero's line now
// speaks of the draft there too while nothing else waits, and leads to its card. The press is raw pointer input at the
// line's own place, so that nothing but the page moves the view.
test('2026-12-24, the second fix pass, N4: with somebody listed and a creation draft waiting alone, in one column at 390x844 the hero\'s waiting line speaks of the draft and stands whole in the window. A press on it brings the draft\'s three boxes into the window, whole and uncovered, where they stay, and sends nothing', { timeout: 180000 }, async () => {
  await withConsole({ context: { usual: true }, prepare: (host) => draftOn(host) }, async ({ con, context }) => {
    const { page, rec } = await openPage(context, con.url);
    await waitBoxOpen(page);
    await statusQuiet(page, rec);
    await waitBoxes(page, TICKED, 'the three boxes of the waiting draft, ticked and on');
    assert.equal(await sized(page, 390, 844), 1, 'one column');
    assert.equal(await page.locator('#kairomone-id').textContent(), 'console_dot', 'fixture: somebody is listed and shown');
    const note = page.locator('#wait-note');
    await waitFor('the hero\'s waiting line', () => note.isVisible());
    assert.deepEqual([await note.textContent(), await note.getAttribute('data-jump'), await page.locator('#sec-wait').isVisible()],
                     ['新しい Kairomone の案が、あなたの返事を待っています', 'create', false], 'the line speaks of the draft and leads to its card, and no wait card is laid out, since nothing else waits');
    // Each box with its word: what a finger presses.
    const BOXES = [1, 2, 3].map((n) => `#create-draft .birth-row label.switch:nth-of-type(${n})`);
    await page.evaluate(() => window.scrollTo(0, 0));
    await painted(page);
    assert.deepEqual([(await blocked(page, BOXES)).length, await blocked(page, ['#wait-note'])], [3, []],
                     'fixture: with the page at its top none of the three boxes is in the window, and the line is whole in it and uncovered');
    const spot = await note.boundingBox();
    await page.mouse.click(spot.x + spot.width / 2, spot.y + spot.height / 2);
    await waitFor('the three boxes to come into the window', async () => (await blocked(page, BOXES)).length === 0, { timeout: 8000 });
    await sleep(700); // and they stay there: not only as the page's own move passes them
    assert.deepEqual(await blocked(page, BOXES), [], 'the three boxes are whole in the window and uncovered once the move has ended');
    assert.deepEqual([await draftBoxes(page), posted(rec, '/message'), posted(rec, '/acts')], [TICKED, [], []], 'the boxes stand as they stood, and the press sent nothing');
    await assertCleanPage(page, rec, con.origin);
  });
});

// --- the third fix pass of 2026-12-24 -----------------------------------------------------------------------------------
// What stood on the page in the step of the first press on a button, kept in window.__press. Read before the page's own
// listener: whether the button looked off, and the draft's boxes as [act, ticked, off] (a press that sends turns every
// button off in that same step, so the look is read first). Read after it: the notes that stand right after the
// button's row, or in its item for a button of a list.
const watchPress = (page, selector) => page.evaluate((target) => {
  const laid = (node) => node.getBoundingClientRect().height > 0;
  const pressedOn = (event) => (event.target.closest ? event.target.closest(target) : null);
  window.addEventListener('click', (event) => {
    const button = pressedOn(event);
    if (!button || window.__press) return;
    window.__press = { at: performance.now(), off: button.getAttribute('aria-disabled'), notes: null,
                       boxes: Array.from(document.querySelectorAll('#create-draft .birth input[type=checkbox]')).filter(laid).map((box) => [box.getAttribute('data-act'), box.checked, box.disabled]) };
  }, true);
  window.addEventListener('click', (event) => {
    const button = pressedOn(event), press = window.__press;
    if (!button || !press || press.notes) return;
    const up = button.parentElement, notes = [];
    if (up.tagName === 'LI') notes.push(...up.querySelectorAll('p.press-note'));
    else for (let n = up.nextElementSibling; n && n.className === 'press-note'; n = n.nextElementSibling) notes.push(n);
    press.notes = notes.filter(laid).map((n) => n.textContent);
  });
}, selector);
const pressSeen = (page) => waitFor('the press to reach the page', () => page.evaluate(() => (window.__press && window.__press.notes ? window.__press : null)));

// E4, the twin of the first pass's case about the end of a turn that stored a draft. That case runs on a console that
// answers a status read within milliseconds, and the first pass rested on that: the console's word on the boxes was to
// come while the answer just drawn is still held, 0.4 s. The readers of that pass measured 0.7 s for one read where
// the Kairomone shown has 370 knowledge entries (about 1.45 ms for each): both answers looked on before the boxes
// came, and a press there made a Kairomone with every switch off. Here every status request is held back 1.5 s before
// it reaches the console, as on a console that needs that long for a read. (Holding the answer back would not do: the
// console takes the boxes while it makes the answer, so its word would come first.) The draft's two answers wait for
// the console's word now. A press with the pointer 0.6 s after the turn's end, when the hold of the answer's own
// drawing is long over, sends nothing and is not silent. Which sentence it shows is not held here: the note's own
// coming moves the buttons, and the hold's sentence then takes the place of the one that says the page is settling.
test('2026-12-24, the third fix pass, E4: with every status request 1.5 s on its way to the console, at the end of a turn that stored a creation draft and then wrote its reply the draft\'s two answers look on only once its boxes and the line under the 返事 row stand, and a press on the row\'s answer before that, 0.6 s after the turn\'s end, sends nothing and says so beside the row', { timeout: 240000 }, async () => {
  await withConsole({ init: false, context: { usual: true } }, async ({ host, con, context }) => {
    const { page, rec } = await openPage(context, con.url);
    await waitBoxOpen(page);
    await statusQuiet(page, rec);
    // When each of these first held, on the page's own clock, read after every change of the document.
    await page.evaluate(() => {
      const seen = {}, answer = (list) => document.querySelector(`#${list} button.answer`);
      const holds = {
        turnEnd: () => document.querySelectorAll('#log > li.turn-end').length > 0,
        rowOn: () => !!answer('reply-row') && !document.getElementById('reply-row').hidden && answer('reply-row').getAttribute('aria-disabled') === 'false',
        cardOn: () => !!answer('create-draft') && answer('create-draft').getAttribute('aria-disabled') === 'false',
        boxes: () => { const box = document.querySelector('#create-draft .birth input'); return !!box && box.getBoundingClientRect().height > 0; },
        line: () => !document.getElementById('reply-says').hidden
      };
      new MutationObserver(() => { for (const name of Object.keys(holds)) if (!(name in seen) && holds[name]()) seen[name] = performance.now(); })
        .observe(document.body, { childList: true, subtree: true, attributes: true, characterData: true });
      window.__seen = seen;
    });
    // Every status request is 1.5 s on its way. One asked for after the turn's end is also kept until the pointer has
    // pressed, so that a slow driver cannot let the console's word through before the press.
    let pressed = null, made = Promise.resolve();
    await page.route((url) => url.pathname === '/status', async (route) => { const until = made; await Promise.all([sleep(1500), until]); await route.continue().catch(() => {}); });
    const { drafted } = await draftOn(host);
    const text = `[Kairomone: (none shown)]\nRESULT ${JSON.stringify({ tool: `${KC_TOOL}kairomone_create`, input: { command: 'propose', kairomone: 'popo' }, text: drafted, until: 'reply_written' })}`;
    await page.route((url) => url.pathname === '/message', (route) => route.continue({ postData: JSON.stringify({ text }) }), { times: 1 });
    await send(page, host, '新しい子を作って');
    // Inside the turn: the read after the tool's result lists the draft in the card, and no box stands.
    await waitFor('the draft in the create card while its turn is open', async () => (await page.locator('#create-draft li.draft button.answer').count()) === 1, { timeout: 20000 });
    assert.deepEqual([await boxOpen(page), (await draftBoxes(page)).length, await page.locator('#reply-row').isVisible()], [false, 0, false],
                     'fixture: the turn is open, the console has taken no boxes, and the row is empty');
    await watchPress(page, '#reply-row button.answer');
    made = new Promise((resolve) => { pressed = resolve; });
    await setFlag(host, 'reply_written');
    // The pointer presses the row's answer 0.6 s after the page drew the turn's end.
    const spot = await page.waitForFunction(() => {
      const button = document.querySelector('#reply-row button.answer'), ended = window.__seen.turnEnd;
      if (!button || document.getElementById('reply-row').hidden || !ended || performance.now() - ended < 600) return null;
      const r = button.getBoundingClientRect(), x = r.left + r.width / 2, y = r.top + r.height / 2, at = document.elementFromPoint(x, y);
      return at && button.contains(at) ? { x, y } : null;
    }, null, { polling: 20, timeout: 30000 }).then((handle) => handle.jsonValue());
    await page.mouse.click(spot.x, spot.y);
    pressed();
    const press = await pressSeen(page), ended = await page.evaluate(() => window.__seen.turnEnd);
    assert.deepEqual([press.off, press.boxes], ['true', []],
                     `pressed ${Math.round(press.at - ended)} ms after the turn's end, the answer looked off: the read that lets the console take the boxes was still on its way, and no box stood`);
    assert.ok(press.notes.length === 1 && press.notes[0] !== '', `and the press was not silent: one note stands right after the row (${JSON.stringify(press.notes)})`);
    await waitBoxes(page, TICKED, 'the three boxes, ticked and on');
    await looksOn(page, '#reply-row button.answer');
    await looksOn(page, '#create-draft button.answer');
    const seen = await page.evaluate(() => window.__seen), ms = Object.fromEntries(Object.entries(seen).map(([name, at]) => [name, Math.round(at - seen.turnEnd)]));
    assert.ok(ms.boxes >= 1400, `fixture: the console's word on the boxes came only with the read that was held back (ms after the turn's end: ${JSON.stringify(ms)})`);
    assert.ok(seen.boxes <= seen.rowOn && seen.boxes <= seen.cardOn && seen.line <= seen.rowOn,
              `the boxes and the line stood before either answer looked on (ms after the turn's end: ${JSON.stringify(ms)})`);
    assert.deepEqual([await page.locator('#reply-row button.answer').allTextContents(), await page.locator('#reply-says').textContent()], [['この案で「ポポ」を作る'], startsOn('あいさつ', '日記', '散歩')]);
    assert.equal(posted(rec, '/message').length, 1, 'the press sent nothing: the one message is the owner\'s own, which began the turn');
    await page.unrouteAll({ behavior: 'ignoreErrors' });
    await assertCleanPage(page, rec, con.origin);
  });
});

// E5, the order the readers of the first pass pressed in. A tick is still on its way to the console when the owner
// accepts the draft. The box showed the press, and both answers stayed on: the console took the acceptance first and
// refused the tick (T1), so the Kairomone started with the ticks from before the press, with the walk switched on that
// the owner had just unticked. The answers are held now until the call for the box has settled. The tick's request is
// held back 250 ms here, and longer where the driver needs longer for the press on the answer, so that a slow driver
// cannot let the tick through before that press. The presses are raw pointer input at the two places.
test('2026-12-24, the third fix pass, E5: with a tick 250 ms on its way to the console, a press on the draft\'s answer right after the press on the box sends nothing and says so in the draft\'s item. Once the console has taken the tick the answer looks on again, and a Kairomone made from the draft in the turn its press then begins starts with the ticks the page showed, in the console\'s own file and in 「自分からすること」', { timeout: 240000 }, async () => {
  await withConsole({ init: false, context: { usual: true }, prepare: (host) => draftOn(host) }, async ({ host, con, context }) => {
    const { draft } = JSON.parse(await fs.readFile(path.join(host.reports, 'draft_popo.json'), 'utf8'));
    const { page, rec } = await openPage(context, con.url);
    await waitBoxOpen(page);
    await statusQuiet(page, rec);
    await waitBoxes(page, TICKED, 'the three boxes, ticked and on');
    const answer = '#create-draft button.answer', walk = '#create-draft input[data-act="walk"]';
    await page.locator(answer).scrollIntoViewIfNeeded();
    await painted(page);
    await looksOn(page, answer);
    assert.deepEqual(await blocked(page, [walk, answer]), [], 'fixture: the walk\'s box and the answer are in the window and uncovered');
    let pressed = null;
    const made = new Promise((resolve) => { pressed = resolve; });
    await page.route((url) => url.pathname === '/acts', async (route) => { await Promise.all([sleep(250), made]); await route.continue().catch(() => {}); }, { times: 1 });
    await watchPress(page, answer);
    const centre = async (selector) => { const box = await page.locator(selector).boundingBox(); return [box.x + box.width / 2, box.y + box.height / 2]; };
    const [bx, by] = await centre(walk), [ax, ay] = await centre(answer);
    const ticked = page.waitForResponse((r) => new URL(r.url()).pathname === '/acts', { timeout: 20000 });
    await page.mouse.click(bx, by);
    await page.mouse.click(ax, ay);
    pressed();
    const tick = await ticked, press = await pressSeen(page);
    assert.deepEqual([press.off, press.boxes], ['true', WALK_OFF.map(([act, on]) => [act, on, true])],
                     'at the press on the answer the box showed the untick, the three boxes were off for the call, and the answer looked off');
    assert.ok(press.notes.length === 1 && press.notes[0] !== '', `and the press was not silent: one note stands in the draft's item (${JSON.stringify(press.notes)})`);
    assert.deepEqual([tick.status(), posted(rec, '/message')], [202, []], 'the console took the tick, and the press on the answer had sent nothing');
    await waitBoxes(page, WALK_OFF, 'the untick to be the console\'s word, and the boxes on again');
    // The owner presses the answer again. The scripted Claude Code makes nothing itself, so the acceptance is replaced
    // on its way by HOLD: its turn stays open, and the draft is made into a Kairomone on the host meanwhile.
    await page.route((url) => url.pathname === '/message', (route) => route.continue({ postData: JSON.stringify({ text: '[Kairomone: (none shown)]\nHOLD' }) }), { times: 1 });
    await pressUnheld(page, answer);
    await waitFor('the box to close for the turn', async () => !(await boxOpen(page)));
    await createFrom(host, draft);
    await waitFor('the console to give the new Kairomone its switches', async () => sameAs(await keptSwitches(host, 'popo'), { greet: true, diary: true, walk: false }), { timeout: 20000 });
    await page.click('#interrupt');
    await waitBoxOpen(page);
    await waitFor('the new Kairomone to be shown', async () => (await page.locator('#kairomone-id').textContent()) === 'popo', { timeout: 20000 });
    await waitFor('its switches as the boxes showed them at the press that sent', async () => sameAs(await actSwitches(page), [[true, false], [true, false], [false, false]]));
    assert.deepEqual([posted(rec, '/acts'), posted(rec, '/message').map((m) => m.text)], [[{ act: 'walk', draft, on: false }], [`[Kairomone: (none shown)]\n新しい Kairomone の案 ${draft}（識別子: popo）を受け入れて作って`]],
                     'one tick and one message were posted in all, and the message is the fixed sentence, with no word of the ticks');
    await page.unrouteAll({ behavior: 'ignoreErrors' });
    await assertCleanPage(page, rec, con.origin);
  });
});

// Update of 2026-12-24 (PROGRAM.md, stream "memory"): the memory card with the host's own records. The scripted Claude
// Code deletes nothing; what the companion's forget does to the record is done by a step beside the console.
const MEMORY_RB = String.raw`
core, pkg, data, command = ARGV
$LOAD_PATH.unshift(core)
$LOAD_PATH.unshift(File.join(pkg, 'lib'))
require 'kairomone'
KairosMcp.data_dir = data
store = Kairomone::Instance.new(host_root: data, kairomone: 'console_dot')
if command == 'forget'
  store.forget_companion_memory(request_id: 'mem_moss')
else
  { 'mem_long' => 'とても長いまとめです。' * 60 + 'x' * 400, 'mem_moss' => "北の壁の苔の話をした。\n<b>次は</b>シダの話をしたい。" }.each do |id, text|
    store.remember_companion(request_id: id, conversation_id: 'cc_qa', message_ids: ["#{id}_1"], consent_revision: 1, summary: text, memory_enabled: true)
  end
end
`;
test('the memory card in a browser, from the host\'s own records: only in the detailed view, after the export card at every size; a text opens in its fold as text; the delete button asks first, and only OK sends the one text; once the companion has deleted it, the card shows it no more', { timeout: 150000 }, async () => {
  await withConsole({ prepare: (host) => rubyStep(host, 'memory.rb', MEMORY_RB, ['remember']) }, async ({ host, con, context }) => {
    const { page, rec } = await openPage(context, null);
    await page.goto(con.url);
    await waitBoxOpen(page);
    await statusQuiet(page, rec);
    const items = page.locator('#memory-list > li');
    assert.equal(await items.count(), 2);
    assert.match(await page.locator('#memory-switch').textContent(), /^いまのスイッチはオンです。/, 'a Kairomone made here starts with it on');
    const moss = page.locator('#memory-list > li', { hasText: '北の壁の苔' }), text = moss.locator('.memory-text');
    assert.equal(await text.isVisible(), false, 'its text is folded away');
    for (const li of [0, 1]) await items.nth(li).locator('summary').click();
    assert.equal(await text.isVisible(), true);
    assert.equal(await text.evaluate((n) => n.innerText), '北の壁の苔の話をした。\n<b>次は</b>シダの話をしたい。', 'as text, with its line break');
    for (const [width, height, columns] of [[1440, 900, 3], [1280, 720, 1], [390, 844, 1], [360, 640, 1]]) {
      assert.equal(await sized(page, width, height), columns);
      const at = await page.evaluate(() => {
        const top = (id) => document.getElementById(id).getBoundingClientRect().top + scrollY, card = document.getElementById('sec-memory').getBoundingClientRect();
        const fits = (n) => { const r = n.getBoundingClientRect(); return r.left >= card.left && r.right <= card.right + 0.5; };
        const loud = getComputedStyle(document.querySelector('#memory-list button')), page = getComputedStyle(document.getElementById('q-status'));
        return { quiet: loud.backgroundColor === page.backgroundColor && loud.color !== page.color,
                 order: top('sec-export') < top('sec-memory') && top('sec-memory') < top('sec-create'),
                 inside: Array.from(document.querySelectorAll('#sec-memory *')).filter((n) => n.getBoundingClientRect().width > 0).every(fits),
                 tall: Array.from(document.querySelectorAll('#memory-list button')).every((b) => b.getBoundingClientRect().height >= 44),
                 // The small print under the last button (it stood 4px under it until 2026-12-24).
                 under: Math.round(document.querySelector('#sec-memory > p:last-child').getBoundingClientRect().top - document.querySelector('#memory-list > li:last-child button').getBoundingClientRect().bottom) };
      });
      assert.deepEqual(at, { quiet: true, order: true, inside: true, tall: true, under: 10 }, `at ${width}x${height} (a deletion never has the look of the answers that accept)`);
      assert.equal(await noSideways(page), true, `no sideways scroll at ${width}x${height}`);
    }
    await page.click('#view-toggle');
    assert.equal(await page.locator('#sec-memory').isVisible(), false, 'the usual view does not lay it out');
    await page.click('#view-toggle');

    const remove = moss.locator('button');
    const press = async (say) => {
      await remove.scrollIntoViewIfNeeded();
      await waitFor('the delete button to look on', async () => (await remove.getAttribute('aria-disabled')) === 'false');
      rec.answers.push(say);
      await remove.click();
    };
    await press('dismiss');
    await waitFor('the page\'s question', async () => rec.dialogs.length === 1);
    assert.match(rec.dialogs[0].message, /消しますか？[\s\S]*元には戻せません/);
    await sleep(300);
    assert.deepEqual([messagesPosted(rec), await page.inputValue('#message')], [[], ''], 'cancelled: nothing is sent and nothing is placed');
    await press('accept');
    const line = await waitFor('the child to receive the request', async () => (await userLines(host))[0]);
    assert.equal(textOfLine(line), `${ID_LINE}\nKairomone console_dot の会話の記憶 mem_moss を消して`);
    assert.equal(messagesPosted(rec).length, 1);
    await waitFor('the turn to end', async () => (await turnEnds(page)) === 1);
    await rubyStep(host, 'memory.rb', MEMORY_RB, ['forget']);
    await waitBoxOpen(page);
    await statusQuiet(page, rec);
    await refreshStatus(page);
    await waitFor('the card without it', async () => (await items.count()) === 1);
    assert.equal(await moss.count(), 0);
  });
});

// A walk whose finds wait, each of its texts as long as the tool takes them, and four diary entries, one of them an
// unbroken word; reports/walk.json holds what walk_finds answered.
const WALK_RB = String.raw`
core, pkg, data = ARGV
$LOAD_PATH.unshift(core)
$LOAD_PATH.unshift(File.join(pkg, 'lib'))
require 'json'
require 'kairomone'
KairosMcp.data_dir = data
store = Kairomone::Instance.new(host_root: data, kairomone: 'console_dot')
['長' * 400, 'a' * 1200, '霧の日だったよ。', 'コケの日だったよ。'].each_with_index do |text, i|
  store.define_singleton_method(:diary_now) { Time.new(2026, 12, 20 + i, 9, 0, 0) }
  store.diary_write(text: text)
end
finds = %w[a b c].map { |c| { 'title' => '葉' * 40, 'note' => '霧' * 200, 'url' => "https://example.com/#{c * 400}" } }
brought = store.walk_finds(walk: store.walk_start[:walk], finds: finds)
File.write(File.expand_path('../../reports/walk.json', data), JSON.generate('proposal' => brought[:proposal], 'walk' => brought[:walk], 'brought' => JSON.generate(brought)))
`;
test('a walk\'s finds and the diary in a browser: with the longest texts the tool takes nothing scrolls sideways at 360x640, 390x844 and 1280x721, every find stands whole in the wait card with its answer and もっと学ぶ, the reply that brought them keeps its end in view above its answers in three columns, a press on もっと学ぶ sends nothing and shows the topic, and the diary stands after the album in the detailed view alone', { timeout: 240000 }, async () => {
  // Level 10: a drawing and a profession are due, so the row of requests is as high as it gets.
  await withConsole({ context: { usual: true }, steps: { kind: 'animal', level: 10 }, prepare: (host) => rubyStep(host, 'walk.rb', WALK_RB, []) }, async ({ host, con, context }) => {
    const walk = JSON.parse(await fs.readFile(path.join(host.reports, 'walk.json'), 'utf8'));
    const { page, rec } = await openPage(context, con.url);
    await waitBoxOpen(page);
    await statusQuiet(page, rec);
    const LABELS = [1, 2, 3].map((n) => `${n}「${'葉'.repeat(10)}…」を残す`).concat('おみやげは、どれも残さない');
    await send(page, host, `RESULT ${JSON.stringify({ tool: `${KC_TOOL}kairomone_growth`, input: { command: 'walk_finds', kairomone: 'console_dot' }, text: walk.brought })}`);
    await waitFor('the turn to end', async () => (await turnEnds(page)) === 1);
    await waitFor('the answers under the conversation', async () => (await page.locator('#reply-row button.answer').count()) === 4);
    assert.deepEqual(await page.locator('#reply-row button.answer').allTextContents(), LABELS);
    const seen = () => page.evaluate(() => {
      const box = (n) => { const r = n.getBoundingClientRect(); return { left: r.left, right: r.right, top: r.top, bottom: r.bottom, height: r.height }; };
      const log = document.getElementById('log'), replies = log.querySelectorAll('li.msg.assistant');
      const whole = (n) => n.scrollWidth <= n.clientWidth + 1;
      return { log: box(log), reply: box(replies[replies.length - 1].querySelector('.body')), row: box(document.getElementById('reply-row')),
               finds: Array.from(document.querySelectorAll('#wait-list li.find')).map((li) => ({ ...box(li), whole: whole(li), buttons: Array.from(li.querySelectorAll('button')).map((b) => ({ ...box(b), whole: whole(b) })) })),
               card: box(document.getElementById('sec-wait')), diary: box(document.getElementById('sec-diary')), album: box(document.getElementById('sec-album')) };
    });
    for (const [width, height, columns] of [[1280, 721, 3], [1280, 800, 3], [1280, 859, 3], [1280, 860, 3], [390, 844, 1], [360, 640, 1]]) {
      for (const full of [false, true]) {
        const at = `${width}x${height}, ${full ? 'detailed' : 'usual'} view`;
        assert.equal(await sized(page, width, height), columns);
        if ((await page.locator('#view-toggle').getAttribute('aria-pressed')) !== String(full)) await page.click('#view-toggle');
        await painted(page);
        const l = await seen();
        assert.equal(await noSideways(page), true, `no sideways scroll at ${at}`);
        assert.equal(l.finds.length, 3);
        for (const f of l.finds) {
          assert.ok(f.whole && f.left >= l.card.left && f.right <= l.card.right + 0.5, `a find stands whole inside the card at ${at} (${JSON.stringify(f)})`);
          assert.ok(f.buttons.length === 2 && f.buttons.every((b) => b.whole && b.right <= l.card.right + 0.5), `with its two buttons at ${at} (${JSON.stringify(f.buttons)})`);
        }
        if (columns === 3) {
          // Nothing runs, so the row of Send does not rest at the edge: it is in the window because the requests, all due,
          // give their room to the answers.
          assert.deepEqual(await blocked(page, ['#send', '#interrupt', '#stop']), [], `Send, Interrupt and Stop at ${at}`);
          // The four answers take two lines at most, and in the view the reply came in, its last words stay in sight above
          // them. (The view is changed here after the reply: what the conversation then scrolls to is not this case's.)
          assert.ok(l.row.height <= 102, `the answers take two lines at most at ${at} (${l.row.height})`);
          if (!full) assert.ok(l.reply.bottom <= l.log.bottom && l.reply.top >= l.log.top && l.log.bottom <= l.row.top + 1, `the reply's end is in view at ${at} (${JSON.stringify(l)})`);
        }
        assert.equal(l.diary.height > 0, full, `the diary is ${full ? '' : 'not '}laid out at ${at}`);
        if (full) assert.ok(l.diary.top >= l.album.bottom, `after the album at ${at}`);
      }
    }
    // The diary: three entries, the one before them in its fold.
    assert.deepEqual(await page.locator('#diary-list strong').allTextContents(), ['2026年12月23日', '2026年12月22日', '2026年12月21日']);
    assert.equal(await page.locator('#diary-older-list').isVisible(), false);
    await page.locator('#diary-older > summary').click();
    assert.equal(await page.locator('#diary-older-list strong').textContent(), '2026年12月20日');
    assert.equal(await noSideways(page), true);
    // The one that lets the finds go cannot be taken back: it looks like the buttons that ask, not like those that keep.
    const looks = await page.evaluate(() => [['#wait-list button.answer', 0], ['#wait-list button.answer', 3], ['#wait-list button.learn-more', 0]].map(([s, n]) => { const c = getComputedStyle(document.querySelectorAll(s)[n]); return [c.backgroundColor, c.color].join(); }));
    assert.ok(looks[0] !== looks[1] && looks[1] === looks[2], `the last answer is white, those that keep are green (${JSON.stringify(looks)})`);
    // もっと学ぶ: nothing is sent, the topic is in its field and the learn card in view.
    const posts = messagesPosted(rec).length;
    await page.locator('#wait-list button.learn-more').first().click();
    await waitFor('the learn card in view', () => page.evaluate(() => { const r = document.getElementById('learn-topic').getBoundingClientRect(); return r.top >= 0 && r.bottom <= innerHeight; }));
    assert.deepEqual([await page.inputValue('#learn-topic'), await page.inputValue('#message'), messagesPosted(rec).length], ['葉'.repeat(40), '', posts]);
    // An answer, pressed in the wait card, reaches the companion as identifiers alone. (2026-12-25: the move to the learn
    // card is held as the page's own until it has stood still, and the driver scrolls by itself before it clicks.)
    await pageStill(page);
    await looksOn(page, '#wait-list button.answer');
    const lines = (await userLines(host)).length;
    await page.locator('#wait-list button.answer').nth(1).click();
    const kept = await waitFor('the child to receive the answer', async () => (await userLines(host))[lines]);
    assert.equal(textOfLine(kept), `${ID_LINE}\nKairomone console_dot の散歩 ${walk.proposal} の 2 番目を残す`);
    await assertCleanPage(page, rec, con.origin);
  });
});

// --- 2026-12-25 -----------------------------------------------------------------------------------------------------------
// The reader of the second fix pass found it on the hero's waiting line, and a sweep of every button that leads to another
// place of the page, in both engines, on two more: a second press at the same place reached what the first one's scroll had
// brought there. It accepted the creation draft (the hero's line), had the companion learn three times (「待っている案へ」)
// and asked for the mode that asks nobody (「会話」 in a low window). The page counted that scroll as the owner's own.
// Raw pointer input at one place. The case first sees where a single press brings the button in question, and puts the pressed
// one at that very place; the second press is made as soon as that button has come under the pointer, so no machine's
// speed decides the case.
test('2026-12-25: a second press at the same place, after a press on a button that leads to another place of the page, reaches nothing that the page\'s own move has brought there: the creation answer after the hero\'s waiting line and 「学習を始める」 after 「待っている案へ」 at 390x844, the switch to the mode that asks nobody after 「会話」 at 1366x650. Once the page has stood still these can be pressed again', { timeout: 180000 }, async () => {
  await withConsole({ prepare: (host) => draftOn(host) }, async ({ con, context }) => {
    const { page, rec } = await openPage(context, con.url);
    await waitBoxOpen(page);
    await statusQuiet(page, rec);
    await waitBoxes(page, TICKED, 'the three boxes of the waiting draft, ticked and on');
    // Puts the middle of a button at the height y of the window; the create card's fold is as it was before a press opened it.
    const put = async (selector, y) => {
      await page.evaluate(([s, to]) => {
        document.getElementById('create-fold').open = false;
        const r = document.querySelector(s).getBoundingClientRect();
        window.scrollTo(0, scrollY + r.top + r.height / 2 - to);
      }, [selector, y]);
      await pageStill(page);
    };
    const box = (selector) => page.evaluate((s) => { const r = document.querySelector(s).getBoundingClientRect(); return { left: r.left, right: r.right, y: r.top + r.height / 2 }; }, selector);
    const press = async () => { await page.mouse.down(); await page.mouse.up(); };
    const twice = async (from, brought) => {
      const height = await page.evaluate(() => innerHeight);
      await put(from, height * 0.6);
      const a = await box(from);
      await page.mouse.move((a.left + a.right) / 2, a.y);
      await press();
      await pageStill(page);
      const b = await box(brought), x = (Math.max(a.left, b.left) + Math.min(a.right, b.right)) / 2;
      await put(from, b.y);
      assert.equal(await page.evaluate(([s, px, py]) => { const at = document.elementFromPoint(px, py); return !!at && document.querySelector(s).contains(at); }, [from, x, b.y]), true,
                   `fixture: ${from} can stand where its press brings ${brought} (${JSON.stringify([a, b])})`);
      const before = [rec.requests.filter((r) => r.method === 'POST').length, rec.dialogs.length];
      await page.evaluate(UNDER_WATCH, [x, b.y, HOLD_MS, 2600]);
      await page.mouse.move(x, b.y);
      await press();
      await waitFor(`${brought} to come under the pointer`, () => page.evaluate(([s, px, py]) => {
        const r = document.querySelector(s).getBoundingClientRect();
        return px > r.left && px < r.right && py > r.top && py < r.bottom;
      }, [brought, x, b.y]), { timeout: 5000, interval: 5 });
      await press();
      await sleep(2700);
      const under = await page.evaluate(() => window.__under);
      assert.ok(under.frames > 30, 'fixture: the watch ran');
      assert.deepEqual([rec.requests.filter((r) => r.method === 'POST').length - before[0], rec.dialogs.length - before[1]], [0, 0], `the second press on ${from} sent nothing and asked nothing`);
      assert.deepEqual(under.bad, [], `nothing the move brought under the pointer could be pressed within ${HOLD_MS} ms after ${from}`);
      assert.equal(await page.evaluate(([s, px, py]) => { const at = document.elementFromPoint(px, py), n = document.querySelector(s); return !!at && n.contains(at) && n.getAttribute('aria-disabled') !== 'true'; }, [brought, x, b.y]), true,
                   `once the page has stood still ${brought} takes a press again`);
    };
    assert.equal(await sized(page, 390, 844), 1, 'one column');
    await twice('#wait-note', '#create-draft button.answer');
    const { show } = await waitingFor(page);
    await show(proposal('a', 'Alpha'));
    await twice('#q-wait', '#learn-start');
    assert.equal(await sized(page, 1366, 650), 1, 'one column');
    await twice('.jumps button[data-jump="convo"]', 'label.switch:has(#auto-switch)');
    assert.deepEqual([messagesPosted(rec), await draftBoxes(page)], [[], TICKED], 'no message was sent, and the draft\'s boxes stand as they stood');
    await page.unrouteAll({ behavior: 'ignoreErrors' });
    await assertCleanPage(page, rec, con.origin);
  });
});
