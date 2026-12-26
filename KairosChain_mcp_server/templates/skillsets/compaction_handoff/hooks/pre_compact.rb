# frozen_string_literal: true

# PreCompact hook (design INV-2, INV-3). Writes the fallback record of the
# compaction that is about to run, and never blocks one: nothing it is handed
# tells a compaction that can wait from the one that rescues a session whose
# request was refused as too long, and a hold on that one ends the turn. What
# can wait is held by the mod, before this hook runs. A subagent's compaction
# is left alone. Whatever fails, the compaction proceeds: exit 0, the cause on
# stderr (INV-8).

require_relative 'common'
require_relative 'usage_reader'

H = CompactionHandoffHook

def fallback_content(name, sid, input, usage, handoff)
  size = File.size?(input['transcript_path'].to_s)
  fm = {
    'name' => name,
    'description' => "compaction_handoff fallback record for session #{sid[0, 8]} (no conversation text)",
    'tags' => %w[compaction_handoff fallback],
    H::FRONTMATTER_KEY => sid,
    'kind' => 'fallback',
    'trigger' => input['trigger'].to_s[0, 16],
    'written_at' => H.now,
    'usage_tokens' => usage && usage[:tokens],
    'usage_source' => usage ? usage[:source] : 'unavailable',
    'transcript_bytes' => size,
    'latest_handoff' => handoff && handoff[:name],
    'latest_handoff_written_at' => handoff && handoff[:written_at].iso8601
  }
  <<~MD
    #{YAML.dump(fm).chomp}
    ---

    # Fallback record (compaction_handoff)

    Written by the PreCompact hook without a model. It holds no conversation text: only the figures in the
    frontmatter. The agent's own handoff, if one was written, is named in `latest_handoff`.
  MD
end

begin
  input = H.read_input
  sid = H.session_id(input)
  exit 0 if H.subagent?(input)

  raise H::Unreadable, 'transcript unreadable' unless File.readable?(input['transcript_path'].to_s)

  dir = H.data_dir
  cfg = H.config
  state = H.load_state(dir, sid)
  usage = H::UsageReader.read(input['transcript_path'], from: state['cycle_offset'])
  manager = H.l2(dir)
  found, = H.handoffs(manager, dir, cfg[:tag], sid)
  latest = found.first

  t = Time.now.utc
  name = "#{H.fallback_prefix(cfg[:tag], sid)}#{t.strftime('%Y%m%d%H%M%S')}_#{format('%06d', t.usec)}_#{Process.pid}"
  session = "compaction_handoff_#{Time.now.utc.strftime('%Y%m%d')}"
  result = manager.save_context(session, name, fallback_content(name, sid, input, usage, latest))
  warn "compaction_handoff: fallback record not written (#{result[:error]})" unless result[:success]
rescue H::Unreadable => e
  warn "compaction_handoff: #{e.message}; no fallback record"
rescue StandardError, LoadError => e
  warn "compaction_handoff: #{e.class}: #{e.message[0, 200]}; no fallback record"
end
exit 0
