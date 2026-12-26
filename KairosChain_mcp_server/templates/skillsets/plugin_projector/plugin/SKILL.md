---
name: plugin_projector
description: >
  Manage Claude Code plugin projection from KairosChain SkillSets.
  Use when checking projection status, forcing re-projection, or verifying integrity.
---

# Plugin Projector

Projects KairosChain SkillSet artifacts to Claude Code plugin structure.

## Recommended Workflow

### Check Status
`plugin_project command="status"` — current projection mode, timestamp, output count

### Force Re-Projection
`plugin_project command="project" force=true` — re-project all artifacts regardless of digest

### Verify Integrity
`plugin_project command="verify"` — check if projected files match the manifest

## Automatic Projection

What a SkillSet can have projected, each named under `plugin` in its skillset.json:

| Key | In the SkillSet | In the project |
|---|---|---|
| `skill_md` | `plugin/SKILL.md` | `.claude/skills/<skillset>/SKILL.md` |
| `agents_dir` | `plugin/agents/*.md` | `.claude/agents/<skillset>-<file>` |
| `hooks` | `plugin/hooks.json` | merged into `.claude/settings.json` |
| `mod` | a folder with `.claude-plugin/plugin.json` | a link at `.claude/skills/<the plugin's name>` |
| settings of the host | `plugin/settings.json` | the operator's own `.claude/settings.local.json`; placed and taken back by `kairos-chain skillset install` / `enable` / `disable` alone, never by a projection |

A mod is code Claude Code runs in every session of the project, so a SkillSet that has one is never exchanged with
peers. Claude Code loads it only in a folder the user has trusted.

Projection runs automatically:
- On MCP server initialization (handle_initialize)
- On `kairos-chain skillset install | enable | disable | remove`, in the project the data directory belongs to
- After skill changes (skills_promote, skills_evolve, etc.) via hooks
- After SkillSet exchange (skillset_acquire, skillset_withdraw) via hooks

Run `/reload-plugins` after projection to activate new skills in Claude Code.

## Cross-Project Projection (`kairos-chain mode project`)

Project an instruction mode from one KairosChain data directory into a *different* consumer project root.

### Command shape

```
kairos-chain mode project \
  --data-dir   /path/to/source/.kairos \
  --project-root /path/to/consumer_project
```

- `--data-dir`: where the mode body is read from (`<data-dir>/skills/<active_mode>.md`).
- `--project-root`: where `CLAUDE.md` and `.claude/kairos/instruction_mode.md` are written.
- When `--data-dir` points outside the consumer workspace, `--project-root` is **required** (no plausible cwd default). `data_dir == project_root` is refused (`CoincidenceRefused`, v3.26.0).

### Which mode gets projected

The active mode is **not** chosen by the CLI — it is read from `instructions_mode` in `<data-dir>/skills/config.yml`. If that says `tutorial`, tutorial is projected even when `masa.md` exists in the same `skills/` directory.

To switch the active mode before projecting:

- Preferred: `instructions_update(mode: "masa")` MCP tool (records to blockchain).
- Direct: edit `instructions_mode:` in `<data-dir>/skills/config.yml`, then re-run `mode project`.

### Drift between config and artifact

`<data-dir>/skills/config.yml` (`instructions_mode`) and `<consumer>/.claude/kairos/instruction_mode.md` can diverge silently if `mode project` is not re-run after a config change. The CLI output line `mode : <name> v<ver>` is the authoritative record of what was last projected — compare it against `instructions_mode` to detect drift.

### After projection

Restart Claude Code in the consumer project. CLAUDE.md `@-imports` resolve only at session start; mid-session edits to the projected artifact do **not** reach Agent tool sub-agents.

## Available Tools

<!-- AUTO_TOOLS -->
