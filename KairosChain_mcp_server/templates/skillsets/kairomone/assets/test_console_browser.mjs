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
const QUICK = ['いまの状態を教えて', '最近覚えたことを見せて', '〈話題〉について 1 回学習して', 'バックアップを取って、検証して'];
// What each quick request places: the text names the Kairomone the page shows.
const WHO = 'Kairomone「Console fixture」（識別子: console_dot）';
const PLACED = [`${WHO}のいまの状態を教えて`, `${WHO}が最近覚えたことを見せて`, `${WHO}に〈話題〉について 1 回学習させて`, `${WHO}のバックアップを取って、検証して`];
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
// Owner messages are scripts: PLAIN <text>, ASKJSON <spec>, ASK2 [<spec>, <spec>],
// XSS, FOREIGN, HOLD, after the line naming the Kairomone shown that the page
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
      spec = JSON.parse(argument)
      id = "toolu_fake_result_#{@n}"
      emit(assistant([{ 'type' => 'tool_use', 'id' => id, 'name' => spec['tool'], 'input' => spec['input'] || {} }]))
      emit(tool_result(id, [{ 'type' => 'text', 'text' => spec['text'] }], 'accept', 'config', false))
      say('after the result')
      finish
    when 'PLAIN'
      say("ASSISTANT-REPLY: #{argument}")
      finish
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

async function newContext(origins, options = {}) {
  const context = await browser.newContext({ viewport: { width: 1280, height: 900 }, ...options });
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
    const con = await startConsole(host, options.args || []);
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
      auto: document.getElementById('auto-switch').disabled, quick: Array.from(document.querySelectorAll('button.q')).map((b) => b.disabled),
      reason: document.getElementById('reason').textContent,
    }));
    assert.deepEqual(closed, { message: true, send: true, auto: true, quick: [true, true, true, true], reason: closed.reason });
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

test('with a request waiting, its Allow and Deny are in the window and uncovered at every window size', { timeout: 180000 }, async () => {
  await withConsole({}, async ({ host, con, context }) => {
    const { page, rec } = await openPage(context, con.url);
    await waitBoxOpen(page);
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

test('quick requests only fill the editable box and never send', { timeout: 120000 }, async () => {
  await withConsole({}, async ({ host, con, context }) => {
    const { page, rec } = await openPage(context, con.url);
    await waitBoxOpen(page);
    assert.deepEqual(await page.locator('button.q').allTextContents(), QUICK, 'the four fixed requests');
    for (const text of await page.locator('button.q').allTextContents()) {
      assert.doesNotMatch(text, /許可|承認|同意|保存|復元|restore|approve|consent/i, 'no consent, approval, save or restore wording');
    }
    await waitFor('the status', async () => (await page.locator('#kairomone-id').textContent()) === 'console_dot');
    for (const [index, text] of PLACED.entries()) {
      await page.locator('button.q').nth(index).click();
      assert.equal(await page.inputValue('#message'), text, 'the box holds the fixed text naming the Kairomone');
      assert.equal(await page.evaluate(() => document.activeElement && document.activeElement.id), 'message', 'the box is focused for editing');
    }
    assert.equal(await page.evaluate(() => {
      const box = document.getElementById('message');
      return box.value.slice(box.selectionStart, box.selectionEnd);
    }), '', 'nothing is pre-selected in a request without a topic');
    await page.locator('button.q').nth(2).click();
    assert.equal(await page.evaluate(() => {
      const box = document.getElementById('message');
      return box.value.slice(box.selectionStart, box.selectionEnd);
    }), '〈話題〉', 'the topic placeholder is selected for typing over');
    await page.keyboard.type('苔');
    assert.equal(await page.inputValue('#message'), `${WHO}に苔について 1 回学習させて`, 'the text is editable');
    await sleep(800);
    assert.equal(rec.requests.filter((r) => r.url.endsWith('/message')).length, 0, 'no quick request is sent');
    assert.deepEqual(await userLines(host), [], 'the child received no message');
    await assertCleanPage(page, rec, con.origin);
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

test('the learn, lean and skills controls only place text, and the history is read once per change', { timeout: 120000 }, async () => {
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
    await page.fill('#learn-cycles', '4');
    await page.click('#learn-start');
    assert.equal(await page.inputValue('#message'), `${WHO}、4回学習して`);
    // No run is live on this host, so there is nothing to stop: the stop control is off
    // (placing its text with a run live is driven in test_console_logic.mjs).
    assert.equal(await page.locator('#st-growth').textContent(), '動いている run はありません');
    assert.equal(await page.locator('#learn-stop').isDisabled(), true, 'no live run to stop');
    await page.fill('#learn-cycles', '0');
    await page.click('#learn-start');
    assert.equal(await page.inputValue('#message'), `${WHO}、4回学習して`, 'an invalid count is not placed');
    assert.match(await page.locator('#learn-msg').textContent(), /1 から 999/);
    const histories = () => rec.requests.filter((r) => new URL(r.url).pathname === '/art-history').length;
    assert.equal(histories(), 1, 'the history is read once on load');
    await page.click('#status-refresh');
    await waitFor('the refresh', async () => (await page.locator('#st-at').textContent()).startsWith('取得'));
    await sleep(500);
    assert.equal(histories(), 1, 'and not again while its digest holds');
    await sleep(800);
    assert.equal(rec.requests.filter((r) => r.url.endsWith('/message')).length, 0, 'no control sends');
    assert.deepEqual(await userLines(host), [], 'the child received no message');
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
    const con = await startConsole(host);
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

test('on a phone: no sideways scroll, the jump row is one row, 会話 brings the box above a held request, and what waits is in the first screen', { timeout: 240000 }, async () => {
  await withConsole({ steps: { propose_art: true } }, async ({ host, con, context }) => {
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
    const again = await startConsole(host, ['--port', String(port)]);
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
  const EXITED_SAYS = 'Claude Code は終了しています。';
  const STOPPED_SAYS = 'コンソールは停止しています。';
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
  const ONLY_AUTO = 'モードが確かめられるまで、会話は送れません。スイッチで選べるのは「確認なし（auto）」だけです。「確認あり」で続けるには、コンソールを止めて起動し直してください。';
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
