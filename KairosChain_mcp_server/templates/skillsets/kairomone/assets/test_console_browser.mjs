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
Kairomone::Instance.new(host_root: data, bind: false).init(kairomone_id: 'console_dot', display_name: 'Console fixture') if init == 'init'
# Optional fixture steps for the garden page's cases (a JSON object): a kind named by an accepted
# profile, a level reached by distinct L1 entries, a drawing proposed and left waiting (its proposal
# ID goes to reports/proposal.txt for a later acceptance).
if init == 'init' && steps && !steps.empty?
  require 'json'
  plan = JSON.parse(steps)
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
// XSS, FOREIGN, HOLD, FAIL, CUT, NOECHO, after the line naming the Kairomone shown that the page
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

class Fake
  def initialize
    @mode = 'default'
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
    else
      emit('type' => 'control_response', 'response' => { 'subtype' => 'success', 'request_id' => id })
      finish('error_during_execution', true) if request['subtype'] == 'interrupt' && @in_turn
    end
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
      spec = JSON.parse(argument)
      id = "toolu_fake_result_#{@n}"
      emit(assistant([{ 'type' => 'tool_use', 'id' => id, 'name' => spec['tool'], 'input' => spec['input'] || {} }]))
      emit(tool_result(id, [{ 'type' => 'text', 'text' => spec['text'] }], 'accept', 'config', false))
      if spec['hold']
        say('holding the turn open')
      else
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
    else
      say("unknown #{command}")
      finish
    end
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
      'model' => 'claude-haiku-5-5', 'permissionMode' => @mode, 'slash_commands' => [], 'apiKeySource' => 'none',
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

async function startConsole(host, args = []) {
  const entry = path.join(host.data, 'skillsets', 'kairomone', 'scripts', 'kairomone_console.rb');
  const env = { ...process.env, HOME: host.home, PATH: `${host.bin}${path.delimiter}${process.env.PATH || ''}`, KAIROMONE_CONSOLE_CLAUDE: host.fake,
                KAIROMONE_CONSOLE_BROWSER: host.opener };
  delete env.KAIROS_DATA_DIR;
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
    const con = await startConsole(host, options.args || ['--ask']);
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
const ANSWERS = ['#pending-list article.request button.allow', '#pending-list article.request button.deny'];
// A request whose card is taller than the room the page can give it at most sizes.
const TALL = { command: 'ls -la ./build ./dist && du -sh ./build ./dist && wc -l ./build/*.log',
               description: 'List the build folders and their sizes before the next step of the task',
               nested: { list: Array.from({ length: 14 }, (_, i) => `item ${i}`) } };

// The page has been laid out and painted as it now is: two animation frames, not a guessed wait.
const painted = (page) => page.evaluate(() => new Promise((resolve) => requestAnimationFrame(() => requestAnimationFrame(resolve))));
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
    }
    for (const [width, height] of ONE_COLUMN) {
      assert.equal(await sized(page, width, height), 1, `one column at ${width}x${height}`);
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
    // And the button under the pointer answers: Deny, at the last and smallest size.
    await page.locator(ANSWERS[1]).click();
    const no = await waitFor('the deny to reach the child', async () => (await answersFor(host, asked.request_id))[0]);
    assert.equal(no.response.response.behavior, 'deny');
    await assertCleanPage(page, rec, con.origin);
  });
});

