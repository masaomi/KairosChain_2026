# frozen_string_literal: true

# Points by novelty, points for a kept conversation summary, and how far into
# the level an individual is (log/kairomone_update_20261224, piece "xp"). The
# factors new 2, familiar 1, nearly the same 0 are the operator's ruling of
# 2026-11-30; the thresholds and the points from chat are provisional and stand
# at the top of lib/kairomone/novelty.rb. All data is synthetic and confined to
# temporary hosts.
$LOAD_PATH.unshift File.expand_path('lib', __dir__)
$LOAD_PATH.unshift File.expand_path('templates/skillsets/kairomone/lib', __dir__)
require 'minitest/autorun'
require_relative 'templates/skillsets/kairomone/test/support_09'

class KairomoneNoveltyXpTest < Minitest::Test
  include Kairomone09Support

  Novelty = Kairomone::Novelty
  BASE_010 = 'fe81633' # Kairomone 0.10.0 as released, the base of this change

  LEAF = '植物の葉の裏には小さな孔が並んでいて、昼は開いて二酸化炭素を取り込み、乾いた日には水を守るために閉じる。朝は大きく開くことが多い。'
  LEAF_EDITED = LEAF.sub('小さな孔', 'ちいさな穴')
  CASTLE = '織田信長は尾張の武将で、桶狭間の戦いで今川義元を破ったのち、美濃を攻め取って岐阜と名づけ、足利義昭を奉じて京都に入った。'
  BREAD = 'Bread dough rises because yeast turns sugar into carbon dioxide, and the gluten network traps the gas in small pockets until the heat of the oven sets the crumb.'
  BREAD_EDITED = BREAD.sub('small pockets', 'tiny pockets')
  TIDE = 'The tide at a harbour follows the moon and the sun, and the shape of the coast decides how high the water stands at the quay in spring.'
  GARDEN = '持ち主は庭の話が好きで、朝に水をやることにした。次は土の話をしたいと言っていた。家族にも育て方を教えるそうだ。'
  GARDEN_EDITED = GARDEN.sub('朝に水', '毎朝に水')
  TRAVEL = 'まったく別の話で、来週は海の近くへ旅行に行き、友人に相棒を見せるつもりでいる。荷物はまだ何も詰めていないらしい。'

  TOLD = 'A river carries sand in winter and gravel in the spring floods, so the bank shows one pale and one dark band for every year that passed.'

  # The sequence both versions run: notes, a light edit, a promotion, repeats,
  # cycles, a kept summary and a copy of it. The memory switch is turned on
  # where it is off: 0.10.0 made a Kairomone with it off, and now it is on.
  SEQUENCE = <<~RUBY
    s = create('momo')
    out = []
    mark = -> { p = s.progression_status; out << [p[:total_xp], p[:level], p[:xp_into_level], p[:unique_l1], p[:unique_l2], s.chain.chain.length] }
    s.observe(id: 'n1', title: 'a', content: #{LEAF.dump}); mark.call
    s.observe(id: 'n2', title: 'a', content: #{LEAF_EDITED.dump}); mark.call
    s.create_knowledge(id: 'k1', title: 'a', content: #{LEAF.dump}); mark.call
    s.create_knowledge(id: 'k2', title: 'b', content: #{LEAF.dump}); mark.call
    s.observe(id: 'n3', title: 'c', content: #{LEAF.dump}); mark.call
    one_cycle(s, 'c1', content: #{BREAD.dump}); mark.call
    one_cycle(s, 'c2', content: #{BREAD.dump}, finding: 'Another finding'); mark.call
    one_cycle(s, 'c3', content: #{BREAD_EDITED.dump}); mark.call
    s.configure_companion(request_id: 'on', expected_revision: 0, memory_enabled: true) unless s.companion_status[:companion]['memory_enabled']
    s.remember_companion(request_id: 'r1', conversation_id: 'cc_1', message_ids: ['m1'], consent_revision: 1, summary: #{GARDEN.dump}, memory_enabled: true); mark.call
    s.observe(id: 'copy', title: 'd', content: #{GARDEN.dump}); mark.call
    s.observe(id: 'short', title: 'e', content: 'Short'); mark.call
  RUBY

  # Runs Ruby with the shared fixtures under the library at `lib`, on a host.
  def under(lib, host, script)
    support = File.expand_path('templates/skillsets/kairomone/test/support_09.rb', __dir__)
    out, err, status = Open3.capture3(RbConfig.ruby, '-I', File.expand_path('lib', __dir__), '-I', lib, '-e',
                                      "require 'minitest'; require 'kairomone'; load #{support.inspect}; include Kairomone09Support\n" \
                                      "@host = ARGV[0]; KairosMcp.data_dir = @host\n#{script}", host)
    raise "run failed: #{out} #{err}" unless status.success?

    JSON.parse(out)
  end

  # The 0.10.0 library, from git.
  def lib_010
    @@lib_010 ||= begin
      repo = File.expand_path('..', __dir__)
      base = 'KairosChain_mcp_server/templates/skillsets/kairomone/'
      names, status = Open3.capture2('git', '-C', repo, 'ls-tree', '-r', '--name-only', BASE_010, "#{base}lib", "#{base}templates")
      raise "git cannot read #{BASE_010}" unless status.success? && !names.empty?

      dir = Dir.mktmpdir('kairomone-010-lib-')
      Minitest.after_run { FileUtils.remove_entry(dir) }
      names.split("\n").each do |name|
        body, ok = Open3.capture2('git', '-C', repo, 'show', "#{BASE_010}:#{name}", binmode: true)
        raise "git show #{name} failed" unless ok.success?

        target = File.join(dir, name.delete_prefix(base))
        FileUtils.mkdir_p(File.dirname(target))
        File.binwrite(target, body)
      end
      File.join(dir, 'lib')
    end
  rescue StandardError => e
    skip "0.10.0 code unavailable: #{e.message}"
  end

  # The sequence under 0.10.0, which must not have found the code of this tree.
  def sequence_under_010(host)
    under(lib_010, host, "raise 'this is not 0.10.0' if defined?(Kairomone::Novelty)\n#{SEQUENCE}\nputs JSON.generate(out)")
  end

  def lib_now = File.expand_path('templates/skillsets/kairomone/lib', __dir__)

  def xp(store) = store.progression_status[:total_xp]

  def level(store) = store.progression_status[:level]

  def note(store, id, text) = store.observe(id: id, title: id, content: text)

  def know(store, id, text) = store.create_knowledge(id: id, title: id, content: text)

  # What each step adds to the total.
  def gains(store)
    before = xp(store)
    yield.map { |step| step.call; now = xp(store); (now - before).tap { before = now } }
  end

  # On from birth since piece "memory", with the same revision 1; turned on here where that choice is taken back.
  def memory_on(store)
    store.configure_companion(request_id: 'on', expected_revision: 0, memory_enabled: true) unless store.companion_status[:companion]['memory_enabled']
  end

  def remember(store, id, summary)
    store.remember_companion(request_id: id, conversation_id: 'cc_1', message_ids: ["m_#{id}"], consent_revision: 1, summary: summary, memory_enabled: true)
  end

  def on_day(store, day) = store.define_singleton_method(:chat_day) { day }

  def chat_records(store) = records(store, 'kairomone_chat_points')

  def entry_record(store, id)
    records(store, 'kairomone_xp').flat_map { |r| r['entries'] }.reverse.find { |e| e['id'] == id }
  end

  def judge(text, held, **rest) = Novelty.judge(text: text, held: held, **rest)

  # ---- the numbers ----

  def test_with_factors_of_one_and_no_chat_points_the_numbers_are_those_of_0_10_0
    old = sequence_under_010(@host)
    other = Dir.mktmpdir('kairomone-now-')
    flat = "N = Kairomone::Novelty\nN.send(:remove_const, :FACTORS); N.const_set(:FACTORS, { 'new' => 1, 'familiar' => 1, 'near' => 1 })\n" \
           "N.send(:remove_const, :CHAT_POINTS); N.const_set(:CHAT_POINTS, 0)\n"
    now = under(lib_now, other, "FileUtils.cp_r(File.join(#{@host.inspect}, 'skills'), @host)\n#{flat}#{SEQUENCE}\nputs JSON.generate(out)")
    assert_equal old, now, 'totals, levels, counts and ledger length at every step'
    assert_equal 11, now.length
    assert now.last.first > 100, 'the sequence is worth something'
  ensure
    FileUtils.remove_entry(other) if other
  end

  def test_every_number_recorded_now_is_one_a_reader_accepts
    %w[L1 L2].each do |layer|
      Novelty::FACTORS.each_key { |klass| assert_equal Novelty.points(layer, klass), Novelty.recorded(layer, Novelty.points(layer, klass)), "#{layer} #{klass}" }
    end
    assert_equal Novelty::CHAT_POINTS, Novelty.recorded('chat', Novelty::CHAT_POINTS)
    assert_equal [100, 50, 0, 20, 10, 0], %w[L1 L2].flat_map { |layer| %w[new familiar near].map { |klass| Novelty.points(layer, klass) } }
    assert Novelty::CHAT_POINTS < Novelty.points('L2', 'new'), 'chat gives less than learning'
  end

  # ---- the judgment ----

  def test_the_class_follows_the_text_in_japanese_and_english
    held = [LEAF, BREAD]
    assert_equal %w[near near near near], [LEAF, LEAF_EDITED, BREAD, BREAD_EDITED].map { |t| judge(t, held) }
    assert_equal %w[new new], [CASTLE, TIDE].map { |t| judge(t, held) }
    half_ja = LEAF[0, 30] + CASTLE[0, 45]
    half_en = [BREAD.split.first(11), TIDE.split.first(16)].flatten.join(' ')
    assert_equal %w[familiar familiar], [half_ja, half_en].map { |t| judge(t, held) }, 'about four tenths of it is held'
    assert_equal 'near', judge(BREAD.upcase.gsub(' ', "\n"), held), 'case and line breaks are no difference'
    assert_equal 'new', judge(CASTLE, []), 'nothing held'
  end

  # Pairs of words, not runs of letters: two unrelated English texts share
  # many of the latter.
  def test_unrelated_english_is_far_from_the_threshold
    share = lambda { |a, b| (Novelty.pieces(a) & Novelty.pieces(b)).length.fdiv(Novelty.pieces(a).length) }
    assert_operator share.call(TIDE, BREAD), :<, 0.1
    assert_operator share.call(BREAD_EDITED, BREAD), :>, Novelty::NEAR
  end

  def test_a_short_text_is_familiar_unless_it_is_held_as_it_is
    assert_equal 'familiar', judge('A short note', [BREAD])
    assert_equal 'near', judge('A short note!', ['a short  NOTE'])
    assert_equal %w[familiar near], [['!!!'], ['!!!', '🙂🙂🙂']].map { |held| judge('🙂🙂🙂', held) }, 'no letters: the whole text is compared'
  end

  def test_sources_already_used_make_a_new_text_familiar
    known = Set[Novelty.url_key('https://www.example.com/leaf/?utm_source=x&b=2&a=1')]
    same = 'https://example.com/leaf?a=1&b=2&fbclid=9'
    assert_equal 'familiar', judge(CASTLE, [], urls: [same], known_urls: known)
    assert_equal 'familiar', judge(CASTLE, [], urls: [same, 'https://example.org/other'], known_urls: known), 'half of them'
    assert_equal 'new', judge(CASTLE, [], urls: [same, 'https://example.org/1', 'https://example.org/2'], known_urls: known), 'fewer than half'
    assert_equal 'new', judge(CASTLE, [], urls: ['https://example.com/leaf?a=1&b=3'], known_urls: known), 'another parameter can be another page'
    assert_equal 'new', judge(CASTLE, [], urls: [], known_urls: known)
  end

  def test_texts_and_addresses_that_cannot_be_read_as_usual_do_not_stop_the_judgment
    assert_equal 'mailto:@@', Novelty.url_key('mailto:@@')
    assert_equal 'http://[', Novelty.url_key('http://[')
    broken = (+"#{BREAD} \xFF").force_encoding('UTF-8')
    assert_equal 'near', judge(broken, [BREAD.b])
    assert_equal 'new', judge(BREAD, [nil, ''])
  end

  # ---- writes ----

  def test_what_each_kind_of_write_adds
    store = create('momo')
    added = gains(store) do
      [-> { note(store, 'n1', LEAF) }, -> { note(store, 'n2', LEAF_EDITED) }, -> { know(store, 'k1', CASTLE) }, -> { know(store, 'k2', CASTLE.sub('武将', '大名')) },
       -> { note(store, 'n3', "#{CASTLE}と聞いた") }, -> { one_cycle(store, 'c1', content: BREAD, url: 'https://example.com/bread') },
       -> { one_cycle(store, 'c2', content: BREAD_EDITED, url: 'https://example.org/b') },
       -> { one_cycle(store, 'c3', content: BREAD, url: 'https://example.net/b', finding: 'Another finding') },
       -> { one_cycle(store, 'c4', content: TIDE, url: 'https://www.example.com/bread/?utm_source=x') }]
    end
    assert_equal [20, 0, 100, 0, 0, 120, 0, 0, 60], added
    assert_equal [[100, 20, 'new'], [0, 0, 'near'], [0, 0, 'near'], [50, 10, 'familiar']],
                 records(store, 'kairomone_growth_completed').map { |r| r.values_at('l1_points', 'l2_points', 'novelty') }
    assert_equal [[20, 'new'], [0, 'near'], [100, 'new']], %w[n1 n2 k1].map { |id| entry_record(store, id).values_at('points', 'novelty') }
  end

  # A note or a conversation that came first takes nothing from the knowledge
  # made of it, whether the wording changed on the way or not.
  def test_a_note_or_a_summary_first_never_takes_the_points_of_the_knowledge
    reworded = create('momo')
    assert_equal [20, 100], gains(reworded) { [-> { note(reworded, 'n', LEAF) }, -> { know(reworded, 'k', LEAF_EDITED) }] }
    verbatim = create('pip')
    assert_equal [20, 80], gains(verbatim) { [-> { note(verbatim, 'n', LEAF) }, -> { know(verbatim, 'k', LEAF) }] }, 'one identity, at the knowledge\'s points'
    first = create('lulu')
    assert_equal [100, 0], gains(first) { [-> { know(first, 'k', LEAF_EDITED) }, -> { note(first, 'n', LEAF) }] }, 'the other order'
    told = create('coco')
    memory_on(told)
    assert_equal [5, 100], gains(told) { [-> { remember(told, 'r1', LEAF) }, -> { know(told, 'k', LEAF_EDITED) }] }
    studied = create('nana')
    assert_equal [20, 120], gains(studied) { [-> { note(studied, 'n', BREAD) }, -> { one_cycle(studied, 'c1', content: BREAD_EDITED) }] }
  end

  def test_a_note_nearly_the_same_as_a_kept_summary_earns_nothing
    store = create('momo')
    memory_on(store)
    assert_equal [5, 0, 20], gains(store) { [-> { remember(store, 'r1', GARDEN) }, -> { note(store, 'n1', GARDEN_EDITED) }, -> { note(store, 'n2', LEAF) }] }
  end

  def test_near_notes_promoted_in_turn_earn_the_knowledge_once
    store = create('momo')
    note(store, 'n1', LEAF)
    note(store, 'n2', LEAF_EDITED)
    know(store, 'k2', LEAF_EDITED)
    assert_equal 120, xp(store)
    know(store, 'k1', LEAF)
    assert_equal 120, xp(store), 'and the note keeps what it earned'
  end

  def test_titles_ids_subjects_and_repeats_change_nothing
    store = create('momo')
    one_cycle(store, 'c1', content: BREAD, subjects: %w[geology], topic: 'Bread')
    assert_equal 120, xp(store)
    one_cycle(store, 'c2', content: BREAD, subjects: %w[botany ecology], topic: 'Something else', title: 'Another title', url: 'https://example.org/2')
    know(store, 'other_id', BREAD)
    note(store, 'another_id', BREAD)
    assert_equal 120, xp(store)
    # A synthesis too short to compare is still known by its identity.
    one_cycle(store, 'c3', content: 'A short synthesis')
    assert_equal [0], gains(store) { [-> { one_cycle(store, 'c4', content: 'A short synthesis', finding: 'Another finding') }] }
  end

  def test_the_total_never_falls_whatever_is_written
    store = create('momo')
    memory_on(store)
    texts = [LEAF, LEAF_EDITED, CASTLE, BREAD, BREAD_EDITED, TIDE, 'Short', GARDEN]
    steps = texts.each_with_index.flat_map { |t, i| [-> { note(store, "n#{i}", t) }, -> { know(store, "k#{i}", t) }] }
    steps += texts.each_with_index.map { |t, i| -> { one_cycle(store, "c#{i}", content: t, url: "https://example.com/#{i % 3}") } }
    steps += [-> { remember(store, 'r1', TRAVEL) }, -> { note(store, 'late', TRAVEL) }, -> { know(store, 'late', TRAVEL) }]
    steps = steps.shuffle(random: Random.new(20_261_224))
    # Last, a summary that says what a cycle learned, word for word, and its deletion.
    steps += [-> { one_cycle(store, 'last', content: TOLD) }, -> { remember(store, 'told', TOLD) }, -> { store.forget_companion_memory(request_id: 'told') }]
    assert gains(store) { steps }.all? { |g| g >= 0 }
  end

  # A cycle's knowledge counts by its synthesis, which its file only quotes. Mutation: compare a summary with whole files only.
  def test_a_summary_equal_to_what_a_cycle_learned_takes_nothing_away
    store = create('momo')
    memory_on(store)
    one_cycle(store, 'c1', content: BREAD)
    assert_equal [0, 0], gains(store) { [-> { assert_equal 0, remember(store, 'r1', BREAD)[:chat_points] }, -> { store.forget_companion_memory(request_id: 'r1') }] }
    assert_equal 120, xp(store)
  end

  # One newline an editor adds makes other bytes. Mutations: no points without a matching record; leave them out of what the
  # next write records.
  def test_an_entry_saved_again_by_hand_keeps_its_recorded_points
    store = create('momo')
    note(store, 'n1', LEAF)
    note(store, 'n2', LEAF_EDITED)
    one_cycle(store, 'c1', content: BREAD)
    assert_equal 140, xp(store)
    again = ->(path, text) { File.write(path, text.call(File.read(path))) }
    l2 = ->(id) { File.join(store.root, "context/kairomone/#{id}/#{id}.md") }
    %w[n1 n2 growth_c1].each { |id| again.call(l2.call(id), ->(t) { "#{t}\n" }) }
    assert_equal 140, xp(store), 'and the one that earned nothing still earns nothing'
    assert_equal [20], gains(store) { [-> { note(store, 'n3', TIDE) }] }, 'nor after the next write recorded the new bytes'
    assert_equal [20, 0], %w[n1 n2].map { |id| entry_record(store, id)['points'] }
    again.call(l2.call('n1'), ->(t) { "#{t}\nAnd a line more.\n" })
    assert_equal 160, xp(store), 'other words too: only a write of its own is judged'
    # Edited knowledge counts for nothing, as in 0.10.0.
    know(store, 'k1', CASTLE)
    assert_equal 260, xp(store)
    again.call(File.join(store.root, 'knowledge/k1/k1.md'), ->(t) { "#{t}\n" })
    assert_equal 160, xp(store)
    assert_equal [false], store.xp_basis.select { |b| b['id'] == 'k1' }.map { |b| b['recorded'] }
  end

  def test_an_edited_entry_without_recorded_points_counts_as_in_0_10_0
    sequence_under_010(@host)
    store = Kairomone::Instance.new(host_root: @host, kairomone: 'momo')
    before = xp(store)
    path = File.join(store.root, 'context/kairomone/n1/n1.md')
    File.write(path, "#{File.read(path)}\n")
    assert_equal before, xp(store)
  end

  def test_an_identity_counts_at_the_most_any_present_entry_holds_for_it
    store = create('momo')
    know(store, 'k1', LEAF)
    know(store, 'k2', LEAF)
    note(store, 'n1', LEAF)
    assert_equal [100, 0, 0], %w[k1 k2 n1].map { |id| entry_record(store, id)['points'] }
    assert_equal 100, xp(store)
    FileUtils.rm_rf(File.join(store.root, 'knowledge/k2'))
    assert_equal 100, xp(store)
  end

  def test_points_out_of_bounds_count_as_none_recorded
    store = create('momo')
    note(store, 'n', LEAF)
    know(store, 'k', CASTLE)
    basis = store.xp_basis
    [101, -1, '100', 2.5, nil, true].each do |bad|
      store.define_singleton_method(:xp_basis) { |*_| basis.map { |b| b.merge('points' => bad) } }
      assert_equal 60, xp(store), bad.inspect
    end
    store.define_singleton_method(:xp_basis) { |*_| basis.map { |b| b.merge('points' => b['layer'] == 'L1' ? 100 : 21) } }
    assert_equal 110, xp(store), 'each layer has its own bound'
  end

  # ---- cycles cut short ----

  def test_a_retried_commit_keeps_the_points_it_recorded
    store = create('momo')
    growth = store.autonomy
    run = growth.run_start(owner_words: 'One cycle', cycles: 1)
    step = { run_id: run[:run_id], token: run[:token] }
    growth.request(**step, request_id: 'c1', topic: 'Topic', subjects: %w[geology])
    claim = growth.claim(**step, worker_id: 'worker')
    payload = evidence(content: BREAD)
    store.define_singleton_method(:write_l1_raw) { |*_| raise Kairomone::Error, 'cut' }
    assert_raises(Kairomone::Error) { growth.commit(**step, claim_token: claim['claim_token'], evidence: payload) }
    store.singleton_class.remove_method(:write_l1_raw)
    assert_equal 20, xp(store), 'its evidence landed'
    know(store, 'meanwhile', BREAD_EDITED) # would make a second judgment say nearly the same
    growth.commit(**step, claim_token: claim['claim_token'], evidence: payload)
    assert_equal [['new', 100, 20]], records(store, 'kairomone_growth_completed').map { |r| r.values_at('novelty', 'l1_points', 'l2_points') }
    assert_equal 220, xp(store)
  end

  def cut_cycle(store, id, text, &cut)
    store.define_singleton_method(:write_l1_raw, &cut)
    assert_raises(Kairomone::Error) { one_cycle(store, id, content: text) }
    store.singleton_class.remove_method(:write_l1_raw)
    store.autonomy.run_stop(reason: 'Stopped after the cut')
  end

  def test_a_cycle_abandoned_after_its_evidence_and_redone_is_worth_a_new_learning
    store = create('momo')
    cut_cycle(store, 'c1', BREAD) { |*_| raise Kairomone::Error, 'cut' }
    assert_equal 20, xp(store)
    one_cycle(store, 'c2', content: BREAD)
    assert_equal 120, xp(store), 'the same evidence counts once and the synthesis is new'
  end

  # The knowledge file landed and its ledger record did not: it earns nothing,
  # so neither its text nor its source may be held against the repeat.
  def test_a_cycle_cut_before_its_knowledge_was_recorded_can_be_redone
    store = create('momo')
    cut_cycle(store, 'c1', BREAD) do |id, raw, _why|
      FileUtils.mkdir_p(File.join(root, 'knowledge', id))
      File.binwrite(File.join(root, 'knowledge', id, "#{id}.md"), raw)
      raise Kairomone::Error, 'cut'
    end
    assert_equal [['growth_c1', false]], store.knowledge_entries.map { |e| e.values_at('id', 'recorded') }
    assert_equal 20, xp(store)
    one_cycle(store, 'c2', content: BREAD_EDITED, finding: 'Another finding')
    assert_equal 140, xp(store), 'a new learning, from the same source'
  end

  # ---- what cannot be read never stops a write ----

  def test_a_text_that_looks_like_evidence_is_a_note_like_any_other
    store = create('momo')
    look = JSON.generate({ 'kind' => 'untrusted_research_evidence', 'evidence' => { 'sources' => [{ 'url' => 'mailto:@@' }, { 'url' => 'https://example.com/a' }] }, 'note' => TIDE })
    note(store, 'k', look)
    know(store, 'k', BREAD)
    assert_equal [0], gains(store) { [-> { note(store, 'n2', look.sub('harbour', 'port')) }] }, 'compared like any note'
    assert_equal [120], gains(store) { [-> { one_cycle(store, 'c1', content: CASTLE, url: 'https://example.com/a') }] }, 'and its addresses are nobody\'s sources'
  end

  def test_a_damaged_chat_store_does_not_stop_a_note
    store = create('momo')
    memory_on(store)
    kept = remember(store, 'r1', GARDEN)
    path = File.join(store.root, "context/kairomone_chat/#{kept[:id]}/#{kept[:id]}.md")
    File.write(path, File.read(path).sub('庭', '畑'))
    assert store.observe(id: 'n', title: 'n', content: CASTLE)[:success]
    assert_equal 20, entry_record(store, 'n')['points']
  end

  # ---- older data, other readers ----

  def test_a_ledger_written_by_0_10_0_counts_the_same_here
    old = sequence_under_010(@host)
    store = Kairomone::Instance.new(host_root: @host, kairomone: 'momo')
    p = store.progression_status
    assert_equal old.last.first(5), [p[:total_xp], p[:level], p[:xp_into_level], p[:unique_l1], p[:unique_l2]]
    assert store.xp_basis.none? { |b| b['points'] }
    before = xp(store)
    note(store, 'after', TIDE)
    assert_equal before + 20, xp(store), 'only what is written from now on follows the rule'
  end

  def test_points_travel_in_a_backup_and_0_10_0_still_reads_the_ledger
    store = create('momo')
    memory_on(store)
    one_cycle(store, 'c1', content: BREAD)
    note(store, 'n1', LEAF)
    remember(store, 'r1', GARDEN)
    assert_equal 145, xp(store)
    backup = store.create_backup
    assert backup[:verified]
    store.restore_backup(file: backup[:file], target_id: 'twin')
    twin = Kairomone::Instance.new(host_root: @host, kairomone: 'twin')
    assert_equal store.progression_status, twin.progression_status
    assert_equal [0], gains(twin) { [-> { one_cycle(twin, 'c9', content: BREAD_EDITED) }] }, 'the twin holds what it was given'
    read = under(lib_010, @host, <<~RUBY)
      puts JSON.generate(%w[momo twin].map { |id|
        s = Kairomone::Instance.new(host_root: ARGV[0], kairomone: id)
        v = s.status
        [Kairomone::VERSION, v[:error], v[:progression][:total_xp], s.create_backup[:verified]] })
    RUBY
    assert_equal [['0.10.0', nil, 70, true], ['0.10.0', nil, 130, true]], read, 'it counts 50 and 10, and no points from chat'
  end

  def test_a_hand_over_carries_no_points
    store = create('momo')
    one_cycle(store, 'c1', content: BREAD)
    preview = store.exchange_preview(include: %w[learned owner_written])
    raw = File.read(store.exchange_export(file_sha256: preview[:file_sha256])[:path])
    refute_match(/"(points|novelty|l1_points|chat_points)"/, raw)
    FileUtils.mkdir_p(File.join(@host, 'kairomone-inbox'))
    File.write(File.join(@host, 'kairomone-inbox/momo.kairomone-exchange.json'), raw)
    Kairomone::Host.new.import_exchange(file: 'momo.kairomone-exchange.json', listing_id: 'copy')
    copy = Kairomone::Instance.new(host_root: @host, kairomone: 'copy')
    assert_equal [120, 60], [xp(store), xp(copy)]
  end

  # ---- points from chat ----

  def test_a_kept_summary_earns_a_few_points_once_a_day
    store = create('momo')
    memory_on(store)
    on_day(store, '2026-12-24')
    kept = remember(store, 'r1', GARDEN)
    assert_equal [5, 5, false], [xp(store), kept[:chat_points], kept[:xp_eligible]]
    assert_equal [5, 5], [remember(store, 'r1', GARDEN)[:chat_points], xp(store)], 'a retry adds nothing'
    assert_equal [0, 5], [remember(store, 'r2', TRAVEL)[:chat_points], xp(store)], 'the second of the day'
    on_day(store, '2026-12-25')
    assert_equal [0, 5], [remember(store, 'r2', TRAVEL)[:chat_points], xp(store)], 'sending it again on another day is no new summary'
    assert_equal [0, 5], [remember(store, 'r3', GARDEN_EDITED)[:chat_points], xp(store)], 'nearly the same as one kept'
    assert_equal [5, 10], [remember(store, 'r4', TIDE)[:chat_points], xp(store)], 'and the day stayed open'
    assert_equal [%w[2026-12-24 2026-12-25], [5, 5]], [chat_records(store).map { |r| r['day'] }, chat_records(store).map { |r| r['points'] }]
    assert_equal [%w[day memory points type]], chat_records(store).map { |r| r.keys.sort - %w[_] }.uniq, 'no text and no hash of it'
  end

  # Mutations: compare with the summaries that are present only; forget what a dropped receipt left on the ledger.
  def test_a_deleted_summary_kept_again_earns_nothing
    store = create('momo')
    memory_on(store)
    points = 5.times.map do |i|
      on_day(store, "2026-12-0#{i + 1}")
      remember(store, "r#{i}", GARDEN)[:chat_points].tap { store.forget_companion_memory(request_id: "r#{i}") }
    end
    assert_equal [[5, 0, 0, 0, 0], 5], [points, xp(store)]
    assert_equal 5, remember(store, 'other', TRAVEL)[:chat_points], 'and the day stays open'
    dropped = { 'type' => 'kairomone_chat_dropped', 'request_id' => 'old', 'sha256' => Digest::SHA256.hexdigest(TIDE), 'xp_excluded' => true }
    Kairomone::Records.append!(store.chain, [dropped], -> { store.chain })
    on_day(store, '2026-12-07')
    assert_equal 0, remember(store, 'gone', TIDE)[:chat_points], 'its receipt made room for another'
  end

  # A save cut short before its receipt was completed: recover earns what sending it again would. While the host locks L2 it
  # still recovers, and nothing more is written. Mutations: award nothing there; award under the lock.
  def test_a_recovered_summary_earns_like_a_remembered_one
    [true, false].each_with_index do |open, i|
      store = create("momo#{i}")
      memory_on(store)
      saves = 0
      store.define_singleton_method(:save_companion) { |state| (saves += 1) == 2 ? raise(Kairomone::Error, 'cut') : super(state) }
      assert_raises(Kairomone::Error) { remember(store, 'r1', GARDEN) }
      store.singleton_class.remove_method(:save_companion)
      original = KairosMcp::SkillsConfig.method(:layer_mutable?)
      KairosMcp::SkillsConfig.define_singleton_method(:layer_mutable?) { |layer| open && original.call(layer) }
      begin
        2.times { assert_equal 'completed', store.recover_companion_memory(request_id: 'r1')[:state] }
      ensure
        KairosMcp::SkillsConfig.define_singleton_method(:layer_mutable?, original)
      end
      assert_equal open ? 5 : 0, xp(store)
    end
  end

  # Checked for a file core cannot parse: every write refuses it before anything is judged, so held_texts never meets one.
  def test_an_entry_core_cannot_read_never_reaches_the_judgment
    { 'no front matter' => "plain\n", 'no closing line' => "---\nname: n1\n", 'an empty file' => '', 'broken YAML' => "---\nname: [\n---\n\nx" }.each_with_index do |(what, bytes), i|
      store = create("momo#{i}")
      note(store, 'n1', LEAF)
      File.binwrite(File.join(store.root, 'context/kairomone/n1/n1.md'), bytes)
      before = store.chain.chain.length
      store.define_singleton_method(:held_texts) { |*_| raise 'the judgment read it' }
      error = assert_raises(Kairomone::Error, Psych::SyntaxError, what) { note(store, 'n2', TIDE) }
      assert_equal 'Malformed L2 entry: n1', error.message, what unless error.is_a?(Psych::SyntaxError)
      assert_equal before, store.chain.chain.length
    end
  end

  def test_a_summary_of_what_is_held_already_earns_nothing
    store = create('momo')
    memory_on(store)
    note(store, 'n', GARDEN)
    assert_equal [0], gains(store) { [-> { assert_equal 0, remember(store, 'r1', GARDEN)[:chat_points] }] }
    assert_empty chat_records(store)
  end

  def test_the_points_stay_when_the_summary_is_gone
    store = create('momo')
    memory_on(store)
    kept = remember(store, 'r1', GARDEN)
    assert store.forget_companion_memory(request_id: 'r1')[:forgotten]
    refute File.exist?(File.join(store.root, 'context/kairomone_chat', kept[:id]))
    assert_equal 0, store.status[:chat_memory][:count]
    assert_equal 5, xp(store)
    assert_equal 1, chat_records(store).length, 'and the record of them is left alone'
  end

  def test_records_that_repeat_or_are_malformed_count_once_or_not_at_all
    store = create('momo')
    good = { 'type' => 'kairomone_chat_points', 'memory' => "chat_#{'a' * 40}", 'day' => '2026-12-24', 'points' => 5 }
    bad = [{ 'points' => 6 }, { 'points' => '5' }, { 'points' => -5 }, { 'day' => 'today' }, { 'memory' => 'chat_x' }, { 'memory' => nil }]
          .each_with_index.map { |change, i| good.merge('memory' => "chat_#{i.to_s * 40}", 'day' => "2026-11-0#{i + 1}").merge(change) }
    append = ->(list) { Kairomone::Records.append!(store.chain, list, -> { store.chain }) }
    append.call(bad)
    assert_equal 0, xp(store)
    append.call([good, good, good.merge('day' => '2026-12-25'), good.merge('memory' => "chat_#{'b' * 40}")])
    assert_equal 5, xp(store), 'one a day and one a summary'
    append.call([good.merge('memory' => "chat_#{'c' * 40}", 'day' => '2026-12-26')])
    assert_equal 10, xp(store)
  end

  def test_a_failure_to_award_is_no_failure_to_save
    [Kairomone::Error, NoMethodError].each_with_index do |kind, i|
      store = create("momo#{i}")
      memory_on(store)
      store.define_singleton_method(:chat_day) { raise kind, 'the award cannot be made' }
      kept = remember(store, 'r1', GARDEN)
      assert_equal [true, 0], [kept[:success], kept[:chat_points]]
      assert_equal 1, store.status[:chat_memory][:count]
      assert_equal 0, xp(store)
    end
  end

  # Unknown is not zero.
  def test_the_points_of_a_summary_are_unknown_when_the_ledger_cannot_be_read
    store = create('momo')
    memory_on(store)
    ledger = File.join(store.root, 'storage/blockchain.json')
    File.binwrite(ledger, File.binread(ledger)[0..-20])
    kept = remember(store, 'r1', GARDEN)
    assert_equal true, kept[:success]
    assert kept.key?(:chat_points)
    assert_nil kept[:chat_points]
  end

  # Half past midnight in Zurich is still the day before in UTC.
  def test_the_day_of_chat_points_is_the_owners
    store = create('momo')
    memory_on(store)
    zone, now = ENV.fetch('TZ', nil), Time.method(:now)
    ENV['TZ'] = 'Europe/Zurich'
    Time.define_singleton_method(:now) { Time.at(1_782_340_200) } # 2026-06-24 22:30 UTC
    remember(store, 'r1', GARDEN)
    assert_equal ['2026-06-25'], chat_records(store).map { |r| r['day'] }
  ensure
    Time.define_singleton_method(:now, now)
    ENV['TZ'] = zone
  end

  # What ships says the rule, and nothing that was true before it.
  def test_the_shipped_words_are_true
    package = File.expand_path('templates/skillsets/kairomone', __dir__)
    read = ->(name) { File.read(File.join(package, name), encoding: 'UTF-8').gsub(/\s+/, ' ') }
    shipped = %w[plugin/SKILL.md knowledge/kairomone_guide/kairomone_guide.md docs/bounded-growth.md assets/README.md skillset.json tools/kairomone_tools.rb]
    shipped.each { |name| refute_match(/zero-XP|earns no XP|XP award|exactly the level its content gives/, read.call(name), name) }
    assert_includes read.call('plugin/SKILL.md'), 'knowledge new to this Kairomone counts most, familiar knowledge less, nearly the same text nothing'
    assert_includes read.call('plugin/SKILL.md'), 'A kept summary earns a few points, at most once a day'
    assert_includes read.call('knowledge/kairomone_guide/kairomone_guide.md'), 'new content counts most, familiar content less, nearly the same content nothing'
    assert_includes read.call('plugin/SKILL.md'), 'It compares wording and sources, not meaning'
    assert_match(/recorded with the identity and never computed again/, read.call('docs/bounded-growth.md'))
  end

  # ---- the bar ----

  def test_how_far_into_the_level
    at = ->(l1, l2, chat) { Kairomone::Progression.calculate(l1_fingerprints: Array.new(l1, &:to_s), l2_fingerprints: Array.new(l2) { |i| "n#{i}" }, chat: chat) }
    assert_equal [0, 25, 50, 75, 0], [[0, 0, 0], [0, 0, 5], [0, 1, 0], [0, 1, 5], [0, 2, 0]].map { |args| at.call(*args)[:level_progress] }
    top = at.call(400, 0, 5)
    assert_equal [999, 100, nil], [top[:level], top[:level_progress], top[:xp_for_next_level]]
  end

  def test_the_bar_is_in_the_status_and_not_on_the_page_friends_get
    store = create('momo')
    know(store, 'k', 'Short')
    assert_equal 50, store.status[:progression][:level_progress]
    refute_includes JSON.generate(store.status_public), 'level_progress'
  end
end
