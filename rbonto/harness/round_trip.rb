# frozen_string_literal: true

require "rbonto"
require_relative "common"

module Rbonto
  module Harness
    # The round trip of a set read from an outside syntax (design S2-1): its canonical text, loaded again as DSL
    # text under the set's digest, gives the same digest. The harness makes this check for every set it loads
    # from RDF/XML and that is read; a set that does not come back is a defect.
    module RoundTrip
      SOURCE = "canonical text"

      # same: whether the text read back at the digest. detail: what the second load said when it did not.
      Check = Data.define(:name, :digest, :same, :detail, :failure)

      module_function

      # The set `set` of the knowledge base `kb`; `name` is what a report calls it.
      def of_set(kb, set, name:)
        got = Harness.guard { check(name: name, text: kb.text(set), digest: kb.set(set).digest) }
        return got unless got.is_a?(LibraryFailure)

        Check.new(name: name, digest: nil, same: false, detail: "the library failed in a way it does not name", failure: got)
      end

      # A load that names the digest it expects is refused when the set it builds has another, so the text
      # came back exactly when the load took effect.
      def check(name:, text:, digest:)
        again = KnowledgeBase.new(sink: MemorySink.new).load("again", text: text, source: SOURCE, expected: digest)
        same = again.effective && again.kb.set("again").digest == digest
        Check.new(name: name, digest: digest, same: same, failure: nil,
                  detail: same ? nil : Harness.bounded(again.record[:why] || "the load did not take effect", 240))
      end
    end
  end
end