// The usual view in one column keeps the hero at the window's top while nothing waits and it holds no warning
// (design log/kairomone_owner_page_20261130, §4). What it must never cost: the turn's controls and the message
// box can always be brought clear of it. In a window at most 480px high the hero is in the flow, so nothing
// of the window is taken from the conversation there.
const LOW_WINDOWS = [[800, 480], [667, 375], [568, 320]];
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
    assert.match(rec.dialogs[0].message, /分類器/, 'the confirmation says Claude Code\'s classifier decides');
    assert.match(rec.dialogs[0].message, /問うことはありません/, 'the confirmation says nothing asks the owner');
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
    // this case answers.
    let inject = false;
    const isEvents = (url) => url.pathname === '/events';
    await page.route(isEvents, async (route) => {
      try {
        const response = await route.fetch();
        const data = await response.json();
        if (inject && Array.isArray(data.events) && data.events.length) { inject = false; data.events.push({ kind: 'notice', text: 'an event with no number' }); }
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

test('the status panel names the Kairomone ID and data directory and shows unknown counts as unknown', { timeout: 120000 }, async () => {
  const facts = (page) => page.evaluate(() => Object.fromEntries(Array.from(document.querySelectorAll('.facts dd, .small-facts dd, .paths dd'))
    .map((dd) => [dd.id, dd.textContent])));
  await withConsole({}, async ({ host, con, context }) => {
    const { page, rec } = await openPage(context, con.url);
    await waitFor('the status', async () => (await page.locator('#kairomone-id').textContent()) === 'console_dot');
    assert.equal(await page.locator('#data-dir').textContent(), host.data);
    const shown = await facts(page);
    assert.equal(shown['st-kairomone-id'], 'console_dot');
    assert.equal(shown['st-data-dir'], host.data);
    assert.equal(shown['st-root'], path.join(host.data, 'kairomones', 'console_dot'), 'the instance root');
    assert.equal(await page.locator('#st-integrity').textContent(), 'ローカルチェーンの検証に合格');
    assert.equal(shown['st-l1'], '0', 'a readable empty store is a known zero');
    assert.equal(shown['st-used'], '—', 'without a live run there are no run counts');
    assert.equal(await page.locator('#art').getAttribute('hidden'), null, 'the drawing (the egg) is shown as an image');
    await assertCleanPage(page, rec, con.origin);
  });
  await withConsole({ init: false }, async ({ host, con, context }) => {
    const { page, rec } = await openPage(context, con.url);
    await waitFor('the status', async () => (await page.locator('#st-at').textContent()).startsWith('取得'));
    const shown = await facts(page);
    assert.equal(await page.locator('#kairomone-id').textContent(), '未確認', 'no ID before a Kairomone exists');
    assert.equal(shown['st-data-dir'], host.data);
    for (const id of ['st-level', 'st-xp', 'st-l1', 'st-l2', 'st-blocks', 'st-pending', 'st-used', 'st-max', 'st-remaining']) {
      assert.equal(shown[id], '—', `${id} is unknown, not zero`);
    }
    assert.match(await page.locator('#st-warn').textContent(), /初期化されていません/);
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
    assert.equal(await page.locator('#send-to').textContent(), '送る会話の先頭に「[Kairomone: console_dot]」の 1 行が付き、Console fixture（console_dot）への会話になります。');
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
    assert.equal(await page.locator('#skill-place').isDisabled(), true, 'no own growth entry yet');
    assert.equal(await page.locator('#st-lifetime').textContent(), '0 回');
    assert.equal(await page.locator('#st-policy').isHidden(), true, 'no operator limit is declared here');
    await waitFor('the history', async () => (await page.locator('#history-list').textContent()).startsWith('まだ受け入れた絵はありません'));
    // No run is live on this host, so there is nothing to stop: the stop control is off.
    assert.equal(await page.locator('#st-growth').textContent(), '動いている run はありません');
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
    const fine = record.integrity === 'ローカルチェーンの検証に合格' && record.pending === '0' && record.l0 === '変化なし';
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
    // One press shows everything, and sends nothing; one more goes back.
    const before = rec.requests.length;
    await page.click('#view-toggle');
    assert.equal(await page.locator('#view').getAttribute('class'), 'view');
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
    assert.deepEqual(await said(), { note: '返事を待っている案があります：絵 3', button: '案 3', drawings: 3, more: [] },
                     'exactly three waiting: the count is the total, with no floor');
    await rubyStep(host, 'propose.rb', PROPOSE_RB, ['1', '4']);
    await page.click('#status-refresh');
    await waitFor('the status after the fourth drawing', async () => (await said()).note !== '返事を待っている案があります：絵 3', { timeout: 10000 }).catch(() => null);
    assert.deepEqual(await said(), { note: '返事を待っている案があります：絵 3 以上', button: '案 3 以上', drawings: 3,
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
               'スイッチが押せるときは、もう一度選んでください。押せないときは、コンソールを止めて起動し直してください。それまで会話は送れません。';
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
    assert.equal(m.said, '返事を待っている案があります：絵 1', `the note counts the one drawing waiting at ${m.size}`);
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
  const RESTART = 'モードが確かめられるまで、会話は送れません（スイッチが押せないので、コンソールを止めて起動し直してください）。';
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
// Now: 「モードが確かめられるまで、会話は送れません。スイッチで選べるのは「確認なし（auto）」だけです。「確認あり」で続けるには、
// コンソールを止めて起動し直してください。」. Everything else the case asserts is unchanged.
test('R13 as amended, adjusted for the control-state design: while the owner\'s switch to auto waits the composer says it waits for auto, and after Claude Code refuses it, with the asking mode reported, that the switch offers only auto', { timeout: 120000 }, async () => {
  const AUTO = '確認なし（auto）への切り替えを Claude Code が確かめるまで、会話は送れません。';
  // Design 2026-11-30 §5: a restart continues in the asking mode only with --ask.
  const ONLY_AUTO = 'モードが確かめられるまで、会話は送れません。スイッチで選べるのは「確認なし（auto）」だけです。「確認あり」で続けるには、コンソールを止めて、--ask を付けて起動し直してください。';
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
const TURN_SAID = 'Claude が応答しています。終わると次の会話を送れます（「中断」で止められます）。';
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
    await sleep(700); // the turn's own move of the rows is past: what holds now is the turn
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
        words: words && words.textContent, wordsBox: words && box(words),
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
    assertMoment(await m.watched, 'the transformation on a phone', { words: '幼体になりました', stage: true });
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
    let stood = assertMoment(await m.watched, 'the level-up in a laptop\'s one column', { words: 'Lv 8 に上がりました', stage: false });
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
    assert.deepEqual([pressed.first.words, pressed.first.kids, pressed.first.covered], ['Lv 11 に上がりました', ['p.moment-words'], []]);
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
    stood = assertMoment(await m.watched, 'the level-up on a phone, the detailed view with the wardrobe open', { words: 'Lv 13 に上がりました', stage: false });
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
    assert.deepEqual([first.shown, first.kids, first.words, first.motion, first.said], [true, ['p.moment-words'], '若者になりました', 'none', '若者になりました'],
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
    const PROFILE_LABEL = `プロフィールの案「ポポ二世」を受け入れる（${items.proposal.slice(0, 8)}）`;
    const DRAFT_LABEL = `この案で「ポポ」を作る（${items.draft.slice(0, 8)}）`;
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
    const answer = page.locator('#reply-row button.answer');
    await page.fill('#message', '書きかけ');
    await looksOn(page, '#reply-row button.answer');
    const posts = messagesPosted(rec).length;
    await answer.click();
    await waitFor('the note beside the row', async () => (await page.locator('#reply-row + p.press-note').count()) === 1);
    assert.equal(await page.locator('#reply-row + p.press-note').textContent(), ANSWER_HELD_SAID);
    await sleep(300);
    assert.deepEqual([messagesPosted(rec).length, await page.inputValue('#message')], [posts, '書きかけ'], 'nothing is sent and nothing is placed: an answer never joins the owner\'s words');
    // The box empty: one press sends the answer at once, its fixed words and identifiers after the ID line, and the box stays empty.
    await page.fill('#message', '');
    await looksOn(page, '#reply-row button.answer');
    const lines = (await userLines(host)).length;
    await answer.click();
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
    assert.equal(await page.locator('#log > li.turn-end.bad').count(), 1, 'fixture: the interrupted turn ended as an error');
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
    await looksOn(page, '#reply-row button.answer');
    const before = (await userLines(host)).length;
    await page.locator('#reply-row button.answer').click();
    const made = await waitFor('the child to receive the creation answer', async () => (await userLines(host))[before]);
    assert.equal(textOfLine(made), DRAFT_TEXT, 'the creation answer names the draft and its listing ID');
    await ended();
    assert.deepEqual(await row(), EMPTY);
    await assertCleanPage(page, rec, con.origin);
  });
});
