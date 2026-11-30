# frozen_string_literal: true

require "digest"
require_relative "node"
require_relative "reader"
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

    Outcome = Data.define(:kb, :record, :effective)

    attr_reader :sets, :sink, :scale

    def initialize(sink:, sets: {}, scale: SCALE, clock: nil)
      @sets = sets.freeze
      @sink = sink
      @scale = scale.map(&:to_sym).freeze
      @clock = clock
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
          raise PinnedLoadError, "pinned set #{name} did not load: #{out.record[:why] || "the sink did not accept its record"}"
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
    def load(name, text: nil, path: nil, source: nil, role: :facts, grant: nil, expected: nil)
      name = name.to_s
      source ||= path ? File.basename(path) : "(string)"
      if path && File.size(path) > Reader::MAX_BYTES
        return commit({ act: :load, set: name, role: role, source: source, grant: grant, before: expected,
                        outcome: :refused, why: "#{source} exceeds #{Reader::MAX_BYTES} bytes" }, self)
      end

      text = File.read(path, encoding: "UTF-8") if path
      text = text.to_s
      fields = { act: :load, set: name, role: role, source: source, grant: grant, before: expected,
                 pinned: PINNED.key?(name) || nil,
                 text_digest: Digest::SHA256.hexdigest(text) }
      set, why = admit(name, text, source, role, grant, expected)
      return commit(fields.merge(outcome: :refused, why: why), self) unless set

      commit(fields.merge(outcome: :accepted, after: set.digest, nodes: set.nodes), with_set(set))
    end

    # --- proposal -----------------------------------------------------------

    # A change to a loaded set. `role` is the proposer's role as the host
    # attests it; `against` is the digest the proposal was made against.
    # `node` is the node to add, the replacement, the new Evolve node, or (for
    # retract and set_status) the node concerned; `old` is the node replaced.
    def propose(name, op, node: nil, old: nil, status: nil, role: nil, reason: nil, against: nil)
      name = name.to_s
      op = op.to_sym
      fields = { act: :proposal, set: name, op: op, node: node, old: old, status: status, role: role,
                 reason: reason.to_s, against: against }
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
      wanted = rule_set.compiled[:rules].flat_map(&:generate).select { |g| g[0] == :each }.map { |g| g[2] }
      missing = wanted.uniq - domains.keys - [:graph_literals]
      raise ArgumentError, "rule set #{rules} reads domains it does not declare: #{missing.join(", ")}" unless missing.empty?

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

    def with_set(set) = KnowledgeBase.new(sets: @sets.merge(set.name => set), sink: @sink, scale: @scale, clock: @clock)

    def commit(fields, next_kb)
      fields[:at] = @clock&.call&.to_s
      fields[:kernel] = Rbonto::VERSION
      record = Node.new(head: :Record, kwargs: fields.compact)
      accepted = begin
        @sink.accept(record) ? true : false
      rescue StandardError
        false
      end
      return Outcome.new(kb: self, record: record, effective: false) unless accepted

      Outcome.new(kb: next_kb, record: record, effective: record[:outcome] == :accepted)
    end

    def admit(name, text, source, role, grant, expected)
      return [nil, "set #{name} is already loaded; change it by proposal"] if @sets.key?(name)
      return [nil, "unknown role #{role}"] unless ROLES.key?(role)
      return [nil, "grant #{grant} is not on the status scale #{@scale.join(', ')}"] if grant && !@scale.include?(grant)

      nodes = Reader.read(text, source: source)
      set, why = build(name, role, nodes, source, grant)
      return [nil, why] unless set

      pin = PINNED[name]
      if pin && (pin[:role] != role || pin[:digest] != set.digest)
        return [nil, "pinned set #{name} has digest #{set.digest}, the library pins #{pin[:digest]}"]
      end
      return [nil, "digest #{set.digest} differs from the expected #{expected}"] if expected && expected != set.digest

      [set, nil]
    rescue ReadError, FormError, ArgumentError => e
      [nil, e.message]
    end

    # Nodes -> a compiled set, or [nil, why].
    def build(name, role, nodes, source, grant)
      allowed = ROLES.fetch(role)
      bad = nodes.find { |n| !allowed.include?(n.head) }
      return [nil, "#{bad.span}: #{bad.head}(...) is not admitted in a #{role} set"] if bad

      evolves = nodes.select { |n| n.head == :Evolve }
      return [nil, "a set holds exactly one Evolve(...), #{name} holds #{evolves.size}"] unless evolves.size == 1

      evolve = check_evolve(evolves.first)
      compiled = compile(name, role, nodes, source, grant)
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

    def apply(set, op, node, old, status)
      nodes = set.nodes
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
