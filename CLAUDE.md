# Claude Agent Rules

ClaudePill is a macOS menu bar app (Swift 6, SwiftPM, macOS 14+) that shows which Claude Code sessions are working and which one waits for the user. It receives Claude Code hook events on `127.0.0.1:47824`. The sibling app AgentPill lives in [vs-code-ai-os-widget](https://github.com/madebypatrik/vs-code-ai-os-widget) and shares the same design; keep shared behavior in sync when changing one of them.

## Commands

| Task | Command |
|---|---|
| Build | `swift build` |
| Test | `swift test` |
| Build the .app | `scripts/build-app.sh` (add `--dmg` for a disk image) |
| Install locally | `scripts/install.sh` (builds, copies to `/Applications`, login item, hooks) |
| Regenerate icon | `scripts/make-icon.sh` |
| Render UI previews | `.build/debug/ClaudePill --render-previews <dir>` |
| Send fake events | `scripts/send-test-event.sh flow` |

## Files outside the repo that the app touches

| Path | Written by | Purpose |
|---|---|---|
| `~/.claudepill/report.sh` | `--install-hooks` | Forwards hook payloads to the app |
| `~/.claude/settings.json` | `--install-hooks` | Hook entries are merged in; existing hooks are kept |
| `~/.claude/settings.json.claudepill.bak` | `--install-hooks` | Backup taken before the first change |
| ClaudePill's `UserDefaults` | the app | Settings, and `turnDurations`: lengths in seconds of the latest 300 answers, and `pausedSessions` |
| `~/.claudepill/groups.json` | User (read only) | Optional own project groups |
| `/Applications/ClaudePill.app` | `scripts/install.sh` | Installed app |
| `~/.claude/projects/**/*.jsonl` | Claude Code (read only) | Chat names (`custom-title` / `ai-title` lines) |
| `~/Library/Application Support/Claude/claude-code-sessions/*/*/local_*.json` | Claude app (read only) | Maps a CLI session id to the desktop chat id for `claude://code/continue?session=local_…` |

## Rules

- Run `swift test` before every commit. All tests must pass.
- The hook installer must never overwrite a `settings.json` it cannot parse, and must only touch hook groups whose command contains `/.claudepill/report.sh`. When testing the installer, point it at a copy with `CLAUDEPILL_HOME`.
- `report.sh` must never write to stdout and must always exit 0. Hook output is injected into Claude's context. Its pid lookup (`X-Claude-Pid`) runs inside a block that sends all output to `/dev/null`. The app rewrites an outdated `report.sh` on launch through `HookInstaller.refreshScriptIfOutdated()`, which never touches `settings.json`.
- Background jobs are confirmed only through `ProcessInspector`: direct children of a verified `claude` pid, checked for the shell-snapshot path (a `Bash` hook event with `run_in_background` shows one at once). Never keep or show their commands.
- The event server must stay bound to `127.0.0.1` and keep rejecting requests that carry an `Origin` header.
- Transcripts are read only through `TranscriptTitle.allowedPath` (`.jsonl` under `~/.claude/projects`). Never keep or show anything from them but the title.
- Time left (`TurnEstimator`) is an upper bound from earlier answer lengths, never a countdown. Store only the lengths, and from Claude's task list keep only step states (`PlanProgress`), never the text.
- `GroupClassifier` is the only thing that sends chat data out: title and folder name, only with grouping on (off by default), with no tools, hooks or saved session.
- Camera frames for hand gestures are analysed in memory only (`CameraGestureService`). Never write a frame, a video or hand points to disk or log, and keep gestures off by default.
- Keep `ClaudePillCore` free of AppKit and SwiftUI so the state machine stays unit-testable. Time is always passed in.
- Never commit personal data: no real home paths, client or project names, emails or tokens. Fixtures and previews use `/Users/dev/projects/my-app`.
- Never commit `.build/`, `build/` or `.env*` files.
- UI strings are Swedish; README and code comments are English.
- Use the git skills in `.claude/skills/` for branches, commits, pushes and PRs. Show commit messages and PRs for review before creating them.
