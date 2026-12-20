# frozen_string_literal: true

# Kairomone 0.9 pre-beta audit, area firstrun (log/kairomone_audit_20261119/firstrun_findings.md, finding 1).
#
# The guide's first step ("Start and use", step 1) tells a new owner to make a
# Kairomone with kairomone_create(kairomone:, profile:, profession:) "from the
# profile and first profession the owner accepted". The tool takes no
# profession: its schema has no such property and its call refuses one. The
# same guide says further down that "a Kairomone is created without a
# profession", and plugin/SKILL.md gives the call the tool does take.
#
# The test reads the example out of the shipped text, so it passes once the
# guide's step 1 names only what the tool takes (or the tool takes what the
# guide names). All data is synthetic and confined to a temporary host.
$LOAD_PATH.unshift File.expand_path('lib', __dir__)
$LOAD_PATH.unshift File.expand_path('templates/skillsets/kairomone/lib', __dir__)
require 'minitest/autorun'
require_relative 'templates/skillsets/kairomone/test/support_09'

class KairomoneAuditFirstrunGuideCreateTest < Minitest::Test
  include Kairomone09Support

  GUIDE = File.join(Kairomone::PACKAGE_ROOT, 'knowledge/kairomone_guide/kairomone_guide.md')
  SKILL = File.join(Kairomone::PACKAGE_ROOT, 'plugin/SKILL.md')
  # What a new owner's assistant would put under each argument name.
  VALUES = { 'kairomone' => 'momo', 'profile' => PROFILE, 'material_kind' => 'free_text',
             'profession' => CRAFT.merge('name' => 'Naturalist') }.freeze

  # The argument names of the first kairomone_create(...) example in a shipped text.
  def create_example(path)
    text = File.read(path, encoding: 'UTF-8').gsub(/\s*\n\s*/, ' ')
    call = text[/kairomone_create\(([^)]*)\)/, 1] or flunk "#{File.basename(path)} gives no kairomone_create example"
    call.scan(/([a-z_0-9]+):/).flatten
  end

  def call_as_written(path)
    names = create_example(path)
    [names, tool(:Create, names.to_h { |name| [name, VALUES.fetch(name)] })]
  end

  def schema_names = TOOLS::Create.new(nil).input_schema[:properties].keys.map(&:to_s)

  # Fails on 77be988: the guide's example carries profession:, which the tool refuses.
  def test_the_guides_first_step_makes_a_kairomone_when_called_as_written
    names, result = call_as_written(GUIDE)
    assert result['success'],
           "the guide's step 1 writes kairomone_create(#{names.map { |n| "#{n}:" }.join(', ')}); called so, the tool answers: #{result['error']}"
    assert_equal ['momo'], listing
    assert_empty names - schema_names, 'every argument the guide names is one the tool declares'
  end

  # Every kairomone_create(...) example in a shipped text, in order: its
  # argument names and the string values the text writes out.
  def create_examples(path)
    text = File.read(path, encoding: 'UTF-8').gsub(/\s*\n\s*/, ' ')
    text.scan(/kairomone_create\(([^)]*)\)/).flatten.map { |call| [call.scan(/([a-z_0-9]+):/).flatten, call.scan(/([a-z_0-9]+): "([^"]*)"/).to_h] }
  end

  # The neighbouring correct case: the examples plugin/SKILL.md gives are ones
  # the tool takes, with the same reading of the text and the same values.
  # Changed for the check fixes of 2026-12-17 (design
  # log/kairomone_check_fixes_20261216/check_fixes_design_v0.3_20261217.md, V2):
  # the companion now stores a draft with propose and makes the Kairomone from
  # it on the owner's acceptance, so the pin moves from "its first example
  # makes a Kairomone" to "its propose example, then its draft example, make
  # one when called as written".
  def test_the_skill_texts_create_examples_make_a_kairomone_when_called_as_written
    (propose_names, written), (draft_names, _) = create_examples(SKILL)
    assert_equal %w[command kairomone profile material_kind], propose_names
    assert_equal({ 'command' => 'propose' }, written)
    proposed = tool(:Create, propose_names.to_h { |name| [name, written.fetch(name) { VALUES.fetch(name) }] })
    assert proposed['success'], proposed['error']
    assert_empty listing, 'the draft makes nothing'
    assert_equal %w[draft], draft_names
    result = tool(:Create, { 'draft' => proposed['draft'] })
    assert result['success'], result['error']
    assert_equal ['momo'], listing
    assert_empty (propose_names + draft_names).uniq - schema_names
    assert_nil result['profession'], 'and it is made without a profession, as the guide says further down'
  end
end
