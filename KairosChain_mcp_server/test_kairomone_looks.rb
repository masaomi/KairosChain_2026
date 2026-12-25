# frozen_string_literal: true

# The picture library (templates/looks, lib/kairomone/looks.rb): an individual
# born with it shows a figure of its own, in layers with six faces, a look of
# its pattern's egg, and small items of its profession. Everyone else looks as
# 0.10.0 showed them. Each test states the property it keeps and a change to
# the code that must make it fail. All data is synthetic and confined to
# temporary hosts.
$LOAD_PATH.unshift File.expand_path('lib', __dir__)
$LOAD_PATH.unshift File.expand_path('templates/skillsets/kairomone/lib', __dir__)
$LOAD_PATH.unshift File.expand_path('templates/skillsets/kairomone', __dir__)

require 'minitest/autorun'
require 'tmpdir'
require 'fileutils'
require 'rexml/document'
require_relative 'templates/skillsets/kairomone/test/support_09'
require 'kairomone/console'

class KairomoneLooksTest < Minitest::Test
  include Kairomone09Support

  LOOKS = Kairomone::Looks
  ART = Kairomone::Art
  BIRTH = Kairomone::Birth
  PACKAGE = File.expand_path('templates/skillsets/kairomone', __dir__)
  LIBRARY = File.join(PACKAGE, 'templates/looks')
  STARTERS = File.join(PACKAGE, 'templates/starters')
  BASE_0_10 = 'fe81633' # Kairomone 0.10.0, the code before the library
  VALUE = '0123456789abcdef' * 4
  STAGES = { 'hatchling' => 5, 'young' => 20, 'adult' => 100, 'legend' => 500 }.freeze
  ROLES = %w[ground wiggle paw young adult legend_back legend body face_normal face_happy face_sleepy face_thinking face_surprised face_sad].freeze

  # A level a test sets for every individual, without the hundreds of entries
  # it would take to earn it: the rest of what is read stays the individual's.
  # The same text runs under 0.10.0's code.
  LEVEL_SEAM = <<~RUBY
    module KairomoneTestLevel
      class << self; attr_accessor :level; end
      def progression_status(*args)
        real = super
        level = KairomoneTestLevel.level or return real
        real.key?(:stage) ? real.merge(level: level, stage: Kairomone::Vocabulary.stage(level)) : real.merge(level: level)
      end
    end
    Kairomone::Instance.prepend(KairomoneTestLevel)
  RUBY
  eval(LEVEL_SEAM, TOPLEVEL_BINDING, __FILE__, __LINE__) # rubocop:disable Security/Eval -- a constant of this file

  def teardown
    KairomoneTestLevel.level = nil
    super
    (@extra_dirs || []).each { |dir| FileUtils.remove_entry_secure(dir) if File.directory?(dir) }
  end

  # -- helpers ---------------------------------------------------------------

  def kinds = Kairomone::Vocabulary.characters.map { |k| k['kind'] }
  def catalogue = JSON.parse(File.read(File.join(LIBRARY, 'catalogue.json')))
  def birth(value: VALUE, looks: 1, pattern: 'p04') = { 'type' => BIRTH::TYPE, 'pattern' => pattern, 'odds' => 'flat', 'odds_version' => 1, 'value' => value, 'looks' => looks }.compact
  def values(count) = (1..count).map { |n| Digest::SHA256.hexdigest("value #{n}") }
  def born(id = 'momo', value: VALUE, roll: 0, profile: PROFILE) = with_draws(roll: roll, value: value) { create(id, profile: profile) }
  def birth_of(store) = BIRTH.of(store.chain)
  def library_file(*parts) = File.read(File.join(LIBRARY, *parts), encoding: 'UTF-8')

  def at_level(level)
    KairomoneTestLevel.level = level
    yield
  ensure
    KairomoneTestLevel.level = nil
  end

  def page(store, level) = at_level(level) { JSON.parse(JSON.generate(store.send(:art_page, store.chain, level))) }
  def roles(block) = block['stack'].map { |item| item['role'] }
  def svg_of(uri) = Base64.strict_decode64(uri.delete_prefix('data:image/svg+xml;base64,')).force_encoding(Encoding::UTF_8)

  # A library beside the shipped one: links to its pictures, so that one of
  # them can be replaced or taken away, and a catalogue of its own.
  def library_copy(figure: nil, catalogue: nil)
    dir = Dir.mktmpdir('kairomone-looks-')
    (@extra_dirs ||= []) << dir
    FileUtils.mkdir_p(File.join(dir, 'figures'))
    Dir.children(File.join(LIBRARY, 'figures')).each do |id|
      id == figure ? FileUtils.cp_r(File.join(LIBRARY, 'figures', id), File.join(dir, 'figures')) : File.symlink(File.join(LIBRARY, 'figures', id), File.join(dir, 'figures', id))
    end
    %w[eggs items].each { |name| FileUtils.cp_r(File.join(LIBRARY, name), dir) }
    File.write(File.join(dir, 'catalogue.json'), catalogue ? JSON.generate(catalogue) : library_file('catalogue.json'))
    dir
  end

  def with_library(dir)
    LOOKS.send(:remove_const, :DIR)
    LOOKS.const_set(:DIR, dir)
    yield
  ensure
    LOOKS.send(:remove_const, :DIR)
    LOOKS.const_set(:DIR, LIBRARY)
  end

  def with_catalogue(doc, &block) = with_library(library_copy(catalogue: doc), &block)

  # 0.10.0's library, templates and tools, from git.
  def lib_0_10
    @@lib_0_10 ||= begin
      repo = File.expand_path('..', __dir__)
      prefix = 'KairosChain_mcp_server/templates/skillsets/kairomone'
      dir = Dir.mktmpdir('kairomone-010-')
      archive, status = Open3.capture2('git', '-C', repo, 'archive', BASE_0_10, prefix, binmode: true)
      raise "git cannot read #{BASE_0_10}" unless status.success? && !archive.empty?

      _out, ok = Open3.capture2('tar', '-x', '-C', dir, stdin_data: archive, binmode: true)
      raise 'tar failed' unless ok.success?

      File.join(dir, prefix, 'lib')
    end
  rescue StandardError => e
    skip "0.10.0 code unavailable: #{e.message}"
  end

  # Runs Ruby under 0.10.0's code against the current host; the JSON it prints.
  def with_0_10(script)
    out, err, status = Open3.capture3(RbConfig.ruby, '-I', File.expand_path('lib', __dir__), '-I', lib_0_10, '-e',
                                      "require 'kairomone'; require 'json'; #{LEVEL_SEAM}; host = ARGV[0]; KairosMcp.data_dir = host; #{script}", @host)
    raise "0.10.0 run failed: #{out} #{err}" unless status.success?

    JSON.parse(out)
  end

  # What an individual is shown as, on every surface that carries its picture.
  PICTURES = <<~RUBY
    pictures = lambda do |ids, levels|
      ids.to_h do |id|
        store = Kairomone::Instance.new(host_root: host, kairomone: id)
        [id, levels.to_h do |level|
          KairomoneTestLevel.level = level
          [level.to_s, { 'get' => store.art_get, 'material' => store.art_material.slice(:previous, :starter, :due),
                         'page' => store.send(:art_page, store.chain, level), 'public' => store.status_public['drawing'] }]
        end]
      end
    end
  RUBY
  def pictures_now(ids, levels)
    host = @host
    pictures = eval("#{PICTURES}; pictures", binding, __FILE__, __LINE__) # rubocop:disable Security/Eval -- a constant of this file
    JSON.parse(JSON.generate(pictures.call(ids, levels)))
  ensure
    KairomoneTestLevel.level = nil
  end

  # -- the living stay as they are ---------------------------------------------

  # Property: an individual 0.10.0 made is shown exactly as 0.10.0 shows it, at
  # every stage, with and without an accepted drawing, on every surface that
  # carries a picture, although its birth holds a random value as well.
  # Mutation: choose a figure from the value alone, without the field looks.
  def test_living_individuals_look_as_0_10_0_showed_them
    ids = kinds.map { |kind| "k#{kind}" }
    with_0_10(<<~RUBY)
      #{kinds.inspect}.each do |kind|
        Kairomone::Host.new.create(listing_id: "k\#{kind}", profile: #{PROFILE.inspect}.merge('kind' => kind, 'name' => kind.capitalize), material_kind: 'free_text')
      end
      puts '{}'
    RUBY
    stores = ids.map { |id| Kairomone::Instance.new(host_root: @host, kairomone: id) }
    stores.each { |store| assert BIRTH::VALUE.match?(birth_of(store)['value']), 'the fixture has a birth with a value' }
    levels = [1, 5, 20, 100, 500]
    ask = "#{PICTURES}; puts JSON.generate(pictures.call(#{ids.inspect}, #{levels.inspect}))"
    before = with_0_10(ask)
    now = pictures_now(ids, levels)
    ids.each { |id| levels.each { |level| assert_equal before[id][level.to_s], now[id][level.to_s], "#{id} at #{level}" } }
    assert_equal 'starter', now.dig('kanimal', '500', 'page', 'shown')
    assert_equal %w[kind stack wear], now.dig('kanimal', '500', 'page', 'layers').keys, 'its layers are the starter\'s'

    stores.each { |store| store.accept_art(proposal: store.propose_art(svg: ART::EGG.sub('Kairomone egg', store.listing_id), form: FORM)[:proposal]) }
    before = with_0_10(ask)
    now = pictures_now(ids, levels)
    ids.each { |id| levels.each { |level| assert_equal before[id][level.to_s], now[id][level.to_s], "#{id} at #{level}, with a drawing" } }
    assert_nil now.dig('kanimal', '500', 'page', 'layers'), 'a drawing ends the starter for good, as the page told them'
  end

  # Property: 0.10.0's code reads an individual born with the library, shows it
  # as one of its own, and its writes leave the birth. Mutation: a birth
  # without one of the four fields 0.10.0 asks for.
  def test_0_10_0_reads_a_new_birth_and_shows_its_own_pictures
    store = born(roll: roll_for('animal', 'p05'))
    assert_equal 1, birth_of(store)['looks']
    old = with_0_10(<<~RUBY)
      store = Kairomone::Instance.new(host_root: host, kairomone: 'momo')
      egg = store.art_get
      store.create_knowledge(id: 'old', title: 'Old', content: 'Written by 0.10.0')
      KairomoneTestLevel.level = 100
      puts JSON.generate({ 'egg' => egg, 'grown' => store.art_get, 'error' => store.status[:error] })
    RUBY
    assert_equal ['egg', egg_of('p05')], old['egg'].values_at('shown', 'svg'), 'the egg of its pattern'
    assert_equal ['starter', ART.starter('animal')], old['grown'].values_at('shown', 'svg')
    assert_nil old['error']
    assert_equal 1, birth_of(Kairomone::Instance.new(host_root: @host, kairomone: 'momo'))['looks']
  end

  # -- the catalogue and the files ---------------------------------------------

  # Property: the catalogue names every file there is and every file named is
  # there; every shipped kind has figures and every pattern further eggs; every
  # subject of the vocabulary has exactly one item for the hand and every stance
  # one to wear; what is dropped is known by the name the selection page gives.
  # Mutations: leave out a subject; name one twice; misspell a dropped picture.
  def test_the_catalogue_names_every_file_and_every_subject_once
    doc = LOOKS.catalogue
    refute_nil doc, 'the shipped catalogue is of its form'
    assert_equal catalogue, doc
    named = doc['figures'].keys.flat_map { |id| ROLES.map { |role| "figures/#{id}/#{role}.svg" } } +
            doc['eggs'].values.flatten.map { |egg| "eggs/#{egg.is_a?(Hash) ? egg['id'] : egg}.svg" } + doc['items'].keys.map { |id| "items/#{id}.svg" }
    assert_equal (named + ['catalogue.json']).sort, Dir.glob('**/*', base: LIBRARY).select { |f| File.file?(File.join(LIBRARY, f)) }.sort
    assert_equal [128, 60, 40], [doc['figures'].length, doc['eggs'].values.sum(&:length), doc['items'].length]
    assert_equal kinds.sort, doc['figures'].keys.map { |id| id[LOOKS::FIGURE_ID, 1] }.uniq.sort
    assert_equal BIRTH::PATTERNS, doc['eggs'].keys

    held = doc['items'].values.select { |entry| entry['place'] == 'hand' }
    assert_equal Kairomone::Vocabulary.subjects.keys.sort, held.flat_map { |entry| entry['subjects'] }.sort, 'each subject once, and no other'
    assert_equal Kairomone::Vocabulary::HABITS['stance'].sort, (doc['items'].values - held).map { |entry| entry['stance'] }.sort
    known = doc['figures'].keys + doc['items'].keys.map { |id| "item_#{id}" } + doc['eggs'].values.flatten.map { |egg| "egg_#{egg.is_a?(Hash) ? egg['id'] : egg}" }
    assert_empty doc['dropped'] - known, 'a name in dropped that is no picture'
    # The page has a class for each even number from 10 to 90.
    doc['figures'].each { |id, entry| entry['pivot'].each { |n| assert_includes 10..90, (n / 4.0).round * 2, id } }
  end

  # Property: every file is what the check, the snapshot and the page need: the
  # one frame, plain ASCII, no comment, within the layer limit.
  def test_every_library_file_passes_the_checks
    Dir[File.join(LIBRARY, '**', '*.svg')].each do |path|
      text = File.read(path, encoding: 'UTF-8')
      egg = path.include?('/eggs/')
      assert_equal text, ART.layer_text(path, egg ? LOOKS::EGG_VIEWBOX : ART::LAYER_VIEWBOX), path
      assert text.ascii_only?, path
      assert text.start_with?(egg ? LOOKS::ROOT.sub('200 200', '120 140') : LOOKS::ROOT), path
      assert_equal 1, text.scan('<svg').length, path
      refute_includes text, '<!--', path
      assert Kairomone::Snapshot.public_text?(text, []), path
    end
  end

  # Property: every figure at every stage, with a held and a worn item, joins
  # into one image that passes the check and the snapshot's, and into layers
  # within what the page takes. Each figure is joined once per stage and the
  # items take turns; that no other pair clashes is shown by the ids of the
  # files, which the join only puts side by side. Mutation: join two parts
  # that use one id.
  def test_every_figure_at_every_stage_with_every_item_passes
    doc = LOOKS.catalogue
    hand = doc['items'].select { |_id, e| e['place'] == 'hand' }.to_a
    largest = 0
    turn = 0
    doc['figures'].each_key do |id|
      only = doc.merge('figures' => doc['figures'].slice(id))
      kind = id[LOOKS::FIGURE_ID, 1]
      STAGES.each_key do |stage|
        item, entry = hand[turn % hand.length]
        stance = Kairomone::Vocabulary::HABITS['stance'][turn % 4]
        turn += 1
        parts = with_only(only) { LOOKS.parts(birth, kind, stage, focus: entry['subjects'].take(1), stance: stance) }
        refute_nil parts, "#{id} at #{stage} with #{item}"
        assert_equal parts[:flat], ART.check!(parts[:flat])
        assert Kairomone::Snapshot.public_text?(parts[:flat], []), id
        assert_equal 1, parts[:flat].scan('<title>').length, id
        block = LOOKS.block(parts)
        refute_nil block, "#{id} at #{stage}"
        assert_includes roles(block), 'held', "#{id} holds #{item}"
        refute_nil block['outfit'], "#{id}, #{stance}"
        assert_operator block['stack'].length, :<=, 10
        largest = [largest, ART.data_uri(parts[:flat]).bytesize + JSON.generate(block).bytesize].max
      end
    end
    assert_operator largest, :<=, 96 * 1024, 'what one status read carries of a figure'

    ids = ->(path) { File.read(path).scan(/\sid="([^"]+)"/).flatten }
    items = Dir[File.join(LIBRARY, 'items/*.svg')].to_h { |f| [File.basename(f, '.svg'), ids.call(f)] }
    shine = ids.call(File.join(STARTERS, 'shared/legend.svg'))
    items.to_a.combination(2) { |(a, one), (b, two)| assert_empty one & two, "#{a} and #{b}" }
    doc['figures'].each_key do |id|
      own = Dir[File.join(LIBRARY, 'figures', id, '*.svg')].flat_map { |f| ids.call(f) }
      assert_equal own.uniq, own, "#{id}: no id twice among its files"
      assert_empty own & (items.values.flatten + shine), id
    end
  end

  # The catalogue answered as given, for the block (no files are written).
  def with_only(doc)
    original = LOOKS.method(:catalogue)
    LOOKS.define_singleton_method(:catalogue) { doc }
    yield
  ensure
    LOOKS.define_singleton_method(:catalogue, original)
  end

  # Property: a further egg tells as little as a shipped one: its ids come from
  # the one shared list, its only text is the shared title, and its attribute
  # values carry no words beyond SVG keywords (three more of them than the ten
  # eggs use). Mutation: a word in an id or a value of an egg.
  def test_every_egg_look_tells_nothing_of_what_is_drawn
    keywords = %w[http www w org svg userSpaceOnUse none round url rotate translate scale e miter evenodd]
    Dir[File.join(LIBRARY, 'eggs/*.svg')].sort.each do |path|
      root = REXML::Document.new(File.read(path)).root
      elements = [root] + root.get_elements('.//*')
      ids = elements.filter_map { |e| e.attributes['id'] }
      assert_equal (1..9).map { |n| "e#{n}" }.first(ids.length), ids, path
      assert_equal ['Kairomone egg'], elements.select { |e| e.name == 'title' }.map(&:text), path
      assert_empty elements.reject { |e| e.name == 'title' }.select { |e| e.name == 'desc' || !e.texts.join.strip.empty? }, path
      held = elements.flat_map { |e| e.attributes.each_attribute.reject { |a| %w[id d points].include?(a.expanded_name) }.map(&:value) }
      words = held.join(' ').gsub(/#[0-9a-fA-F]{3,8}\b/, ' ').gsub(/url\(#e[1-9]\)/, 'url').scan(/[A-Za-z]+/).uniq
      assert_empty words - keywords, path
    end
  end

  # -- what a birth chooses -----------------------------------------------------

  # Property: the figure follows the value among the figures of the profile's
  # kind, near evenly; the egg is one of the pattern's seven looks, near evenly;
  # the two do not go together. Mutations: always the first figure; both
  # choices from the value's size alone.
  def test_the_value_chooses_evenly_among_the_figures_of_the_kind
    births = values(1600).map { |value| birth(value: value) }
    figures = births.map { |b| LOOKS.figure(b, 'stone') }
    assert_equal catalogue['figures'].keys.grep(/\Astone_/).sort, figures.uniq.sort
    figures.tally.each { |id, n| assert_in_delta 100, n, 45, id }
    eggs = births.take(700).map { |b| LOOKS.egg(b) }
    assert_equal catalogue['eggs']['p04'].map { |id| library_file('eggs', "#{id}.svg") }.sort + [nil], eggs.compact.uniq.sort + [nil], 'six further looks and its own egg'
    eggs.tally.each_value { |n| assert_in_delta 100, n, 45 }
    pairs = births.take(700).zip(eggs).map { |b, egg| [LOOKS.figure(b, 'stone'), egg] }.uniq.length
    assert_operator pairs, :>, 90, 'a figure and an egg do not go together (112 pairs there are)'

    store = born
    id = LOOKS.figure(birth_of(store), 'animal')
    assert_equal ['starter', LOOKS.parts(birth_of(store), 'animal', 'hatchling')[:flat]], at_level(5) { store.art_get }.values_at(:shown, :svg)
    store.accept_profile(proposal: store.propose_profile(fields: PROFILE.merge('kind' => 'insect', 'kind_label' => 'Ladybug'))[:proposal])
    refute_equal id, LOOKS.figure(birth_of(store), 'insect')
    assert_equal LOOKS.parts(birth_of(store), 'insect', 'hatchling')[:flat], at_level(5) { store.art_get }[:svg], 'another kind, a figure of that kind'
    store.accept_profile(proposal: store.propose_profile(fields: PROFILE.merge('kind' => 'other', 'kind_label' => 'Teapot'))[:proposal])
    assert_equal ['egg', 'kind_without_starter'], page(store, 5).values_at('shown', 'egg_reason')
  end

  # Property: every name the material lists, in both languages, and every plain
  # word of a figure leads to that figure and no other.
  def test_every_listed_name_and_word_leads_to_its_figure
    catalogue['figures'].each do |id, entry|
      (entry['name'].values + entry['words']).each do |word|
        assert_equal entry['name'], LOOKS.name_for('kind' => id[LOOKS::FIGURE_ID, 1], 'kind_label' => word), "#{id}: #{word}"
        assert_operator word.bytesize, :<=, 80, 'it fits kind_label'
      end
    end
    assert_equal kinds.sort, LOOKS.names.keys.sort
    assert_equal 128, LOOKS.names.values.sum(&:length)
  end

  # Property: a word counts where it ends in a label, in either kana, and the
  # longest one wins. Mutations: any place a word stands; the first word found
  # instead of the longest; compare without folding.
  def test_a_label_names_a_figure_by_the_word_in_it
    says = ->(kind, label) { LOOKS.name_for('kind' => kind, 'kind_label' => label)&.fetch('en') }
    { '白いうさぎ' => 'lop-eared rabbit', 'ウサギの子' => 'lop-eared rabbit', 'ｳｻｷﾞちゃん' => 'lop-eared rabbit', 'White Rabbits' => 'lop-eared rabbit',
      'うさぎっぽい子' => 'lop-eared rabbit', 'ハリネズミ' => 'hedgehog', 'ねずみ' => 'hamster', 'シロクマ' => 'bear cub', 'こいぬ' => 'shiba puppy',
      'カメレオン' => nil, 'カモノハシ' => nil, 'クマノミ' => nil, 'アライグマ' => nil, 'bearded dragon' => nil, 'ねこ' => nil, '' => nil }
      .each { |label, name| name.nil? ? assert_nil(says.call('animal', label), label) : assert_equal(name, says.call('animal', label), label) }
    assert_nil says.call('insect', 'うさぎ'), 'a word of another kind names nothing'
    assert_nil says.call('plant', 'しいたけ')
    [nil, 7, "\xFF".dup.force_encoding('UTF-8')].each { |label| assert_nil says.call('animal', label) }
  end

  # Property: the figure a new Kairomone hatches as is the one its draft names,
  # whatever its value; a new word in the profile changes it as a new kind does;
  # a drawing leaves it beside. Mutations: ignore kind_label; leave the name out
  # of the draft, the answer or the block.
  def test_the_figure_that_hatches_is_the_one_the_owner_approved
    rabbit = PROFILE.merge('kind_label' => '白いうさぎ', 'name' => 'Yuki')
    draft = tool('Create', { 'command' => 'propose', 'kairomone' => 'yuki', 'profile' => rabbit })
    name = { 'ja' => '垂れ耳ウサギ', 'en' => 'lop-eared rabbit' }
    assert_equal [name, name], [draft['figure'], tool('Create', { 'command' => 'drafts' })['waiting']['figure']]
    refute_includes draft['note'], 'borrowed'
    values(5).each_with_index do |value, i|
      store = born("yuki#{i}", value: value, profile: rabbit)
      assert_equal %w[垂れ耳ウサギ true], page(store, 5)['layers'].values_at('name', 'named').map(&:to_s)
    end
    store = Kairomone::Instance.new(host_root: @host, kairomone: 'yuki0')
    before = at_level(5) { store.art_get }[:svg]
    store.accept_profile(proposal: store.propose_profile(fields: rabbit.merge('kind_label' => 'カエル'))[:proposal])
    refute_equal before, at_level(5) { store.art_get }[:svg]
    assert_equal ['アマガエル', true], page(store, 5)['layers'].values_at('name', 'named')

    lost = tool('Create', { 'command' => 'propose', 'kairomone' => 'neko', 'profile' => PROFILE.merge('kind_label' => 'ねこ') })
    assert_equal [true, nil], [lost.key?('figure'), lost['figure']]
    assert_includes lost['note'], 'borrowed by chance, until the first accepted drawing: tell the owner'
    other = tool('Create', { 'command' => 'propose', 'kairomone' => 'pot', 'profile' => PROFILE.merge('kind' => 'other', 'kind_label' => 'Teapot') })
    refute_includes other['note'], 'borrowed', 'a kind without figures borrows none'
  end

  # Property: several figures under one word are left to the value, a dropped or
  # later one is named by nobody. Mutations: take the first; look for the word
  # among all figures.
  def test_figures_named_alike_are_left_to_the_value_and_a_dropped_one_is_not_named
    births = values(60).map { |value| birth(value: value) }
    twice = catalogue
    twice['figures']['animal_koala']['words'] << 'うさぎ'
    with_catalogue(twice) do
      found = births.map { |b| LOOKS.figure(b, 'animal', 'うさぎ') }
      assert_equal %w[animal_koala animal_rabbit], found.uniq.sort
      assert_equal found, births.map { |b| LOOKS.figure(b, 'animal', 'うさぎ') }, 'the same at every read'
    end
    # The draft of such a label says that no figure is named; the page then says that the one it has is borrowed
    # (2026-12-24: it said that the word had chosen it). Two words of one length do the same in the shipped catalogue.
    label = 'カエル・ウサギ'
    assert_nil LOOKS.name_for('kind' => 'animal', 'kind_label' => label)
    parts = births.map { |b| LOOKS.parts(b, 'animal', 'hatchling', label: label) }
    assert_equal [%w[アマガエル 垂れ耳ウサギ], [false]], [parts.map { |made| made[:entry]['name']['ja'] }.uniq.sort, parts.map { |made| made[:named] }.uniq]
    assert_equal [true, false], %w[ウサギ ねこ].map { |word| LOOKS.parts(births.first, 'animal', 'hatchling', label: word)[:named] }, 'one word names one, another none'
    with_catalogue(catalogue.merge('dropped' => %w[animal_rabbit])) do
      assert_nil LOOKS.name_for('kind' => 'animal', 'kind_label' => 'うさぎ')
      assert_equal births.map { |b| LOOKS.figure(b, 'animal') }, births.map { |b| LOOKS.figure(b, 'animal', 'うさぎ') }
      refute_includes LOOKS.names['animal'].map { |n| n['en'] }, 'lop-eared rabbit'
    end
  end

  # Property: whoever drafts a profile is given the names while the library is
  # in use for the one it is for, and told what another word means. Mutation:
  # give the names to one born without the library.
  def test_the_material_lists_the_figures_there_are
    host = tool('Profile', { 'command' => 'material' })
    own = tool('Profile', { 'command' => 'material', 'kairomone' => born.listing_id })
    [host, own].each do |material|
      assert_includes material['figures']['animal'], { 'ja' => '垂れ耳ウサギ', 'en' => 'lop-eared rabbit' }
      assert_includes material['note'], 'take the kind_label from this list'
    end
    classic = classic_births { create('old') }
    without = tool('Profile', { 'command' => 'material', 'kairomone' => classic.listing_id })
    refute without.key?('figures')
    refute_includes without['note'], 'figures lists'
    with_catalogue(catalogue.merge('draw' => false)) do
      refute tool('Profile', { 'command' => 'material' }).key?('figures')
      assert tool('Profile', { 'command' => 'material', 'kairomone' => 'momo' }).key?('figures'), 'one who has a figure keeps it'
      draft = tool('Create', { 'command' => 'propose', 'kairomone' => 'late', 'profile' => PROFILE.merge('kind_label' => 'ねこ') })
      assert_equal [nil, false], [draft['figure'], draft['note'].include?('borrowed')]
    end
  end

  # Property: what an individual shows is its stage, with a normal face, and the
  # flat image is the layers joined, whatever the stage; its moving part turns
  # about the catalogue's point. Mutations: a flat image of the first stage
  # only; a layer left out of one of the two; the point's numbers exchanged.
  def test_the_flat_image_and_the_layers_are_the_same_figure_at_every_stage
    store = born
    id = LOOKS.figure(birth_of(store), 'animal')
    entry = catalogue['figures'][id]
    point = entry['pivot'].map { |n| (n / 4.0).round * 2 }
    refute_equal point[0], point[1], 'fixture: a point whose two numbers cannot change places unseen'
    seen = STAGES.map do |stage, level|
      art = page(store, level)
      block = art['layers']
      assert_equal 'starter', art['shown']
      assert_equal point, block['pivot'], 'the point the catalogue names, in even hundredths of a frame of 200'
      # Changed 2026-12-24: the block says the figure's name and whether the profile's word chose it.
      assert_equal %w[faces kind name named pivot stack wear], block.keys.sort, 'no profession, so nothing worn'
      assert_equal [entry['name']['ja'], false], block.values_at('name', 'named'), 'a fox is none of them'
      assert_equal LOOKS::FACES, block['faces'].keys
      back = catalogue['figures'][id]['z'] == 'back'
      expected = ['ground', *(%w[legend legend_back] if stage == 'legend'), *('wiggle' if back), 'body', 'paw', *('wiggle' unless back),
                  *('young' if level >= 20), *('adult' if level >= 100), *('legend_front' if stage == 'legend')]
      assert_equal expected, roles(block), stage
      assert_equal %w[still] + (stage == 'legend' ? %w[still] : []), block['stack'].map { |i| i['group'] }.select { |g| g == 'still' }
      flat = svg_of(art['data_uri'])
      block['stack'].each { |item| assert_includes flat, inside(svg_of(item['data_uri'])), "#{stage}: #{item['role']}" }
      LOOKS::FACES.each { |face| assert_equal face == 'normal', flat.include?(inside(svg_of(block['faces'][face]))), face }
      assert_equal flat, at_level(level) { store.status_public['drawing'] }.then { |d| svg_of(d['data_uri']) }, 'a friend is shown the same'
      assert_equal flat, at_level(level) { store.art_material }[:starter][:svg], 'and the composer'
      flat
    end
    assert_equal 4, seen.uniq.length, 'each stage looks different'
  end

  def inside(text) = text.strip.delete_prefix(LOOKS::ROOT).delete_suffix('</svg>').gsub(%r{<(title|desc)>.*?</\1>}m, '')

  # Property: an ornament of the owner's stands where the catalogue says that
  # figure's head or neck is. Mutations: the place it has on the starters; the
  # hand; the head's place for the neck.
  def test_an_ornament_stands_at_the_figures_own_head_and_neck
    store = born
    entry = catalogue['figures'][LOOKS.figure(birth_of(store), 'animal')]
    wear = page(store, 5)['layers']['wear']
    assert_equal ART::WEAR.transform_values(&:sort), wear.transform_values { |items| items.keys.sort }
    { 'head' => [72, 88], 'neck' => [100, 139.6] }.each do |slot, from|
      refute_equal from, entry[slot], 'fixture: this figure\'s is not where the starters have it'
      by = entry[slot].zip(from).map { |a, b| (a - b).round(2).to_f }
      wear[slot].each do |name, uri|
        moved = svg_of(uri)[/<g transform="translate\(([-0-9. ]+)\)">/, 1].split.map(&:to_f)
        assert_equal by, moved, "#{slot}: #{name}"
        shipped = File.read(File.join(STARTERS, 'shared', 'wear', "#{slot}-#{name}.svg"), encoding: 'UTF-8')
        assert_includes svg_of(uri), inside(shipped), "#{slot}: #{name}"
      end
    end
  end

  # Property: a picture that cannot be given out shows the classic one, and the
  # flat image and the layers say so together; a face not shown now counts, a
  # part of a later stage does not; a failing item is only left out. Mutations:
  # read the flat image and the layers apart; skip the check for one of them.
  def test_a_failed_file_is_classic_everywhere
    # A value whose egg is one of the further looks, not its pattern's own.
    store = born(value: values(20).find { |value| LOOKS.egg(birth(value: value, pattern: 'p01')) })
    id = LOOKS.figure(birth_of(store), 'animal')
    classic = [ART.data_uri(ART.starter('animal')), JSON.parse(JSON.generate(ART.starter_layers('animal', 'hatchling')))]
    good = page(store, 5).values_at('data_uri', 'layers')
    refute_equal classic.first, good.first
    dir = library_copy(figure: id)
    with_library(dir) do
      assert_equal good, page(store, 5).values_at('data_uri', 'layers'), 'fixture: the copy shows the same'
      %w[body face_sad ground].each do |role|
        path = File.join(dir, 'figures', id, "#{role}.svg")
        text = File.read(path)
        broken(text).each do |name, bad|
          bad ? File.write(path, bad) : File.delete(path)
          assert_equal classic, page(store, 5).values_at('data_uri', 'layers'), "#{role}: #{name}"
          assert_equal ART.starter('animal'), at_level(5) { store.art_get }[:svg], "#{role}: #{name}"
        end
        File.write(path, text)
        assert_equal good, page(store, 5).values_at('data_uri', 'layers'), 'read again, nothing remembered'
      end
      File.write(File.join(dir, 'figures', id, 'adult.svg'), '<svg/>')
      assert_equal good, page(store, 5).values_at('data_uri', 'layers'), 'a part of a later stage does not count yet'
      assert_equal classic.first, page(store, 100)['data_uri']

      # Its egg: the look it has fails, the pattern's own egg is shown.
      look = catalogue['eggs']['p01'].find { |egg| library_file('eggs', "#{egg}.svg") == store.art_get[:svg] } or flunk 'fixture: this value has a further look'
      path = File.join(dir, 'eggs', "#{look}.svg")
      text = File.read(path)
      broken(text).each do |name, bad|
        bad ? File.write(path, bad) : File.delete(path)
        assert_equal ['egg', egg_of('p01')], store.art_get.values_at(:shown, :svg), name
      end

      # An item: the figure stays, without it.
      parts = -> { LOOKS.parts(birth_of(store), 'animal', 'hatchling', focus: %w[botany], stance: 'creative') }
      assert_equal [true, 'head'], [parts.call[:stack].map(&:first).include?('held'), parts.call[:outfit].first]
      File.write(File.join(dir, 'items/watering_can.svg'), '<svg/>')
      File.delete(File.join(dir, 'items/beret.svg'))
      assert_equal [false, nil], [parts.call[:stack].map(&:first).include?('held'), parts.call[:outfit]]
    end
    with_library('/nowhere') { assert_equal classic, page(store, 5).values_at('data_uri', 'layers'), 'no library in the package' }
  end

  def broken(text)
    { 'a script' => text.sub('</svg>', '<script>1</script></svg>'), 'too large' => text.sub('</svg>', "<g>#{' ' * ART::LAYER_MAX}</g></svg>"),
      'another frame' => text.sub(/viewBox="[^"]*"/, 'viewBox="0 0 100 100"'), 'an attribute on the frame' => text.sub('<svg ', '<svg fill="#000000" '),
      'absent' => nil }.reject { |name, _| name == 'an attribute on the frame' && text.include?('120 140') }
  end

  # Property: the catalogue is taken whole or not at all. Everyone living shows
  # the classic pictures while it is unusable, and nobody is born meanwhile: a
  # birth is written once, and would go without the library for good.
  # Mutations: skip one of the checks; a creation that goes on without looks.
  def test_an_unusable_catalogue_is_classic_and_stops_a_creation
    store = born
    doc = catalogue
    bear = doc['figures']['animal_bear']
    cases = {
      'another schema' => doc.merge('schema_version' => 2), 'an unknown key' => doc.merge('extra' => 1), 'no dropped' => doc.except('dropped'),
      'a draw that is not true or false' => doc.merge('draw' => 'yes'), 'version 0' => doc.merge('version' => 0),
      'dropped as one word' => doc.merge('dropped' => 'animal_bear'),
      'a figure of no kind' => doc.merge('figures' => doc['figures'].merge('dragon_red' => bear)),
      'a path as a figure' => doc.merge('figures' => doc['figures'].merge('animal_../x' => bear)),
      'a point outside the frame' => doc.merge('figures' => doc['figures'].merge('animal_bear' => bear.merge('hand' => [42, 301]))),
      'a turning point at the edge' => doc.merge('figures' => doc['figures'].merge('animal_bear' => bear.merge('pivot' => [5, 100]))),
      'a point of one number' => doc.merge('figures' => doc['figures'].merge('animal_bear' => bear.merge('neck' => [42]))),
      'an unknown z' => doc.merge('figures' => doc['figures'].merge('animal_bear' => bear.merge('z' => 'middle'))),
      'a picture later than the catalogue' => doc.merge('figures' => doc['figures'].merge('animal_bear' => bear.merge('since' => 2))),
      'an item without a use' => doc.merge('items' => doc['items'].merge('ball' => { 'place' => 'hand' })),
      'a worn item without a known stance' => doc.merge('items' => doc['items'].merge('beret' => { 'place' => 'head', 'stance' => 'sleepy' })),
      'a figure without a name' => doc.merge('figures' => doc['figures'].merge('animal_bear' => bear.except('name'))),
      'a name in one language' => doc.merge('figures' => doc['figures'].merge('animal_bear' => bear.merge('name' => { 'ja' => 'くま' }))),
      'a name with markup' => doc.merge('figures' => doc['figures'].merge('animal_bear' => bear.merge('name' => { 'ja' => '<b>', 'en' => 'bear' }))),
      'a figure without words' => doc.merge('figures' => doc['figures'].merge('animal_bear' => bear.merge('words' => []))),
      'a word no label can match' => doc.merge('figures' => doc['figures'].merge('animal_bear' => bear.merge('words' => %w[クマ]))),
      'an egg of another pattern' => doc.merge('eggs' => doc['eggs'].merge('p01' => %w[p02_1]))
    }
    dir = library_copy
    path = File.join(dir, 'catalogue.json')
    with_library(dir) do
      cases.transform_values { |c| JSON.generate(c) }.merge('not JSON' => '{', 'too large' => JSON.generate(doc) + (' ' * LOOKS::CATALOGUE_MAX)).each do |name, text|
        File.write(path, text)
        assert_nil LOOKS.catalogue, name
        assert_equal ART.starter('animal'), at_level(5) { store.art_get }[:svg], name
        error = assert_raises(Kairomone::Error, name) { create('later') }
        assert_match(/nothing was made/, error.message)
      end
      assert_equal %w[momo], listing, 'nobody was made meanwhile'
      File.write(path, JSON.generate(doc))
      assert_equal 1, birth_of(create('later'))['looks'], 'and the next creation goes on'
    end
    with_library('/nowhere') { refute birth_of(create('bare')).key?('looks'), 'a package without the library makes births as 0.10.0 did' }
  end

  # Property: leaving a picture out changes those who had it and nobody else.
  # Mutation: choose by the place in the list instead of by the ID.
  def test_dropping_changes_only_its_holders
    births = values(400).map { |value| birth(value: value) }
    before = births.map { |b| [LOOKS.figure(b, 'animal'), LOOKS.egg(b)] }
    gone = catalogue.merge('dropped' => %w[animal_bear egg_p04_2 item_watering_can no_such_picture])
    with_catalogue(gone) do
      after = births.map { |b| [LOOKS.figure(b, 'animal'), LOOKS.egg(b)] }
      egg = library_file('eggs/p04_2.svg')
      assert_operator before.count { |figure, _egg| figure == 'animal_bear' }, :>, 0, 'fixture: some had it'
      before.zip(after).each do |was, is|
        was.first == 'animal_bear' ? refute_equal('animal_bear', is.first) : assert_equal(was.first, is.first)
        was.last == egg ? refute_equal(egg, is.last) : assert(was.last == is.last)
      end
      assert_nil LOOKS.item_for(%w[botany], birth), 'a dropped item is held by nobody'
      assert_equal 'potted_sprout', LOOKS.item_for(%w[botany ecology], birth), 'the next subject of the focus speaks then'
    end
    with_catalogue(catalogue.merge('dropped' => catalogue['figures'].keys.grep(/\Aanimal_/))) do
      assert_nil LOOKS.parts(birth, 'animal', 'adult')
      assert_equal ART.starter('animal'), at_level(5) { born.art_get }[:svg], 'a kind with none left shows its starter'
    end
  end

  # Property: a picture added later goes to those born after it, and the others
  # keep theirs. Mutation: offer every picture to every birth.
  def test_a_later_picture_changes_no_older_birth
    doc = catalogue
    later = doc.merge('version' => 2, 'figures' => doc['figures'].merge('animal_bear' => doc['figures']['animal_bear'].merge('since' => 2)),
                      'eggs' => doc['eggs'].merge('p04' => doc['eggs']['p04'].take(5) + [{ 'id' => 'p04_6', 'since' => 2 }]),
                      'items' => doc['items'].merge('ladle' => doc['items']['ladle'].merge('since' => 2)))
    sixth = library_file('eggs/p04_6.svg')
    with_catalogue(later) do
      old, new = [1, 2].map { |looks| values(300).map { |value| birth(value: value, looks: looks) } }
      refute_includes old.map { |b| LOOKS.figure(b, 'animal') }, 'animal_bear'
      assert_includes new.map { |b| LOOKS.figure(b, 'animal') }, 'animal_bear'
      refute_includes old.map { |b| LOOKS.egg(b) }, sixth
      assert_includes new.map { |b| LOOKS.egg(b) }, sixth
      assert_equal [nil, 'ladle'], [old, new].map { |list| LOOKS.item_for(%w[cooking], list.first) }
      assert_equal 2, birth_of(create)['looks'], 'a birth records the version it was born with'
    end
  end

  # Property: with the one switch off, a birth is 0.10.0's; those who have a
  # figure keep it. Mutation: read the switch when a figure is shown.
  def test_draw_false_makes_0_10_0_births_and_takes_nothing_away
    store = born
    flat = at_level(20) { store.art_get }[:svg]
    with_catalogue(catalogue.merge('draw' => false)) do
      classic = born('late')
      assert_equal %w[type pattern odds odds_version value], birth_of(classic).keys
      assert_equal [ART::EGG == classic.art_get[:svg], egg_of('p01')], [false, classic.art_get[:svg]]
      assert_equal ART.starter('animal'), at_level(20) { classic.art_get }[:svg]
      assert_equal flat, at_level(20) { store.art_get }[:svg]
    end
    [0, -1, '1', 1.0, true, nil].each { |looks| assert_nil LOOKS.figure(birth.merge('looks' => looks), 'animal'), looks.inspect }
  end

  # Property: the look travels with the ledger: a retried creation, a twin and
  # a restore on the same host show the same egg and figure. An exchanged or a
  # fused individual has no birth and is shown the classic ones (egg lottery,
  # I1). Mutation: keep the look outside the birth.
  def test_a_retry_a_restore_and_a_twin_keep_the_look
    store = born
    shown = ->(s) { [s.art_get[:svg], at_level(100) { s.art_get }[:svg]] }
    first = shown.call(store)
    backup = store.create_backup
    assert_equal first, shown.call(create), 'a retried creation'
    store.restore_backup(file: backup[:file], target_id: 'twin')
    assert_equal first, shown.call(Kairomone::Instance.new(host_root: @host, kairomone: 'twin'))
    FileUtils.mkdir_p(File.join(@host, 'kairomone-inbox'))
    FileUtils.cp(File.join(store.root, 'backups', backup[:file]), File.join(@host, 'kairomone-inbox'))
    store.restore_new(file: backup[:file], identity: 'momo', target_id: 'copy')
    assert_equal first, shown.call(Kairomone::Instance.new(host_root: @host, kairomone: 'copy'))
  end

  # -- what is told -------------------------------------------------------------

  # Property: while the egg is shown, nothing of the figure it will hatch into
  # leaves, on the page, the tool or the snapshot. Mutation: give the layers
  # with the egg.
  def test_the_egg_payload_holds_no_figure
    store = born
    payload = JSON.parse(JSON.generate(Kairomone::Console::View.payload(@host, 'momo')))
    art = payload.dig('waiting', 'art')
    assert_equal ['egg', nil], art.values_at('shown', 'layers')
    assert_equal ART.data_uri(store.art_get[:svg]), art['data_uri']
    assert_nil store.art_material[:starter]
    text = JSON.generate([payload, store.status_public, store.art_get, store.art_material])
    %w[faces pivot outfit animal_].each { |word| refute_includes text, word }
  end

  # Property: no surface, tool result or shipped text names the value, a further
  # egg's ID or the field that holds the version; the library's list itself says
  # nothing of the odds. Mutation: add the birth to the status.
  def test_no_surface_names_the_value_or_an_egg_look
    store = born(roll: roll_for('animal', 'p09'))
    results = [5, 100].map { |level| at_level(level) { [Kairomone::Console::View.payload(@host, 'momo'), store.status_public, store.status, store.art_get, store.art_material] } }
    results << [Kairomone::Console::View.payload(@host, 'momo'), store.status_public, store.status, store.art_get, tool('Status', { 'kairomone' => 'momo' })]
    text = JSON.generate(results)
    opened = text.scan(%r{base64,([A-Za-z0-9+/]+=*)}).map { |(data)| Base64.decode64(data).force_encoding(Encoding::UTF_8) }.join
    shipped = %w[plugin/SKILL.md knowledge/kairomone_guide/kairomone_guide.md assets/status.html assets/console.html assets/README.md].map { |f| File.read(File.join(PACKAGE, f)) }.join
    [text, opened, shipped].each do |given|
      refute_includes given, VALUE
      refute_match(/(?<![A-Za-z0-9_])p\d\d_\d/, given)
      refute_includes given, BIRTH::TYPE
      refute_match(/"looks"/, given)
    end
    refute_match(/odds|rare|percent/i, library_file('catalogue.json'))
  end

  # Property: a look changes which pictures are shown and nothing else: two
  # individuals alike but for their values, one of them born without the
  # library, give the same answers everywhere once the pictures are set aside.
  # Mutation: a point, an offer or a text that follows the figure.
  def test_a_look_changes_pictures_only
    clock = Time.method(:now) # held still: a second that passes between two of them is no difference
    Time.define_singleton_method(:now) { Time.at(1_798_000_000) }
    results = [[VALUE, false], ['a' * 64, false], ['b' * 64, true]].map do |value, classic|
      (@extra_dirs ||= []) << @host
      fresh_host
      store = classic ? classic_births { born(value: value) } : born(value: value)
      grow_exactly(store, 10)
      offer = store.offer_professions(candidates: candidates('Craft'))
      store.choose_profession(offer: offer[:offer], index: 0)
      given = { 'status' => store.status, 'public' => store.status_public, 'art' => store.art_get, 'material' => store.art_material,
                'profession' => store.profession_status, 'page' => Kairomone::Console::View.payload(@host, 'momo'), 'offer' => offer }
      without_pictures(JSON.parse(JSON.generate(given)))
    end
    assert_equal results[0], results[1]
    assert_equal results[0], results[2]
    assert_equal 10, results[0].dig('status', 'progression', 'level')
  ensure
    Time.define_singleton_method(:now, clock) if clock
  end

  def without_pictures(value)
    aside = %w[svg data_uri layers generated_at latest_hash ledger_head chosen_at offered_at at offer sha256 entry_id id digest]
    case value
    when Hash then value.each_with_object({}) { |(k, v), h| h[k] = without_pictures(v) unless aside.include?(k) }
    when Array then value.map { |v| without_pictures(v) }
    when String then value.gsub(@host, '<host>').gsub(File.realpath(@host), '<host>')
    else value
    end
  end

  # -- items, and the figure beside a drawing --------------------------------------

  # Property: the item in the hand is that of the first subject of the focus of
  # the profession in force that has one, the one worn is its stance's; without
  # a profession there is neither; a subject the vocabulary has retired speaks
  # through its successor. Each lies at the figure's own hand, head or neck.
  # Mutations: any subject of the focus; the item of a profession that is only
  # offered; what is worn placed at the hand.
  def test_items_follow_the_focus_and_the_stance_of_the_profession_in_force
    store = born
    grow_exactly(store, 10)
    refute_includes roles(page(store, 10)['layers']), 'held'
    offer = store.offer_professions(candidates: candidates('Craft'))
    refute_includes roles(page(store, 10)['layers']), 'held', 'an offer is not a profession'
    store.choose_profession(offer: offer[:offer], index: 0)
    block = page(store, 10)['layers']
    entry = catalogue['figures'][LOOKS.figure(birth_of(store), 'animal')]
    held = svg_of(block['stack'].find { |i| i['role'] == 'held' }['data_uri'])
    assert_equal roles(block).index('paw') - 1, roles(block).index('held'), 'under the paw'
    assert_includes held, inside(library_file('items/potted_sprout.svg')), 'ecology comes first in its focus'
    assert_includes held, "translate(#{entry['hand'][0] - 100} #{entry['hand'][1] - 100})"
    assert_equal 'neck', block.dig('outfit', 'slot')
    assert_includes svg_of(block.dig('outfit', 'data_uri')), inside(library_file('items/neckerchief.svg')), 'practical'
    refute_equal entry['hand'], entry['neck'], 'fixture'
    assert_includes svg_of(block.dig('outfit', 'data_uri')), "translate(#{entry['neck'][0] - 100} #{entry['neck'][1] - 100})", 'on the neck'
    [held, svg_of(block.dig('outfit', 'data_uri'))].each { |item| assert_includes svg_of(page(store, 10)['data_uri']), inside(item), 'on the flat image too' }

    assert_nil LOOKS.item_for([], birth)
    assert_nil LOOKS.item_for(%w[no_such_subject], birth)
    assert_equal 'lute', LOOKS.item_for(%w[no_such_subject music], birth)
    assert_equal [nil, nil], [LOOKS.item_for(%w[music], birth(looks: nil)), LOOKS.worn_for('creative', birth(looks: nil))]
    subject_id = Kairomone::Vocabulary.method(:subject_id)
    begin
      Kairomone::Vocabulary.define_singleton_method(:subject_id) { |id| id == 'song' ? 'music' : subject_id.call(id) }
      assert_equal 'lute', LOOKS.item_for(%w[song], birth), 'a retired subject'
    ensure
      Kairomone::Vocabulary.define_singleton_method(:subject_id, subject_id)
    end
  end

  # Property: beside an accepted drawing the layers stay for one born with the
  # library, and for nobody else; what is shown, given out and sent is still
  # the drawing. Mutation: the layers for every individual with a drawing.
  def test_a_drawing_keeps_the_layers_for_library_births_only
    [born, classic_births { born('plain') }].each_with_index do |store, i|
      layers = page(store, 20)['layers']
      drawn = ART::EGG.sub('Kairomone egg', 'Mine')
      store.accept_art(proposal: store.propose_art(svg: drawn, form: FORM)[:proposal])
      art = page(store, 20)
      assert_equal ['drawing', ART.data_uri(drawn)], art.values_at('shown', 'data_uri')
      i.zero? ? assert_equal(layers, art['layers']) : assert_nil(art['layers'])
      assert_equal({ 'shown' => 'drawing', 'data_uri' => ART.data_uri(drawn) }, at_level(20) { store.status_public['drawing'] }.slice('shown', 'data_uri'))
      assert_nil at_level(20) { store.art_material }[:starter]
      assert_nil page(store, 1)['layers'], 'at the egg stage there is no figure to offer'
    end
  end

  # Property: a friend is given one flat image, never the layers, faces or
  # items as parts. Mutation: put the block of the page into the snapshot.
  def test_the_snapshot_carries_one_flat_image
    store = born
    grow_exactly(store, 10)
    store.choose_profession(offer: store.offer_professions(candidates: candidates('Craft'))[:offer], index: 0)
    snap = JSON.parse(JSON.generate(store.status_public))
    assert_equal %w[data_uri shown], snap['drawing'].keys.sort
    keys = ->(v) { v.is_a?(Hash) ? v.keys + v.values.flat_map(&keys) : v.is_a?(Array) ? v.flat_map(&keys) : [] }
    assert_empty keys.call(snap) & %w[layers faces outfit pivot stack wear]
    assert_operator snap['drawing']['data_uri'].bytesize, :<=, 36 * 1024
    html = File.read(store.status(render_html: true)[:html_path])
    page(store, 10)['layers']['faces'].each_value { |uri| refute_includes html, uri }
    assert_includes html, snap['drawing']['data_uri']
  end
end
