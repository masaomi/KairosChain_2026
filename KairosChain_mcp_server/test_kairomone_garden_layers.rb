# frozen_string_literal: true

# Kairomone garden page, the starter layers of decision 甲 (design
# log/kairomone_garden_20261123/garden_page_design_20261125.md §5, §7, §9.3):
#
#   - the layer files and their manifest: every file passes the art check, is
#     public-safe text, keeps the frame and the layer limit, and carries ids
#     and titles that name only its kind and role;
#   - the split of each flat starter into ground, body and wiggle is lossless;
#   - Art.starter_layers is all or nothing, fails closed on every malformed
#     input, stacks the parts by place, z and stage, and caches nothing;
#   - the console payload carries layers only while the starter is shown and
#     egg_reason only while the egg is, with the real reason; the snapshot
#     carries neither.
#
# Written from the design memo, not from the code it judges. All data is
# synthetic and confined to temporary hosts and directories.
$LOAD_PATH.unshift File.expand_path('lib', __dir__)
$LOAD_PATH.unshift File.expand_path('templates/skillsets/kairomone/lib', __dir__)
$LOAD_PATH.unshift File.expand_path('templates/skillsets/kairomone', __dir__)

require 'minitest/autorun'
require 'tmpdir'
require 'fileutils'
require 'json'
require 'rexml/document'
require_relative 'templates/skillsets/kairomone/test/support_09'
require 'kairomone/console'

