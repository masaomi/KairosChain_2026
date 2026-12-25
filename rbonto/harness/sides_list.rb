# frozen_string_literal: true

require "digest"
require "open3"
require "rbconfig"
require_relative "common"

module Rbonto
  module Harness
    # The list of sides (design §5 step 2, §7 P4): for each document of W3C's RDF/XML syntax test cases, on which
    # side of the reader's declared set it falls. The list and the walker that makes it are in harness/sides/,
    # written by a context that had not read the reader; the walker shares the XML parser with the reader and no
    # other code. The harness takes a case's side from the list and never from the reader's refusal. This module
    # reads the list, checks that it is what the walker gives, and holds the one table that sets the walker's
    # names for constructs beside the reader's.
    module Sides
      LIST = File.expand_path("sides/sides_suite.tsv", __dir__)
      WALKER = File.expand_path("sides/rdfxml_sides.rb", __dir__)
      SIDES = %w[inside outside unreadable].freeze

      # construct: the walker's name of the first construct outside the set, nil unless the side is :outside.
      Entry = Data.define(:side, :construct)

      # The walker's name of a construct outside the declared set => the reader's key or keys for it
      # (RDFXML::NOT_CARRIED). The two vocabularies were written apart. Where the reader names a construct that
      # the walker's name does not stand for, the report says so; that is a difference, not a disagreement.
      NAMES = {
        "property_attribute" => %i[property_attribute],
        "unprefixed_attribute" => %i[unqualified_attribute],
        "id_on_property_element" => %i[reification],
        "parse_type_literal" => %i[parse_type_literal],
        "parse_type_resource" => %i[parse_type_resource],
        "parse_type_other" => %i[parse_type_other],
        "li" => %i[li],
        "empty_with_datatype" => %i[empty_datatype],
        "other_root" => %i[other_root],
        "reserved_element" => %i[reserved_element],
        "doctype" => %i[doctype],
        "entity_value" => %i[entity_replacement],
        "xml_declaration" => %i[xml_version encoding],
        "not_utf8" => %i[not_utf8]
      }.freeze

      # Keys of the reader that no name of the walker stands for. The walker shares the XML parser with the
      # reader, so a document with a name that parser does not read is `unreadable` to it.
      READER_ONLY = %i[name].freeze

      module_function

      # path of a document relative to the suite => Entry. A line is the path, the side and the construct or
      # "-", separated by tabs.
      def read(path = LIST)
        raise RunError, "the list of sides #{File.basename(path)} is absent" unless File.file?(path)

        lines = Harness.lines_of(path)
        entries = lines.each_with_index.to_h do |line, i|
          document, side, construct, *rest = line.valid_encoding? ? line.split("\t", -1) : []
          well = rest.empty? && !document.to_s.empty? && SIDES.include?(side) && !construct.to_s.empty? &&
                 (side == "outside") == (construct != "-")
          raise RunError, "the list of sides, line #{i + 1}: not a path, a side and a construct" unless well

          [document, Entry.new(side: side.to_sym, construct: construct == "-" ? nil : construct)]
        end
        raise RunError, "the list of sides names a document twice" unless entries.size == lines.size

        entries
      end

      # Whether the reader's key names what the walker's name stands for.
      def same_construct?(walker_name, reader_key) = NAMES.fetch(walker_name, []).include?(reader_key)

      # Runs the walker over the documents and holds what it gives against the list, byte for byte. A
      # difference is an error of the run. `documents` are paths relative to `dir`, in the order of the list.
      # The walker is started where the harness runs and never inside the directory of the documents: each
      # path is given with that directory before it, and the directory is taken off the walker's lines again.
      def check(dir:, documents:, list: LIST, walker: WALKER)
        [list, walker].each { |file| raise RunError, "#{File.basename(file)} is absent" unless File.file?(file) }
        before = File.join(dir, "")
        out, err, status = Open3.capture3(RbConfig.ruby, walker, *documents.map { |d| "#{before}#{d}" }, binmode: true)
        unless status.success?
          raise RunError, "the walker of the list of sides did not run to its end: #{Harness.bounded(err)}"
        end

        given = out.lines.map { |line| line.delete_prefix(before.b) }
        text = File.binread(list)
        listed = text.lines
        differing = (0...[given.size, listed.size].max).reject { |i| given[i] == listed[i] }
        unless differing.empty?
          i = differing.first
          raise RunError, "the list of sides is not what its walker gives on the pinned documents: " \
                          "#{Harness.count(differing.size, 'line')} differ, the first is line #{i + 1} (the list: " \
                          "#{shown(listed[i])}; the walker: #{shown(given[i])})"
        end
        { list_sha256: Digest::SHA256.hexdigest(text), walker_sha256: Digest::SHA256.hexdigest(File.binread(walker)),
          documents: documents.size }
      end

      def shown(line) = line.nil? ? "no line" : Harness.bounded(line.tr("\t", " ")).inspect
    end
  end
end
