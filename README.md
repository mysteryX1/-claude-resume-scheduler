# claude-resume-scheduler

> Schedule [Claude Code](https://claude.com/claude-code) to wake up at a later time, resume one of your previous conversations in its original working directory, and automatically send it a prompt — so it keeps working while you sleep or are away.
>
> Built for **Windows** (pure PowerShell, zero dependencies).

[简体中文文档 → README.zh-CN.md](README.zh-CN.md)

![platform](https://img.shields.io/badge/platform-Windows-blue)
![shell](https://img.shields.io/badge/PowerShell-5.1%2B-5391FE)
![license](https://img.shields.io/badge/license-Apache--2.0-green)

---

## Why this exists

Claude Code usage is capped by a **rate limit that resets on a fixed schedule**. If you burn through your quota during the day, then close your laptop and go to bed (or head out), Claude Code just sits idle until the next reset — that's wasted capacity you already paid for.

On Linux/macOS you'd reach for `cron` or `at`. On Windows that story is clunky. This script is the lightweight Windows answer: **pick a past conversation, set a target time, walk away.** When the clock hits your time (e.g. right after your quota resets), it relaunches `claude`, resumes the exact conversation you chose — in the exact directory it was running in — and types in the instruction you left for it.

In short: stop leaving Claude Code idle overnight when you're rate-limited.

## How it works

1. Scans every Claude Code session log (`*.jsonl`) under `~/.claude/projects`.
2. Parses the **real session UUID** and the **original working directory (`cwd`)** out of each log's contents. It deliberately never treats an `agent-xxxx` id as a session id.
3. Lets you pick a session — interactively from a list, or automatically (latest / by id / by project directory).
4. Waits until your target time (with periodic countdown logging).
5. `cd`s into the session's original directory and runs `claude --resume <UUID>`.
6. Once the Claude Code TUI is up, a background helper pastes your `-Message` into the prompt and presses Enter (twice, with a delay) to reliably submit it.

## Requirements

- **Windows** with Windows PowerShell 5.1 (built in) or PowerShell 7+.
- **Claude Code** installed and `claude` available on your `PATH`.
- At least one prior conversation (i.e. some `*.jsonl` files exist under `~/.claude/projects`).

## Quick start

```powershell
# From the folder containing the script:
.\claude-resume-session-picker.ps1
```

This shows your recent resumable sessions, lets you pick one, then resumes it immediately.

To **schedule** a resume and **auto-send a prompt** when the time comes:

```powershell
# At 03:30 tonight, resume the chosen session and tell it to keep going.
.\claude-resume-session-picker.ps1 -At "03:30" -Message "Continue the refactor we discussed. Run the tests when done."
```

> **Tip:** If PowerShell blocks the script, allow local scripts for your user once:
> ```powershell
> Set-ExecutionPolicy -Scope CurrentUser RemoteSigned
> ```

## Parameters

| Parameter | Default | Description |
|---|---|---|
| `-Message` | `""` | Text auto-pasted into Claude Code after resume and submitted. Leave empty to just resume. |
| `-At` / `-ResetTime` | `now` | Target time. Accepts `now`, `HH:mm` (e.g. `15:30`, rolls to tomorrow if already past), or a full datetime (e.g. `2026-06-12 15:30`). |
| `-AfterMinutes` | `0` | Wait N minutes from now. Takes precedence over `-At` when greater than 0. |
| `-Recent` | `30` | How many recent sessions to list in the interactive picker. |
| `-ParseFiles` | `300` | Max number of `.jsonl` files to scan (most recent first). |
| `-PasteDelaySeconds` | `6` | Seconds to wait after launching the TUI before pasting `-Message`. |
| `-EnterDelayMs` | `800` | Milliseconds to wait after paste before pressing Enter. |
| `-SessionId` | `""` | Resume a specific session by UUID (prefix match allowed). Skips the picker. |
| `-ProjectDir` | `""` | Only consider sessions whose original directory matches this path. |
| `-AutoLatest` | off | Skip the picker and use the most recently modified session. |
| `-Safe` | off | Launch **without** `--dangerously-skip-permissions` (Claude will ask for permissions normally). |
| `-NoWait` | off | Skip the wait and run immediately, even if `-At` is in the future. |
| `-NoAutoPaste` | off | Don't auto-paste; only copy `-Message` to the clipboard for you to paste manually. |
| `-NoEnter` | off | Paste the `-Message` but do **not** auto-press Enter (you review and submit). |

## Examples

```powershell
# Resume the latest session right now, no prompt.
.\claude-resume-session-picker.ps1 -AutoLatest

# In 90 minutes, resume the latest session and send a prompt.
.\claude-resume-session-picker.ps1 -AutoLatest -AfterMinutes 90 -Message "Pick up where we left off."

# Resume a specific session (by UUID prefix) at a specific datetime.
.\claude-resume-session-picker.ps1 -SessionId 1a2b3c4d -At "2026-06-13 06:00" -Message "Run the full test suite and fix failures."

# Only look at sessions from one project, pick interactively, run safely (permission prompts on).
.\claude-resume-session-picker.ps1 -ProjectDir "F:\my-project" -Safe

# Schedule, but paste without auto-submitting so you can review first.
.\claude-resume-session-picker.ps1 -At "22:00" -Message "Draft the migration plan." -NoEnter
```

## Notes & caveats

- **Auto-paste needs the window in the foreground.** The submit step uses Windows `SendKeys`, which targets whatever window is focused. Keep the terminal running Claude Code in front while it fires. Two Enters (with a short delay) are sent because the TUI sometimes swallows the first one.
- **`--dangerously-skip-permissions` is ON by default** so the scheduled run isn't blocked waiting for you to approve actions. Use `-Safe` if you'd rather keep permission prompts. Only run unattended sessions on work you trust.
- **UTF-8 logs.** Claude Code's `.jsonl` logs are UTF-8; the script reads them as UTF-8 explicitly so non-ASCII paths/titles (e.g. Chinese) display correctly on Windows PowerShell 5.x.
- **The wait is foreground.** The script waits in the terminal until your target time. To survive logoff / closed terminal, schedule it via Task Scheduler (below).

## Running fully unattended (Windows Task Scheduler)

The script's own wait keeps a terminal open. If you want it to fire even with no terminal session open, let **Task Scheduler** handle the timing and run the script with `-NoWait`:

```powershell
# Create a one-time task that fires at 03:30 and resumes the latest session.
$action  = New-ScheduledTaskAction -Execute "powershell.exe" `
  -Argument '-NoProfile -ExecutionPolicy Bypass -File "F:\claude-1\claude-resume-session-picker.ps1" -AutoLatest -NoWait -Message "Continue."'
$trigger = New-ScheduledTaskTrigger -Once -At 3:30AM
Register-ScheduledTask -TaskName "ClaudeResume" -Action $action -Trigger $trigger
```

> Auto-paste still needs an interactive desktop session, so keep the user logged in (just locked is usually fine) rather than running the task as a hidden service.

## License

[Apache License 2.0](LICENSE) © 2026 The claude-resume-scheduler Authors.

## Disclaimer

This is an unofficial community helper and is not affiliated with or endorsed by Anthropic. "Claude" and "Claude Code" are trademarks of Anthropic. Use at your own risk, especially when running unattended sessions with permissions skipped.
