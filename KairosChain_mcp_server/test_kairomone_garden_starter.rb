# frozen_string_literal: true

# The starter figure of a kind: package content shown from the hatchling stage
# until the owner accepts a drawing. It is never a record, answers no
# milestone, and passes the same check as any drawing.
$LOAD_PATH.unshift File.expand_path('lib', __dir__)
$LOAD_PATH.unshift File.expand_path('templates/skillsets/kairomone/lib', __dir__)
$LOAD_PATH.unshift File.expand_path('templates/skillsets/kairomone', __dir__)

require 'minitest/autorun'
require 'tmpdir'
require 'fileutils'
require_relative 'templates/skillsets/kairomone/test/support_09'

class KairomoneGardenStarterTest < Minitest::Test
  include Kairomone09Support

  STARTERS = File.expand_path('templates/skillsets/kairomone/templates/starters', __dir__)

  def shipped_kinds = Kairomone::Vocabulary.characters.map { |k| k['kind'] }

  # Changed for the garden page (design log/kairomone_garden_20261123/garden_page_design_20261125.md §5.3, §9.1):
  # the folder now also holds the per-kind layer folders, shared/ and layers.json (tested in
  # test_kairomone_garden_layers.rb), so only its *.svg files are the flat starters. The property kept: every
  # shipped kind has exactly one flat starter, and every flat starter is a shipped kind's, passing the check.
  def test_every_shipped_kind_has_a_starter_that_passes_the_art_check
    assert_equal shipped_kinds.sort, Dir.children(STARTERS).select { |f| f.end_with?('.svg') }.map { |f| File.basename(f, '.svg') }.sort
    shipped_kinds.each do |kind|
      text = File.read(File.join(STARTERS, "#{kind}.svg"), encoding: 'UTF-8')
      assert_equal text, Kairomone::Art.check!(text), kind
      assert_equal text, Kairomone::Art.starter(kind), kind
      assert text.ascii_only?, "#{kind} is plain ASCII"
      assert Kairomone::Snapshot.public_text?(text, []), "#{kind} is public-safe text, as its layers are"
    end
  end

  def test_a_kind_without_a_file_and_a_name_that_is_no_kind_have_no_starter
    assert_nil Kairomone::Art.starter('other')
    assert_nil Kairomone::Art.starter('unknown')
    assert_nil Kairomone::Art.starter('../characters')
    assert_nil Kairomone::Art.starter('Animal')
    assert_nil Kairomone::Art.starter(nil)
  end

  # What is given out passed the check when it was given out: a file that fails it, is too large, cannot be
  # read or is absent is no starter, and one that changes on disk is read again.
  def test_a_starter_file_is_read_and_checked_each_time_and_a_bad_one_is_none
    Dir.mktmpdir do |dir|
      good = Kairomone::Art.starter('animal')
      path = File.join(dir, 'animal.svg')
      assert_nil Kairomone::Art.starter('animal', dir: dir), 'absent'
      File.write(path, good)
      assert_equal good, Kairomone::Art.starter('animal', dir: dir), 'present now: nothing was remembered'
      File.write(path, good.sub('<title>', '<script>1</script><title>'))
      assert_nil Kairomone::Art.starter('animal', dir: dir), 'fails the check now'
      File.write(path, good.sub('</svg>', "<desc>#{'x' * Kairomone::Art::MAX_BYTES}</desc></svg>"))
      assert_nil Kairomone::Art.starter('animal', dir: dir), 'too large'
      File.write(path, good)
      File.chmod(0o000, path)
      assert_nil Kairomone::Art.starter('animal', dir: dir), 'unreadable' unless Process.uid.zero?
      File.chmod(0o600, path)
      FileUtils.mkdir(File.join(dir, 'plant.svg'))
      assert_nil Kairomone::Art.starter('plant', dir: dir), 'not a file'
      File.write(File.join(dir, 'Animal.svg'), good)
      assert_nil Kairomone::Art.starter('Animal', dir: dir), 'a name that is no kind is refused before any file is looked for'
    end
  end

  # Changed for the egg lottery (step one): each test that creates through
  # Host#create fixes the draw through its seam (roll 0 draws p01 under the
  # animal and the flat odds) and expects the egg of that birth. Beside each,
  # an individual made as 0.9.1 made it (birthless) still shows the built-in
  # egg, as before.
  # Changed for the picture library: these individuals are made as 0.10.0 made
  # them (classic_births), so the suite states that they look as they did. One
  # born with the library is test_kairomone_looks.rb's.
  def test_an_egg_stage_individual_shows_the_egg
    store = classic_births { with_draws(roll: 0) { create } }
    view = store.art_get
    assert_equal ['egg', egg_of('p01')], [view[:shown], view[:svg]]
    assert_nil store.art_material[:starter]
    plain = birthless { create('plain') }
    assert_equal ['egg', Kairomone::Art::EGG], plain.art_get.values_at(:shown, :svg), 'without a birth'
  end

  def test_a_hatched_individual_shows_its_kinds_starter_until_a_drawing_is_accepted
    store = classic_births { create }
    grow_exactly(store, 5)
    fox = Kairomone::Art.starter('animal')
    view = store.art_get
    assert_equal ['starter', fox, nil, false], [view[:shown], view[:svg], view[:sha256], view[:due]]
    assert_equal({ svg: fox }, store.art_material[:starter])
    assert_nil store.art_material[:previous], 'a starter is not a previous drawing'
    assert_empty store.art_history, 'a starter is no record'

    assert_equal(-1, store.send(:art_shown, store.chain)[2], 'a starter answers no milestone')
    grow_exactly(store, 10, prefix: 'more')
    assert_equal ['starter', true], store.art_get.values_at(:shown, :due), 'the first drawing is still due'
    assert_equal(-1, store.send(:art_shown, store.chain)[2])

    drawn = Kairomone::Art::EGG.sub('Kairomone egg', 'The first drawing')
    proposal = store.propose_art(svg: drawn, form: FORM)[:proposal]
    waiting = store.send(:art_page, store.chain, 10)[:waiting]
    assert_equal [proposal], waiting.map { |w| w[:proposal] }, 'a drawing proposed while the starter is shown waits: the starter supersedes nothing'
    store.accept_art(proposal: proposal)
    view = store.art_get
    assert_equal ['drawing', drawn, false], [view[:shown], view[:svg], view[:due]]
    assert_nil store.art_material[:starter]
  end

  def test_a_kind_that_ships_no_starter_keeps_the_egg_after_hatching
    store = classic_births { with_draws(roll: 0) { create('odd', profile: PROFILE.merge('name' => 'Odd', 'kind' => 'other', 'kind_label' => 'Teapot')) } }
    grow_exactly(store, 6)
    assert_equal ['egg', egg_of('p01')], store.art_get.values_at(:shown, :svg)
    plain = birthless { create('plain', profile: PROFILE.merge('name' => 'Plain', 'kind' => 'other', 'kind_label' => 'Teapot')) }
    grow_exactly(plain, 6)
    assert_equal ['egg', Kairomone::Art::EGG], plain.art_get.values_at(:shown, :svg), 'without a birth'
  end

  # The kind is the one the profile in force names, and a drawing once accepted ends the starter for good.
  def test_the_starter_follows_the_profile_in_force_and_never_returns_after_a_drawing
    store = classic_births { with_draws(roll: 0) { create } }
    grow_exactly(store, 5)
    store.accept_profile(proposal: store.propose_profile(fields: PROFILE.merge('kind' => 'insect', 'kind_label' => 'Ladybug'))[:proposal])
    assert_equal Kairomone::Art.starter('insect'), store.art_get[:svg]

    sha = store.accept_art(proposal: store.propose_art(svg: Kairomone::Art::EGG.sub('Kairomone egg', 'Mine'), form: FORM)[:proposal])[:sha256]
    File.delete(File.join(store.root, 'art', "#{sha}.svg"))
    assert_equal ['egg', egg_of('p01')], store.art_get.values_at(:shown, :svg), 'an accepted drawing that is absent shows the egg, not the starter'

    plain = birthless { create('plain') }
    grow_exactly(plain, 5)
    sha = plain.accept_art(proposal: plain.propose_art(svg: Kairomone::Art::EGG.sub('Kairomone egg', 'Mine'), form: FORM)[:proposal])[:sha256]
    File.delete(File.join(plain.root, 'art', "#{sha}.svg"))
    assert_equal ['egg', Kairomone::Art::EGG], plain.art_get.values_at(:shown, :svg), 'without a birth'
  end

  def test_the_console_page_and_the_snapshot_carry_the_starter_as_an_image
    store = classic_births { create }
    grow_exactly(store, 5)
    uri = Kairomone::Art.data_uri(Kairomone::Art.starter('animal'))
    page = store.send(:art_page, store.chain, 5)
    assert_equal ['starter', uri], [page[:shown], page[:data_uri]]
    assert_equal({ 'shown' => 'starter', 'data_uri' => uri }, store.status_public['drawing'])
  end

  # The snapshot gives out a starter only through the check it gives a drawing: text that names a local path is
  # left out and counted, as it is for an accepted drawing.
  def test_the_snapshot_withholds_a_starter_whose_text_is_not_public
    store = classic_births { create }
    grow_exactly(store, 5)
    leaky = Kairomone::Art.starter('animal').sub(%r{<desc>[^<]*</desc>}, "<desc>drawn in #{@host}/notes</desc>")
    assert Kairomone::Art.valid?(leaky)
    original = Kairomone::Art.method(:starter)
    Kairomone::Art.define_singleton_method(:starter) { |kind, **| kind == 'animal' ? leaky : nil }
    public_status = store.status_public
    assert_equal({ 'shown' => 'starter' }, public_status['drawing'])
    assert_equal 1, public_status['withheld']
  ensure
    Kairomone::Art.define_singleton_method(:starter, original) if original
  end
end
