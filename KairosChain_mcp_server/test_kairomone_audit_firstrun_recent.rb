# frozen_string_literal: true

# Kairomone 0.9 pre-beta audit, area firstrun (log/kairomone_audit_20261119/firstrun_findings.md, finding 5).
#
# kairomone_status answers observations.recent: Instance#status
# (instance.rb:391) takes observation_entries, which come sorted by entry ID
# (entry_ids, instance.rb:585), and gives `.last(10).reverse`. That is "the
# ten newest, newest first" only while every ID sorts by time, which holds
# for the obs_<time>_<hex> IDs kairomone_observe makes and for nothing else:
# the evidence entry a growth cycle writes is growth_<request_id>, which
# sorts before every obs_ ID. So after the first growth run the newest L2
# entry is listed last, and once ten observations exist it is not in
# `recent` at all.
#
# Each test waits a second between writes so that created_at tells the
# entries apart (it has one-second resolution). All data is synthetic and
# confined to a temporary host.
$LOAD_PATH.unshift File.expand_path('lib', __dir__)
$LOAD_PATH.unshift File.expand_path('templates/skillsets/kairomone/lib', __dir__)
require 'minitest/autorun'
require_relative 'templates/skillsets/kairomone/test/support_09'

class KairomoneAuditFirstrunRecentTest < Minitest::Test
  include Kairomone09Support

  def observe(title) = tool(:Observe, 'title' => title, 'content' => "Seen: #{title}").tap { |r| assert r['success'], r['error'] }

  def recent = tool(:Status, {}).fetch('observations').fetch('recent')

  def a_second_later = sleep(1.1)

  # Fails on 77be988: the cycle's evidence entry, written last, is listed after the observation.
  def test_recent_puts_the_entry_written_last_first_after_the_first_growth_run
    store = create
    observe('Before the run')
    a_second_later
    one_cycle(store, 'first')
    listed = recent
    newest = listed.max_by { |entry| entry['created_at'] }
    assert_equal 'growth_first', newest['id'], 'the fixture: the evidence entry is the newest L2 entry'
    assert_equal newest['id'], listed.first['id'],
                 "recent, said to be newest first, lists #{listed.map { |e| "#{e['id'][0, 12]} (#{e['created_at']})" }.join(', ')}"
  end

  # Fails on 77be988: with ten observations already there, the newest entry is left out of recent.
  def test_recent_holds_the_entry_written_last_when_ten_observations_came_before_it
    store = create
    10.times { |i| observe("Observation #{i}") }
    a_second_later
    one_cycle(store, 'first')
    listed = recent
    assert_equal 10, listed.length
    assert_includes listed.map { |entry| entry['id'] }, 'growth_first',
                    "the newest L2 entry is not among the ten recent ones (#{listed.map { |e| e['created_at'] }.uniq.join(', ')})"
  end

  # The neighbouring correct case: among observations alone, recent is newest first.
  def test_recent_is_newest_first_among_observations
    create
    observe('Earlier')
    a_second_later
    observe('Later')
    assert_equal %w[Later Earlier], recent.map { |entry| entry['title'] }
  end
end
