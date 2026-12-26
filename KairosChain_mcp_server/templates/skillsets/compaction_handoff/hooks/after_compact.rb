# frozen_string_literal: true

# SessionStart hook, matcher "compact" (design INV-6, INV-7). Every compaction
# is followed by a notice: it names this session's latest handoff and fallback
# record, marking any from an earlier cycle, or says none was found, or says
# the hook could not tell. This hook always prints its notice and exits 0, the
# path on which the host enters a SessionStart hook's output into the
# compacted context; causes of failure go to stderr as well. It ends the cycle
# first, before anything that needs the config (INV-7). A subagent's
# compaction leaves the main session's state alone.

require_relative 'common'

H = CompactionHandoffHook

FRAME = H::NOTES_FRAME

def describe(entry, ended_start)
  earlier = ended_start && entry[:written_at] < ended_start ? ', from an earlier cycle' : ''
  "#{entry[:name]} (L2 session #{entry[:session]}, written #{entry[:written_at].iso8601}#{earlier})"
end

# A check entry is worth writing only if whoever reads the handoff is sent to it.
def corrections(manager, dir, cfg, sid, handoff)
  found = H.checks(manager, dir, cfg[:tag], sid, handoff)
  return '' if found.empty?

  " Read with it what a check added or corrected: #{found.map { |c| "#{H.shown(c[:name])} (L2 session #{H.shown(c[:session])}#{'; its frontmatter cannot be read' if c[:unreadable]})" }.join(', ')}."
rescue StandardError => e
  warn "compaction_handoff: #{e.class}: #{e.message[0, 200]}"
  ' Whether a check entry corrects it could not be read; look for one whose `checks:` names it.'
end

# The notice must reach the session whatever happens to the check (INV-17);
# the same holds for corrections above.
def check_request(cfg, sid, dir, transcript, handoff)
  H.check_text(cfg[:tag], sid, dir, transcript, handoff)
rescue StandardError => e
  warn "compaction_handoff: #{e.class}: #{e.message[0, 200]}"
  'The command to check the handoff against the transcript could not be built; the handoff is unchecked.'
end

def undetermined(sid)
  "[compaction_handoff] This session (#{sid}) was compacted, but the hook could not tell whether a handoff " \
    "was saved. Handoffs of this session carry `#{H::FRONTMATTER_KEY}: #{sid}` in their frontmatter and are " \
    "not marked `kind: fallback` or `kind: check`; look only for those. #{FRAME}"
end

notice = nil
sid = nil
begin
  input = H.read_input
  sid = H.session_id(input)
  if H.subagent?(input)
    notice = '[compaction_handoff] A subagent context was compacted; this SkillSet keeps no handoff for subagents.'
  else
    dir = H.data_dir
    ended_start = nil
    begin
      existed = File.exist?(H.state_path(dir, sid))
      state = H.load_state(dir, sid)
      ended_start = Time.iso8601(state['cycle_started_at']) if existed
      H.new_cycle!(state, offset: File.size?(input['transcript_path'].to_s).to_i, reason: 'after_compact')
      H.save_state(dir, sid, state) or warn 'compaction_handoff: state could not be written'
    rescue H::Unreadable, ArgumentError => e
      warn "compaction_handoff: #{e.message}; cycle boundary not recorded"
    end
    cfg = H.config
    manager = H.l2(dir)
    found, = H.handoffs(manager, dir, cfg[:tag], sid)
    fallback = H.fallbacks(manager, dir, cfg[:tag], sid).first
    lines = ["[compaction_handoff] This session (#{sid}) was just compacted (#{H.now})."]
    lines << if found.first
               "Read your handoff first: #{describe(found.first, ended_start)}.#{corrections(manager, dir, cfg, sid, found.first)} #{FRAME}"
             else
               "No handoff of this session was found under #{H.handoff_prefix(cfg[:tag], sid)}*; rely on the summary above."
             end
    lines << if fallback && !(ended_start && fallback[:written_at] < ended_start)
               "Fallback record of this compaction (figures only, no conversation text): #{describe(fallback, ended_start)}."
             elsif fallback
               "No fallback record was written for this compaction; the latest is #{describe(fallback, ended_start)}."
             else
               'No fallback record of this session was found.'
             end
    # Only a handoff of the cycle that just ended describes what was compacted.
    if found.first && ended_start && found.first[:written_at] >= ended_start
      lines << check_request(cfg, sid, dir, input['transcript_path'].to_s, found.first)
    end
    notice = lines.join("\n")
  end
rescue StandardError, ScriptError => e
  warn "compaction_handoff: #{e.class}: #{e.message[0, 200]}"
  notice = if sid
             undetermined(sid)
           else
             '[compaction_handoff] This session was compacted, but the hook could not read its session id, so it ' \
               'cannot point to a handoff. Do not take another session\'s handoff from L2 as yours; rely on the ' \
               'summary above.'
           end
end

H.emit('SessionStart', notice)
exit 0
