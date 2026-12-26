# frozen_string_literal: true

# The mod's one window onto L2 (design INV-14). The Claude Code mod runs
#   ruby probe.rb --session <id> [--since <iso8601>]
#   ruby probe.rb --session <id> --transcript <path> --window <tokens> --start <tokens>
# and reads one JSON object from stdout: the config figures, the wording of
# the two requests, the compaction instructions and the read-back, and this
# session's latest handoff with whether it counts: written at or after --since
# (the request of a driven cycle), or else at or after the first answer since
# the last compaction whose usage reached the threshold or the start of the
# host's own compaction, whichever is lower.
# Read only: it writes no state and no L2 entry, so the v0.3 hooks' cycle is
# left to the hooks. On failure it prints {"ok":false,"error":...} and exits 1.
require 'optparse'
require_relative 'common'
require_relative 'usage_reader'

H = CompactionHandoffHook

module CompactionHandoffProbe
  module_function

  # The time of the first answer of this cycle at or above `point`, nil when
  # none is recorded. A host compaction leaves a boundary record.
  def crossed_at(path, point)
    at = nil
    File.foreach(path, mode: 'rb') do |line|
      if line.include?('"compact_boundary"') && boundary?(line)
        at = nil
      elsif at.nil? && (tokens = H::UsageReader.usage_of(line)) && tokens >= point
        at = Time.iso8601(JSON.parse(line)['timestamp'])
      end
    end
    at
  rescue SystemCallError => e
    raise H::Unreadable, "transcript unreadable (#{e.class})"
  end

  def boundary?(line)
    JSON.parse(line)['subtype'] == 'compact_boundary'
  rescue JSON::ParserError
    false
  end

  def positive(value, name)
    Integer(value, 10).tap { |n| raise H::Unreadable, "#{name} must be positive" unless n.positive? }
  end

  # These texts are prompts the session reads as the operator's.
  def shown(name)
    H.shown(name)
  end

  def entry_json(entry)
    entry && { 'name' => entry[:name], 'session' => entry[:session], 'written_at' => entry[:written_at].iso8601(3) }
  end

  def request_text(cfg, sid, near)
    lines = ['This session has passed its compaction request point. Write your handoff to L2 now with ' \
             'context_save, in your own words:']
    lines.concat(H.handoff_rules(cfg[:tag], sid))
    unless near.empty?
      lines << "Not counted: #{shown(near.first[:name])} has the name but its frontmatter does not carry " \
               "`#{H::FRONTMATTER_KEY}: #{sid}`."
    end
    lines << 'Write only the handoff in this turn, then end the turn. The session is compacted right after ' \
             'it, and the next turn tells you which entry to read back.'
    lines << H.request_bounds
    lines.join("\n")
  end

  # The same request to work that is running (INV-29): that work goes on.
  def note_text(cfg, sid, near)
    lines = ['[compaction_handoff] This conversation is about to be compacted. The compaction is held off for a ' \
             'short while so that you can save your notes first. Write your handoff to L2 now with context_save, in ' \
             'your own words:']
    lines.concat(H.handoff_rules(cfg[:tag], sid))
    unless near.empty?
      lines << "Not counted: #{shown(near.first[:name])} has the name but its frontmatter does not carry " \
               "`#{H::FRONTMATTER_KEY}: #{sid}`."
    end
    lines << 'Do this as your next step, before any other tool call. The work you are doing goes on after the save ' \
             'and through the compaction: do not end the turn for it, and do not stop to report.'
    lines << H.request_bounds
    lines.join("\n")
  end

  # An entry named like a handoff but without the session frontmatter may still
  # hold the agent's notes; name it rather than say nothing exists.
  def near_note(near)
    return '' if near.empty?

    " An entry named like a handoff but without the session frontmatter exists: #{shown(near.first[:name])} " \
      "(L2 session #{shown(near.first[:session])}); it may hold your notes."
  end

  def compact_instructions(handoff, near = [])
    unless handoff
      return 'No handoff was written before this compaction; keep in the summary what is in progress and the ' \
             "next step.#{near_note(near)}"
    end

    "The agent wrote its handoff to L2 as #{shown(handoff[:name])} (L2 session #{shown(handoff[:session])}) " \
      'just before ' \
      'this compaction. Keep that name in the summary; the next turn reads the handoff back.'
  end

  def readback_text(cfg, sid, handoff, near = [])
    if handoff
      "This session (#{sid}) was compacted after your handoff. Read it first: #{shown(handoff[:name])} " \
        "(L2 session #{shown(handoff[:session])}). #{H::NOTES_FRAME} Then do the check the compaction notice " \
        'describes, if it gives one, and close it as it says; after that decide from both how to continue. ' \
        'What of this you have already done since the compaction, do not repeat. ' \
        'Background work it mentions, such as a peer_message watch, may still be running: check before ' \
        'starting it again.'
    else
      "This session (#{sid}) was compacted, but no handoff of this session written since the request was " \
        "found under #{H.handoff_prefix(cfg[:tag], sid)}*.#{near_note(near)} Rely on the summary above; " \
        'background work, such as a peer_message watch, may still be running: check before starting it again.'
    end
  end

  def run(argv)
    opts = {}
    OptionParser.new do |o|
      o.on('--session ID') { |v| opts[:session] = v }
      o.on('--since TIME') { |v| opts[:since] = v }
      o.on('--transcript PATH') { |v| opts[:transcript] = v }
      o.on('--window TOKENS') { |v| opts[:window] = positive(v, 'the window') }
      o.on('--start TOKENS') { |v| opts[:start] = positive(v, 'the start') }
    end.parse!(argv)
    sid = H.session_id({ 'session_id' => opts[:session] })
    since = opts[:since] && Time.iso8601(opts[:since])
    dir = H.data_dir
    cfg = H.config
    if since.nil? && opts[:transcript]
      raise H::Unreadable, '--transcript needs --window and --start' unless opts[:window] && opts[:start]

      point = [cfg[:request_point], (cfg[:request_ratio] * opts[:window]).floor, opts[:start]].min
      crossed = crossed_at(opts[:transcript], point)
      # Entries carry the file's time, records the second they were written in.
      since = crossed && Time.at(crossed.to_i)
    end
    found, near = H.handoffs(H.l2(dir), dir, cfg[:tag], sid)
    latest = found.first
    fresh = !!(latest && since && latest[:written_at] >= since)
    current = fresh ? latest : nil
    {
      'ok' => true,
      'session' => sid,
      'compact_at_tokens' => cfg[:compact_at_tokens],
      'request_ratio' => cfg[:request_ratio],
      'request_point' => cfg[:request_point],
      'compact_after_handoff' => cfg[:compact_after_handoff],
      'handoff' => entry_json(latest),
      'fresh' => fresh,
      'request_text' => request_text(cfg, sid, near),
      'note_text' => note_text(cfg, sid, near),
      'compact_instructions' => compact_instructions(current, near),
      'readback_text' => readback_text(cfg, sid, current, near)
    }
  end
end

if $PROGRAM_NAME == __FILE__
  begin
    $stdout.write(JSON.generate(CompactionHandoffProbe.run(ARGV.dup)) + "\n")
  rescue H::Unreadable, OptionParser::ParseError, ArgumentError => e
    $stdout.write(JSON.generate({ 'ok' => false, 'error' => e.message[0, 200] }) + "\n")
    exit 1
  rescue StandardError, LoadError => e
    $stdout.write(JSON.generate({ 'ok' => false, 'error' => "#{e.class}: #{e.message[0, 200]}" }) + "\n")
    exit 1
  end
end
