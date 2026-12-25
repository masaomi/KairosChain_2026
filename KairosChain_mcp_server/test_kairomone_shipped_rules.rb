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

  # Since the additions of 2026-12-24 a walk and a week's reflection go by the column in use, which is the
  # environment's (Plan.row). Every case here runs in the paid column unless it names another (with_row), so that a
  # runner's environment changes none.
  def setup
    super
    @row_before = ENV.fetch('KAIROMONE_PLAN_ROW', nil)
    ENV['KAIROMONE_PLAN_ROW'] = nil
  end

  def teardown
    ENV['KAIROMONE_PLAN_ROW'] = @row_before
    super
  end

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
    # Changed 2026-12-24 (additions, section 4): the week's reflection is said in one item under "Diary", which sends
    # the companion to a part of the guide of its own for the rest.
    assert_equal ['Drawings and transplants', 'Exchange and fusion', 'Owned backups and recovery', 'Owner console', "The week's reflection"], named.sort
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
    # Changed in the fix pass of 2026-12-24 (G3): "It waits for their answer" stood for every walk, a signalled one
    # too, where nobody answers and the turn runs into its limit with the day's signal spent. The guide now ties the
    # waiting to the two cases, ends it after a yes as SKILL.md does (X6), and says what a signalled walk does.
    assert_includes guide, 'Before going, the assistant reads `kairomone_growth` `walks` and `status`. If finds of an earlier walk still wait, it tells the ' \
                           'owner that they are let go when this walk comes back; if a policy is declared while a run is live, it tells them that the walk ' \
                           'takes one of the counts that run would use. In either case it waits for their answer and goes only if they still want it, ' \
                           'and after a yes it goes on without asking again. On a signal there is nobody to ask, so it does not go where it would have ' \
                           'to ask, and says so in one line. `walk_start` comes before anything is fetched'
    assert_includes skill, 'on a signal, do not go in either case'
    # Added in the fix pass of 2026-12-24 (X6): which step ends the turn, and when. Telling the owner ends it, once.
    # `walks` and `walk_start` name the waiting finds for as long as they wait (the second start above still does), so
    # without an end the rule had the companion tell the owner again, and end the turn again, after their yes.
    item = raw('plugin/SKILL.md')[/^- Before going, read `walks`.*?(?=^- )/m].gsub(/\s*\n\s*/, ' ').strip
    assert_operator item, :end_with?, 'In either case end the turn there and go only if they then still want it; on a signal, do not go in either case. ' \
                                      '`walk_start` also says when finds wait: if you learn it only there, do the same before you fetch. ' \
                                      'After a yes, go on without asking again.'
  end

  # A signal can meet a run that has ended already, and bounded-growth.md is where it is told to start (step 1).
  def test_a_run_found_ended_is_an_end_like_any_other
    assert_includes growth, 'on each signal, do exactly one cycle, starting at step 1.'
    assert_match(/^1\. .*If `this_run\.live` is false, report `this_run\.ended` as step 8 says and stop/, raw('docs/bounded-growth.md'))
    assert_match(/^8\. When the run ends with this cycle or you find it ended, read `kairomone_profession status` and `kairomone_skill material` first/,
                 raw('docs/bounded-growth.md'))
    # Added in the fix pass of 2026-12-24: the /loop recipe took a tick into this document only while the run was live.
    # A run that ended between two ticks was then reported without the reads of step 8, and a profession or a skill
    # that was due went unoffered. The recipe names the step, and the guide carries the same line.
    recipe = raw('docs/bounded-growth.md')[%r{^0\. .*?`(/loop 30m Kairomone growth tick: [^`]*)`}, 1] or flunk 'no recipe in step 0'
    assert_includes recipe, 'if this_run.live is false, report this_run.ended and ask the owner to end this loop, with what step 8 of bounded-growth.md ' \
                            'has you do when you find a run ended; otherwise do one cycle as in bounded-growth.md.'
    assert_includes raw('knowledge/kairomone_guide/kairomone_guide.md'), "    #{recipe}\n", 'one line, the same in both'
    assert_includes guide, 'the tick reports how it ended, reading first whether a profession or a skill is due, as step 8 of `docs/bounded-growth.md` ' \
                           'says of a run found ended, and asks the owner to end the loop.'
    assert_includes skill, 'whenever else you see that a learning run has ended'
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
    # Changed 2026-12-24 (additions, C5): the read says whether the column leaves a walk of its own at the time it is
    # asked about, where it said when the last one began; the count of the day is the library's (Instance#walk_room).
    began = Time.iso8601(store.walks[:walks].first[:at])
    today = ->(at) { Kairomone::Console::View.today(store.root.split('/kairomones/').first, File.basename(store.root), 'walk', at) }
    assert_equal({ 'waits' => true, 'own' => false }, today.call(began + 60), 'finds wait, and a walk began a minute ago')
    assert_equal({ 'waits' => true, 'own' => true }, today.call(began + (3 * 3600)), 'the column leaves one again; the waiting finds still hold it back')
    assert_includes raw('assets/console.html'), '前のおみやげが返事を待っているあいだは、自分からは出かけません。下のボタンで行かせると、前のおみやげは、新しいおみやげに替わります。'
    # Changed 2026-12-24 (additions, C5): "no walk of that day" is the free column's rule alone now. The README says the
    # rule of both columns: no finds wait, and the library's count and the scheduler's own both leave a walk of its own.
    assert_includes readme, "| `walk` | one on a day | three on a day, at least three hours after the last | no finds wait for the owner's answer, " \
                            'and both counts below leave a walk of its own; auto mode |'
    assert_includes readme, "the walks that began on that day by the individual's own ledger, whoever asked for them and from which session"
    assert_includes guide, "No walk is signalled while finds of an earlier one wait for the owner's answer"
    assert_includes skill, 'While finds of an earlier walk wait, do not go; say so in one line.'
  end

  def test_the_guide_says_that_a_deleted_text_earns_nothing_again
    assert_includes guide, 'nor when the same text was kept before and deleted (a changed copy of a deleted text can earn them again)'
  end

  # -- The additions of 2026-12-24: the boxes of a creation draft, the plan's column, the week's reflection ------------
  # (What SKILL.md says of a signal, of a switch and of the boxes is held to the scheduler in
  # test_kairomone_console_rhythm.rb, TestKairomoneSignalRules.)

  # The column in use is the environment's (Plan.row); a case that goes by a column names it.
  def with_row(word)
    before = ENV.fetch('KAIROMONE_PLAN_ROW', nil)
    ENV['KAIROMONE_PLAN_ROW'] = word
    yield
  ensure
    ENV['KAIROMONE_PLAN_ROW'] = before
  end

  # The numbers of the table as the texts write them.
  WORD = { 1 => 'one', 3 => 'three' }.freeze

  # C1 to C3: one table, one word for the column, one day. Both tables in the texts are written from Plan's numbers here,
  # so a number changed there, or a row changed in a text, is red.
  def test_the_table_of_the_acts_is_said_as_the_plan_has_it
    plan = Kairomone::Plan
    free, paid = %w[free paid].map { |row| plan::ACTS.transform_values { |rows| rows.fetch(row) } }
    hours = plan::PARTS.values
    starts = plan::DAY_STARTS
    apart = paid['walk'][:apart] / 3600
    assert_equal [[starts], hours, 3], [free['greet'][:opens], paid['greet'][:opens], hours.length], 'one greeting a day, or one in each of three parts'
    assert_equal [false, true, true, false], [free['diary'][:week], paid['diary'][:week], free['walk'][:binds_asked], paid['walk'][:binds_asked]]
    assert_equal [0, 3600 * apart], [free['walk'][:apart], paid['walk'][:apart]], 'whole hours, and none in the free column'
    a_day = ->(n) { "#{WORD.fetch(n)} a day" }
    ["| greeting | #{a_day.call(free['greet'][:opens].length)} | one in each part of the day: from #{hours[0]}, from #{hours[1]} and from #{hours[2]} o'clock, " \
     "the last until #{starts} the next morning |",
     "| diary | #{a_day.call(free['diary'][:a_day])} | #{a_day.call(paid['diary'][:a_day])}, and the week's reflection |",
     # Changed in the second fix pass of 2026-12-24 (N1): the cell ended "a walk the owner asks for is one of them and
     # is never refused". It is one of the day's by the ledger, so only once it has begun: a request that started no
     # walk costs none (test_the_console_counts_its_own_walk_signals_and_of_a_press_it_keeps_the_time).
     "| walk | #{a_day.call(free['walk'][:a_day])}, whoever asks | #{WORD.fetch(paid['walk'][:a_day])} a day by itself, at least #{WORD.fetch(apart)} hours " \
     'after the walk before; a walk the owner asks for is never refused, and is one of them once it has begun |'].each { |row| assert_includes raw('knowledge/kairomone_guide/kairomone_guide.md'), "#{row}\n" }
    on_a_day = ->(n) { "#{WORD.fetch(n)} on a day" }
    auto = Kairomone::Console::Scheduler::ACTS.transform_values { |act| act[:auto] }
    assert_equal [false, true, true, true], auto.values_at('greet', 'diary', 'week', 'walk'), 'fixture: the acts that wait for the mode that asks nobody'
    rows = raw('assets/README.md').lines.select { |l| l.match?(/\A\| `(?:greet|diary|week|walk)` \| /) }.to_h { |l| [l[/\A\| `(\w+)`/, 1], l] }
    assert_operator rows['greet'], :start_with?, "| `greet` | #{on_a_day.call(1)} | one in each of #{WORD.fetch(hours.length)} parts of the day: from #{hours[0]}, " \
                                                 "from #{hours[1]}, from #{hours[2]} until #{starts} | "
    assert_operator rows['diary'], :start_with?, "| `diary` | #{on_a_day.call(free['diary'][:a_day])} | #{on_a_day.call(paid['diary'][:a_day])} | "
    assert_operator rows['week'], :start_with?, "| `week` | none | #{on_a_day.call(1)} | the diary's switch is on and "
    assert_operator rows['walk'], :start_with?, "| `walk` | #{on_a_day.call(free['walk'][:a_day])} | #{WORD.fetch(paid['walk'][:a_day])} on a day, at least " \
                                                "#{WORD.fetch(apart)} hours after the last | "
    auto.slice('greet', 'diary', 'week', 'walk').each { |act, only| assert_equal only, rows[act].end_with?("; auto mode |\n"), act }

    # One word chooses the column, for acts and skills alike, and anything but that word is the paid column.
    assert_equal 'KAIROMONE_PLAN_ROW', plan::ENV_NAME
    assert_equal %w[free paid paid paid], ['free', 'FREE', '', nil].map { |word| with_row(word) { [plan.row, Kairomone::Skill.row].uniq.join } }
    assert_equal 2, guide.scan("`#{plan::ENV_NAME}=free`").length, 'said with the acts and with the skills'
    assert_includes guide, "starts its KairosChain server and its console with the environment variable `#{plan::ENV_NAME}=free`, which nothing in this package sets"
    assert_includes readme, "The column in use is `free` when the process was started with `#{plan::ENV_NAME}=free` and `paid` in every other case"
    assert_includes readme, 'sets it for its KairosChain server and for its console alike: the console brakes the signals, the server refuses the walk'
    assert_equal [plan::ENV_NAME], [skill, guide, readme, growth].join.scan(/KAIROMONE_\w*ROW\b/).uniq, 'no other name for it'

    assert_equal 7, starts
    assert_includes guide, 'A day of the acts begins at seven in the morning, local time.'
    assert_includes readme, 'A day of the acts begins at seven in the morning, local time (`Plan.day`).'
    assert_equal %w[2031-02-05 2031-02-06], [6, 7].map { |hour| plan.day(Time.new(2031, 2, 6, hour, 30)).iso8601 }
  end

  # 4a: the signals' words are fixed between the console and the companion. The README gives them as the scheduler does.
  def test_the_readme_gives_every_signal_in_the_schedulers_words
    scheduler = Kairomone::Console::Scheduler
    acts = Kairomone::Console::Session::CONSOLE_ACTS
    words = acts.map { |act| scheduler::ACTS.fetch(act)[:words] }
    assert_includes readme, "`<act>` is #{acts[0..-2].map { |act| "`#{act}`" }.join(', ')} or `#{acts.last}`, and the sentence " \
                            "#{words[0..-2].map { |w| "`#{w}`" }.join(', ')} or `#{words.last}`."
    assert_includes raw('assets/README.md'), "    [Kairomone console: <act> <listing ID>]\n\n    #{scheduler::OPENING}<one fixed sentence>\n"
    acts.each do |act|
      said = scheduler.signal(act, 'momo', Time.new(2031, 2, 6, 14))
      assert_operator said, :start_with?, "[Kairomone console: #{act} momo]\n\n#{scheduler::OPENING}#{scheduler::ACTS[act][:words]}"
      assert_equal act == 'greet', said != "[Kairomone console: #{act} momo]\n\n#{scheduler::OPENING}#{scheduler::ACTS[act][:words]}", 'only the greeting says more'
    end
    parts = Kairomone::Plan::PARTS
    hours = parts.values
    assert_includes readme, "`#{scheduler::PARTS[parts.keys[0]]}` from #{hours[0]}, `#{scheduler::PARTS[parts.keys[1]]}` from #{hours[1]}, " \
                            "`#{scheduler::PARTS[parts.keys[2]]}` from #{hours[2]} until #{Kairomone::Plan::DAY_STARTS} the next morning, by local hours and in both columns."
    assert_includes readme, 'a greeting, a diary entry, a week\'s reflection or a walk of the individual a page shows, only while its switch is on and as often ' \
                            'a day as the column in use gives (below)'
    assert_includes readme, 'The week\'s reflection has no switch of its own and follows the diary\'s.'
    assert_equal({ 'week' => 'diary' }, scheduler::FOLLOWS)
  end

  # The acts route's second form, its reasons, and what the acts event carries since the additions (birth, plan), read
  # from a scheduler that holds the boxes of one draft. A session that was never started has no turn open.
  def test_the_readme_names_the_acts_route_and_event_as_the_scheduler_has_them
    console = Kairomone::Console
    session = console::Session.new(writer: ->(_message) {}, clock: -> { Time.now }, log: ->(_entry) {})
    waiting = { 'draft' => 'a' * 64, 'listing_id' => 'popo' }
    path = File.join(@host, 'acts.json')
    build = lambda do
      console::Scheduler.new(session: session, path: path, listed: -> { [] }, drafted: -> { waiting }, growth: ->(_id) { {} }, today: ->(_act, _id, _now) { {} })
    end
    scheduler = build.call
    assert_equal [:refused, 'no_draft'], scheduler.set(act: 'greet', draft: waiting['draft'], on: false), 'no boxes are held yet'
    scheduler.draft_seen(waiting)
    assert_kind_of Integer, scheduler.set(act: 'walk', draft: waiting['draft'], on: false)
    state = scheduler.state
    assert_equal({ 'draft' => waiting['draft'], 'kairomone' => 'popo', 'acts' => { 'greet' => true, 'diary' => true, 'walk' => false } }, state['birth'])
    refute File.exist?(path), 'a tick is kept in no file'
    shape = ->(hash) { "{#{hash.map { |key, value| value.is_a?(Hash) ? "#{key}: #{shape.call(value)}" : key }.join(', ')}}" }
    assert_includes readme, "`acts {#{state.keys.join(', ')}}` (below)"
    assert_includes readme, "`birth` (null, or `#{shape.call(state['birth'])}`: the sha256 of the creation draft whose boxes the console holds"
    assert_includes readme, "(`#{shape.call(state['plan'])}`: `row` is `free` or `paid`"
    assert_includes readme, 'The ticks of the boxes are in no file.'

    # The route: both bodies, and exactly the reasons the scheduler refuses with.
    row = raw('assets/README.md').lines.find { |l| l.start_with?('| `POST /acts` |') } or flunk 'no row for /acts'
    assert_includes row, '| `{"act","kairomone","on"}` or `{"act","draft","on"}` |'
    assert_equal %i[act draft kairomone on], scheduler.method(:set).parameters.map(&:last).sort
    assert_includes File.read(File.join(PACKAGE, 'lib/kairomone/console/server.rb')), "@scheduler.set(act: data['act'], kairomone: data['kairomone'], draft: data['draft'], on: data['on'])"
    source = File.read(File.join(PACKAGE, 'lib/kairomone/console/scheduler.rb'))
    reasons = source.scan(/\[:refused, '(\w+)'\]/).flatten + source[/def switch_on.*?\n      end/m].scan(/return '(\w+)'/).flatten
    # Changed in the fix pass of 2026-12-24 (T1): the row ended "It works during a turn", which is true of a switch and
    # no longer of a box. A box is refused in the session's own word for an open turn, so that the ticks at a birth
    # are those that stood when the owner's message was taken.
    said = row[/409 `\{"error":"refused","reason"\}` with (.*?)\. A switch is taken during a turn, a box is not\./, 1] or flunk 'no reasons in the row'
    assert_equal reasons.uniq.sort, said.scan(/`(\w+)`/).flatten.sort - %w[draft kairomone]
    assert_includes said, '`turn_in_progress` (a box, from the moment the session has accepted a message until its turn has ended'
    assert_includes File.read(File.join(PACKAGE, 'lib/kairomone/console/session.rb')), "return 'turn_in_progress' if turn_in_progress?", 'the word is the session\'s own'
    assert_includes readme, '`accepting.reason`: `mode_unconfirmed`, `turn_in_progress`, `stopped`'
    assert_equal [:refused, 'invalid_kairomone'], scheduler.set(act: 'greet', kairomone: 'momo', draft: waiting['draft'], on: true), 'both named'
    assert_equal [:refused, 'invalid_kairomone'], scheduler.set(act: 'greet', on: true), 'neither named'

    # The status route tells the scheduler of the draft it answers with.
    server = File.read(File.join(PACKAGE, 'lib/kairomone/console/server.rb'))
    assert_match(/seen\(body\['creation_draft'\]\) if body\.is_a\?\(Hash\)\n\s+reply\(res, 200, body\)/, server)
    assert_includes server, '@scheduler&.draft_seen(draft)'
    assert_includes readme, 'After a read that succeeded, the console hands the `creation_draft` it answers with to its scheduler (`Scheduler#draft_seen`)'

    # What this build keeps beside a switch and its last time is read again, and none of it is asked of a file.
    kept = { 'walk' => { 'on' => true, 'last' => nil, 'day' => '2031-02-06', 'count' => 2 }, 'diary' => { 'on' => true, 'last' => nil, 'week' => '2031-02-06T10:00:00Z' } }
    [kept, kept.transform_values { |act| act.slice('on', 'last') }].each do |acts|
      File.write(path, JSON.generate('schema_version' => 1, 'kairomones' => { 'momo' => acts }, 'learn' => nil))
      assert_equal [nil, true], [build.call.state['trouble'], build.call.state.dig('kairomones', 'momo', 'walk', 'on')], acts.inspect
    end
    assert_includes readme, 'under `walk` the day of its count and the count (`day`, `count`), under `diary` the time of the last signal for a week\'s reflection (`week`)'
  end

  # C5, C6: `walks` says what the column leaves, and where it leaves nothing for a walk asked for, the start is refused in
  # the words the texts quote. The companion reads the first and is not sent into the second.
  def test_what_the_plan_leaves_of_walks_is_read_before_going_and_its_refusal_is_quoted
    store = create
    noon = Time.new(2031, 2, 6, 12, 0, 0)
    store.define_singleton_method(:walk_now) { noon }
    refused = Kairomone::Walk.refusal(1)
    with_row('free') do
      room = store.walks[:room]
      assert_equal %i[row a_day taken last_at asked own], room.keys
      assert_equal ['free', 1, 0, nil, true, true], room.values
      store.walk_close(walk: store.walk_start[:walk])
      assert_equal [1, false, false], store.walks[:room].values_at(:taken, :asked, :own), 'the walk of the day is taken'
      assert_equal refused, assert_raises(Kairomone::Error) { store.walk_start(owner_words: '散歩に行ってきて') }.message, 'and asked says what the start would say'
    end
    with_row('paid') do
      assert_equal ['paid', 3, 1, true, false], store.walks[:room].values_at(:row, :a_day, :taken, :asked, :own), 'one asked for is never refused; its own waits three hours'
      walk = store.walk_start(owner_words: '散歩に行ってきて')[:walk]
      assert walk
      # Added in the fix pass of 2026-12-24 (G3): the guide said "the library refuses no walk" of this column, which
      # promised more than the column gives. Its numbers refuse none. What refuses a walk in either column still does:
      # here a policy file that cannot be read, which refuses every walk.
      store.walk_close(walk: walk)
      FileUtils.mkdir_p(File.join(@host, 'kairomone-policy'))
      File.write(File.join(@host, 'kairomone-policy/policy.json'), 'not a policy')
      assert_match(/The walk did not start\.\z/, assert_raises(Kairomone::Error) { store.walk_start(owner_words: '散歩に行ってきて') }.message)
    end
    assert_equal "This Kairomone has taken today's walk; on this host's plan it walks once a day. The walk did not start.", refused
    [guide, readme].each { |text| assert_includes text, "`#{refused}`" }
    assert_match(/^ *\["W\d+","text","\^#{Regexp.escape(refused[/\A[^.]+/])}","refusal",/, raw('assets/console.html'), 'the page says it in plain words')
    # Changed in the fix pass of 2026-12-24 (X2): the sentence stands first in the item and has its verb. It stood after
    # the step that ends the turn when finds wait, so a companion that took that step first asked the owner about a walk
    # the plan then refused. And "or on a signal its `own`" could be read as "do not go when it is true".
    item = raw('plugin/SKILL.md')[/^- Before going, read `walks`.*?(?=^- )/m].gsub(/\s*\n\s*/, ' ').strip
    assert_operator item, :start_with?, "- Before going, read `walks` and `status` (`kairomone_growth`). Do not go when `room`'s `asked` is false, nor on a " \
                                        'signal when its `own` is false, and say so plainly. If finds of an earlier walk still wait, tell the owner'
    refute_includes skill, 'or on a signal its `own`, do not go'
    assert_includes skill, 'When it is refused, say why; do not walk without it.'
    assert_includes skill, 'report it, and do not work around a refusal'
    assert_includes guide, '`walks` says in `room` what it leaves now: the column (`row`), the walks of a day (`a_day`), how many began today by the ' \
                           "Kairomone's own ledger, whoever asked for them and from which session (`taken`), when the last one began (`last_at`), and whether a " \
                           'walk the owner asks for (`asked`) or one of its own (`own`) may start'
    assert_includes guide, "In the paid column the column's numbers refuse no walk: three a day and three hours apart bind only the walks the console signals. " \
                           'What refuses a walk in either column stays as it is: a ledger that cannot be read, no room for its finds, an operator policy.'
    refute_includes guide, 'the library refuses no walk'
    assert_includes guide, 'While today\'s walk is still out, with no finds yet and not closed, `walk_start` returns that walk instead.'
    assert_includes readme, "(`Instance#walk_room`, which `walks` hands out as `room` `{#{store.walks[:room].keys.join(', ')}}`)"
    assert_includes readme, 'So a signal that started no walk (a refused start, a turn that failed) is not repeated at once.'
  end

  # Section 4: the week's reflection, asked for with the arguments the texts name and refused in the words they quote.
  def test_a_weeks_reflection_is_asked_for_and_refused_as_the_texts_say
    diary = Kairomone::Diary
    store = create
    thursday = Time.new(2031, 2, 6, 14, 0, 0)
    store.define_singleton_method(:diary_now) { thursday }
    text = '今週は苔のことをたくさん学んだ。'
    with_row('paid') do
      material = store.diary_material(span: 'week')
      assert_empty %i[span week entries events written due note voice level] - material.keys
      assert_equal ['week', '2031-W06', [], false, false], material.values_at(:span, :week, :entries, :written, :due)
      assert_operator material[:note], :start_with?, 'This week has fewer than two diary entries', 'the note says the state before anything is written'
      assert_equal diary::WEEK_THIN, assert_raises(Kairomone::Error) { store.diary_write(text: text, span: 'week', week: material[:week]) }.message
      assert_equal diary::WEEK_OVER, assert_raises(Kairomone::Error) { store.diary_write(text: text, span: 'week', week: '2031-W05') }.message
      assert_equal diary::WEEK_AHEAD, assert_raises(Kairomone::Error) { store.diary_write(text: text, span: 'week', week: '2031-W07') }.message
    end
    with_row('free') do
      material = store.diary_material(span: 'week')
      assert_equal [false, true], [material[:due], material[:note].start_with?('A week\'s reflection is not part of this host\'s plan')], 'a read in both columns'
      assert_equal diary::NO_WEEK, assert_raises(Kairomone::Error) { store.diary_write(text: text, span: 'week', week: material[:week]) }.message
    end
    assert_empty store.diary[:entries], 'no refusal wrote'
    assert_equal ['2026-W53', '2026-12-21', 2], [diary.week(Time.new(2027, 1, 1, 12)), diary.week_dates(Time.new(2026, 12, 24, 12)).first, diary::WEEK_NEEDS]

    # Changed in the fix pass of 2026-12-24, to make room in SKILL.md for what that pass added (the file is held to
    # its size). The item lost "and beside the day's": that the reflection stands beside the day's entry is said in the
    # head of "Diary" since the same pass (X5, test_one_entry_a_day_and_the_weeks_reflection_apart). And the day's item
    # names its signal by its act, as the week's item does: the marker is said once, under "Signals from the console".
    assert_includes skill, "- A week's reflection (「今週のふりかえりを書いて」, or the `week` signal) is one more entry, about the week: " \
                           'call `diary_material` with `{span: "week"}`, write only from it as its `note` says, and save with `diary_write` ' \
                           '(`{text, span: "week", week}`: the `week` it names). More: the guide ("The week\'s reflection").'
    assert_includes skill, "- Write one only when the owner asks for it (「日記を書いて」), or on the console's `diary` signal. - Call `diary_material` first"
    assert_includes skill, 'A message whose first line is `[Kairomone console: <act> <listing_id>]` was written by the console'
    assert_includes skill, '- `diary`: write today\'s entry as in "Diary"'
    part = raw('knowledge/kairomone_guide/kairomone_guide.md')[/^## The week's reflection\n(.*?)^## /m, 1].gsub(/\s*\n\s*/, ' ')
    { 'in a column without one' => diary::NO_WEEK, 'a second one for the week' => diary::WEEK_WRITTEN,
      'for a week with fewer than two daily entries' => diary::WEEK_THIN, 'for a week that is over' => diary::WEEK_OVER }.each do |when_, words|
      assert_includes part, "- #{when_}: `#{words}`"
    end
    assert_includes part, "for a week named that is still to come, which needs a clock that went back: `#{diary::WEEK_AHEAD}`"
    ['Where the host\'s plan has it (the paid column of the table under "What a Kairomone does by itself"), a Kairomone also writes one reflection a week',
     'It is one more diary entry, so everything said of a diary entry holds for it: nothing the owner said and nothing of a conversation, nothing added ' \
     'to the level, never changed or deleted, in every backup and in no export or snapshot.',
     '(`2026-W52`; a week runs from Monday to Sunday by the calendar of this machine, and 2027-01-01 lies in 2026-W53)',
     'on the page under the label 週のふりかえり, and it is never the entry of a day',
     '`kairomone_companion diary_material` with `{span: "week"}` gives what it may be written from',
     '`diary_write` with `{text, span: "week", week}` saves it, where `week` is the name the material gave',
     'The owner may ask for one on any day (「今週のふりかえりを書いて」).',
     'By itself it comes on a signal of its own (`[Kairomone console: week <listing ID>]`), which has no switch: it follows the diary\'s.',
     # Changed in the fix pass of 2026-12-24 (W-a): one of its own is due from seven on Saturday morning, not from
     # Saturday's midnight, which is still Friday's night (test_a_reflection_of_its_own_is_due_from_seven_on_saturday_to_the_end_of_sunday).
     'only while `due` is true, which is from seven o\'clock on Saturday morning to the end of Sunday, in a week that has two daily entries or more ' \
     'and no reflection yet'].each { |s| assert_includes part, s }
    assert_includes raw('assets/console.html'), "'週のふりかえり'", 'the page\'s label for it'
    assert_includes readme, "`{id, date, span, text}` (`span` is `day`, or `week` for a week's reflection, which also carries `week` as `2026-W52`"
    assert_includes guide, 'the console signals it, which it does only while the diary\'s switch is on'
  end

  # B1 to B5 and P12 where the guide and the README say them, and what no text says any longer: that the acts are off
  # until the owner's press, that each comes once a day, that only a press changes a switch.
  def test_how_a_switch_comes_on_is_said_wherever_the_acts_are_spoken_of
    description = JSON.parse(raw('skillset.json'))['description']
    assert_includes description, "the acts whose switch is on, by the owner's press or from birth by the boxes they left ticked on their page."
    assert_includes guide, 'it can signal the assistant for the acts whose switch is on ("What a Kairomone does by itself")'
    assert_includes guide, 'Which acts of its own it starts with is said under "What a Kairomone does by itself".', 'where a creation is described'
    part = raw('knowledge/kairomone_guide/kairomone_guide.md')[/^## What a Kairomone does by itself\n(.*?)^## /m, 1].gsub(/\s*\n\s*/, ' ')
    ['A switch comes on only by the owner: by their press on it, or at a birth.',
     'Where the owner\'s page shows boxes beside the creation draft that waits (あいさつ, 日記, 散歩 in the card 「新しい Kairomone」, all three ticked at first), ' \
     'a Kairomone made from that draft starts with exactly the acts whose boxes stood ticked, when it is made in a turn that a message from that page ' \
     'began after the boxes stood there.',
     # Changed in the fix pass of 2026-12-24 (K1, T1, T2). The guide listed the roads that give no switch, a terminal
     # session, kairomone_init and kairomone_create without a draft among them. The console cannot see the road: it sees
     # that the draft's ID came to be listed, and when (test_the_console_goes_by_the_listing_alone_and_takes_no_tick_in_a_turn).
     # So the guide says which time counts, and that the ticks are frozen for that time and gone after Claude Code's exit.
     'The boxes cannot be changed while a reply is being made, so the ticks that count are those that stood when the owner\'s message was taken.',
     'The console goes by the listing alone: whatever comes to be listed under the draft\'s ID while such a turn is open, or by the console\'s first ' \
     'look after its end, takes the ticks, whoever made it (another session, `kairomone_create` without a draft, `kairomone_init` or a restore ' \
     'under that ID too).',
     'Listed at any other time, or under another ID, it gets no switch from its birth: in the turn that stored its draft, in a turn the console ' \
     'signalled, with no console running.',
     'Once Claude Code has exited, the console holds no boxes and the page shows none: nothing can be accepted there until the console is started again.',
     'The ticks are the console\'s own and travel in no message, tool call or file: the assistant can neither tick nor untick a box',
     # Changed on 2026-12-25 (the fourth outside round): SKILL.md had been given the acceptance (X1, E6) and this sentence had
     # not, so the guide still read as if a word about the boxes were enough to create (W-1).
     'it says that the boxes decide and creates only once the owner accepts the draft after that',
     'A newer draft keeps the ticks the owner left; they are three again once any Kairomone is made on the host, and a restart of the console forgets them.',
     'A switch that came on at a birth is an ordinary switch: the owner turns it off and on like any other.',
     'No growth stage is looked at: an egg does what its switches say',
     'nothing is accepted, chosen, remembered, drafted or created because of it',
     # Added in the fix pass of 2026-12-24 (G2, after X3 in SKILL.md): the owner hears where the switch is when they
     # say it, and their wish holds until they say otherwise.
     'When the owner says that they do not want an act, the assistant tells them at once where its switch is. From then on in that conversation, ' \
     'until they say otherwise, it does not do that act on a signal and says so in one line, and it never says',
     'it never says that it turned an act on or off or changed a box, which it cannot',
     'The ticks of the boxes are kept in no file.'].each { |s| assert_includes part, s }
    ['A switch comes on only by the owner: by their press on it, or at a birth, by the boxes they left ticked beside the creation draft on their page (below).',
     'A Kairomone made from the creation draft on the owner\'s page starts with those of `greet`, `diary` and `walk` switched on whose boxes stood ticked ' \
     'beside that draft; the boxes start ticked',
     # Changed in the fix pass of 2026-12-24 (K1, T1 to T7). The README promised that a Kairomone made "in a terminal
     # session" gets no switch. The scheduler sees that the ID came to be listed, not who listed it, and the README now
     # says so, with the order a look asks in and the time in which no tick is taken
     # (test_the_console_goes_by_the_listing_alone_and_takes_no_tick_in_a_turn).
     'It takes the boxes of that draft only between turns (no turn open, the session not stopped, Claude Code not exited, nothing in `trouble`)',
     '`POST /acts` with `draft` changes one tick (above), and none from the moment the session has accepted a message until its turn has ended ' \
     '(`Session#turn_open?`): the ticks that count at a birth are those that stood when the owner\'s message was taken.',
     'The draft\'s listing ID is listed: a Kairomone was made. This is asked before whether the draft waits, because the two reads are not one ' \
     'instant, and a draft never waits while its ID is listed.',
     'only when a message of the page was taken after the boxes were announced and the ID is found listed while that message\'s turn is open or at the ' \
     'look after its end',
     'The scheduler sees that the ID came to be listed, not who listed it: another session, `kairomone_create` without a draft, `kairomone_init` or a ' \
     'restore under that ID takes the ticks too when it lists it in that time',
     'Listed at any other time it gets no switch from its birth: in the turn that stored its draft, in a turn the console started, before the ' \
     'owner\'s message.',
     'The draft still waits: nothing changes. No look that keeps the entry sets the ticks back to three.',
     'Another draft waits in its place: the entry goes at that look, and the ticks stay for the draft that follows.',
     'Claude Code having exited counts as no turn open. While the answer still waits for that look (a look could not read, or the turn ended ' \
     'while it read), the scheduler starts no turn of its own.',
     'A restart of the console forgets the ticks.',
     'The page promises only what the console holds: it draws the boxes for the draft the latest `acts` event names in `birth`',
     'A box beside the waiting creation draft (update of 2026-12-24) is neither a request nor an answer button, and sends no message',
     'No tick is taken from the moment a message is accepted until its turn has ended, so that the ticks at a birth are those that stood when the ' \
     'owner\'s message was taken: for that time the boxes are off, and a sentence beside them says why.'].each { |s| assert_includes readme, s }
    refute_includes readme, 'which works while a reply is being made'
    # The constant the README names switches it off, and the page's own words are the ones it quotes.
    assert_equal true, Kairomone::Console::Scheduler::BIRTH
    assert_includes readme, '(`Scheduler::BIRTH`; with `false` no boxes are held, the page draws none and every Kairomone starts with no switch)'
    page = raw('assets/console.html')
    assert_match(%r{<div id="reply-row"[^>]*></div>\s*<p id="reply-says"}, page, 'the line stands right after the 返事 row')
    # Changed in the fix pass of 2026-12-24 (L1): the line stood for as long as the console held the boxes, also under
    # other answers and under an empty row, where its sentence had no subject. It stands only under the creation answer
    # of the draft whose boxes are held, whose button names the draft.
    # Moved at the closing of that pass: the sentence also says "and no other answer". The README lets the row hold the
    # answers of several kinds at once, and the page shows the line only while the creation answer is the row's one
    # answer: beside another answer the line would read as that one's small print. The page's own condition is held
    # here, so that the README's three (the boxes held, no turn open, no other answer) do not move without it.
    assert_includes readme, 'Right after the row stands one line of its own (`#reply-says`), only while the row holds the creation answer of the draft whose ' \
                            'boxes the console holds and no other answer ("Turns the console starts"): the button above it names the draft, so the ' \
                            'sentence has its subject.'
    assert_includes readme, 'In every other state it is hidden: the row holds other answers, the row is empty, a turn is open, no boxes are held.'
    refute_includes readme, 'whether or not the row holds the creation answer'
    assert_includes page, 'var answered = !!entry && !state.turnOpen && answers.length === 1 &&'
    assert_includes page, "'受け入れると、自分からすること:'"
    assert_includes readme, 'the row 「受け入れると、自分からすること:」 with a box each for あいさつ, 日記 and 散歩'
    # Added at the closing of the second fix pass of 2026-12-24 (N3). The README summed the card's sentence up as "they
    # run only while the console and this page are open". An act comes only for the Kairomone a page shows, and the
    # card's sentence names that one since this pass, so the README's summary follows it. The page's own sentence is
    # held here, so that the two do not move apart.
    assert_includes readme, 'under it what the three are, that they run only while the console runs and this page shows that Kairomone, and use the ' \
                            "owner's Claude plan, that the diary and the walk run in 「確認なし（auto）」 only, how often a day each, and that each can be " \
                            'switched later under 「自分からすること」 in the learn card once that Kairomone is the one shown'
    refute_includes readme, 'while the console and this page are open'
    assert_includes page, "var BIRTH_WHEN = 'どれも、コンソールが動いていて、この画面にその子を表示しているあいだだけ動き、あなたの Claude の利用枠を使います。';"
    # Added at the closing of the additions: two facts of the page the README had not said as the page has them. The
    # line's own words name no page (the note asked for "on this page"; the page keeps it to one line), and the boxes
    # are off through every hold of the request buttons, not only while a tick is on its way.
    says = %w[SAYS_ON SAYS_NONE].map { |name| page[/var #{name} = '([^']*)'/, 1] or flunk "no #{name}" }
    says.each { |words| assert_operator words, :end_with?, '「新しい Kairomone」の欄で選べます。' }
    says.each { |words| refute_match(/この画面|このページ/, words) }
    assert_includes readme, 'its words leave "on this page" unsaid, so that it takes one line in a small laptop\'s window'
    assert_includes page, 'var on = live() && !state.childExited, calling = !!call && !call.said, moved = performance.now() < state.stillAt;'
    assert_includes page, 'var off = !entry || !on || calling || moved;'
    # Changed in the fix pass of 2026-12-24 (T1, T2): the boxes are off while a turn is open, and after Claude Code's
    # exit there are none to be off, because the console's event names no birth then.
    # (2026-12-25: the sentence before it speaks of the draft's answers and of Send as well, so this one names the boxes.)
    assert_includes readme, "While one call of the page for a tick is unsettled, all three boxes are off, and so are the draft's answers and Send, " \
                            'because typed words can accept the draft too.'
    assert_includes readme, 'The boxes are off as well while a turn is open, with one sentence beside them that says why ' \
                            '(`返事の途中はチェックを変えられません。返事が終わってから選んでください。`), and through every hold of the request buttons ' \
                            '(400 ms after the page moved one'
    assert_includes readme, "Once Claude Code has exited the console's event names no `birth`, so the page draws no box"
    assert_includes readme, '(for `turn_in_progress`: `返事の途中だったので、チェックを変えられませんでした。返事が終わってから選んでください。`)'
    refute_includes readme, 'They are off as well once Claude Code has gone'
    # Added at the closing of that pass, once the page of the pass stood beside these texts: the two sentences the
    # README quotes are the page's own, and the page turns the boxes off by the turn it knows of.
    assert_includes page, "var BIRTH_TURN = '返事の途中はチェックを変えられません。返事が終わってから選んでください。';"
    assert_includes page, "turn_in_progress: '返事の途中だったので、チェックを変えられませんでした。返事が終わってから選んでください。',"
    assert_includes page, 'var turn = state.turnOpen;'
    assert_includes page, 'if (box.disabled !== (off || turn)) box.disabled = off || turn;'
    assert_match(/var ARM_MS = 400;/, page)

    texts = { 'SKILL.md' => skill, 'the guide' => guide, 'the README' => readme, 'bounded-growth.md' => growth, 'skillset.json' => description }
    [/all off until/, /the acts the owner switched on/, /the owner switched that act on/, /a switch the owner turned on/,
     /only the owner's press on the page changes a switch/, /at most once a day and only when the owner has switched it on/, /Each comes at most once a day/,
     /holds no walk of that day, whoever asked for it and in what words/].each do |old|
      texts.each { |name, text| assert_nil text[old], "#{name} still says it" }
    end
  end

  # -- The fix pass of 2026-12-24 after both reviews: what the texts say since, held to what the code does -------------

  # X5. "At most one entry a day" stood beside "one more entry" for the week's reflection, and a companion that took the
  # first for the rule would show today's entry where a reflection was due. The head of "Diary" now sets the reflection
  # apart, as the guide does and as the library counts: one daily entry a calendar day, and the reflection beside it.
  def test_one_entry_a_day_and_the_weeks_reflection_apart
    store = create
    monday = Time.new(2031, 2, 3, 12, 0, 0)
    store.define_singleton_method(:diary_now) { monday }
    store.diary_write(text: '月曜日の日記。')
    store.define_singleton_method(:diary_now) { monday + 86_400 }
    store.diary_write(text: '火曜日の日記。')
    assert_match(/already written; a Kairomone writes one a day/, assert_raises(Kairomone::Error) { store.diary_write(text: 'もうひとつ書きたい。') }.message)
    assert store.diary_write(text: '今週は苔のことをたくさん学んだ。', span: 'week', week: '2031-W06')[:success], 'on a day that has its entry'
    assert_equal true, store.diary_material[:written_today]
    # And the other way round: on a day that has a reflection and no entry yet, the day's entry is still to be written.
    other = create('nana')
    other.define_singleton_method(:diary_now) { monday }
    other.diary_write(text: '月曜日の日記。')
    other.define_singleton_method(:diary_now) { monday + 86_400 }
    other.diary_write(text: '火曜日の日記。')
    other.define_singleton_method(:diary_now) { monday + (2 * 86_400) }
    assert other.diary_write(text: '今週は石のことをたくさん学んだ。', span: 'week', week: '2031-W06')[:success]
    assert_equal false, other.diary_material[:written_today], 'a reflection is not the day\'s entry'
    assert other.diary_write(text: '水曜日の日記。')[:success], 'which is written beside it'
    assert_equal [%w[2031-02-03 day], %w[2031-02-04 day], %w[2031-02-04 week]], store.diary[:entries].map { |e| e.values_at('date', 'span') }.sort
    assert_equal [%w[2031-02-03 day], %w[2031-02-04 day], %w[2031-02-05 day], %w[2031-02-05 week]], other.diary[:entries].map { |e| e.values_at('date', 'span') }.sort
    assert_includes skill, "It adds nothing to the level, and there is at most one entry a day, the week's reflection apart. - Write one only when"
    assert_includes guide, "at most one daily entry a calendar day (by the clock of this machine), the week's reflection apart, when the owner asks for it"
    assert_includes guide, 'that day\'s own entry is still written beside it'
  end

  # W-a, and what the guide says since of a retry and of a write that was cut (K4). One of its own is due from seven
  # o'clock on Saturday morning to the end of Sunday: the hours before seven are still Friday's night, and no act of
  # the next day comes in them, which is why the acts' day begins at seven. On request it is written on any day.
  def test_a_reflection_of_its_own_is_due_from_seven_on_saturday_to_the_end_of_sunday
    store = create
    at = ->(*time) { (now = Time.new(*time)) && store.define_singleton_method(:diary_now) { now } }
    at.call(2031, 2, 3, 12)
    store.diary_write(text: '月曜日の日記。')
    at.call(2031, 2, 4, 12)
    store.diary_write(text: '火曜日の日記。')
    due = ->(*time) { at.call(*time) && store.diary_material(span: 'week')[:due] }
    assert_equal 7, Kairomone::Plan::DAY_STARTS
    assert_equal [false, false, true, true, true, false],
                 [[2031, 2, 7, 23, 59], [2031, 2, 8, 6, 59], [2031, 2, 8, 7, 0], [2031, 2, 8, 23, 59], [2031, 2, 9, 23, 59], [2031, 2, 10, 0, 0]].map { |time| due.call(*time) },
                 'Friday night, Saturday before seven, Saturday from seven, Saturday night, the end of Sunday, Monday'
    part = raw('knowledge/kairomone_guide/kairomone_guide.md')[/^## The week's reflection\n(.*?)^## /m, 1].gsub(/\s*\n\s*/, ' ')
    assert_includes part, "only while `due` is true, which is from seven o'clock on Saturday morning to the end of Sunday, in a week that has two daily entries or more"
    assert_includes readme, "(`diary_material` with `span: \"week\"`: from seven o'clock on Saturday morning to the end of Sunday by the diary clock's own " \
                            'calendar, two daily entries or more in that week, none written for it); auto mode |'
    [guide, readme].each { |text| refute_match(/a Saturday or a Sunday|the Saturday or the Sunday/, text) }

    # On request on any day, here a Wednesday. The same text again is a retry, answered before the check that its week
    # is over. Another text after the week is refused as over.
    text = '今週は苔のことをたくさん学んだ。'
    write = -> { store.diary_write(text: text, span: 'week', week: '2031-W06') }
    at.call(2031, 2, 5, 12)
    assert_equal false, store.diary_material(span: 'week')[:due]
    written = write.call
    assert_equal [true, nil], written.values_at(:success, :preserved)
    at.call(2031, 2, 10, 0, 5)
    assert_equal [true, true], write.call.values_at(:success, :preserved), 'just after Sunday midnight'
    over = Kairomone::Diary::WEEK_OVER
    assert_equal over, assert_raises(Kairomone::Error) { store.diary_write(text: '別のふりかえり。', span: 'week', week: '2031-W06') }.message
    assert_includes part, 'The same text again for a reflection that stands is a retry, and it is answered as one before the check that its week is over: ' \
                          'a retry that comes back just after Sunday midnight is no failure.'

    # K4, known and accepted. Cut between its record and its file, a reflection stands by no file: the record is on the
    # ledger and the entry is listed nowhere. The same call finishes it inside its week and is refused as over after it.
    FileUtils.rm_rf(File.join(store.root, 'context/kairomone', written[:id]))
    refute_includes store.diary[:entries].map { |e| e['span'] }, 'week'
    assert_equal over, assert_raises(Kairomone::Error) { write.call }.message, 'after its week'
    at.call(2031, 2, 9, 23, 0)
    assert_equal [true, nil, written[:id]], write.call.values_at(:success, :preserved, :id), 'inside its week'
    assert_includes part, 'Known and accepted: a reflection whose write was cut between its record and its file has no file and is listed nowhere, so ' \
                          'the same call finishes it only inside its week. After that week it is refused as over, and the week has no reflection.'
  end

  # K1, T1 and T2, as the guide and the README say them since, on a real host with the reads the console uses. The
  # console goes by the listing alone: under the draft's ID, in a turn that a message of the page began, a Kairomone
  # made without the draft takes the ticks as one made from it would. No tick is taken while that turn is open. Under
  # another ID, or with no such turn, nothing is taken. Once Claude Code has exited the state names no birth.
  def test_the_console_goes_by_the_listing_alone_and_takes_no_tick_in_a_turn
    console = Kairomone::Console
    host = Kairomone::Host.new(host_root: @host)
    writes = []
    session = console::Session.new(writer: ->(message) { writes << JSON.parse(JSON.generate(message)) }, clock: -> { Time.now }, log: ->(_entry) {})
    line = ->(hash) { session.handle_line(JSON.generate(hash)) }
    session.start!(mode: 'auto')
    asked = writes.reverse.find { |w| w['type'] == 'control_request' && w.dig('request', 'subtype') == 'set_permission_mode' } or flunk 'no mode was asked for'
    line.call('type' => 'control_response', 'response' => { 'subtype' => 'success', 'request_id' => asked['request_id'], 'response' => { 'mode' => 'auto' } })
    assert session.accepting?, 'fixture: the mode is confirmed'
    scheduler = console::Scheduler.new(session: session, path: File.join(@host, 'acts.json'), **console::Scheduler.reads(@host))
    # One draft whose boxes the console takes, the walk's unticked. Then somebody is made WITHOUT that draft (Host#create,
    # which is kairomone_create with a profile), in a turn a message of the page began or in none.
    # => the switches the one made starts with, or nil for none
    born = lambda do |drafted, made, said|
      draft = host.propose_creation(listing_id: drafted, profile: PROFILE.merge('name' => drafted.capitalize), material_kind: 'none')[:draft]
      scheduler.draft_seen(console::View.payload(@host)['creation_draft'])
      assert_equal [draft, drafted], scheduler.state['birth'].values_at('draft', 'kairomone'), 'fixture: the boxes of the draft are held'
      assert_kind_of Integer, scheduler.set(act: 'walk', draft: draft, on: false), 'between turns a tick is taken'
      text = "[Kairomone: (none shown)]\n#{said}"
      if said
        assert_equal :accepted, session.send_message(text)
        scheduler.owner_sent(text)
        assert_equal [:refused, 'turn_in_progress'], scheduler.set(act: 'walk', draft: draft, on: true), 'and none while that turn is open'
      end
      host.create(listing_id: made, profile: PROFILE.merge('name' => made.capitalize), material_kind: 'free_text')
      scheduler.tick
      if said
        line.call('type' => 'system', 'subtype' => 'init', 'session_id' => 's-1', 'permissionMode' => session.mode_word, 'model' => 'claude-opus-5-6')
        line.call('type' => 'user', 'isReplay' => true, 'message' => { 'role' => 'user', 'content' => text })
        line.call('type' => 'result', 'subtype' => 'success', 'is_error' => false, 'session_id' => 's-1')
      end
      scheduler.tick
      assert_nil scheduler.state['birth'], 'every draft went with that birth'
      scheduler.state.dig('kairomones', made)&.transform_values { |act| act['on'] }
    end
    assert_equal({ 'greet' => true, 'diary' => true, 'walk' => false }, born.call('popo', 'popo', 'この案で作って'), 'under the draft\'s ID, whoever made it')
    assert_nil born.call('lulu', 'nana', 'この案で作って'), 'under another ID'
    assert_nil born.call('mimi', 'mimi', nil), 'with no turn of the page'

    part = raw('knowledge/kairomone_guide/kairomone_guide.md')[/^## What a Kairomone does by itself\n(.*?)^## /m, 1].gsub(/\s*\n\s*/, ' ')
    assert_includes part, 'The console goes by the listing alone: whatever comes to be listed under the draft\'s ID while such a turn is open'
    assert_includes readme, 'The scheduler sees that the ID came to be listed, not who listed it'
    [guide, readme].each { |text| refute_match(/in a terminal session, (?:with no console running|before the owner's message)/, text) }
    assert_includes guide, 'the page tells the console, which takes no tick while a reply is being made (the boxes are off for that time, and the page says why)'

    # T2: after Claude Code has exited nothing can be accepted on that page, so the console holds no boxes there.
    draft = host.propose_creation(listing_id: 'tata', profile: PROFILE.merge('name' => 'Tata'), material_kind: 'none')[:draft]
    scheduler.draft_seen(console::View.payload(@host)['creation_draft'])
    assert_equal draft, scheduler.state.dig('birth', 'draft')
    session.child_exited(1)
    scheduler.tick
    assert_nil scheduler.state['birth']
    assert_equal [:refused, 'no_draft'], scheduler.set(act: 'greet', draft: draft, on: false)
    # Changed in the third fix pass of 2026-12-24 (the finding exit-case-holds-less). Two assertions stood here that
    # could not fail: draft_seen answers nil whatever it does, and after the exit the state names no birth whether
    # boxes were taken or not. What shows a taking from outside is its event, because boxes that are taken are
    # announced. So a newer draft is stored after the exit, a status read names it, and no `acts` event follows.
    newer = host.propose_creation(listing_id: 'nene', profile: PROFILE.merge('name' => 'Nene'), material_kind: 'none')[:draft]
    named = console::View.payload(@host)['creation_draft']
    assert_equal [newer, 'nene'], named&.values_at('draft', 'listing_id'), 'fixture: the status read names the newer draft'
    told = -> { session.events_after(0).count { |event| event['kind'] == 'acts' } }
    before = told.call
    scheduler.draft_seen(named)
    assert_equal before, told.call, 'and none are taken'
    assert_includes readme, 'null also while `trouble` is set, and once Claude Code has exited'
  end

  # -- The second fix pass of 2026-12-24: what the texts say since, held to what the code does -------------------------

  # N1. The count the console keeps beside the walk's switch holds its own walk signals of the acts' day and nothing
  # else. Until this pass a press of 「いま散歩に行かせる」 was marked like a signal, so one that started no walk (the
  # companion asks first while finds wait) used one of the day's three, and in the free column the day's only one. A
  # press still keeps its time and is no longer in that count, before the day's first signal or after it. A walk the
  # owner asked for that began is one of the day's by the ledger, which the scheduler asks before every signal of its
  # own. Driven on a real host, with the reads the console uses and a clock the case holds. The scripted Claude Code
  # only says a message back, so no walk begins in a turn unless the case starts one.
  def test_the_console_counts_its_own_walk_signals_and_of_a_press_it_keeps_the_time
    console = Kairomone::Console
    now = Time.new(2031, 2, 6, 8, 0, 0)
    store = create
    store.define_singleton_method(:walk_now) { now }
    writes = []
    session = console::Session.new(writer: ->(message) { writes << JSON.parse(JSON.generate(message)) }, clock: -> { now }, log: ->(_entry) {})
    line = ->(hash) { session.handle_line(JSON.generate(hash)) }
    session.start!(mode: 'auto')
    mode = writes.reverse.find { |w| w['type'] == 'control_request' && w.dig('request', 'subtype') == 'set_permission_mode' } or flunk 'no mode was asked for'
    line.call('type' => 'control_response', 'response' => { 'subtype' => 'success', 'request_id' => mode['request_id'], 'response' => { 'mode' => 'auto' } })
    assert session.accepting?, 'fixture: the mode is confirmed'
    path = File.join(@host, 'acts.json')
    scheduler = console::Scheduler.new(session: session, path: path, clock: -> { now }, **console::Scheduler.reads(@host))
    assert_kind_of Integer, scheduler.set(act: 'walk', kairomone: 'momo', on: true)

    signals = -> { JSON.parse(JSON.generate(session.events_after(0))).count { |e| e['kind'] == 'console_turn' && e['act'] == 'walk' } }
    kept = -> { JSON.parse(File.read(path)).dig('kairomones', 'momo', 'walk') }
    last = -> { (at = kept.call['last']) && Time.iso8601(at) }
    # What the file counts for the acts' day of this moment: a count of another day says nothing of today.
    counted = -> { kept.call['day'] == Kairomone::Plan.day(now).iso8601 ? kept.call['count'].to_i : 0 }
    seen = -> { scheduler.page_seen(shown: 'momo', typing: false) }
    # Claude Code's side of the turn asked for last: it says the message back and ends.
    finish = lambda do
      text = writes.reverse.find { |w| w['type'] == 'user' }.dig('message', 'content')
      line.call('type' => 'system', 'subtype' => 'init', 'session_id' => 's-1', 'permissionMode' => session.mode_word, 'model' => 'claude-opus-5-6')
      line.call('type' => 'user', 'isReplay' => true, 'message' => { 'role' => 'user', 'content' => text })
      line.call('type' => 'result', 'subtype' => 'success', 'is_error' => false, 'session_id' => 's-1')
    end
    # Time passes with the page open on momo and nobody typing, then the scheduler looks once. => the walk signals so far
    pass = lambda do |seconds|
      target = now + seconds
      while target - now > 25
        now += 25
        seen.call
      end
      now = target
      seen.call
      before = signals.call
      scheduler.tick
      finish.call if signals.call > before
      signals.call
    end
    # The owner presses 「いま散歩に行かせる」. The block is what the companion does in that turn.
    press = lambda do |&turn|
      text = "[Kairomone: momo]\nKairomone「Momo」（識別子: momo）を散歩に行かせて"
      assert_equal :accepted, session.send_message(text)
      scheduler.owner_sent(text)
      turn&.call
      finish.call
    end
    # The page is opened anew at eight in the morning, an hour into the acts' day.
    morning = lambda do |day|
      now = Time.new(2031, 2, day, 8, 0, 0)
      seen.call
    end

    # Thursday, the paid column. A press before the day's first signal, in whose turn no walk begins.
    morning.call(6)
    press.call
    assert_equal [now, 0], [last.call, counted.call], 'its time is kept, and it is not counted'
    assert_equal kept.call['last'], scheduler.state.dig('kairomones', 'momo', 'walk', 'last'), 'the time the page shows under 前回'
    assert_equal [0, 1], [pass.call((3 * 3600) - 60), pass.call(120)], 'the next walk of its own comes three hours after the press'
    assert_equal 1, counted.call, 'its own signal is the day\'s first in the count'
    # A press after the day's first signal, again with no walk.
    press.call
    assert_equal [now, 1], [last.call, counted.call], 'the count stays as it is'
    assert_equal [1, 2, 3, 3], [pass.call((3 * 3600) - 60), pass.call(120), pass.call((3 * 3600) + 60), pass.call((3 * 3600) + 600)],
                 'two presses that started no walk cost none: the three signals of the day all come, and no fourth'
    assert_equal [3, [0, true, true]], [counted.call, store.walks[:room].values_at(:taken, :asked, :own)], 'only its own count holds a fourth back: no walk began'

    # Friday. Three walks the owner asked for in typed words begin, of which the scheduler is told nothing. They are
    # the day's three by the ledger, so no walk of its own comes, however long after the last.
    morning.call(7)
    3.times do
      store.walk_close(walk: store.walk_start(owner_words: '散歩に行ってきて')[:walk])
      now += 20 * 60
    end
    assert_equal [3, true, false], store.walks[:room].values_at(:taken, :asked, :own), 'one asked for is never refused, and each that began is one of the three'
    assert_equal [3, 0], [pass.call(5 * 3600), counted.call], 'none of its own on that day, with nothing counted by the console'

    with_row('free') do
      # Saturday, the free column. A press that started no walk does not take the day's one signal of its own, which
      # comes half an hour after the press, as after any act.
      morning.call(8)
      press.call
      assert_equal [0, 3, 4, 1], [counted.call, pass.call(29 * 60), pass.call(120), counted.call],
                   'the press is not counted, nothing comes within the half hour, then the day\'s one signal of its own comes and is counted'
      # Sunday. A press whose walk began: that walk is the day's one by the ledger, and no signal of its own follows.
      morning.call(9)
      press.call { store.walk_close(walk: store.walk_start[:walk]) }
      assert_equal [0, [1, false]], [counted.call, store.walks[:room].values_at(:taken, :own)], 'not in the console\'s count, and the day\'s one by the ledger'
      assert_equal 4, pass.call(6 * 3600), 'no walk of its own on that Sunday'

      # Monday. A file of the build before, which keeps no count: its last walk is read as one of the day it lies on.
      morning.call(10)
      older = File.join(@host, 'acts_older.json')
      File.write(older, JSON.generate('schema_version' => 1, 'learn' => nil,
                                      'kairomones' => { 'momo' => { 'walk' => { 'on' => true, 'last' => (now - 1800).getutc.iso8601 } } }))
      scheduler = console::Scheduler.new(session: session, path: older, clock: -> { now }, **console::Scheduler.reads(@host))
      assert_equal [nil, 4, true], [scheduler.state['trouble'], pass.call(2 * 3600), store.walks[:room][:own]], 'the walk of half past seven was Monday\'s one'
      morning.call(11)
      assert_equal 5, pass.call(11 * 60), 'and Tuesday has its own'
    end

    part = raw('knowledge/kairomone_guide/kairomone_guide.md')[/^## What a Kairomone does by itself\n(.*?)^## /m, 1].gsub(/\s*\n\s*/, ' ')
    ["Walks are counted by the Kairomone's own ledger, whoever asked for them and from which session, so a walk the owner asked for is one of the " \
     "day's once it has begun.",
     'The console keeps a count of its own beside it, of its own walk signals and of nothing else, so that a signal that started no walk is not ' \
     'repeated at once.',
     "A press of 「いま散歩に行かせる」, the button under the walk's switch, is not in that count, and one that started no walk costs no walk.",
     'The console keeps the time of the press whether or not a walk began: the line 「前回」 above that button shows it, and the half hour between two ' \
     "acts and the paid column's hours between two walks are counted from it too."].each { |s| assert_includes part, s }
    refute_includes part, 'the console keeps a count of its own beside it, so that'
    ["The scheduler's own: its walk signals of that day and nothing else, whatever came of them.",
     "A press of 「いま散歩に行かせる」, which the scheduler knows by the page's sentence as the whole of an accepted message after the ID line " \
     "(\"What the page sends\"), is no signal and is not in that count, whether it comes before the day's first signal or after it.",
     "The scheduler keeps the time of the press as the walk's `last`, whether or not a walk began: the page shows it under the walk's switch " \
     "(「前回」), and the half hour between two acts and the column's hours before the next walk of its own are counted from it.",
     "A walk the owner asked for that began is one of the day's by the ledger, which the scheduler asks before every signal of its own, and a " \
     'press that started no walk costs no walk in either column.',
     # Changed on 2026-12-25 (the fourth outside round): "it refuses none" was true of their number alone. What else refuses a
     # walk stands in both columns, as the guide says.
     'In the paid column it refuses none for their number: three a day and three hours apart bind only the walks the console signals, and a walk ' \
     'the owner asks for is one of the three once it has begun, by the ledger. In either column it still refuses one when the ledger cannot be ' \
     'read, when there is no room for the finds, or when an operator policy does.',
     'A file written before there were any loads as it is: it keeps no count, so the `last` of its walk is read as one walk of the day it lies on.'].each { |s| assert_includes readme, s }
    ["and the walks asked for with the page's sentence", 'a walk the owner asks for is one of the three.'].each { |gone| refute_includes readme, gone }
    # The button, the line above it and the sentence of the press are the page's own, and the scheduler knows the press by that sentence.
    page = raw('assets/console.html')
    assert_match(%r{<p id="act-walk-said" class="caption">[^<]*</p>\s*<button type="button" id="walk-now"[^>]*>いま散歩に行かせる</button>}, page)
    assert_includes page, "'前回: ' + (typeof kept.last === 'string' ? dayWords(kept.last) : 'まだありません')"
    assert_includes page, "walkNow: '{who}を散歩に行かせて',"
    assert_includes raw('assets/README.md'), "| いま散歩に行かせる | `{who}を散歩に行かせて` |\n"
    assert_match console::Scheduler::WALKED, 'Kairomone「Momo」（識別子: momo）を散歩に行かせて'
  end

  # N4. The line for what waits speaks of a creation draft that waits alone, and leads to its card, with somebody listed
  # as well: the README said so of a host with nobody only. The page's condition is held here, so that the two do not
  # move apart. How the line is drawn and where a press on it lands are the page suites' (assets/test_console_logic.mjs).
  def test_the_readme_says_when_the_line_for_what_waits_leads_to_the_creation_card
    assert_includes readme, 'On such a host that card comes first in the right column (in one column right after the conversation) with its fold open, ' \
                            'and the usual view leaves out the learn card and the row of stages.'
    assert_includes readme, "The left column's line for what waits speaks of a waiting creation draft and leads to that card whenever such a draft waits " \
                            'and nothing else does: on a host with nobody, and with somebody listed too (update of 2026-12-24), where the line under ' \
                            'the 返事 row names that card and nothing else in the first screen led to it.'
    assert_includes readme, 'While something of the individual shown waits as well, the line counts that and leads to the wait card, as before, and ' \
                            'says nothing of the draft.'
    refute_includes readme, 'and the line for what waits speaks of a waiting creation draft and leads to it'
    page = raw('assets/console.html')
    drawn = page[/^  function renderWaitNote\(.*?^  \}$/m] or flunk 'the page has no renderWaitNote'
    first = drawn[/^ *var first = (.*);$/, 1] or flunk 'no condition for the line that leads to the creation card'
    assert_includes first, '!total', 'nothing of the one shown waits'
    refute_includes first, 'noneListed', 'whether anybody is listed is no part of it'
    assert_includes drawn, "var lead = total ? '返事を待っている案: ' : first ? '新しい Kairomone の案が、あなたの返事を待っています' : '';"
    assert_includes drawn, "note.setAttribute('data-jump', first ? 'create' : 'wait');"
    assert_match(/<button type="button" id="wait-note" class="jump wait-note"[^>]*hidden><\/button>/, page)
  end

  # The closing of the additions of 2026-12-24 (C10). The page's rows for what the plan's column and the week's calendar
  # refuse, and the samples its suites read those rows from, were written from the note's sentences (ADDITIONS.md 4a)
  # while the library was written beside them. Here each refusal is raised by the library itself and held to both, so
  # that one reworded there cannot fall back to the catch-all sentence unseen. (That a sample is matched first by its own
  # row among all the rows is the logic suite's: assets/test_console_logic.mjs.)
  def test_the_page_has_a_row_and_a_sample_for_each_refusal_the_library_raises_of_a_walk_and_a_weeks_reflection
    store = create
    refused = ->(&call) { assert_raises(Kairomone::Error, &call).message }
    monday = Time.new(2031, 2, 3, 12, 0, 0)
    at = ->(time) { store.define_singleton_method(:diary_now) { time } }
    week = ->(name, text = '今週は苔のことをたくさん学んだ。') { store.diary_write(text: text, span: 'week', week: name) }
    raised = {}
    at.call(monday)
    raised['W9'] = refused.call { week.call('2031-W06') }
    raised['W10'] = refused.call { week.call('2031-W05') }
    raised['W11'] = refused.call { week.call('2031-W07') }
    with_row('free') { raised['W7'] = refused.call { week.call('2031-W06') } }
    store.diary_write(text: '月曜日の日記。')
    at.call(monday + 86_400)
    store.diary_write(text: '火曜日の日記。')
    assert week.call('2031-W06')[:success], 'fixture: with two daily entries the week\'s reflection is written'
    raised['W8'] = refused.call { week.call('2031-W06', 'もうひとつ書きたい。') }
    store.define_singleton_method(:walk_now) { monday }
    with_row('free') do
      store.walk_close(walk: store.walk_start[:walk])
      raised['W6'] = refused.call { store.walk_start(owner_words: '散歩に行ってきて') }
    end
    assert_equal %w[W6 W7 W8 W9 W10 W11], raised.keys.sort_by { |id| id[1..].to_i }
    assert_equal 6, raised.values.uniq.length

    rows = raw('assets/console.html').lines.select { |line| line.match?(/\A\s*\["W\d+","text",/) }.to_h { |line| (row = JSON.parse(line.strip.chomp(','))) && [row[0], row] }
    samples = JSON.parse(raw('assets/fixtures/plain_samples.json')).fetch('samples')
    raised.each do |id, words|
      row = rows[id] or flunk "the page has no row #{id} for #{words.inspect}"
      assert_equal 'refusal', row[3], id
      assert_equal [id], rows.values.select { |r| Regexp.new(r[2]).match?(words) }.map(&:first),
                   "#{id}: its row, and no other of the walk's and the diary's, reads the refusal as the library words it"
      assert_equal [words], samples.select { |s| s['row'] == id }.map { |s| s['text'] }, "#{id}: the sample the page's suites read is that sentence, whole"
    end
  end

  # -- The third fix pass of 2026-12-24: what the README says since, held to what the scheduler does -------------------

  # E1 and E2, and "Anything else changes nothing", which the README said of a status answer and which was no longer
  # true: an answer about another draft has the held one settled. First on a real host with the reads the console
  # uses. A press that comes after the owner's turn has ended and before the look that settles it first has that
  # turn's birth settled with the ticks that stood, and a status answer about a draft that never waited does the same
  # and takes no boxes. Then with two reads of the case's own, for what no real host shows at will: a draft whose ID
  # is listed takes no boxes, neither of the two looks is counted (nothing goes at it for no draft waiting, and the
  # owner's answer does not lapse at it), and where the look of a press cannot read, the press is refused.
  def test_a_press_after_a_turns_end_and_an_answer_about_another_draft_first_settle_the_held_draft
    console = Kairomone::Console
    host = Kairomone::Host.new(host_root: @host)
    writes = []
    session = console::Session.new(writer: ->(message) { writes << JSON.parse(JSON.generate(message)) }, clock: -> { Time.now }, log: ->(_entry) {})
    line = ->(hash) { session.handle_line(JSON.generate(hash)) }
    session.start!(mode: 'auto')
    asked = writes.reverse.find { |w| w['type'] == 'control_request' && w.dig('request', 'subtype') == 'set_permission_mode' } or flunk 'no mode was asked for'
    line.call('type' => 'control_response', 'response' => { 'subtype' => 'success', 'request_id' => asked['request_id'], 'response' => { 'mode' => 'auto' } })
    assert session.accepting?, 'fixture: the mode is confirmed'
    told = -> { session.events_after(0).count { |event| event['kind'] == 'acts' } }
    # The owner's message is taken, its turn does what the block says on the host, and it ends with no look in between.
    said = lambda do |to, &turn|
      text = "[Kairomone: (none shown)]\nこの案で作って"
      assert_equal :accepted, session.send_message(text)
      to.owner_sent(text)
      turn&.call
      line.call('type' => 'system', 'subtype' => 'init', 'session_id' => 's-1', 'permissionMode' => session.mode_word, 'model' => 'claude-opus-5-6')
      line.call('type' => 'user', 'isReplay' => true, 'message' => { 'role' => 'user', 'content' => text })
      line.call('type' => 'result', 'subtype' => 'success', 'is_error' => false, 'session_id' => 's-1')
      refute session.turn_open?, 'fixture: the turn has ended'
    end

    scheduler = console::Scheduler.new(session: session, path: File.join(@host, 'acts.json'), **console::Scheduler.reads(@host))
    switches = ->(id) { scheduler.state.dig('kairomones', id)&.transform_values { |act| act['on'] } }
    # A draft is stored, a status read names it and the console holds its boxes, the walk's unticked. => its sha256
    held = lambda do |id|
      draft = host.propose_creation(listing_id: id, profile: PROFILE.merge('name' => id.capitalize), material_kind: 'none')[:draft]
      scheduler.draft_seen(console::View.payload(@host)['creation_draft'])
      assert_equal [draft, id], scheduler.state['birth'].values_at('draft', 'kairomone'), 'fixture: the boxes of the draft are held'
      assert_kind_of Integer, scheduler.set(act: 'walk', draft: draft, on: false), 'fixture: between turns a tick is taken'
      draft
    end

    # E1. The turn made the Kairomone and ended, and no look has been made since. A press in that time first has the
    # birth settled with the ticks that stood, so it finds no boxes.
    draft = held.call('popo')
    said.call(scheduler) { host.create_from_draft(draft: draft) }
    assert_equal [:refused, 'no_draft'], scheduler.set(act: 'walk', draft: draft, on: true), 'the boxes went before the press'
    assert_equal({ 'greet' => true, 'diary' => true, 'walk' => false }, switches.call('popo'), 'and the Kairomone starts with the ticks that stood when the message was taken')
    # A turn that made nothing leaves the draft waiting, and the press after it is taken.
    draft = held.call('lulu')
    said.call(scheduler)
    assert_kind_of Integer, scheduler.set(act: 'greet', draft: draft, on: false)
    left = { 'greet' => false, 'diary' => true, 'walk' => false }
    assert_equal left, scheduler.state.dig('birth', 'acts')
    scheduler.tick

    # A status answer about a draft that never waited here, after a turn that made the Kairomone of the held draft
    # and before any look: the held draft is settled at that answer, with an event, and the named one takes no boxes.
    draft = held.call('mimi')
    assert_equal left, scheduler.state.dig('birth', 'acts'), 'the newer draft took the entry and kept the ticks'
    said.call(scheduler) { host.create_from_draft(draft: draft) }
    before = told.call
    scheduler.draft_seen('draft' => 'f' * 64, 'listing_id' => 'zozo')
    assert_equal left, switches.call('mimi'), 'the Kairomone of the held draft got its ticks at that answer'
    assert_equal [nil, before + 1], [scheduler.state['birth'], told.call], 'the page was told, and the draft the answer named took no boxes'

    # The rest needs what no real host shows at will: a draft that waits beside its listed ID, a draft that is gone
    # with nobody made, a Kairomone that another session lists at one instant, a host that cannot be read. So the two
    # reads are the case's own from here on.
    waiting = { 'draft' => 'e' * 64, 'listing_id' => 'nana' }
    listed = %w[popo mimi nana]
    broken = false
    read = ->(value) { broken ? raise(Kairomone::Error, 'fixture: cannot be read') : value }
    apart = console::Scheduler.new(session: session, path: File.join(@host, 'acts_apart.json'), listed: -> { read.call(listed.dup) },
                                   drafted: -> { read.call(waiting) }, growth: ->(_id) { {} }, today: ->(_act, _id, _now) { {} })
    boxes = -> { apart.state.dig('birth', 'draft') }
    started = ->(id) { apart.state.dig('kairomones', id)&.transform_values { |act| act['on'] } }
    other = { 'draft' => 'd' * 64, 'listing_id' => 'zozo' }
    nana = waiting
    # E2. The drafts were read before a birth by another session, the listing after it.
    before = told.call
    apart.draft_seen(nana)
    assert_equal [nil, before], [boxes.call, told.call], 'a draft whose ID is listed takes no boxes, and nothing is said'
    listed.delete('nana')
    apart.draft_seen(nana)
    assert_equal nana['draft'], boxes.call, 'fixture: the same answer is taken once its ID is not listed'

    # Neither look is counted. Nothing goes at it for no draft waiting: that takes two looks of the clock in a row.
    waiting = nil
    apart.tick
    apart.draft_seen(other)
    assert_equal nana['draft'], boxes.call, 'the look a status answer makes is not the second of the two'
    waiting = nana
    apart.tick
    said.call(apart) do
      waiting = nil
      apart.tick
    end
    assert_kind_of Integer, apart.set(act: 'greet', draft: nana['draft'], on: false), 'nor is the look a press makes: the boxes stand, and the press is taken'
    apart.tick
    assert_nil boxes.call, 'the second look of the clock lets them go'
    # And the owner's answer does not lapse at it for its turn having ended: what another session lists under the ID
    # before the next look of the clock still takes the ticks.
    waiting = nana
    apart.draft_seen(nana)
    kept = { 'greet' => false, 'diary' => true, 'walk' => true }
    assert_equal [nana['draft'], kept], [boxes.call, apart.state.dig('birth', 'acts')], 'fixture: held again, the ticks as they were left'
    said.call(apart)
    apart.draft_seen(other)
    waiting = nil
    listed << 'nana'
    apart.tick
    assert_equal kept, started.call('nana'), 'the answer still stood after the look of the status answer'

    # Changed on 2026-12-25 (the fourth outside round). Where the look of a press cannot read, the turn is not settled, so
    # the press is refused as during it. Until then the press was taken, "known and accepted", and what a later look
    # found listed took the pressed ticks: an exception to the sentence that names which ticks count.
    waiting = { 'draft' => 'c' * 64, 'listing_id' => 'toto' }
    toto = waiting
    apart.draft_seen(toto)
    assert_equal toto['draft'], boxes.call, 'fixture: the boxes of the next draft are held'
    said.call(apart) do
      waiting = nil
      listed << 'toto'
    end
    broken = true
    assert_equal [:refused, 'turn_in_progress'], apart.set(act: 'walk', draft: toto['draft'], on: false), 'the host cannot be read'
    broken = false
    apart.tick
    assert_equal({ 'greet' => true, 'diary' => true, 'walk' => true }, started.call('toto'), 'the ticks that stood when the message was taken')

    # The README's sentences for all of this. The two that the guide and the README kept, that the ticks that count are
    # those that stood when the owner's message was taken, are true again since E1.
    ["and only when its own read of the host names the same draft and does not list that draft's ID. The two reads are not one instant: a birth by " \
     'another session can fall between them, and a draft that waits beside its listed ID is the older read. Anything else takes no boxes.',
     'Between turns, an answer that names a draft other than the held one first has the held one settled by a look of its own, which asks as the ' \
     "looks of the clock do (below) and is not counted: the entry does not go at it for no draft waiting, and the owner's answer does not lapse " \
     'at it for its turn having ended.',
     'That look may adopt, let the boxes go and send an `acts` event, also when the named draft is then not taken: a Kairomone made from the held ' \
     'draft in the turn that has just ended still gets its ticks. A newer draft that takes the entry keeps the ticks.',
     "the ticks that count at a birth are those that stood when the owner's message was taken. A press that comes after the end of that message's " \
     "turn and before the look that settles it first has the turn's birth settled, by a look that is not counted either, with the ticks that stood.",
     'It is then answered as any press is: `no_draft` when a Kairomone was made and the boxes went, and taken when the turn made none.',
     'Where that look cannot read, that turn is not settled yet, and the press is refused as during it (`turn_in_progress`).'].each { |s| assert_includes readme, s }
    refute_includes readme, 'takes the pressed ticks'
    refute_includes readme, 'Anything else changes nothing.'
    row = raw('assets/README.md').lines.find { |l| l.start_with?('| `POST /acts` |') } or flunk 'no row for /acts'
    assert_includes row, "and it holds none once Claude Code has exited. A press after the end of the owner's turn first has that turn's birth settled, so it " \
                         'gets this answer when the turn made the Kairomone), `turn_in_progress`'
    assert_includes guide, "The boxes cannot be changed while a reply is being made, so the ticks that count are those that stood when the owner's message was taken."
  end
end
