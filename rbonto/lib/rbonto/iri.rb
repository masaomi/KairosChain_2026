# frozen_string_literal: true

module Rbonto
  # Reference resolution of RFC 3986 §5.2, on strings. No lookup, no normalization beyond the algorithm's own
  # (dot segments). IRIs are not percent-encoded or decoded: characters pass through as written.
  module IRI
    module_function

    # scheme, authority, path, query, fragment (RFC 3986 appendix B); a missing part is nil, the path never is.
    PARTS = %r{\A(?:([^:/?#]+):)?(?://([^/?#]*))?([^?#]*)(?:\?([^#]*))?(?:#(.*))?\z}m
    SCHEME = /\A[A-Za-z][A-Za-z0-9+.\-]*\z/

    def split(ref)
      m = PARTS.match(ref) or raise ArgumentError, "not an IRI reference: #{ref.inspect}"
      scheme = m[1]
      # A first segment holding a colon is a scheme only when it is shaped like one.
      return [nil, nil, ref.sub(/[?#].*\z/m, ""), m[4], m[5]] if scheme && !scheme.match?(SCHEME)

      [scheme, m[2], m[3], m[4], m[5]]
    end

    def absolute?(ref) = !split(ref)[0].nil?

    # The target of `ref` against the absolute IRI `base`.
    def resolve(base, ref)
      bs, ba, bp, bq, = split(base)
      raise ArgumentError, "the base #{base.inspect} is not an absolute IRI" if bs.nil?

      rs, ra, rp, rq, rf = split(ref)
      if rs
        ts, ta, tp, tq = rs, ra, remove_dot_segments(rp), rq
      elsif ra
        ts, ta, tp, tq = bs, ra, remove_dot_segments(rp), rq
      elsif rp.empty?
        ts, ta, tp, tq = bs, ba, bp, (rq.nil? ? bq : rq)
      else
        path = rp.start_with?("/") ? rp : merge(ba, bp, rp)
        ts, ta, tp, tq = bs, ba, remove_dot_segments(path), rq
      end
      recompose(ts, ta, tp, tq, rf)
    end

    def merge(base_authority, base_path, ref_path)
      return "/#{ref_path}" if base_authority && base_path.empty?

      i = base_path.rindex("/")
      i ? base_path[0..i] + ref_path : ref_path
    end

    # RFC 3986 section 5.2.4, in one pass over the path: the output is kept as a list of segments, so that a
    # ".." takes one off without copying what stands before it.
    def remove_dot_segments(path)
      start = 0
      loop do
        if path[start, 3] == "../" then start += 3
        elsif path[start, 2] == "./" then start += 2
        else break
        end
      end
      rest = path[start..]
      return +"" if rest == "." || rest == ".."

      out = []
      unless rest.start_with?("/") || rest.empty?
        first = rest.index("/") || rest.length
        out << rest[0...first]
        rest = rest[first..]
      end
      segments = rest.split("/", -1).drop(1)
      segments.each_with_index do |segment, i|
        last = i == segments.size - 1
        case segment
        when "." then out << "/" if last
        when ".."
          out.pop
          out << "/" if last
        else out << "/#{segment}"
        end
      end
      out.join("")
    end

    def recompose(scheme, authority, path, query, fragment)
      s = +""
      s << scheme << ":" if scheme
      s << "//" << authority if authority
      s << path
      s << "?" << query if query
      s << "#" << fragment if fragment
      s.freeze
    end

    # The base an xml:base value or a host gives: without its fragment (RFC 3986 §5.1).
    def without_fragment(iri) = iri.sub(/#.*\z/m, "")
  end
end

if $PROGRAM_NAME == __FILE__
  # RFC 3986 §5.4, normal and abnormal examples.
  base = "http://a/b/c/d;p?q"
  cases = {
    "g:h" => "g:h", "g" => "http://a/b/c/g", "./g" => "http://a/b/c/g", "g/" => "http://a/b/c/g/",
    "/g" => "http://a/g", "//g" => "http://g", "?y" => "http://a/b/c/d;p?y", "g?y" => "http://a/b/c/g?y",
    "#s" => "http://a/b/c/d;p?q#s", "g#s" => "http://a/b/c/g#s", "g?y#s" => "http://a/b/c/g?y#s",
    ";x" => "http://a/b/c/;x", "g;x" => "http://a/b/c/g;x", "g;x?y#s" => "http://a/b/c/g;x?y#s",
    "" => "http://a/b/c/d;p?q", "." => "http://a/b/c/", "./" => "http://a/b/c/", ".." => "http://a/b/",
    "../" => "http://a/b/", "../g" => "http://a/b/g", "../.." => "http://a/", "../../" => "http://a/",
    "../../g" => "http://a/g", "../../../g" => "http://a/g", "../../../../g" => "http://a/g",
    "/./g" => "http://a/g", "/../g" => "http://a/g", "g." => "http://a/b/c/g.", ".g" => "http://a/b/c/.g",
    "g.." => "http://a/b/c/g..", "..g" => "http://a/b/c/..g", "./../g" => "http://a/b/g",
    "./g/." => "http://a/b/c/g/", "g/./h" => "http://a/b/c/g/h", "g/../h" => "http://a/b/c/h",
    "g;x=1/./y" => "http://a/b/c/g;x=1/y", "g;x=1/../y" => "http://a/b/c/y",
    "g?y/./x" => "http://a/b/c/g?y/./x", "g?y/../x" => "http://a/b/c/g?y/../x",
    "g#s/./x" => "http://a/b/c/g#s/./x", "g#s/../x" => "http://a/b/c/g#s/../x", "http:g" => "http:g"
  }
  bad = cases.reject { |ref, want| Rbonto::IRI.resolve(base, ref) == want }
  puts "RFC 3986 §5.4: #{cases.size - bad.size} of #{cases.size} agree"
  bad.each { |ref, want| puts "  #{ref.inspect}: got #{Rbonto::IRI.resolve(base, ref).inspect}, want #{want.inspect}" }
  puts Rbonto::IRI.resolve("http://example.org", "relfile")
  puts Rbonto::IRI.resolve("http://example.org/dir/file#frag", "")
  puts Rbonto::IRI.resolve("http://example.org/dir/file", "#frag")
  puts Rbonto::IRI.resolve("mailto:Jeremy_Carroll@hp.com", "#foo")
end
