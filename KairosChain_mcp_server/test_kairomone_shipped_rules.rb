# frozen_string_literal: true

# What the companion and the owner read (plugin/SKILL.md, the guide, docs/bounded-growth.md, assets/README.md) against
# what the code does, for the findings of 2026-12-24: two live rehearsals with a small model, internal and external
# readers. Each case holds a rule to the fact it rests on, so that neither moves alone. Synthetic data on a throwaway host.
$LOAD_PATH.unshift File.expand_path('lib', __dir__)
$LOAD_PATH.unshift File.expand_path('templates/skillsets/kairomone/lib', __dir__)
require 'minitest/autorun'
require 'open3'
require 'socket'
require 'kairomone/console'
require_relative 'templates/skillsets/kairomone/test/support_09'

class KairomoneShippedRulesTest < Minitest::Test
  include Kairomone09Support

  PACKAGE = File.expand_path('templates/skillsets/kairomone', __dir__)

  def raw(name) = File.read(File.join(PACKAGE, name), encoding: 'UTF-8')
  def words(name) = raw(name).gsub(/\s*\n\s*/, ' ')
  def skill = words('plugin/SKILL.md')
  def guide = words('knowledge/kairomone_guide/kairomone_guide.md')
  def growth = words('docs/bounded-growth.md')
  def readme = words('assets/README.md')

  # A lean the owner set and the topic the owner quotes are often one subject: the first request of a run is then refused.
  # The texts name the requests by number since the closing review: "every second one" was read as the second.
  def test_requests_1_3_5_lie_outside_focus_and_lean_and_2_4_may_meet_them
    store = create
    lean(store, 'lean_one', '植物のことを学んでほしい', %w[botany])
    begun = lambda do |cycles|
      run = store.autonomy.run_start(owner_words: "苔について #{cycles}回学習させて", cycles: cycles)
      step = { run_id: run[:run_id], token: run[:token] }
      lambda do |id, subject|
        store.autonomy.request(**step, request_id: id, topic: 'A topic', subjects: [subject])
        claim = store.autonomy.claim(**step, worker_id: 'worker')
        store.autonomy.commit(**step, claim_token: claim['claim_token'], evidence: evidence(content: "Learned in #{id}"))
      end
    end
    ask = begun.call(5)
    (1..5).each do |n|
      next ask.call("n#{n}", 'botany') if n.even?

      assert_match(/at most half/, assert_raises(Kairomone::Error) { ask.call("n#{n}", 'botany') }.message, n.to_s)
      ask.call("n#{n}", 'geology')
    end
    # A run of one cycle cannot learn the topic, until the lean that covers it is changed: what the companion offers after a no.
    ask = begun.call(1)
    assert_match(/at most half/, assert_raises(Kairomone::Error) { ask.call('alone', 'botany') }.message)
    lean(store, 'lean_two', '傾きを消して', [])
    ask.call('alone', 'botany')

    [skill, growth, guide].each do |text|
      assert_includes text, 'requests 1, 3, 5 … of a run lie outside both; 2, 4 … may meet them. When the topic the owner name'
      refute_match(/every (?:second one|other cycle)/, text)
    end
    once = 'ask once whether cycles 1, 3, 5 … may take a neighbouring subject (a run of one cycle cannot learn that topic): a yes holds for this ' \
           'conversation; on a no, start no run and offer another topic, or to change the lean if that covers this one.'
    [skill, growth].each { |text| assert_includes text, "say so before `run_start` and #{once}" }
    assert_includes guide, "it says so before the run starts and #{once.sub('ask once', 'asks once').sub('no, start', 'no it starts').sub('offer', 'offers')}"
    assert_includes skill, 'Declare the subjects a topic really has, never others to get past this.'
    assert_includes growth, 'Never declare subjects the topic does not have.'
  end

  # The sentence pressed again is the first one word for word, so it does not carry the answer. That the second press is
  # needed, and is enough: test_a_request_that_started_no_run_ends_at_once_and_says_so in test_kairomone_console_rhythm.rb.
  def test_after_a_question_the_owner_presses_again_and_is_not_asked_again
    [skill, growth].each do |text|
      assert_includes text, 'When you had to ask first and started no run, have them press 「この間隔で学習を頼む」 again after a yes; then start without asking again.'
    end
    assert_includes guide, 'When the assistant had to ask first and started no run, the owner presses 「この間隔で学習を頼む」 again after a yes; ' \
                           'then it starts without asking again.'
  end

  # The shown line is run as it stands, with a curl that fails: the time comes first, and curl's own exit code is still
  # what the caller sees, because "use the body only when curl exits 0" rests on it.
  def test_the_fetch_line_gives_the_time_and_keeps_curls_exit_code
    line = raw('plugin/SKILL.md')[/^  `(date -u .*? <url>)`$/, 1] or flunk 'no fetch line in SKILL.md'
    assert_includes raw('docs/bounded-growth.md'), "`#{line}`", 'one line, the same in both'
    script = "curl() { echo \"000 $*\"; return 28; }\n#{line.sub('<new file>', '/dev/null').sub('<url>', 'https://example.org/a')}"
    out, status = Open3.capture2('sh', '-c', script)
    assert_equal 28, status.exitstatus
    at, called = out.lines
    assert_in_delta Time.now, Time.iso8601(at.strip), 30
    assert_match(/--max-redirs 0/, called)
    assert_includes skill, 'Take `retrieved_at` from the time this prints, never from your head.'
    assert_includes growth, 'is the `retrieved_at` of this fetch; never make one up, because a made-up time can lie in the future.'
    [skill, growth].each { |text| assert_match(/folder made with `mktemp -d`/, text) }
    assert_includes guide, "are saved in the system's temporary folder and stay there"
  end

  # A proxy's address can hold a password, so the command that looks for one shows names alone. It leaves out a variable that
  # is empty: that one is no proxy, and the remote-IP condition would be dropped for a direct fetch.
  def test_a_proxy_is_looked_for_by_name_alone
    command = skill[/behind a proxy \(check before the claim: `([^`]+)`\)/, 1] or flunk 'no command in SKILL.md'
    set = { 'PATH' => ENV.fetch('PATH'), 'https_proxy' => 'http://owner:not-a-real-word@proxy.example:1', 'NO_PROXY' => '.example.org', 'all_proxy' => '' }
    out, = Open3.capture2(set, 'sh', '-c', command, unsetenv_others: true)
    assert_equal %w[NO_PROXY https_proxy], out.split("\n").sort
    assert_includes growth, "check the environment before the claim, for names only (`#{command}`), and never print a proxy's value, which can hold a password (so no `curl -v`)."
    assert_includes skill, "never print a proxy's value, nor set, unset or change proxy or certificate variables."
    [skill, growth].each { |text| refute_includes text, 'env | grep -i _proxy' }
  end

  # Whether no_proxy sent curl past the proxy, curl says itself; nobody has to read the list. Two listeners of this test's own.
  def test_curl_says_whether_it_went_through_the_proxy
    assert_includes growth, 'if `no_proxy` / `NO_PROXY` is inherited too, curl may connect directly: add `%{proxy_used}` to the `-w` format, ' \
                            'and keep the condition unless it prints `1`.'
    servers = Array.new(2) { TCPServer.new('127.0.0.1', 0) }
    threads = servers.map { |s| Thread.new { loop { c = s.accept; c.recv(4096) rescue nil; c.close } } }
    proxy, direct = servers.map { |s| s.addr[1] }
    line = raw('plugin/SKILL.md')[/^  `(date -u .*? <url>)`$/, 1].sub('%{remote_ip}', '%{remote_ip} %{proxy_used}')
                                 .sub('<new file>', '/dev/null').sub('<url>', "https://localhost:#{direct}/")
    used = lambda do |more|
      out, = Open3.capture3({ 'PATH' => ENV.fetch('PATH'), 'https_proxy' => "http://127.0.0.1:#{proxy}" }.merge(more), 'sh', '-c', line, unsetenv_others: true)
      out.lines.last.split.last
    end
    through = used.call({})
    skip 'this curl is older than 8.7 and prints nothing there: the condition is kept' unless %w[0 1].include?(through)
    assert_equal %w[1 0 0 1], [through, used.call('no_proxy' => 'localhost'), used.call('NO_PROXY' => '*'), used.call('no_proxy' => 'example.org')]
  ensure
    threads&.each(&:kill)
    servers&.each(&:close)
  end

  # The runtime writes the hash and the sources into the entry itself; a copy of them in the synthesis stands beside the true one.
  def test_the_synthesis_goes_in_alone
    store = create
    one_cycle(store, 'moss', content: 'Moss holds water.')
    entry = store.read_knowledge(id: 'growth_moss')[:content]
    assert_equal 1, entry.scan(/^Evidence SHA-256: /).length, entry
    assert_match(%r{https://example\.com/a}, entry)
    assert_includes skill, '**`knowledge.content` is the synthesis alone**: no hash and no list of sources, also when an older entry you see shows them.'
    assert_includes growth, '`knowledge.content` is the synthesis alone, with no hash and no list of sources'
    [skill, growth].each do |text|
      assert_match(/an? `Evidence SHA-256:` line of its own/, text)
      assert_match(/a page a person can read; when only a data service answers, put the article's name and DOI into the source('s)? title/, text)
    end
  end

  # Only a creation draws a birth (test_kairomone_egg_birth.rb), so a fused child, an egg too, gets no figure of the library.
  def test_who_has_a_figure_of_the_library_and_what_chooses_it
    refute_match(/hatched from an egg made since|Which figure of its kind and which egg it has is chance/, skill)
    ['A Kairomone made with `kairomone_create` or `kairomone_init` since the package gained its picture library keeps its figure beside an accepted drawing',
     'one received by exchange or made by fusion has neither',
     'A `kind_label` that names one hatches as that figure; with any other word it borrows a figure of its kind, by chance, until its first accepted drawing.',
     'When the owner leaves the choice to you, take a name from the list and let the appearance fit it.',
     'say in one sentence with the draft that its figure will be borrowed at first', 'Which egg it has is chance: promise none.'].each { |s| assert_includes skill, s }
    ['a label that names one (うさぎ, say) hatches as that figure', 'Which egg it has is always chance.'].each { |s| assert_includes guide, s }
    assert_includes readme, 'The `kind_label` of the profile in force chooses the figure when it names one of its kind; otherwise'
  end

  # SKILL.md leaves steps to the two other files. Every place it names is there.
  def test_every_part_skill_md_sends_the_companion_to_exists
    text = skill
    %w[docs/bounded-growth.md knowledge/kairomone_guide/kairomone_guide.md].each do |name|
      assert File.file?(File.join(PACKAGE, name))
      assert_includes text, "`#{name}`"
    end
    named = text.scan(/(?:the guide|its part of the guide|as the guide says) \(([^)]*)\)/).flatten.flat_map { |list| list.scan(/"([^"]+)"/).flatten }.uniq
    assert_equal ['Drawings and transplants', 'Exchange and fusion', 'Owned backups and recovery', 'Owner console'], named.sort
    named.each { |heading| assert_match(/^## #{Regexp.escape(heading)}$/, raw('knowledge/kairomone_guide/kairomone_guide.md')) }
    assert_match(/^0\. /, raw('docs/bounded-growth.md'))
    assert_match(/^5\. .*no_proxy.*3xx/, raw('docs/bounded-growth.md'), 'the proxy and redirect cases left SKILL.md for step 5')
    ['rb backup restore-new --file NAME --identity IDENTITY', 'rb backup restore --kairomone LISTING_ID --file NAME --target-id NEW_ID',
     'show every page in full', 'show the owner every page of its `summary`, each child entry in full'].each { |s| assert_includes guide, s }
    # What guards the owner's word stays where it is always read.
    # (Two were reworded in the closing review: they named the call, and not that it is the owner who makes the decision.)
    ['each only when the owner asks for it', 'sees every page of the `preview` in full before they say `export`', 'show each before they accept it',
     "the owner sees every page of the plan's `summary` in full, and `accept` takes the candidate they chose", 'only the entry the owner names',
     'Never run that restore yourself, not through a pseudo-terminal either'].each { |s| assert_includes text, s }
  end

  # A list of steps is followed as it stands: each step that needs the owner's word says that the assistant waits for it.
  def test_the_steps_of_an_exchange_and_a_fusion_wait_for_the_owner
    ['and `page`) and wait: `export` with that `file_sha256` only after the owner says so.',
     'Received pieces wait as proposals: show each and wait, and `accept` it only when the owner accepts it (a received profession: ' \
     '`kairomone_profession accept`).',
     'each child entry in full, and wait: `accept` only with the candidate they then choose.',
     'into the host\'s own L1, only when the owner asks for that entry'].each { |s| assert_includes guide, s }
  end

  # It is the system prompt of every session of the page, and a small model lost rules in its 48.6 KB. A new rule takes the place of words.
  def test_skill_md_stays_within_its_size
    assert_operator raw('plugin/SKILL.md').bytesize, :<=, 46 * 1024
  end

  # Said in fewer words since the closing review, to make room for its additions: the rules themselves stay as they were.
  def test_the_rules_worded_shorter_are_still_said
    ['Never start a run on your own initiative, nor a new one to continue an ended one without the owner\'s words.',
     'It returns `run_id` and `token`: every `request`, `claim`, `heartbeat`, `commit` and `fail` carries both.',
     '`commit` (in `methods_applied` the skills\' methods really applied), or `fail` with an honest reason',
     'or when an operator policy (a claim limit for the whole host) refuses a claim',
     'and an L0 evolution changes them): it ends every live run and stops new ones until the owner accepts the new L0 as above',
     'Fetch no candidate source before the claim, and use only files saved after it.',
     'Cut the excerpt and its SHA-256 from that one file with a script (whole characters, no added newline), never by hand',
     'or on the console\'s signal (`[Kairomone console: walk …]`); never while a growth claim of this session is open',
     'Start from its `seeds` and go one step on, to a neighbouring subject; not back to a page in `already`.',
     'Fetch as in a growth cycle: the same line, no redirects, only a public address.',
     'in the Kairomone\'s own words, not copied, with the page\'s address',
     'say that each can be kept or let go',
     'More about a find is learning: start a run on the owner\'s words, as above.',
     'The profile and the three candidates never come from an owner-written, received or inherited entry.',
     'start no run, tell them in one line to use 「この間隔で学習を頼む」 under 「自分からすること」 in the learning card, offer some cycles now instead',
     'If it is live, do exactly one cycle and report it briefly. If it is not live, or you no longer hold its token, say so and start nothing.'].each { |s| assert_includes skill, s }
  end

  def test_the_growth_document_names_every_command_and_that_a_walk_takes_a_count
    list = growth[/The `kairomone_growth` tool \((.*?)\) and the CLI/, 1] or flunk 'no list of the commands'
    assert_equal TOOLS::Growth.new(nil).input_schema.dig(:properties, :command, :enum).sort, list.scan(/`([a-z_]+)`/).flatten.uniq.sort
    assert_includes growth, 'counts learning claims and walks for the whole host'
  end

  # walk_start takes its count whatever the owner says to its answer, and `walks` takes none: so `walks` comes first.
  def test_the_guide_has_the_owner_asked_about_waiting_finds_before_the_count_is_taken
    store = create
    FileUtils.mkdir_p(File.join(@host, 'kairomone-policy'))
    File.write(File.join(@host, 'kairomone-policy/policy.json'), JSON.generate('schema_version' => 1, 'max_claims' => 5, 'window' => 'lifetime'))
    counted = -> { JSON.parse(File.read(File.join(@host, 'kairomone-policy/counter.json')))['counts']['lifetime'] }
    store.walk_finds(walk: store.walk_start[:walk], finds: [{ title: 'Moss', note: 'Moss drinks through its leaves.', url: 'https://example.org/moss' }])
    assert_equal ['Moss', 1], [store.walks[:waiting][:finds].first[:title], counted.call]
    assert_equal [['Moss'], 2], [store.walk_start[:still_waiting][:titles], counted.call]
    assert_includes guide, 'Before going, the assistant reads `kairomone_growth` `walks` and `status`. If finds of an earlier walk still wait, it tells the ' \
                           'owner that they are let go when this walk comes back; if a policy is declared while a run is live, it tells them that the walk ' \
                           'takes one of the counts that run would use. It waits for their answer and goes only if they still want it. `walk_start` comes before anything is fetched'
  end

  # A signal can meet a run that has ended already, and bounded-growth.md is where it is told to start (step 1).
  def test_a_run_found_ended_is_an_end_like_any_other
    assert_includes growth, 'on each signal, do exactly one cycle, starting at step 1.'
    assert_match(/^1\. .*If `this_run\.live` is false, report `this_run\.ended` as step 8 says and stop/, raw('docs/bounded-growth.md'))
    assert_match(/^8\. When the run ends with this cycle or you find it ended, read `kairomone_profession status` and `kairomone_skill material` first/,
                 raw('docs/bounded-growth.md'))
  end

  # The points are not lost: they are out of the level while the file differs, and back with the recorded bytes.
  def test_what_a_change_by_hand_does_to_the_level_is_said_as_it_is
    store = create
    store.create_knowledge(id: 'k', title: 'Moss', content: 'Moss holds water like a sponge.')
    whole = store.progression_status[:total_xp]
    store.observe(id: 'n', title: 'Snail', content: 'Snails carry their house along.')
    both = store.progression_status[:total_xp]
    { 'context/kairomone/n/n.md' => both, 'knowledge/k/k.md' => both - whole }.each do |name, left|
      path = File.join(store.root, name)
      recorded = File.read(path)
      File.write(path, "#{recorded}\nA line more.\n")
      assert_equal left, store.progression_status[:total_xp], name
      File.write(path, recorded)
      assert_equal both, store.progression_status[:total_xp], name
    end
    assert_includes guide, 'An observation whose file is changed by hand keeps what was recorded for it; a knowledge entry adds nothing to the level ' \
                           'while its file differs from the recorded one, as in earlier versions.'
  end

  def test_the_half_hour_between_two_acts_is_said
    assert_equal 30 * 60, Kairomone::Console::Scheduler::APART
    assert_includes guide, 'at least half an hour after the last such act of any Kairomone of the host'
    assert_includes readme, 'Two acts of a day lie at least half an hour apart, counted over all Kairomones of the host.'
  end

  # A walk of the ledger or finds that wait hold the signal back (test_kairomone_console_rhythm.rb); the owner reads why.
  def test_what_holds_a_walk_signal_back_is_said_where_the_switch_is_and_in_the_documents
    store = create
    walk = store.walk_start[:walk]
    store.walk_finds(walk: walk, finds: [{ title: 'Moss', note: 'Moss drinks through its leaves.', url: 'https://example.org/moss' }])
    today = Kairomone::Console::View.today(store.root.split('/kairomones/').first, File.basename(store.root), 'walk')
    assert_equal true, today['waits']
    assert_instance_of Time, today['last']
    assert_includes raw('assets/console.html'), '前のおみやげが返事を待っているあいだは、自分からは出かけません。下のボタンで行かせると、前のおみやげは、新しいおみやげに替わります。'
    assert_includes readme, "only when the individual's ledger holds no walk of that day, whoever asked for it and in what words, and no finds wait for the owner's answer"
    assert_includes guide, "No walk is signalled while finds of an earlier one wait for the owner's answer"
    assert_includes skill, 'While finds of an earlier walk wait, do not go; say so in one line.'
  end

  def test_the_guide_says_that_a_deleted_text_earns_nothing_again
    assert_includes guide, 'nor when the same text was kept before and deleted (a changed copy of a deleted text can earn them again)'
  end
end
