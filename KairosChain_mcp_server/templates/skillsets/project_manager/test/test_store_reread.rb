# frozen_string_literal: true

# Every pm tool reads the store from disk at each call and holds no copy
# across calls. Run from the skillset root:
#   ruby -Ilib test/test_store_reread.rb
#
# Under stdio each tool is one long-lived instance in the server. When a tool
# kept the store it loaded at first use, every save wrote that copy back whole,
# so a write made through another tool in between was silently reverted. These
# cases drive the real tool classes and the real ToolHelpers#pm_store against
# a store file in a temporary data dir.

require 'minitest/autorun'
require 'tmpdir'
require 'fileutils'
require 'json'

module KairosMcp
  class << self
    attr_accessor :test_data_dir

    def data_dir = test_data_dir || Dir.tmpdir
  end
end

module KairosMcp
  module Tools
    class BaseTool
      def text_content(str) = str
    end
  end
end

require 'project_manager/store'
require 'project_manager/tool_helpers'
load File.expand_path('../tools/pm_item.rb', __dir__)
load File.expand_path('../tools/pm_project.rb', __dir__)

class TestStoreReread < Minitest::Test
  Tools = KairosMcp::SkillSets::ProjectManagerSkillSet::Tools

  def setup
    @data = Dir.mktmpdir('pm_reread')
    KairosMcp.test_data_dir = @data
    seed = ProjectManager::Store.new
    @prj = seed.register_project(name: 'p')['id']
    @itm = seed.add_item(project_id: @prj, title: 't')['id']
    @store_path = File.join(@data, 'pm', 'store.json')
  end

  def teardown
    KairosMcp.test_data_dir = nil
    FileUtils.remove_entry(@data)
  end

  def stored = JSON.parse(File.read(@store_path))

  def test_a_write_through_another_tool_survives_the_next_save
    pm_item = Tools::PmItem.new
    pm_project = Tools::PmProject.new
    pm_item.call('command' => 'get', 'id' => @itm)

    pm_project.call('command' => 'update', 'id' => @prj, 'notes' => 'written by pm_project')
    pm_item.call('command' => 'update', 'id' => @itm, 'notes' => 'written by pm_item')

    assert_equal 'written by pm_project', stored['projects'][@prj]['notes']
    assert_equal 'written by pm_item', stored['items'][@itm]['notes']
  end

  def test_a_tool_sees_a_write_made_after_its_first_use
    pm_item = Tools::PmItem.new
    pm_item.call('command' => 'get', 'id' => @itm)

    ProjectManager::Store.new.update_item(@itm, { 'notes' => 'written elsewhere' })

    got = JSON.parse(pm_item.call('command' => 'get', 'id' => @itm))
    assert_equal 'written elsewhere', got['notes']
  end
end
