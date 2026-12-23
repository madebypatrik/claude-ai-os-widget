<p align="center"><img src="Resources/AppIcon.png" width="128" alt="ClaudePill icon"></p>

# 💊 ClaudePill

[![macOS](https://img.shields.io/badge/macOS-14+-black.svg)](https://www.apple.com/macos/)
[![Swift](https://img.shields.io/badge/Swift-6-orange.svg)](https://swift.org)
[![License](https://img.shields.io/badge/License-MIT-yellow.svg)](LICENSE)

> **A menu bar pill that shows which Claude Code sessions are working, and which one is waiting for you.**

![ClaudePill and AgentPill in action](promo/agentpill-story.gif)

🎬 Full-quality video: [agentpill-story.mp4](promo/agentpill-story.mp4)

## 💡 For Non-Technical Users

**Think of it as a small status light for all your Claude Code sessions, sitting in the menu bar.**

🔍 **The Problem**: You run Claude Code in several projects at once, in the Claude app or the terminal. One of them finished ten minutes ago and has been waiting for you ever since, but you were reading something else.

✨ **The Solution**: ClaudePill listens to Claude Code's own hooks. When a session needs approval or has answered, the pill turns orange, a card tells you which project and what it needs, and one click takes you there.

**Perfect for**: Anyone who keeps several Claude Code sessions running while doing other work.

> 💙 Using GitHub Copilot in VS Code? The sibling app **AgentPill** (repo [`vs-code-ai-os-widget`](https://github.com/madebypatrik/vs-code-ai-os-widget)) does the same for VS Code, in VS Code blue. Both can run side by side, and their cards never overlap.

## ⚡ What This Does

- 🟠 **Lives in the menu bar** — a small pill in Claude orange: a status ring and a timer, nothing more
- 📋 **Every session at a glance** — see which projects are working and which are waiting
- 🏷️ **Chat names** — each session shows its chat name (the one you see in Claude) with the project folder below
- ⏳ **Rough time left** — while Claude works, a small clock shows how soon it is usually done, and the row shows which step of its task list it is on
- ✋ **Exact approvals** — uses Claude Code's `PermissionRequest` hook, so there is no guessing
- 🫧 **Calm reminder** — the card shows for 10 seconds, then the pill keeps breathing softly until you answer
- 🙈 **Stays out of the way** — no card while the Claude app is already in front, only the pill
- ⏰ **Snooze** — "Påminn om 5 min" or × hides the card; it comes back if Claude is still waiting
- 🔒 **Local only** — nothing leaves your Mac unless you turn on grouping
- 🚀 **Starts at login**

## 🚦 States

| Claude Code event | Pill shows |
|---|---|
| `SessionStart` | Ready (the session appears in the list) |
| `UserPromptSubmit`, `PostToolUse` | Spinning gray ring — working |
| `PermissionRequest`, `Notification` (`permission_prompt`) | 🟠 ring — waiting for approval |
| `PreToolUse` for `AskUserQuestion` / `ExitPlanMode` | 🟠 ring — Claude has a question |
| `Stop`, `Notification` (`idle_prompt`) | 🟢 ring — your turn |
| `SessionEnd` | Session removed |

Next to the ring, a timer shows how long the most urgent session has been in its current state. Hover the pill for the state in words.

**Background jobs.** While a command Claude started with `run_in_background` is running, also while Claude works on, the menu bar pill and the chat's dot get a pulsing green and yellow ring and the row says "Bakgrundsjobb kör". A chat with a running job is never auto-removed. Only shell commands are detected (Bash and Monitor); background subagents run inside Claude's own process and do not show.

**Time left.** The clock on a working row (`<5 min`) is an upper bound, not a countdown: about 80 % of your earlier answers that ran this long were done within that time. It can go up while Claude works. It is hidden for the first 30 seconds, when fewer than 15 earlier answers ran longer than the current one (so a new install shows nothing at first), when the bound is above 15 minutes, and for the rest of an answer that waited for you. "steg 2/5" shows when Claude keeps a task list in the Claude app.

The UI is in Swedish.

## 🚀 Quick Start

### What You Need
- macOS 14 (Sonoma) or later
- Xcode command line tools (`xcode-select --install`)
- Claude Code (the Claude desktop app's Code tab or the CLI)

---

### Option 1 — With Claude Code *(recommended)*

Open [Claude Code](https://claude.ai/claude-code) in a folder of your choice and say:

> *"Clone this repo, build ClaudePill and install it"*

---

### Option 2 — Without AI

**1. Download and install**
```bash
git clone https://github.com/madebypatrik/claude-ai-os-widget.git
cd claude-ai-os-widget
scripts/install.sh
```
This builds the app, copies it to `/Applications`, turns on start at login and adds the hooks to `~/.claude/settings.json`.

**2. Start a new Claude Code session** — hooks apply to sessions started after the install.

## 🎬 Day-to-Day Use

- **Left click** the pill to open or close the card
- **Right click** for settings, hooks and quit
- **Öppna Claude** opens the chat that waits for you (or the Claude app) and closes the card
- **Click a session** (or its notification) to open that exact chat in the Claude app. Sessions started in a terminal just bring Claude forward
- **Påminn om 5 min** hides the card for 5 minutes, **×** for 2 minutes
- **Groups** (menu → Gruppera med Claude Sonnet, off by default): the card sorts sessions by project. Click a chip to show or hide a group; every chip keeps its count, and a dot means a hidden session waits for you. Right-click a row to move it
- **⏸** on a session row puts it in the **Pausade** list at the bottom of the card, folded away with a count. It stays silent until you take it back (▶) or send it a new prompt, and survives a restart
- **×** on a session row closes only that session; it comes back when you send a new prompt or Claude needs you again

### ✋ Hand gestures (optional)
Right click the pill and turn on **Gester med kameran**. It is off by default, and the camera light stays on while it runs.

| Gesture | What it does |
|---|---|
| Open hand, swipe right / left | Next / previous tab (sends ⌃Tab / ⌃⇧Tab to the app in front) |
| Two fingers (V), swipe right / left | Next / previous open app |
| Thumbs up, held for half a second | Opens the chat that waits for you |

After a gesture the app waits one second before it reacts again. macOS asks for Camera access, and tab switching also needs Accessibility (System Settings → Privacy & Security → Accessibility). Being ad hoc signed, the app has to be allowed again after each rebuild.

### Try it without Claude Code
```bash
scripts/send-test-event.sh flow       # the whole flow
curl -s 127.0.0.1:47824/state         # current state as JSON
```

## 🛠️ How It Works

```
Claude Code ──hook──▶ ~/.claudepill/report.sh ──POST──▶ 127.0.0.1:47824 ──▶ ClaudePill
```

1. The installer merges ClaudePill's hooks into `~/.claude/settings.json`. Your existing hooks are kept, and the file is backed up to `~/.claude/settings.json.claudepill.bak` first. A file that cannot be parsed is never overwritten.
2. `report.sh` forwards each hook payload to the app on localhost and always exits 0, so it can never block Claude.
3. A pure state machine turns events into states per session.
4. `report.sh` also sends the pid of the `claude` process that ran the hook (`X-Claude-Pid` header). Every 5 seconds the app lists that process's child processes; while a tool is running only "no shell at all" is believed, and a `Bash` hook event with `run_in_background` shows the job at once. A shell that loaded a Claude Code shell snapshot (`~/.claude/shell-snapshots/`) means a background job is still running.
5. The chat name is read from the session's transcript (`transcript_path` in the hook payload). Only `custom-title` and `ai-title` lines are parsed, and after the first read only new lines are read.

### Development
```bash
swift test                                           # state machine, hook decoding, HTTP parser
.build/debug/ClaudePill --render-previews <dir>      # PNGs of the pill and card in every state
scripts/make-icon.sh                                 # regenerate Resources/AppIcon.icns
scripts/build-app.sh --dmg                           # build/ClaudePill.app + .dmg
```

| Folder | Contents |
|---|---|
| `Sources/ClaudePillCore` | Pure logic: `HookEvent`, `Session`, `StateMachine`, `HTTPRequestParser`, `TranscriptTitle`, `BackgroundJobDetector`, `TurnEstimator`, `PlanProgress` |
| `Sources/ClaudePill/App` | `@main`, `AppDelegate`, `SessionStore`, `AppSettings` |
| `Sources/ClaudePill/UI` | Pill, card, panel, status item, onboarding, settings |
| `Sources/ClaudePill/Services` | `EventServer`, `FocusWatcher`, `Notifier`, `HookInstaller`, `ClaudeLauncher`, `ProcessInspector` |

## 🔒 Security and Privacy

- By default no AI and no network beyond localhost: nothing is sent from your Mac. The one exception is grouping, which is off until you turn it on (see below).
- The server listens on `127.0.0.1` only. Requests with an `Origin` header (every browser request) are rejected with 403.
- Any program on your Mac can post an event to the port. That only affects what the pill shows.
- To open the right chat, the app looks up the chat's id in the Claude app's session files (`~/Library/Application Support/Claude/claude-code-sessions`). It only searches for the session id and never keeps their content.
- To get chat names, the app reads transcripts, but only `.jsonl` files inside `~/.claude/projects`. Other paths in a payload are ignored, and only the title lines are kept.
- To spot background jobs, the app reads the argument lists of the `claude` process's direct child processes (your own processes only). It only checks for the shell-snapshot path and never keeps or shows the command.
- To keep the pause list across restarts, the app stores each paused chat's id, folder, chat name, transcript path and pause time in its own preferences. They are removed when the chat is resumed or removed.
- To estimate the time left, the app stores the lengths in seconds of your latest 300 answers in its own preferences, without project, chat name or date. From Claude's task list it only keeps the state of each step, never the text.
- The hook script never writes to stdout, so it cannot inject anything into Claude's context.
- Hand gestures (off by default) use the built-in camera. Each frame is analysed in memory with Apple's Vision framework, about 15 times a second, and dropped at once: no image, video or hand data is stored or sent.

### Uninstall
```bash
/Applications/ClaudePill.app/Contents/MacOS/ClaudePill --uninstall-hooks
/Applications/ClaudePill.app/Contents/MacOS/ClaudePill --unregister-login-item
rm -rf /Applications/ClaudePill.app
```

**Groups and Claude.** When grouping is on, ClaudePill runs your `claude` CLI once per new chat with Claude Sonnet, sending the chat name and the project folder name. This uses a little of your Claude usage. The call has no tools, hooks or saved transcript. With grouping off, nothing is sent. Your own groups can go in `~/.claudepill/groups.json`: `[{"name": "…", "description": "…"}]`.

## 🧩 Claude Code Skills

This repo ships with git skills in `.claude/skills/`, and project rules for the agent in [CLAUDE.md](CLAUDE.md). Every skill shows you what it will do and waits for your approval.

| Skill | What it does | Example |
|---|---|---|
| `git-branch` | Creates a `feature/`, `fix/` or `chore/` branch | *"Start a branch for the snooze setting"* |
| `git-commit` | Stages the right files and drafts a commit message for review | *"Commit this"* |
| `git-push` | Pushes the branch and sets the upstream if needed | *"Push it"* |
| `git-pr` | Opens a pull request against `main` with summary and test steps | *"Open a PR"* |
| `git-ship` | Commit, push and PR in one guided flow | *"Ship it"* |

## 🤝 Contributing

Improvements welcome!
1. Fork the repository
2. Create your feature branch
3. Run `swift test`
4. Submit a pull request

## 📄 License

MIT License — free to use and modify. See [LICENSE](LICENSE).

---

⭐ **Star this repo if it saves you from a waiting session!**

*Built by [@madebypatrik](https://github.com/madebypatrik) - Built with [Claude Code](https://claude.ai/claude-code)*
