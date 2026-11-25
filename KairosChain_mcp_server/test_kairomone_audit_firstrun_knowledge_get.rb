# frozen_string_literal: true

# Kairomone 0.9 pre-beta audit, area firstrun (log/kairomone_audit_20261119/firstrun_findings.md, finding 3).
#
# The guide's step 4 tells a new owner to "Retrieve through
# kairomone_knowledge(command: "get", id:) or list". Asked for an entry the
# Kairomone does not hold, Instance#read_knowledge (instance.rb:340-344) goes
# straight to Paths.read, whose lstat raises Errno::ENOENT; the tool and the
# CLI hand that system error to the owner as the refusal: it names a file
# that does not exist, by its absolute local path, and nothing the owner can
# do next. Every other read by name in the first hour refuses in the
# package's own words.
#
# All data is synthetic and confined to a temporary host.
$LOAD_PATH.unshift File.expand_path('lib', __dir__)
$LOAD_PATH.unshift File.expand_path('templates/skillsets/kairomone/lib', __dir__)
require 'minitest/autorun'
require_relative 'templates/skillsets/kairomone/test/support_09'

class KairomoneAuditFirstrunKnowledgeGetTest < Minitest::Test
  include Kairomone09Support

  SYSTEM_ERROR = /No such file or directory|rb_file_s_lstat|Errno::/

  def held
    create
    made = tool(:Knowledge, 'command' => 'create', 'id' => 'foxes', 'title' => 'Foxes', 'content' => 'Foxes are canids')
    assert made['success'], made['error']
  end

  # Fails on 77be988: the answer is "No such file or directory @ rb_file_s_lstat - <host>/kairomones/momo/knowledge/nope/nope.md".
  def test_asking_for_an_entry_that_is_not_held_is_refused_in_the_packages_own_words
    held
    result = tool(:Knowledge, 'command' => 'get', 'id' => 'nope')
    assert_equal false, result['success']
    refute_match SYSTEM_ERROR, result['error'], 'the refusal is a system error, not a refusal the owner can act on'
    refute_includes result['error'], File.realpath(@host), 'the refusal names a file that does not exist, by its local path'
  end

  # The same defect one layer down, where the CLI reaches it too.
  def test_read_knowledge_raises_the_packages_error_for_an_entry_that_is_not_held
    held
    store = Kairomone::Instance.new(host_root: @host, kairomone: 'momo')
    error = assert_raises(StandardError) { store.read_knowledge(id: 'nope') }
    assert_kind_of Kairomone::Error, error, "read_knowledge let #{error.class} through: #{error.message}"
  end

  # The neighbouring correct cases: the entry that is held is read, and the
  # sibling reads by name refuse an unknown name in the package's own words.
  def test_an_entry_that_is_held_is_read_and_other_reads_by_name_refuse_plainly
    held
    got = tool(:Knowledge, 'command' => 'get', 'id' => 'foxes')
    assert got['success'], got['error']
    assert_equal 'Foxes are canids', got['content']

    refusals = { 'an unlisted Kairomone' => tool(:Knowledge, 'command' => 'get', 'kairomone' => 'nana', 'id' => 'foxes'),
                 'an unknown drawing' => tool(:Art, 'command' => 'get', 'sha256' => 'a' * 64),
                 'an unknown profile proposal' => tool(:Profile, 'command' => 'accept', 'proposal' => 'a' * 64),
                 'a malformed entry ID' => tool(:Knowledge, 'command' => 'get', 'id' => '../foxes') }
    refusals.each do |what, result|
      assert_equal false, result['success'], what
      refute_match SYSTEM_ERROR, result['error'], what
      refute_includes result['error'], File.realpath(@host), what
    end
    assert_equal 'No Kairomone is listed as nana on this host', refusals['an unlisted Kairomone']['error']
    assert_equal 'No accepted drawing has this sha256', refusals['an unknown drawing']['error']
  end
end
