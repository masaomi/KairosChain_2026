# frozen_string_literal: true

require "digest"
require "stringio"
require_relative "node"
require_relative "reader"
require_relative "rdfxml"
require_relative "rules"
require_relative "datatypes"
require_relative "engine"
require_relative "closure"

module Rbonto
  # A pinned set that did not load: its digest differs, or the sink did not
  # accept its record.
  class PinnedLoadError < StandardError; end

  # A set of nodes as loaded: its role decides which heads it may hold; its own
  # Evolve node decides how it may change.
  NodeSet = Data.define(:name, :role, :nodes, :digest, :source, :grant, :evolve, :compiled)

  # An in-memory change-record sink for tests: accepts every record and keeps
  # it for the life of the process. There is no default sink; a host names one.
  class MemorySink
    attr_reader :records

    def initialize = @records = []

    def accept(record)
      @records << record
      true
    end
  end

  # A knowledge base is a value: loading and proposing return a new one. It
  # changes by two acts only (design INV-4): a load, the genesis of a set, and a
  # proposal, a change to a loaded set decided by that set's own Evolve node.
  # Every act yields a record; an act takes effect only once the sink has
  # accepted its record.
  class KnowledgeBase
    SCALE = %i[confirmed provisional contested].freeze
    OPERATIONS = %i[add retract replace set_status evolve].freeze
    # What a load can read its text as: the library's own DSL, or RDF/XML.
    SYNTAXES = %i[dsl rdfxml].freeze

    # Heads each role admits. Facts enter only as T(...) nodes of a facts set.
    ROLES = {
      rules: %i[Evolve Prefix Rule Domain],
      datatypes: %i[Evolve Datatype],
      facts: %i[Evolve Prefix T]
    }.freeze

    # The library's own data sets load only at these digests (design INV-3).
    PINNED = {
      "owl2_rl" => { role: :rules, file: "owl2_rl.rb",
                     digest: "5fa407091dca1e3e2cacdbf564c0d2271430134b0f0ed2ff822f17fc15cdb358" },
      "rl_datatypes" => { role: :datatypes, file: "rl_datatypes.rb",
                          digest: "b648087f91f94f5c1b34fb96ebbdd3603f9fed9a5359093239be3e32ccfc82e2" }
    }.freeze

    # sink: :accepted, or why the sink did not accept the record.
    Outcome = Data.define(:kb, :record, :effective, :sink)

    attr_reader :sets, :sink, :scale

    # An empty knowledge base. Sets enter only by load (INV-4).
    def initialize(sink:, scale: SCALE, clock: nil)
      adopt({}.freeze, sink, scale.map(&:to_sym).freeze, clock)
    end

    # A knowledge base holding the pinned data sets.
    def self.standard(sink:, scale: SCALE, clock: nil)
      kb = new(sink: sink, scale: scale, clock: clock)
      PINNED.each do |name, pin|
        # A pinned set never changes, so its line is held by the library's code:
        # every load of it names its pinned digest and is marked pinned.
        out = kb.load(name, path: Rbonto.data_path(pin[:file]), role: pin[:role], grant: kb.scale.first,
                            expected: pin[:digest])
        unless out.effective
          raise PinnedLoadError, "pinned set #{name} did not load: #{out.record[:why] || out.sink}"
        end

        kb = out.kb
      end
      kb
    end

    def set(name) = @sets[name.to_s]

    # The canonical text of a set: one node per line. Loading it again gives
    # the same nodes and the same digest, so a host persists a changed set by
    # writing this text and restores it by loading it under that digest.
    def text(name) = (@sets.fetch(name.to_s).nodes.map(&:to_s).join("\n") + "\n")

    # The triples a fact set declares, in the order of its nodes.
    def triples(name)
      set = @sets.fetch(name.to_s)
      raise ArgumentError, "#{name} is not a fact set" unless set.role == :facts

      set.compiled[:facts].map(&:first)
    end

    # Whether a set is one of the library's pinned sets, at its pinned digest.
    def pinned?(name)
      pin = PINNED[name.to_s]
      !pin.nil? && @sets[name.to_s]&.digest == pin[:digest]
    end

    # --- load ---------------------------------------------------------------

    # Brings a set into this knowledge base. `grant` is the status the host
    # gives the set's facts; `expected` is the digest the set had last (the
    # after-digest of the last act on it that took effect), nil at its first
    # genesis. The record names it as the load's before-digest, so a sink that
    # keeps the set's line can refuse a load that does not continue it.
    #
    # `syntax` names what the text is read as. A DSL text carries its own
    # Evolve node. A text in a syntax that cannot carry one (design S2-4) takes
    # it from the host: `evolve` names it, as DSL text or as a node, and a load
    # that names none is refused. `base` is the IRI a document's relative
    # references resolve against when the document names none. `limits` names
    # the bounds the reader of an outside syntax works within (RDFXML::Limits);
    # when the host names none, the reader's defaults are in force.
    #
    # The record of a load whose text the RDF/XML reader refused keeps the
    # ground of the refusal (RDFXML::GROUNDS), with the construct for :outside
    # and the bound for :bound; an RDF/XML text the load itself refuses for its
    # size has the ground :bound too. Of a refused load the record keeps the text
    # as it was offered, or its bytes in base64 when they are not UTF-8. Of a
    # file past the bound on its size, which is not read to its end, it keeps
    # neither.
    def load(name, text: nil, path: nil, source: nil, role: :facts, grant: nil, expected: nil, syntax: :dsl,
             evolve: nil, base: nil, limits: nil)
      # The host's Strings are copied: they may change after the load, and a set may not.
      name = Rbonto.deep_freeze(name.to_s)
      source = Rbonto.deep_freeze(source || (path ? File.basename(path) : "(string)"))
      outside = { syntax: recordable(syntax), evolve: recordable(evolve), evolve_by: (evolve.nil? ? nil : :host),
                  base: recordable(base),
                  limits: limits.is_a?(RDFXML::Limits) ? Node.new(head: :Limits, kwargs: limits.to_h) : recordable(limits) }
      if path
        # One byte past the bound is the most that is read, whatever the path names: a pipe or a device has no
        # size to ask for beforehand. A bound may be larger than any length the system takes.
        cap = syntax == :rdfxml && limits.is_a?(RDFXML::Limits) ? limits.max_text_bytes : Reader::MAX_BYTES
        read = StringIO.new("".b)
        File.open(path, "rb") { |file| IO.copy_stream(file, read, [cap + 1, 1 << 62].min) }
        text = read.string.force_encoding(Encoding::UTF_8)
        if text.bytesize > cap
          ground = syntax == :rdfxml ? { ground: :bound, bound: :max_text_bytes } : {}
          return commit({ act: :load, set: name, set_role: role, source: source, grant: grant, before: expected,
                          outcome: :refused, why: "#{source} exceeds #{cap} bytes" }.merge(outside, ground), self)
        end
      end
      text = text.to_s
      fields = { act: :load, set: name, set_role: role, source: source, grant: grant, before: expected,
                 text_digest: Digest::SHA256.hexdigest(text) }.merge(outside)
      set, why, ground = admit(name, text, source, role, grant, expected, syntax, evolve, base, limits)
      unless set
        return commit(fields.merge(outcome: :refused, why: why, **ground.to_h, **offered(text)), self)
      end

      # Where each node was first written stays in the record (INV-1).
      commit(fields.merge(outcome: :accepted, after: set.digest, nodes: set.nodes, pinned: PINNED.key?(name) || nil,
                          spans: set.nodes.map { |n| n.span&.to_s }), with_set(set))
    end

    # --- proposal -----------------------------------------------------------

    # A change to a loaded set. `role` is the proposer's role as the host
    # attests it; `against` is the digest the proposal was made against.
    # `node` is the node to add, the replacement, the new Evolve node, or (for
    # retract and set_status) the node concerned; `old` is the node replaced.
    def propose(name, op, node: nil, old: nil, status: nil, role: nil, reason: nil, against: nil)
      name = Rbonto.deep_freeze(name.to_s) # as in load: the changed set keeps it
      fields = { act: :proposal, set: name, op: recordable(op), node: recordable(node), old: recordable(old),
                 status: recordable(status), attested_role: recordable(role), reason: reason.to_s,
                 against: recordable(against), node_span: node.is_a?(Node) ? node.span&.to_s : nil }
      bad = malformed(op, node, old, status, role)
      return commit(fields.merge(outcome: :refused, why: bad), self) if bad

      op = op.to_sym
      current = @sets[name]
      return commit(fields.merge(outcome: :refused, why: "no set #{name}"), self) unless current

      fields[:before] = current.digest
      decision, why, rule_text = decide(current, op, role)
      fields[:rule] = rule_text
      return commit(fields.merge(outcome: :refused, why: why), self) unless decision
      if against && against != current.digest
        return commit(fields.merge(outcome: :refused, why: "made against #{against}, the set is now #{current.digest}"), self)
      end

      nodes, why = apply(current, op, node, old, status)
      return commit(fields.merge(outcome: :refused, why: why), self) unless nodes

      changed, why = build(name, current.role, nodes, current.source, current.grant)
      return commit(fields.merge(outcome: :refused, why: why), self) unless changed

      commit(fields.merge(outcome: :accepted, why: why_accepted(rule_text), after: changed.digest), with_set(changed))
    end

    # --- reasoning ----------------------------------------------------------

    def reason(facts: [], rules: "owl2_rl", budget: Engine::DEFAULT_BUDGET)
      rule_set = @sets[rules.to_s] or raise ArgumentError, "no rule set #{rules}"
      raise ArgumentError, "#{rules} is not a rule set" unless rule_set.role == :rules

      dt_set = @sets["rl_datatypes"] or raise ArgumentError, "no datatype set loaded"
      datatypes = Datatypes.new(dt_set.compiled[:datatypes])
      domains = rule_set.compiled[:domains].merge(rl_datatypes: datatypes.iris)
      declared = Array(facts).flat_map do |n|
        fs = @sets[n.to_s] or raise ArgumentError, "no fact set #{n}"
        raise ArgumentError, "#{n} is not a fact set" unless fs.role == :facts

        fs.compiled[:facts].map do |triple, rank, node|
          [triple, rank, Graph::Origin.declared(node: node, set: fs.name)]
        end
      end
      engine = Engine.new(rules: rule_set.compiled[:rules], datatypes: datatypes, domains: domains, budget: budget,
                          rule_rank: grant_rank(rule_set.grant))
      Closure.new(engine.run(declared), kb: self, rule_set: rule_set.name, fact_sets: Array(facts).map(&:to_s),
                                        datatypes: datatypes, budget: budget)
    end

    private

    def adopt(sets, sink, scale, clock)
      @sets = sets
      @sink = sink
      @scale = scale
      @clock = clock
      self
    end

    def with_set(set) = KnowledgeBase.allocate.send(:adopt, @sets.merge(set.name => set).freeze, @sink, @scale, @clock)

    # A value a record can hold: the value itself if a node may hold it, else
    # its inspection (so a malformed proposal is still recorded).
    def recordable(value)
      Rbonto.deep_freeze(value)
    rescue ArgumentError
      value.inspect[0, 500]
    end

    # The text of a refused load as a record can hold it, so that a reader of the record alone recovers what was
    # offered (design INV-4). A node holds UTF-8 only: bytes that are UTF-8 are kept as text, whatever encoding
    # their String names, and others in base64 under a name of their own.
    def offered(text)
      utf8 = text.dup.force_encoding(Encoding::UTF_8)
      utf8.valid_encoding? ? { text: utf8 } : { text_base64: [text].pack("m0") }
    end

    def malformed(op, node, old, status, role)
      return "the operation must be one of #{OPERATIONS.join(", ")}" unless op.respond_to?(:to_sym) && OPERATIONS.include?(op.to_sym)
      return "a proposal names a node" unless node.is_a?(Node)
      return "replace names the old node" if op.to_sym == :replace && !old.is_a?(Node)
      return "set_status names a status" if op.to_sym == :set_status && !status.is_a?(Symbol)
      return "an attested role is a Symbol" unless role.nil? || role.is_a?(Symbol)

      nil
    end

    def commit(fields, next_kb)
      fields[:at] = @clock&.call&.to_s
      fields[:kernel] = Rbonto::VERSION
      record = Node.new(head: :Record, kwargs: fields.compact)
      sink = begin
        @sink.accept(record) ? :accepted : "the sink refused the record"
      rescue StandardError => e
        "the sink raised #{e.class}: #{e.message}"
      end
      return Outcome.new(kb: self, record: record, effective: false, sink: sink) unless sink == :accepted

      Outcome.new(kb: next_kb, record: record, effective: record[:outcome] == :accepted, sink: sink)
    end

    # [set, nil, nil], or [nil, why, the ground when a format reader refused
    # the text: its ground, with the construct it does not carry (a key of its
    # NOT_CARRIED) or the bound that was met].
    def admit(name, text, source, role, grant, expected, syntax, evolve, base, limits)
      return [nil, "set #{name} is already loaded; change it by proposal"] if @sets.key?(name)
      return [nil, "unknown role #{role}"] unless ROLES.key?(role)
      return [nil, "grant #{grant} is not on the status scale #{@scale.join(', ')}"] if grant && !@scale.include?(grant)

      nodes = read_as(syntax, text, source, role, evolve, base, limits)
      # Whatever syntax a set arrived in, its canonical text is its persistence form (S2-1): a set whose
      # canonical text the reader of canonical text would refuse is not accepted.
      if canonical_bytes(nodes) > Reader::MAX_BYTES
        return [nil, "the canonical text of the set, with its change rule, holds more than " \
                     "#{Reader::MAX_BYTES} bytes and could not be read back",
                (syntax == :rdfxml ? { ground: :bound, bound: :max_canonical_bytes } : nil)]
      end
      set, why = build(name, role, nodes, source, grant)
      return [nil, why] unless set

      pin = PINNED[name]
      if pin && (pin[:role] != role || pin[:digest] != set.digest)
        return [nil, "pinned set #{name} has digest #{set.digest}, the library pins #{pin[:digest]}"]
      end
      return [nil, "digest #{set.digest} differs from the expected #{expected}"] if expected && expected != set.digest

      [set, nil]
    rescue RDFXML::Refusal => e
      [nil, e.message, { ground: e.ground, not_carried: e.not_carried, bound: e.bound }]
    rescue ReadError, FormError, ArgumentError => e
      [nil, e.message]
    end

    # The bytes of a set's canonical text as `text` writes it: one node to a
    # line. The reader of canonical text accepts Reader::MAX_BYTES, so a set
    # within that can be read back (design S2-1).
    def canonical_bytes(nodes) = nodes.sum { |n| n.to_s.bytesize + 1 }

    # The nodes of a text in the syntax the load names. A DSL text carries its
    # one Evolve node (INV-4). An outside syntax ends at its reader (S2-1), and
    # its set receives the Evolve node the host names (S2-4); there is no
    # default.
    def read_as(syntax, text, source, role, evolve, base, limits)
      case syntax
      when :dsl
        raise FormError, "a DSL text carries its own Evolve(...); the load names none" unless evolve.nil?
        raise FormError, "base: is for a syntax with relative references; DSL text has none" unless base.nil?
        raise FormError, "limits: names the bounds of a reader of an outside syntax; DSL text has its own" unless limits.nil?

        Reader.read(text, source: source)
      when :rdfxml
        raise FormError, "an RDF/XML text holds facts; it cannot be loaded as #{role}" unless role == :facts
        if evolve.nil?
          raise FormError, "an RDF/XML text cannot carry its change rule; the load names it with evolve:, and none was named"
        end
        raise FormError, "limits: names an RDFXML::Limits, got #{limits.class}" unless limits.nil? || limits.is_a?(RDFXML::Limits)
        unless base.nil? || (base.is_a?(String) && Rbonto.utf8?(base))
          raise FormError, "base: names an IRI as a String of UTF-8, got #{base.class}"
        end

        base = base.dup.force_encoding(Encoding::UTF_8) if base
        ([named_evolve(evolve)] + RDFXML.read(text, source: source, base: base, limits: limits || RDFXML::DEFAULT_LIMITS)).freeze
      else raise FormError, "unknown syntax #{syntax.inspect}; a load reads #{SYNTAXES.join(' or ')}"
      end
    end

    # The Evolve node a host names for a set whose syntax cannot carry one: DSL
    # text holding that one node, or the node itself.
    def named_evolve(evolve)
      unless evolve.is_a?(String) || evolve.is_a?(Node)
        raise FormError, "evolve: names the change rule as DSL text or as a node, got #{evolve.class}"
      end

      # A node is taken by its canonical text too, so what the set holds is what that text reads back to.
      nodes = Reader.read(evolve.to_s, source: "(evolve named in the load)")
      unless nodes.size == 1 && nodes.first.head == :Evolve
        raise FormError, "evolve: names one Evolve(...) node, got #{nodes.map(&:head).join(', ').then { |s| s.empty? ? 'nothing' : s }}"
      end

      nodes.first
    end

    # Nodes -> a compiled set, or [nil, why].
    def build(name, role, nodes, source, grant)
      allowed = ROLES.fetch(role)
      bad = nodes.find { |n| !allowed.include?(n.head) }
      return [nil, "#{bad.span}: #{bad.head}(...) is not admitted in a #{role} set"] if bad

      evolves = nodes.select { |n| n.head == :Evolve }
      return [nil, "a set holds exactly one Evolve(...), #{name} holds #{evolves.size}"] unless evolves.size == 1

      evolve = check_evolve(evolves.first)
      compiled = Rbonto.freeze_all(compile(name, role, nodes, source, grant))
      set = NodeSet.new(name: name, role: role, nodes: nodes, digest: Canonical.set_digest(nodes), source: source,
                        grant: grant, evolve: evolve, compiled: compiled)
      [set, nil]
    rescue FormError => e
      [nil, e.message]
    end

    def check_evolve(node)
      raise FormError.new("Evolve takes keywords only", node.span) unless node.args.empty?

      unknown = node.kwargs.keys - %i[allow deny by]
      raise FormError.new("unknown Evolve keyword(s) #{unknown.join(', ')}", node.span) unless unknown.empty?

      %i[allow deny].each do |k|
        v = node[k]
        next if v.nil? || v == :all
        next if v.is_a?(Array) && v.all? { |op| OPERATIONS.include?(op) }

        raise FormError.new("Evolve #{k}: takes :all or a list of #{OPERATIONS.join(', ')}", node.span)
      end
      by = node[:by]
      unless by.nil? || by.is_a?(Symbol) || (by.is_a?(Array) && by.all?(Symbol))
        raise FormError.new("Evolve by: takes a role or a list of roles", node.span)
      end
      node
    end

    # [accepted?, why, rule text]. Deny prevails over allow; a role condition is
    # met only by a role the host attests.
    def decide(set, op, role)
      ev = set.evolve
      text = ev.to_s
      return [false, "unknown operation #{op}", text] unless OPERATIONS.include?(op)

      denied = ev[:deny] == :all || Array(ev[:deny]).include?(op)
      allowed = ev[:allow] == :all || Array(ev[:allow]).include?(op)
      return [false, "#{op} is denied by #{text}", text] if denied
      return [false, "#{op} is not allowed by #{text}", text] unless allowed

      roles = ev[:by].nil? ? nil : Array(ev[:by])
      if roles && !(role && roles.include?(role.to_sym))
        return [false, "#{op} needs a role in #{roles.join(', ')} attested by the host; got #{role.inspect}", text]
      end

      [true, nil, text]
    end

    def why_accepted(rule_text) = "allowed by #{rule_text}"

    # A Prefix node changes only with the set's text: replacing one would move
    # every IRI after it while the record names one node.
    def apply(set, op, node, old, status)
      nodes = set.nodes
      touched = [node, old].grep(Node) + (%i[retract replace].include?(op) ? nodes.select { |n| n.same_content?(op == :replace ? old : node) } : [])
      return [nil, "a Prefix node changes only with the set's text"] if touched.any? { |n| n.head == :Prefix }

      case op
      when :add
        return [nil, "add needs a node"] unless node.is_a?(Node)
        return [nil, "Evolve changes only by the evolve operation"] if node.head == :Evolve

        [nodes + [node], nil]
      when :retract
        i = nodes.index { |n| n.same_content?(node) } or return [nil, "no such node to retract"]
        return [nil, "Evolve changes only by the evolve operation"] if nodes[i].head == :Evolve

        [nodes[0...i] + nodes[(i + 1)..], nil]
      when :replace
        i = nodes.index { |n| n.same_content?(old) } or return [nil, "no such node to replace"]
        return [nil, "Evolve changes only by the evolve operation"] if nodes[i].head == :Evolve || node&.head == :Evolve
        return [nil, "replace needs a node"] unless node.is_a?(Node)

        [nodes[0...i] + [node] + nodes[(i + 1)..], nil]
      when :set_status
        return [nil, "set_status needs a status on the scale"] unless @scale.include?(status)

        i = nodes.index { |n| n.head == :T && n.args == node&.args } or return [nil, "no such fact"]
        t = nodes[i]
        [nodes[0...i] + [Node.new(head: :T, args: t.args, kwargs: t.kwargs.merge(status: status), span: t.span)] +
          nodes[(i + 1)..], nil]
      when :evolve
        return [nil, "evolve needs an Evolve(...) node"] unless node.is_a?(Node) && node.head == :Evolve

        [nodes.map { |n| n.head == :Evolve ? node : n }, nil]
      end
    end

    def compile(name, role, nodes, source, grant)
      resolver = Resolver.new(source: source, scope: name)
      case role
      when :rules
        rules = []
        domains = {}
        nodes.each do |n|
          case n.head
          when :Prefix then resolver.define_prefix(n)
          when :Rule
            r = Rules.compile(n, resolver, set: name)
            raise FormError.new("duplicate rule id #{r.id}", n.span) if rules.any? { |x| x.id == r.id }

            rules << r
          when :Domain
            key = n.args.first
            raise FormError.new("Domain(:name, terms...) expected", n.span) unless key.is_a?(Symbol)

            domains[key] = n.args.drop(1).map { |v| resolver.term(v, n.span) }.freeze
          end
        end
        missing = rules.flat_map(&:generate).select { |g| g[0] == :each }.map { |g| g[2] }.uniq - domains.keys -
                  %i[graph_literals rl_datatypes]
        raise FormError, "rule set #{name} reads domains it does not declare: #{missing.join(", ")}" unless missing.empty?

        { rules: rules.freeze, domains: domains.freeze }
      when :datatypes
        defs = nodes.select { |n| n.head == :Datatype }.map do |n|
          iri = resolver.term(n.args.first, n.span)
          space = n[:space]
          raise FormError.new("unknown value space #{space.inspect}", n.span) unless Datatypes::SPACES.include?(space)

          Datatypes::Def.new(iri: iri, space: space, facets: n.kwargs.except(:space))
        end
        { datatypes: defs.freeze }
      when :facts
        facts = []
        nodes.each do |n|
          case n.head
          when :Prefix then resolver.define_prefix(n)
          when :T
            raise FormError.new("T(subject, predicate, object) expected", n.span) unless n.args.size == 3

            unknown = n.kwargs.keys - %i[status]
            raise FormError.new("unknown keyword(s) #{unknown.join(', ')}", n.span) unless unknown.empty?

            triple = n.args.map { |a| resolver.term(a, n.span) }.freeze
            facts << [triple, rank_for(n[:status], grant, n.span), n]
          end
        end
        { facts: facts.freeze }
      end
    end

    def grant_rank(grant) = grant ? @scale.index(grant) : @scale.size - 1

    # A written status can only lower a fact below the set's grant; without a
    # grant a fact takes the weakest status.
    def rank_for(status, grant, span)
      granted = grant_rank(grant)
      return granted if status.nil?
      raise FormError.new("status #{status.inspect} is not on the scale #{@scale.join(', ')}", span) unless @scale.include?(status)

      [granted, @scale.index(status)].max
    end
  end
end
