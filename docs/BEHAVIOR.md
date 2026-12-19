# How the lights work

The official [SidePulse software](https://sidepulse.io/setup) tracks sessions and chooses the current status. Tuner edits the light programs and sends manual commands through the local SidePulse socket.

## Which status wins?

Open **Settings → Status priority** for the eligible session counts. A new report can change the selected status. At the same priority, the most recent update wins.

| Priority | Status | When it stops controlling the lights |
| --- | --- | --- |
| 1 | Error | The session changes, clears or expires. |
| 2 | Needs input | A relevant update resolves the request, the session expires, or an error takes priority. |
| 3 | Working | The session stops working or a higher priority takes over. Tool calls take priority over long tasks, then other work. |
| 4 | Done | New activity starts or the completion is more than 20 minutes old. |
| 5 | Idle | Another status becomes eligible. |

The local session timeout comes from **SidePulse → Settings → Behavior → Agent List → Remove sessions after**. It applies to built-in agents that stop reporting. A remote or custom source can follow other rules.

For example, if the timeout is 60 minutes, a silent local error expires about an hour after the last report. Discarding a Codex thread can leave its last status in place if no interrupt or stop report arrives. A separate error in another thread can still take priority. Tuner shows an estimated expiry time when the selected local Codex alert includes an age.

## Auto-off

Choose **Agents**, then **Auto-off** or **⌘T**. Set a delay from 1 second to 240 minutes, choose **Immediately**, or choose **Never**. The timer starts when the service sends the inactive program to the card. A pending error or input request still counts as activity.

For a 30-minute delay, Done can show for 20 minutes and Idle for the remaining 10. They share one program. If an interrupt goes straight to Idle, the full delay starts there. New work replaces the program. Reconnecting, changing brightness, or changing the pattern can restart the countdown.

**Battery** shows charge with the colors set by SidePulse. If no battery reading is available, the service shows agent activity. **Off** keeps the card dark. A temporary status returns to agent tracking when it expires. Dark hours can suppress the light during a schedule you choose.

## Quick access

The sliders menu stays available when you close the window. You can turn it off in Settings. Use **⌘Q** to quit Tuner. The official SidePulse software continues to run.

On macOS 27 or later, use the [signed download](https://github.com/Hilo-Hilo/SidePulse-Pro-App/releases/latest) or a [team-signed source build](../BUILD.md). Open **Control Center → Edit Controls** and search for **SidePulse Tuner**. Control-click a configurable button to change its action. Add more than one **Set Agent Status** button to keep favorite choices handy.

| Control | Result |
| --- | --- |
| Open SidePulse Tuner | Opens the editor. |
| Set Agent Status | Shows a selected status for a specified duration or changes the display mode. |
| Follow Agents | Cancels a manual light and resumes live status. |
| Set Brightness | Changes brightness from 1% to 100%. |
| Set Auto-Off | Changes the delay after the last agent stops. |
| Lights Off | Switches all lights off until you select another display. |

## Data on this Mac

- Tuner reads the current SidePulse snapshot from `~/.local/state/sidepulse/agent-monitor/program-status.sock`. It uses status fields for the display. It does not need conversation text.
- Agent patterns, schedules and color matches live in `~/.config/sidepulse/agent-monitor/settings.json`. Tuner checks for conflicting edits, preserves unrelated fields, and saves a first backup at `~/Library/Application Support/SidePulse Tuner/Before Tuning.json`.
- Presets, first-run state, menu visibility and temporary overrides use the app’s local preferences.
- Tuner also saves a local recovery profile for each card. It holds color matches, observations, editable pattern values and timer settings. This preserves your choices when the official software converts light patterns to named files. If another editor changes a program, Tuner checks its contents and leaves conflicting patterns under external control.
- Visible windows use file change notifications and one-time deadlines. The card runs the animations. Tuner adds no remote listener, analytics or login item.

Review the backup before restoring it. It can contain unrelated SidePulse settings and older values. Never attach raw settings, backups or session logs to a public issue.
