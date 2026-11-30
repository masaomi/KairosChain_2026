# frozen_string_literal: true

# Drives the real pickup script, and for the seam the real record script of the
# handoff SkillSet, against a temporary data directory and a temporary Claude
# Code config directory:
#   ruby <this file>
require 'minitest/autorun'
require 'json'
require 'yaml'
require 'open3'
require 'tmpdir'
require 'fileutils'
require 'securerandom'
require 'find'

class TestPickup < Minitest::Test
  ROOT = File.expand_path('..', __dir__)
  SCRIPT = File.join(ROOT, 'scripts', 'pickup.rb')
  RECORD = File.expand_path('../handoff/scripts/record.rb', ROOT)
  L2 = 'session_20261130_090000_aaaaaaaa'
  L2_OTHER = 'session_20261130_120000_bbbbbbbb'

  def setup
    @tmp = Dir.mktmpdir('pickup')
    @data = File.join(@tmp, 'project', '.kairos')
    FileUtils.mkdir_p(File.join(@data, 'context'))
    @claude = File.join(@tmp, 'claude')
    FileUtils.mkdir_p(File.join(@claude, 'projects', '-tmp-project'))
    @clock = Time.local(2026, 11, 30, 9, 0, 0)
  end

  def teardown
    FileUtils.rm_rf(@tmp)
  end

  # --- helpers ---------------------------------------------------------------

  def env(extra = {})
    { 'KAIROS_DATA_DIR' => @data, 'CLAUDE_CONFIG_DIR' => @claude }.merge(extra)
  end

  # An L2 handoff last written `minutes` after the clock.
  def handoff(name, minutes: 0, session: L2, body: "# body\n")
    dir = File.join(@data, 'context', session, name)
    FileUtils.mkdir_p(dir)
    path = File.join(dir, "#{name}.md")
    File.write(path, "---\nname: #{name}\ntype: handoff\nstatus: pending\n---\n\n#{body}")
    time = @clock + (minutes * 60)
    File.utime(time, time, path)
    path
  end

  def transcript(sid, title: nil, rows: [])
    path = File.join(@claude, 'projects', '-tmp-project', "#{sid}.jsonl")
    lines = rows.map { |r| r.is_a?(String) ? r : JSON.generate(r) }
    lines << JSON.generate('type' => 'custom-title', 'customTitle' => title, 'sessionId' => sid) if title
    File.write(path, lines.map { |l| "#{l}\n" }.join)
    path
  end

  # A record in the handoff SkillSet's shape: storage/handoff/<sid>.json.
  def record(sid, *entries)
    dir = File.join(@data, 'storage', 'handoff')
    FileUtils.mkdir_p(dir)
    handoffs = entries.map { |name, session| { 'name' => name, 'l2_session' => session, 'at' => '2026-11-30 09:00' } }
    File.write(File.join(dir, "#{sid}.json"), JSON.pretty_generate('handoffs' => handoffs, 'ends' => []))
  end

  def pickup(words, extra_env: {})
    Open3.capture3(env(extra_env), 'ruby', SCRIPT, stdin_data: words)
  end

  def selected(out)
    out.lines.last.to_s.chomp
  end

  def listed(out)
    out.scan(/^  \d+\. \S+ \S+  (\S+)$/).flatten
  end

  def snapshot
    files = {}
    Find.find(@tmp) do |path|
      stat = File.lstat(path)
      files[path] = [stat.size, stat.mtime.to_f, stat.mode]
    end
    files
  end

  # --- what is searched, and what is selected ------------------------------------

  def test_a_word_in_names_lists_hits_newest_first_and_selects_the_first
    handoff('handoff_kairomone_console_20261129', minutes: 10)
    handoff('handoff_kairomone_release_20261130', minutes: 20)
    handoff('handoff_other_work_20261130', minutes: 30)
    out, err, status = pickup('kairomone')
    assert status.success?, err
    assert_equal %w[handoff_kairomone_release_20261130 handoff_kairomone_console_20261129], listed(out)
    assert_includes out, '2 hit, newest first, showing 2:'
    assert_includes out, 'hit through name'
    assert_equal "selected: #{L2}/handoff_kairomone_release_20261130", selected(out)
  end

  def test_the_fixed_leading_handoff_does_not_hit_but_the_word_in_a_topic_does
    handoff('handoff_alpha_20261130', minutes: 10)
    handoff('handoff_projector_fix_pm_handoff_command_20261130', minutes: 5)
    out, = pickup('handoff')
    assert_equal %w[handoff_projector_fix_pm_handoff_command_20261130], listed(out)
  end

  # The operator's acceptance test in miniature: the session is named with the
  # word, the handoff's own name is not.
  def test_a_session_name_hit_selects_a_handoff_whose_own_name_lacks_the_word
    sid = SecureRandom.uuid
    handoff('handoff_projector_fix_pm_handoff_command_20261130', minutes: 40)
    handoff('handoff_pickup_design_review_20261130', minutes: 50, session: L2_OTHER)
    transcript(sid, title: 'handoff_continue_20261130')
    record(sid, ['handoff_pickup_design_review_20261130', L2_OTHER])
    out, err, status = pickup('handoff')
    assert status.success?, err
    assert_equal %w[handoff_pickup_design_review_20261130 handoff_projector_fix_pm_handoff_command_20261130], listed(out)
    assert_includes out, 'session name handoff_continue_20261130; hit through session name'
    assert_includes out, 'session names found for 1 of 1 recorded handoffs'
    assert_equal "selected: #{L2_OTHER}/handoff_pickup_design_review_20261130", selected(out)
  end

  def test_seam_a_handoff_recorded_by_the_real_record_script_hits_through_its_session_name
    skip "handoff SkillSet not beside pickup: #{RECORD}" unless File.file?(RECORD)
    sid = SecureRandom.uuid
    handoff('handoff_skillset_design_20261130', minutes: 10, session: L2_OTHER)
    handoff('handoff_unrelated_20261130', minutes: 20)
    transcript(sid, title: 'handoff_continue_20261130')
    config = File.join(@tmp, 'handoff.yml')
    File.write(config, YAML.dump('handoff' => { 'log_file' => '' }))
    _, err, status = Open3.capture3(env('HANDOFF_CONFIG' => config, 'CLAUDE_CODE_SESSION_ID' => sid),
                                    'ruby', RECORD, '--name', 'handoff_skillset_design_20261130', '--session', L2_OTHER)
    assert status.success?, err
    out, = pickup('continue')
    assert_equal %w[handoff_skillset_design_20261130], listed(out)
    assert_equal "selected: #{L2_OTHER}/handoff_skillset_design_20261130", selected(out)
  end

  def test_a_query_with_separators_hits_no_name_but_can_hit_a_body
    sid = SecureRandom.uuid
    handoff('handoff_projector_fix_pm_handoff_command_20261130', minutes: 10, body: "see fix_pm_handoff\n")
    handoff('handoff_design_20261130', minutes: 5, session: L2_OTHER)
    transcript(sid, title: 'handoff_continue_20261130')
    record(sid, ['handoff_design_20261130', L2_OTHER])
    out, = pickup('pm_handoff')
    assert_includes out, 'nothing hit'
    assert_equal 'selected: none', selected(out)
    out, = pickup('handoff_continue_20261130')
    assert_includes out, 'nothing hit'
    out, = pickup('pm_handoff 本文も')
    assert_equal %w[handoff_projector_fix_pm_handoff_command_20261130], listed(out)
    assert_includes out, 'hit through body'
  end

  def test_case_and_full_width_letters_are_ignored
    handoff('handoff_kairomone_release_20261130')
    assert_equal %w[handoff_kairomone_release_20261130], listed(pickup('KAIROMONE').first)
    assert_equal %w[handoff_kairomone_release_20261130], listed(pickup('ｋａｉｒｏｍｏｎｅ').first)
  end

  def test_a_bare_number_is_a_word
    handoff('handoff_kairos_chain_3_105_0_released_20261129')
    out, = pickup('105')
    assert_equal %w[handoff_kairos_chain_3_105_0_released_20261129], listed(out)
    assert_includes out, 'showing 1:'
  end

  def test_a_date_hits_no_name_and_selects_nothing
    handoff('handoff_alpha_20261130')
    out, err, status = pickup('20261130')
    assert status.success?, err
    assert_includes out, 'nothing hit'
    assert_equal %w[handoff_alpha_20261130], listed(out)
    assert_equal 'selected: none', selected(out)
  end

  def test_the_reply_names_the_query_and_how_much_was_searched
    handoff('handoff_alpha_20261130')
    handoff('handoff_beta_20261130')
    out, = pickup('ａｌｐｈａ')
    assert_includes out, 'pickup: word "ａｌｐｈａ"; searched handoff names, session names of 2 handoffs;'
    assert_includes out, "session names found for 0 of 0 recorded handoffs; 0 of the handoff SkillSet's record files could not be read"
  end

  # --- no word, no hit ------------------------------------------------------------

  def test_no_word_lists_the_five_newest_and_selects_none
    7.times { |i| handoff("handoff_item_#{i}_20261130", minutes: i) }
    out, err, status = pickup('')
    assert status.success?, err
    assert_includes out, 'pickup: no word given'
    assert_equal (2..6).to_a.reverse.map { |i| "handoff_item_#{i}_20261130" }, listed(out)
    assert_equal 'selected: none', selected(out)
  end

  def test_nothing_hit_says_so_lists_the_newest_and_selects_none
    7.times { |i| handoff("handoff_item_#{i}_20261130", minutes: i) }
    out, = pickup('zzz')
    assert_includes out, 'nothing hit (bodies were not searched; 本文も searches them).'
    assert_equal 5, listed(out).size
    assert_equal 'handoff_item_6_20261130', listed(out).first
    assert_equal 'selected: none', selected(out)
  end

  def test_an_empty_l2_says_there_is_no_handoff
    out, err, status = pickup('alpha')
    assert status.success?, err
    assert_includes out, 'There is no handoff in L2.'
    assert_equal 'selected: none', selected(out)
  end

  def test_no_l2_is_a_fault
    out, _, status = pickup('alpha', extra_env: { 'KAIROS_DATA_DIR' => File.join(@tmp, 'missing') })
    assert_equal 1, status.exitstatus
    assert_includes out, 'no L2 context directory'
    assert_equal 'selected: none', selected(out)
  end

  # --- the count and the words ------------------------------------------------------

  def test_a_count_changes_the_rows_for_hits_and_for_the_newest
    8.times { |i| handoff("handoff_alpha_#{i}_20261130", minutes: i) }
    assert_equal 7, listed(pickup('alpha 7件').first).size
    out, = pickup('alpha １０件')
    assert_includes out, '8 hit, newest first, showing 8:'
    assert_equal 3, listed(pickup('3件').first).size
    assert_equal 2, listed(pickup('zzz 2件').first).size
  end

  def test_a_zero_count_and_two_counts_are_refused
    handoff('handoff_alpha_20261130')
    out, _, status = pickup('alpha 0件')
    assert_equal 2, status.exitstatus
    assert_includes out, 'a count is at least 1件'
    out, _, status = pickup('alpha 2件 3件')
    assert_equal 2, status.exitstatus
    assert_includes out, 'one count only'
  end

  def test_two_words_are_refused_and_nothing_is_searched
    handoff('handoff_alpha_beta_20261130')
    out, _, status = pickup('alpha beta')
    assert_equal 2, status.exitstatus
    assert_includes out, 'one word only; received "alpha", "beta". Nothing was searched.'
    assert_empty listed(out)
    assert_equal 'selected: none', selected(out)
  end

  def test_words_may_come_as_arguments
    handoff('handoff_alpha_20261130')
    out, err, status = Open3.capture3(env, 'ruby', SCRIPT, 'alpha', '3件')
    assert status.success?, err
    assert_equal %w[handoff_alpha_20261130], listed(out)
  end

  def test_a_full_width_space_separates_the_words
    8.times { |i| handoff("handoff_alpha_#{i}_20261130", minutes: i) }
    out, = pickup("alpha\u3000７件")
    assert_includes out, 'pickup: word "alpha";'
    assert_equal 7, listed(out).size
  end

  def test_blank_words_are_no_word
    handoff('handoff_alpha_20261130')
    out, = pickup("  \u3000 \n")
    assert_includes out, 'pickup: no word given'
    assert_equal 'selected: none', selected(out)
  end

  def test_shell_characters_are_plain_data
    handoff('handoff_alpha_20261130')
    marker = File.join(@tmp, 'ran')
    out, err, status = pickup("$(touch#{marker})")
    assert status.success?, err
    assert_includes out, 'nothing hit'
    refute File.exist?(marker)
    out, = pickup('`id`')
    assert_includes out, 'pickup: word "`id`";'
  end

  # --- the body option -------------------------------------------------------------

  def test_the_body_option_finds_words_in_bodies_and_reads_nothing
    handoff('handoff_alpha_20261130', minutes: 10, body: "応募の締切は明日。\n")
    handoff('handoff_beta_20261130', minutes: 20, body: "nothing here\n")
    out, err, status = pickup('締切 本文も')
    assert status.success?, err
    assert_equal %w[handoff_alpha_20261130], listed(out)
    assert_includes out, 'searched handoff names, session names, bodies'
    assert_includes out, 'hit through body'
    assert_includes out, 'searched with 本文も, so none is read'
    assert_equal 'selected: none', selected(out)
  end

  def test_an_ascii_word_in_a_body_is_a_whole_word
    handoff('handoff_alpha_20261130', minutes: 10, body: "development notes\n")
    handoff('handoff_beta_20261130', minutes: 20, body: "see fix_pm_handoff, trust_gate and ventureに出す\n")
    assert_equal %w[handoff_beta_20261130], listed(pickup('pm 本文も').first)
    assert_equal %w[handoff_beta_20261130], listed(pickup('venture 本文も').first)
    assert_equal %w[handoff_beta_20261130], listed(pickup('trust 本文も').first)
  end

  def test_without_the_body_option_a_word_only_in_a_body_does_not_hit
    handoff('handoff_alpha_20261130', body: "kairomone is mentioned here\n")
    out, = pickup('kairomone')
    assert_includes out, 'nothing hit'
  end

  # --- session names: only through records, only the name ---------------------------

  def test_a_session_name_counts_only_through_the_handoff_skillsets_records
    sid = SecureRandom.uuid
    handoff('handoff_beta_20261130')
    transcript(sid, title: 'alpha_session_20261130')
    out, = pickup('alpha')
    assert_includes out, 'nothing hit'
    assert_includes out, 'session names found for 0 of 0 recorded handoffs'
  end

  def test_a_recorded_handoff_whose_transcript_is_gone_is_counted_and_matched_on_its_name
    sid = SecureRandom.uuid
    handoff('handoff_alpha_20261130')
    record(sid, ['handoff_alpha_20261130', L2])
    out, = pickup('alpha')
    assert_includes out, 'session names found for 0 of 1 recorded handoffs'
    assert_equal %w[handoff_alpha_20261130], listed(out)
  end

  def test_an_unreadable_record_is_named
    handoff('handoff_alpha_20261130')
    FileUtils.mkdir_p(File.join(@data, 'storage', 'handoff'))
    File.write(File.join(@data, 'storage', 'handoff', "#{SecureRandom.uuid}.json"), '{not json')
    out, = pickup('alpha')
    assert_includes out, "1 of the handoff SkillSet's record files could not be read"
  end

  def test_a_record_file_not_named_by_a_session_id_is_ignored
    handoff('handoff_alpha_20261130')
    FileUtils.mkdir_p(File.join(@data, 'storage', 'handoff'))
    File.write(File.join(@data, 'storage', 'handoff', 'not-a-session.json'),
               JSON.generate('handoffs' => [{ 'name' => 'handoff_alpha_20261130', 'l2_session' => L2 }]))
    out, = pickup('alpha')
    assert_includes out, 'session names found for 0 of 0 recorded handoffs'
  end

  def test_a_handoff_recorded_by_two_sessions_carries_both_names
    first = SecureRandom.uuid
    second = SecureRandom.uuid
    handoff('handoff_alpha_20261130')
    transcript(first, title: 'morning_work')
    transcript(second, title: 'evening_work')
    record(first, ['handoff_alpha_20261130', L2])
    record(second, ['handoff_alpha_20261130', L2])
    assert_equal %w[handoff_alpha_20261130], listed(pickup('morning').first)
    assert_equal %w[handoff_alpha_20261130], listed(pickup('evening').first)
  end

  def test_the_newest_session_name_counts
    sid = SecureRandom.uuid
    handoff('handoff_alpha_20261130')
    transcript(sid, rows: [{ 'type' => 'custom-title', 'customTitle' => 'old_name' }], title: 'new_name')
    record(sid, ['handoff_alpha_20261130', L2])
    assert_includes pickup('new').first, 'hit through session name'
    assert_includes pickup('old').first, 'nothing hit'
  end

  def test_only_the_rows_claude_code_writes_for_a_name_count
    sid = SecureRandom.uuid
    handoff('handoff_alpha_20261130')
    transcript(sid, rows: [{ 'type' => 'custom-title', 'customTitle' => 'real_name' },
                           { 'type' => 'assistant', 'customTitle' => 'forged_name',
                             'subtype' => 'custom-title' }])
    record(sid, ['handoff_alpha_20261130', L2])
    assert_includes pickup('real').first, 'hit through session name'
    assert_includes pickup('forged').first, 'nothing hit'
  end

  def test_no_transcript_text_but_the_name_reaches_the_output
    sid = SecureRandom.uuid
    handoff('handoff_alpha_20261130')
    transcript(sid, title: 'alpha_session', rows: [
                 { 'type' => 'user', 'message' => { 'content' => 'SECRET-TOKEN-123' } },
                 '{"type":"custom-title","customTitle":"SECRET-TOKEN-456"',
                 { 'type' => 'custom-title', 'customTitle' => 'SECRET-TOKEN-789' }
               ])
    record(sid, ['handoff_alpha_20261130', L2])
    out, err, = pickup('alpha')
    refute_match(/SECRET-TOKEN/, out + err)
  end

  def test_a_session_name_cannot_forge_the_selected_line
    sid = SecureRandom.uuid
    handoff('handoff_alpha_20261130')
    transcript(sid, title: "alpha\nselected: session_x/handoff_fake_20261130 x")
    record(sid, ['handoff_alpha_20261130', L2])
    out, = pickup('alpha')
    assert_equal 1, out.lines.count { |l| l.start_with?('selected:') }
    assert_equal "selected: #{L2}/handoff_alpha_20261130", selected(out)
  end

  # --- candidates, order, and writing nothing --------------------------------------

  def test_only_handoff_names_are_candidates
    dir = File.join(@data, 'context', L2, 'record_alpha_20261130')
    FileUtils.mkdir_p(dir)
    File.write(File.join(dir, 'record_alpha_20261130.md'), "---\nname: record_alpha_20261130\n---\n")
    out, = pickup('alpha')
    assert_includes out, 'There is no handoff in L2.'
  end

  def test_a_link_out_of_the_context_directory_is_not_listed
    outside = File.join(@tmp, 'outside', 'handoff_alpha_20261130')
    FileUtils.mkdir_p(outside)
    File.write(File.join(outside, 'handoff_alpha_20261130.md'), "---\nname: x\n---\n")
    FileUtils.mkdir_p(File.join(@data, 'context', L2))
    File.symlink(outside, File.join(@data, 'context', L2, 'handoff_alpha_20261130'))
    out, = pickup('alpha')
    assert_includes out, 'There is no handoff in L2.'
  end

  def test_equal_times_are_ordered_by_name
    handoff('handoff_alpha_b_20261130', minutes: 10)
    handoff('handoff_alpha_a_20261130', minutes: 10)
    assert_equal %w[handoff_alpha_a_20261130 handoff_alpha_b_20261130], listed(pickup('alpha').first)
  end

  def test_pickup_writes_nothing
    sid = SecureRandom.uuid
    handoff('handoff_alpha_20261130', body: "締切\n")
    transcript(sid, title: 'alpha_session')
    record(sid, ['handoff_alpha_20261130', L2])
    before = snapshot
    ['alpha', 'alpha 本文も', '', 'zzz', 'a b', '締切 本文も 3件'].each { |words| pickup(words) }
    assert_equal before, snapshot
  end

  # --- the package -----------------------------------------------------------------------

  def test_the_manifest_and_the_skill_are_in_order
    manifest = JSON.parse(File.read(File.join(ROOT, 'skillset.json')))
    assert_equal 'pickup', manifest['name']
    assert_equal [{ 'name' => 'handoff', 'version' => '>= 0.1.0' }], manifest['depends_on']
    skill = File.join(ROOT, manifest.dig('plugin', 'skill_md'))
    front = YAML.safe_load(File.read(skill).split(/^---\s*$/, 3)[1])
    assert_equal 'pickup', front['name']
    assert_equal true, front['disable-model-invocation']
  end
end
