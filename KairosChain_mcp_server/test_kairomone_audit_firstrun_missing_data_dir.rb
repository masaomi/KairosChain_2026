# frozen_string_literal: true

# Kairomone 0.9 pre-beta audit, area firstrun (log/kairomone_audit_20261119/firstrun_findings.md, finding 2).
#
# A data directory that does not exist yet, named through a path with a
# symlinked folder in it (on macOS: anything under /tmp or /var, or under a
# folder such as ~/Dropbox that is itself a link). Host and Instance resolve
# the data directory's real path only when it exists (host.rb:31-34,
# instance.rb:120-121); when it is missing they keep the path as given, and
# Paths.checked then refuses the symlinked folder above it. Host#with_registry_lock
# makes the missing directory first (host.rb:200), so the refused call has
# already changed the host, and the same call repeated succeeds.
#
# The path the test uses holds exactly one symlink, made by the test, so it
# does not depend on the platform's own links. All data is synthetic.
$LOAD_PATH.unshift File.expand_path('lib', __dir__)
$LOAD_PATH.unshift File.expand_path('templates/skillsets/kairomone/lib', __dir__)
require 'minitest/autorun'
require_relative 'templates/skillsets/kairomone/test/support_09'

class KairomoneAuditFirstrunMissingDataDirTest < Minitest::Test
  include Kairomone09Support

  def setup
    @base = File.realpath(Dir.mktmpdir('kairomone-audit-firstrun-')) # no symlink anywhere in this path
    @real = File.join(@base, 'real')
    @link = File.join(@base, 'link')
    Dir.mkdir(@real)
    File.symlink(@real, @link)
  end

  def teardown = FileUtils.remove_entry_secure(@base)

  def create_momo = tool(:Create, 'kairomone' => 'momo', 'profile' => PROFILE, 'material_kind' => 'free_text')

  # Fails on 77be988: the first call is refused with "Symlink not allowed: <link>",
  # leaves the data directory made, and the same call repeated makes the Kairomone.
  def test_the_first_creation_on_a_missing_data_directory_reached_through_a_link_is_not_refused
    dir = File.join(@link, 'data')
    KairosMcp.data_dir = dir
    refute File.exist?(dir), 'the fixture: the data directory is missing'
    first = create_momo
    left = File.exist?(dir) ? "the data directory made (holding #{Dir.children(dir).inspect})" : 'nothing'
    second = create_momo
    assert first['success'],
           "the first kairomone_create was refused (#{first['error']}); it left #{left}; " \
           "the same call repeated answered success=#{second['success'].inspect} created=#{second['created'].inspect}"
  end

  # Fails on 77be988: the listing of a fresh host is refused the same way,
  # and keeps being refused until something makes the directory.
  def test_listing_a_missing_data_directory_reached_through_a_link_shows_no_kairomones
    KairosMcp.data_dir = File.join(@link, 'data')
    listed = tool(:List, {})
    assert listed['success'], "kairomone_list on a fresh host was refused: #{listed['error']}"
    assert_equal [], listed['kairomones']
  end

  # The neighbouring correct cases, same calls and same fixture.
  def test_a_missing_data_directory_with_no_link_in_its_path_is_made_by_the_first_creation
    dir = File.join(@real, 'data')
    KairosMcp.data_dir = dir
    refute File.exist?(dir)
    assert_equal({ 'success' => true, 'kairomones' => [] }, tool(:List, {}))
    first = create_momo
    assert first['success'], first['error']
    assert first['created']
    assert File.directory?(File.join(dir, 'kairomones/momo'))
  end

  def test_an_existing_data_directory_reached_through_the_same_link_is_accepted
    Dir.mkdir(File.join(@real, 'data'))
    KairosMcp.data_dir = File.join(@link, 'data')
    assert_equal({ 'success' => true, 'kairomones' => [] }, tool(:List, {}))
    first = create_momo
    assert first['success'], first['error']
    assert first['created']
    assert File.directory?(File.join(@real, 'data/kairomones/momo')), 'it lives in the directory the link leads to'
  end
end
