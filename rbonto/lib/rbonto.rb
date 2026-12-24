# frozen_string_literal: true

# rbonto (provisional name) — an OWL 2 RL library whose rules, grammar and
# change rules are data of one structure, read from Ruby syntax by Prism and
# never executed. Design: log/owl_ontology_design_20261129/02_library_design_v*.md
# in the repository this library was first written in.
#
# The kernel is the only code: reader, store, engine, change interface.
# Everything else lives in data/ as nodes.
module Rbonto
  VERSION = "0.1.0"
  DATA_DIR = File.expand_path("../data", __dir__).freeze

  def self.data_path(name) = File.join(DATA_DIR, name)
end

require_relative "rbonto/node"
require_relative "rbonto/terms"
require_relative "rbonto/reader"
require_relative "rbonto/datatypes"
require_relative "rbonto/iri"
require_relative "rbonto/rdfxml"
require_relative "rbonto/graph"
require_relative "rbonto/rules"
require_relative "rbonto/matcher"
require_relative "rbonto/engine"
require_relative "rbonto/closure"
require_relative "rbonto/kb"