class KairomoneGardenLayersTest < Minitest::Test
  include Kairomone09Support

  STARTERS = File.expand_path('templates/skillsets/kairomone/templates/starters', __dir__)
  MANIFEST = File.join(STARTERS, 'layers.json')
  WEAR_ITEMS = %w[head-flower head-star neck-bow neck-bell].freeze
  STAGES = %w[egg hatchling young adult legend].freeze
  # §5.4, the manifest data: the moving part's z, the place of young and adult, and whether head wear fits.
  PER_KIND = {
    'animal' => ['back', 'wiggle', 'front', true], 'plant' => ['front', 'wiggle', 'wiggle', false],
    'insect' => ['back', 'back', 'wiggle', true], 'human' => ['front', 'wiggle', 'front', false],
    'imaginary' => ['front', 'back', 'back', true], 'stone' => ['front', 'wiggle', 'front', true],
    'angel' => ['back', 'wiggle', 'wiggle', true], 'monster' => ['back', 'back', 'back', false]
  }.freeze

  def shipped_kinds = Kairomone::Vocabulary.characters.map { |k| k['kind'] }
  def manifest = JSON.parse(File.read(MANIFEST))
  def norm(result) = result && JSON.parse(JSON.generate(result))
  def layers(kind, stage, dir) = norm(Kairomone::Art.starter_layers(kind, stage, dir: dir))
  def roles(block) = block.fetch('stack').map { |item| [item.fetch('role'), item.fetch('group')] }
  def offered(block) = (block['wear'] || {}).flat_map { |slot, items| (items || {}).keys.map { |item| "#{slot}-#{item}" } }.sort

  # Every layer file the manifest names, with the role it plays and the id prefix its rule asks for.
  def named_files
    data = manifest
    files = data['kinds'].flat_map do |kind, entry|
      roles = %w[ground body wiggle] + %w[young adult].select { |r| entry.key?(r) }
      roles.map { |role| [File.join(kind, "#{role}.svg"), "#{kind} #{role}", "#{kind}_#{role}_"] }
    end
    files << ['shared/legend.svg', 'shared legend', 'shared_legend_'] if data['legend'] == true
    data['kinds'].values.flat_map { |e| e['wear'] }.uniq.sort.each do |item|
      slot, name = item.split('-', 2)
      files << ["shared/wear/#{item}.svg", "wear #{slot} #{name}", "wear_#{slot}_#{name}_"]
    end
    files
  end

  # --- assets -----------------------------------------------------------------

  def test_every_shipped_kind_has_a_manifest_entry_as_the_design_lists_it
    data = manifest
    assert_equal [1, true], data.values_at('schema_version', 'legend')
    assert_equal %w[kinds legend schema_version], data.keys.sort
    assert_equal shipped_kinds.sort, data['kinds'].keys.sort
    data['kinds'].each do |kind, entry|
      z, young, adult, head = PER_KIND.fetch(kind)
      assert_equal [{ 'z' => z }, young, adult], entry.values_at('wiggle', 'young', 'adult'), kind
      assert_equal WEAR_ITEMS.select { |w| head || w.start_with?('neck-') }, entry['wear'], "#{kind}: the shared items that sit well on it"
    end
    # A head item would ride the body over a moving part that sways against it (§5.1, Q12).
    %w[human monster plant].each { |kind| assert_empty data['kinds'][kind]['wear'].grep(/\Ahead-/), kind }
  end

  def test_every_named_layer_file_passes_the_checks_and_names_only_its_kind_and_role
    on_disk = Dir.glob('**/*.svg', base: STARTERS).select { |f| f.include?('/') }.sort
    named = named_files
    assert_equal on_disk, named.map(&:first).sort, 'the manifest names every layer file there is, and nothing else'
    assert_equal 45, on_disk.length
    named.each do |relative, title, prefix|
      path = File.join(STARTERS, relative)
      assert File.file?(path), relative
      text = File.read(path, encoding: 'UTF-8')
      assert_equal text, Kairomone::Art.check!(text), relative
      assert text.ascii_only?, "#{relative} is plain ASCII"
      assert_operator text.bytesize, :<=, Kairomone::Art::LAYER_MAX, "#{relative} is within the layer limit"
      assert_equal '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 200 200">', text[/<svg\b[^>]*>/], "#{relative}: the frame, with no width or height"
      assert Kairomone::Snapshot.public_text?(text, []), "#{relative} is public-safe text"
      ids = text.scan(/\sid="([^"]*)"/).flatten
      ids.each { |id| assert id.start_with?(prefix), "#{relative}: id #{id} carries the prefix #{prefix}" }
      allowed = relative == 'shared/legend.svg' ? [title, 'legend'] : [title]
      text.scan(%r{<(title|desc)>([^<]*)</\1>}).each do |tag, words|
        assert_includes allowed, words.strip, "#{relative}: its #{tag} names only its kind and role"
      end
    end
  end

  # --- the lossless split -----------------------------------------------------

  INHERITED = %w[fill fill-opacity fill-rule stroke stroke-width stroke-opacity stroke-linecap stroke-linejoin stroke-miterlimit
                 stroke-dasharray stroke-dashoffset color visibility clip-rule paint-order shape-rendering].freeze
  DRAWN = %w[path circle ellipse rect line polyline polygon].freeze
  NOT_DRAWN = %w[defs title desc linearGradient radialGradient clipPath stop].freeze

  def squeeze(value) = value.gsub(/\s+/, ' ').strip
  def own_attributes(el) = el.attributes.each_attribute.to_a.reject { |a| %w[id xmlns].include?(a.expanded_name) }.to_h { |a| [a.expanded_name, squeeze(a.value)] }
  def referenced(el, ids) = [el.name, resolved(own_attributes(el), ids).sort, el.elements.map { |c| referenced(c, ids) }]

  # url(#id) becomes the element it names, so a renamed gradient compares by what it paints.
  def resolved(attributes, ids)
    attributes.transform_values do |v|
      v.gsub(/url\(\s*#([^)\s]+)\s*\)/) { "url(#{referenced(ids.fetch(Regexp.last_match(1)), ids).inspect})" }
    end
  end

  # Every drawn element as it paints: its name, its presentation with what it inherits from its groups
  # resolved, the transforms above it in order, and each group's own non-inherited attributes.
  def leaves(text)
    root = REXML::Document.new(text).root
    ids = {}
    root.each_recursive { |e| ids[e.attributes['id']] = e if e.attributes['id'] }
    found = []
    walk = lambda do |el, inherited, transforms, groups|
      el.elements.each do |child|
        next if NOT_DRAWN.include?(child.name)

        attributes = resolved(own_attributes(child), ids)
        transform = attributes.delete('transform')
        if child.name == 'g'
          walk.call(child, inherited.merge(attributes.slice(*INHERITED)), transforms + [transform].compact,
                    groups + [attributes.except(*INHERITED).sort].reject(&:empty?))
        else
          flunk "a drawn element the comparison does not know: #{child.name}" unless DRAWN.include?(child.name)
          found << [child.name, inherited.merge(attributes).sort, transforms + [transform].compact, groups]
        end
      end
    end
    walk.call(root, {}, [], [])
    found
  end

  def test_ground_body_and_wiggle_hold_the_flat_starter_exactly_once
    shipped_kinds.each do |kind|
      flat = leaves(File.read(File.join(STARTERS, "#{kind}.svg"))).tally
      parts = %w[ground body wiggle].to_h { |role| [role, File.read(File.join(STARTERS, kind, "#{role}.svg"))] }
      split = parts.values.flat_map { |text| leaves(text) }.tally
      missing = flat.reject { |leaf, n| split[leaf] == n }.keys
      extra = split.reject { |leaf, n| flat[leaf] == n }.keys
      assert_equal [[], []], [missing, extra], "#{kind}: the leaves of ground + body + wiggle are those of #{kind}.svg"
      # The comparison can tell: one colour changed in the body is a difference.
      changed = parts['body'].sub(/fill="#([0-9a-f]{6})"/i) { %(fill="##{Regexp.last_match(1) == '000000' ? '000001' : '000000'}") }
      refute_equal flat, (leaves(parts['ground']) + leaves(changed) + leaves(parts['wiggle'])).tally, "#{kind}: a changed colour is seen"
    end
  end

  # The counts above say that nothing is missing. What is painted later covers what was painted before it, so within
  # each part the elements also stand in the order the flat starter paints them.
  def test_each_part_keeps_the_order_the_flat_starter_paints_in
    shipped_kinds.each do |kind|
      flat = leaves(File.read(File.join(STARTERS, "#{kind}.svg")))
      parts = %w[ground body wiggle].to_h { |role| [role, leaves(File.read(File.join(STARTERS, kind, "#{role}.svg")))] }
      assert_empty parts.values.map(&:uniq).flatten(1).tally.select { |_, n| n > 1 }, "#{kind}: fixture: no element is in two parts, so each names its part"
      parts.each { |role, drawn| assert_equal flat.select { |leaf| drawn.include?(leaf) }, drawn, "#{kind}: #{role} is painted in the order of #{kind}.svg" }
      # The comparison can tell: the body painted backwards is another order.
      refute_equal flat.select { |leaf| parts['body'].include?(leaf) }, parts['body'].reverse, "#{kind}: another order is seen"
    end
  end

  # --- Art.starter_layers ------------------------------------------------------

  def tiny(words, pad: 0)
    %(<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 200 200"><title>#{words}</title>) +
      (pad.positive? ? "<desc>#{'x' * pad}</desc>" : '') + %(<circle cx="100" cy="100" r="#{(words.sum % 80) + 1}" fill="#405d45"/></svg>)
  end

  def manifest_for(entry = {}, legend: true, extra: {})
    { 'schema_version' => 1, 'legend' => legend,
      'kinds' => { 'animal' => { 'wiggle' => { 'z' => 'back' }, 'young' => 'wiggle', 'adult' => 'front', 'wear' => WEAR_ITEMS.dup }.merge(entry) } }
      .merge(extra)
  end

  # A starters directory with every file a layered animal can name, the flat starter beside them.
  def build(dir, manifest = manifest_for)
    FileUtils.mkdir_p(File.join(dir, 'animal'))
    FileUtils.mkdir_p(File.join(dir, 'shared', 'wear'))
    File.write(File.join(dir, 'animal.svg'), Kairomone::Art.starter('animal'))
    %w[ground body wiggle young adult].each { |role| File.write(File.join(dir, 'animal', "#{role}.svg"), tiny("animal #{role}")) }
    File.write(File.join(dir, 'shared', 'legend.svg'), tiny('shared legend'))
    WEAR_ITEMS.each { |item| File.write(File.join(dir, 'shared', 'wear', "#{item}.svg"), tiny("wear #{item.tr('-', ' ')}")) }
    write_manifest(dir, manifest)
    dir
  end

  def write_manifest(dir, value) = File.write(File.join(dir, 'layers.json'), value.is_a?(String) ? value : JSON.generate(value))

  def test_a_valid_block_names_its_kind_its_stack_and_its_wear_as_checked_data_images
    Dir.mktmpdir do |dir|
      build(dir)
      block = layers('animal', 'hatchling', dir)
      refute_nil block
      assert_equal 'animal', block['kind']
      assert_equal [%w[ground still], %w[wiggle wiggle], %w[body sway]], roles(block)
      block['stack'].each do |item|
        assert_equal Kairomone::Art.data_uri(File.read(File.join(dir, 'animal', "#{item['role']}.svg"))), item['data_uri'], item['role']
      end
      assert_equal WEAR_ITEMS.sort, offered(block)
      assert_equal Kairomone::Art.data_uri(File.read(File.join(dir, 'shared', 'wear', 'head-flower.svg'))), block.dig('wear', 'head', 'flower')
      write_manifest(dir, manifest_for({ 'wear' => %w[neck-bell] }))
      assert_equal %w[neck-bell], offered(layers('animal', 'hatchling', dir)), 'an item the manifest leaves out is not offered'
    end
  end

  def test_nothing_is_given_for_the_egg_an_unknown_stage_or_a_name_that_is_no_kind_in_the_manifest
    Dir.mktmpdir do |dir|
      build(dir)
      refute_nil layers('animal', 'hatchling', dir), 'fixture: the directory holds a valid block'
      assert_nil layers('animal', 'egg', dir), 'the egg stage'
      assert_nil layers('animal', 'nymph', dir), 'an unknown stage'
      assert_nil layers('animal', nil, dir), 'no stage'
      assert_nil layers('plant', 'hatchling', dir), 'a shipped kind without a manifest entry'
      assert_nil layers('dragon', 'hatchling', dir), 'an unknown kind'
      ['../x', 'Animal', 'shared', '', nil, 'animal/../animal'].each { |kind| assert_nil layers(kind, 'hatchling', dir), kind.inspect }
    end
  end

  def test_a_missing_malformed_or_unknown_manifest_gives_nothing
    Dir.mktmpdir do |dir|
      build(dir)
      cases = {
        'absent' => nil, 'not JSON' => '{', 'a list' => '[]',
        'an unknown top-level key' => manifest_for(extra: { 'extra' => 1 }),
        'another schema' => manifest_for(extra: { 'schema_version' => 2 }),
        'a legend that is not true or false' => manifest_for(legend: 'yes'),
        'a pivot key' => manifest_for({ 'pivot' => [134, 150] }), 'a motion key' => manifest_for({ 'motion' => 'wag' }),
        'an unknown key in a kind' => manifest_for({ 'blink' => true }),
        'an unknown place' => manifest_for({ 'young' => 'side' }), 'an unknown z' => manifest_for({ 'wiggle' => { 'z' => 'middle' } }),
        'an unknown key under wiggle' => manifest_for({ 'wiggle' => { 'z' => 'back', 'pivot' => '67% 75%' } }),
        'an unknown wear item' => manifest_for({ 'wear' => %w[head-hat] }),
        'an unknown kind beside a valid one' => manifest_for.tap { |m| m['kinds']['dragon'] = m['kinds']['animal'] },
        'the reserved name as a kind' => manifest_for.tap { |m| m['kinds']['shared'] = m['kinds']['animal'] }
      }
      cases.each do |name, value|
        if value.nil? then File.delete(File.join(dir, 'layers.json'))
        else write_manifest(dir, value)
        end
        assert_nil layers('animal', 'hatchling', dir), name
      end
      write_manifest(dir, manifest_for)
      refute_nil layers('animal', 'hatchling', dir), 'fixture: a valid manifest again gives the block'
    end
  end

  def test_one_named_file_that_fails_means_no_block_and_a_file_not_named_at_this_stage_does_not_matter
    Dir.mktmpdir do |dir|
      build(dir)
      bad = tiny('animal body').sub('<title>', '<script>1</script><title>')
      # tiny with a desc of n letters is (its size with one letter) - 1 + n bytes.
      sized = ->(bytes) { tiny('animal body', pad: bytes - tiny('animal body', pad: 1).bytesize + 1) }
      over = sized.call(Kairomone::Art::LAYER_MAX + 1)
      exact = sized.call(Kairomone::Art::LAYER_MAX)
      assert_equal Kairomone::Art::LAYER_MAX + 1, over.bytesize, 'fixture: one byte over the layer limit'
      assert_equal Kairomone::Art::LAYER_MAX, exact.bytesize, 'fixture: exactly the layer limit'
      assert Kairomone::Art.valid?(over), 'fixture: the oversized layer passes the art check: the layer limit, not the drawing limit, refuses it'
      body = File.join(dir, 'animal', 'body.svg')
      {
        'fails the art check' => bad, 'one byte over LAYER_MAX' => over,
        'another viewBox' => tiny('animal body').sub('viewBox="0 0 200 200"', 'viewBox="0 0 100 100"')
      }.each do |name, text|
        File.write(body, text)
        assert_nil layers('animal', 'hatchling', dir), "the body #{name}"
      end
      File.write(body, exact)
      refute_nil layers('animal', 'hatchling', dir), 'a layer of exactly LAYER_MAX bytes is within the limit'
      File.delete(body)
      assert_nil layers('animal', 'hatchling', dir), 'the body is absent'
      FileUtils.mkdir(body)
      assert_nil layers('animal', 'hatchling', dir), 'the body is not a file'
      FileUtils.rmdir(body)
      File.write(body, tiny('animal body'))
      refute_nil layers('animal', 'hatchling', dir)

      neck = File.join(dir, 'shared', 'wear', 'neck-bell.svg')
      File.write(neck, bad)
      assert_nil layers('animal', 'hatchling', dir), 'a wear item counts: all or nothing'
      File.write(neck, tiny('wear neck bell'))
      write_manifest(dir, manifest_for({ 'wear' => %w[head-star] }))
      File.write(neck, bad)
      refute_nil layers('animal', 'hatchling', dir), 'a wear item this kind does not offer is not named, so it does not count'
      write_manifest(dir, manifest_for)
      File.write(neck, tiny('wear neck bell'))

      File.write(File.join(dir, 'animal', 'adult.svg'), bad)
      refute_nil layers('animal', 'young', dir), 'adult is not named before Lv 100'
      assert_nil layers('animal', 'adult', dir), 'and is at the adult stage'
      File.write(File.join(dir, 'animal', 'adult.svg'), tiny('animal adult'))
      File.write(File.join(dir, 'shared', 'legend.svg'), bad)
      refute_nil layers('animal', 'adult', dir), 'the legend ring is not named before Lv 500'
      assert_nil layers('animal', 'legend', dir), 'and is at the legend stage'
      write_manifest(dir, manifest_for(legend: false))
      refute_nil layers('animal', 'legend', dir), 'with legend false the ring is never named'
    end
  end

  def test_parts_stack_by_place_z_and_stage
    expected = lambda do |z:, young:, adult:, stage:, legend: true|
      rank = STAGES.index(stage)
      parts = { 'young' => (young if rank >= 2), 'adult' => (adult if rank >= 3) }.compact
      at = ->(place) { %w[young adult].select { |r| parts[r] == place }.map { |r| [r, place == 'wiggle' ? 'wiggle' : 'sway'] } }
      wiggle = [%w[wiggle wiggle]] + at.call('wiggle')
      [%w[ground still]] + (legend && rank >= 4 ? [%w[legend still]] : []) + at.call('back') +
        (z == 'back' ? wiggle : []) + [%w[body sway]] + (z == 'front' ? wiggle : []) + at.call('front')
    end
    Dir.mktmpdir do |dir|
      build(dir)
      %w[back front].product(%w[back front wiggle], %w[back front wiggle]).each do |z, young, adult|
        write_manifest(dir, manifest_for({ 'wiggle' => { 'z' => z }, 'young' => young, 'adult' => adult }))
        %w[hatchling young adult legend].each do |stage|
          block = layers('animal', stage, dir)
          refute_nil block, "z #{z}, young #{young}, adult #{adult} at #{stage}"
          assert_equal expected.call(z: z, young: young, adult: adult, stage: stage), roles(block), "z #{z}, young #{young}, adult #{adult} at #{stage}"
        end
      end
      # The design's own examples (§5.2): one per z, every place, at the legend stage.
      write_manifest(dir, manifest_for({ 'wiggle' => { 'z' => 'back' }, 'young' => 'wiggle', 'adult' => 'front' }))
      assert_equal [%w[ground still], %w[legend still], %w[wiggle wiggle], %w[young wiggle], %w[body sway], %w[adult sway]], roles(layers('animal', 'legend', dir))
      write_manifest(dir, manifest_for({ 'wiggle' => { 'z' => 'front' }, 'young' => 'back', 'adult' => 'wiggle' }))
      assert_equal [%w[ground still], %w[legend still], %w[young sway], %w[body sway], %w[wiggle wiggle], %w[adult wiggle]], roles(layers('animal', 'legend', dir))
      write_manifest(dir, manifest_for({ 'young' => 'back' }, legend: false))
      assert_equal expected.call(z: 'back', young: 'back', adult: 'front', stage: 'legend', legend: false), roles(layers('animal', 'legend', dir)), 'no ring with legend false'
      write_manifest(dir, manifest_for.tap { |m| m.delete('legend') })
      assert_equal expected.call(z: 'back', young: 'wiggle', adult: 'front', stage: 'legend', legend: false), roles(layers('animal', 'legend', dir)), 'no ring with legend absent'
      write_manifest(dir, manifest_for.tap { |m| m['kinds']['animal'].delete('young') })
      assert_equal [%w[ground still], %w[wiggle wiggle], %w[body sway], %w[adult sway]], roles(layers('animal', 'adult', dir)), 'a part not named is not drawn yet'
    end
  end

  def test_nothing_is_cached_a_file_changed_on_disk_is_read_again
    Dir.mktmpdir do |dir|
      build(dir)
      body = File.join(dir, 'animal', 'body.svg')
      first = layers('animal', 'hatchling', dir)['stack'].find { |i| i['role'] == 'body' }['data_uri']
      changed = tiny('animal body').sub('fill="#405d45"', 'fill="#2f4b36"')
      File.write(body, changed)
      assert_equal Kairomone::Art.data_uri(changed), layers('animal', 'hatchling', dir)['stack'].find { |i| i['role'] == 'body' }['data_uri']
      refute_equal first, Kairomone::Art.data_uri(changed)
      File.write(body, tiny('animal body').sub('<title>', '<script>1</script><title>'))
      assert_nil layers('animal', 'hatchling', dir), 'a file that fails now fails now'
      File.write(body, tiny('animal body'))
      write_manifest(dir, '{')
      assert_nil layers('animal', 'hatchling', dir), 'the manifest too is read again'
    end
  end

  # --- the console payload -------------------------------------------------------

  def view(id) = JSON.parse(JSON.generate(Kairomone::Console::View.payload(@host, id)))
  def art_of(id) = view(id).dig('waiting', 'art')
  def drawn(words) = Kairomone::Art::EGG.sub('Kairomone egg', words)

  def keys_in(value)
    case value
    when Hash then value.keys.map(&:to_s) + value.values.flat_map { |v| keys_in(v) }
    when Array then value.flat_map { |v| keys_in(v) }
    else []
    end
  end

  # Changed for the picture library: here, and where a starter cannot be given out, the individual is made as 0.10.0
  # made it (classic_births). One born with the library keeps its layers beside a drawing (test_kairomone_looks.rb).
  def test_layers_come_only_while_the_starter_is_shown
    store = classic_births { create }
    grow_exactly(store, 5)
    art = art_of('momo')
    assert_equal 'starter', art['shown']
    assert_equal Kairomone::Art.data_uri(Kairomone::Art.starter('animal')), art['data_uri'], 'the flat image is still the starter'
    block = art['layers']
    refute_nil block, 'a hatchling animal with no drawing has its layers'
    assert_equal 'animal', block['kind']
    assert_equal [%w[ground still], %w[wiggle wiggle], %w[body sway]], roles(block), 'the shipped animal: tail behind the body'
    block['stack'].each do |item|
      assert_equal Kairomone::Art.data_uri(File.read(File.join(STARTERS, 'animal', "#{item['role']}.svg"))), item['data_uri'], item['role']
    end
    assert_equal WEAR_ITEMS.sort, offered(block)
    assert_nil art['egg_reason'], 'no egg reason while the starter is shown'

    store.accept_art(proposal: store.propose_art(svg: drawn('Mine'), form: FORM)[:proposal])
    art = art_of('momo')
    assert_equal 'drawing', art['shown']
    assert_nil art['layers'], 'an accepted drawing: no layers'
    assert_nil art['egg_reason'], 'and no egg reason'
  end

  def test_the_egg_comes_with_its_real_reason
    egg = create('eggy')
    assert_equal ['egg', 'egg_stage', nil], art_of('eggy').values_at('shown', 'egg_reason', 'layers')

    unknown = create('unk', profile: PROFILE.merge('name' => 'Unk', 'kind' => 'unknown', 'kind_label' => ''))
    grow_exactly(unknown, 5)
    assert_equal ['egg', 'kind_unknown', nil], art_of('unk').values_at('shown', 'egg_reason', 'layers')

    other = create('odd', profile: PROFILE.merge('name' => 'Odd', 'kind' => 'other', 'kind_label' => 'Teapot'))
    grow_exactly(other, 5)
    assert_equal ['egg', 'kind_without_starter', nil], art_of('odd').values_at('shown', 'egg_reason', 'layers')

    nobody = create('noprof')
    grow_exactly(nobody, 5)
    Dir[File.join(nobody.root, 'profile', '*.json')].each { |f| File.delete(f) }
    assert_equal ['egg', 'no_profile', nil], art_of('noprof').values_at('shown', 'egg_reason', 'layers')

    # A recorded drawing whose file is absent: the record test art_shown uses, not view[:refused].
    gone = create('gone')
    grow_exactly(gone, 5)
    sha = gone.accept_art(proposal: gone.propose_art(svg: drawn('Gone'), form: FORM)[:proposal])[:sha256]
    File.delete(File.join(gone.root, 'art', "#{sha}.svg"))
    assert_equal ['egg', 'drawing_refused', nil], art_of('gone').values_at('shown', 'egg_reason', 'layers'), 'never the starter'

    # The order: a recorded drawing is the reason even in the egg stage.
    sha = egg.accept_art(proposal: egg.propose_art(svg: drawn('Early'), form: FORM)[:proposal])[:sha256]
    File.delete(File.join(egg.root, 'art', "#{sha}.svg"))
    assert_equal ['egg', 'drawing_refused'], art_of('eggy').values_at('shown', 'egg_reason')
  end

  def test_a_recorded_drawing_that_fails_the_check_now_shows_the_egg_for_that_reason
    store = create
    grow_exactly(store, 5)
    text = drawn('Fails later')
    store.accept_art(proposal: store.propose_art(svg: text, form: FORM)[:proposal])
    original = Kairomone::Art.method(:check!)
    Kairomone::Art.define_singleton_method(:check!) do |value|
      raise Kairomone::Error, 'A drawing has no script element' if value == text

      original.call(value)
    end
    assert_equal ['egg', 'drawing_refused', nil], art_of('momo').values_at('shown', 'egg_reason', 'layers'), 'present and failing: the egg, never the starter'
  ensure
    Kairomone::Art.define_singleton_method(:check!, original) if original
  end

  def test_a_kind_whose_starter_cannot_be_given_out_shows_the_egg_without_a_starter
    store = classic_births { create }
    grow_exactly(store, 5)
    original = Kairomone::Art.method(:starter)
    Kairomone::Art.define_singleton_method(:starter) { |kind, **opts| kind == 'animal' ? nil : original.call(kind, **opts) }
    assert_equal ['egg', 'kind_without_starter', nil], art_of('momo').values_at('shown', 'egg_reason', 'layers')
  ensure
    Kairomone::Art.define_singleton_method(:starter, original) if original
  end

  def test_the_snapshot_carries_no_layers_wear_or_egg_reason
    starter = create
    grow_exactly(starter, 5)
    egg = create('eggy')
    layer_uris = Dir[File.join(STARTERS, '*', '*.svg'), File.join(STARTERS, 'shared', 'wear', '*.svg')].map { |f| Kairomone::Art.data_uri(File.read(f)) }
    { 'the starter shown' => starter, 'the egg shown' => egg }.each do |label, store|
      snap = store.status_public
      assert_empty keys_in(snap) & %w[layers wear egg_reason], label
      text = JSON.generate(snap)
      assert_empty layer_uris.select { |uri| text.include?(uri) }, "#{label}: no layer image"
      store.status(render_html: true)
      page = File.read(File.join(store.root, 'exports', 'status.html'))
      %w[layers wear egg_reason].each { |key| refute_includes page, %("#{key}":), "#{label}: the page carries no #{key}" }
    end
  end
end
