# seeds-personal-reminders

A lightweight, native macOS app (Swift + SwiftUI) for personal task lists and recurring reminders,
built around Markdown. Have an LLM (or yourself) write a checklist, import it, and immediately get a
categorized, working reminder list. No server, no account, no network access: your data stays on your Mac.

## Features

- **Markdown in, Markdown out.** `# List`, `## Category`, `- [ ] Task`, with optional `due`, `repeat`,
  `priority`, `notify` and `notes` metadata. Export reproduces the same syntax, so round trips are lossless.
- **Safe import.** Always previewed, duplicates detected, malformed metadata reported (never silently dropped),
  cancellable, and a backup is made first.
- **Recurring tasks vs. repeating notifications.** Recurring tasks (daily, weekly on chosen weekdays, monthly,
  custom intervals) advance to the next occurrence when completed, without piling up overdue copies. One-time
  tasks can nag daily or weekly until you complete them.
- **Native notifications** scheduled with macOS, so they fire while the app is closed. Optional weekly review
  prompt per list.
- **Desktop widget**: a compact, resizable panel of outstanding tasks pinned to your desktop.
- **Count badge** for a primary list on the Dock icon, in the menu bar and in the toolbar
  (red when tasks remain, green at zero).
- Collapsible categories, drag and drop, multi-select, inline editing, undo, light and dark mode, local backups.

## Requirements

- macOS 26 or later
- Xcode 26 (or its command line tools) with Swift 6.2+

The build script builds for the architecture of the machine it runs on (Intel or Apple Silicon).
Only Apple frameworks are used.

## Install

```sh
git clone <your-repo-url> seeds-personal-reminders
cd seeds-personal-reminders
./scripts/build_app.sh --install     # builds and copies "Personal Reminders.app" to /Applications
```

Without `--install` the app is left in `build/`. The app is ad-hoc signed, not notarized, so the first
launch from Finder may be blocked by Gatekeeper: right-click the app and choose **Open** (or allow it under
System Settings > Privacy & Security). Because it is built locally on your machine, this is usually not needed.

To uninstall, delete `/Applications/Personal Reminders.app`. Your data is separate (see
[Data and privacy](#data-and-privacy)).

## Quick start

1. Launch the app and click **Import Markdown…** (⌘I), then pick `Examples/PersonalAdmin.md`
   (or use Help > Load Example List…).
2. Review the preview and click **Import**. You get a list with four categories and 16 tasks; the
   "Weekly Maintenance" tasks repeat weekly.

Other ways in: drag a `.md` file onto the window, double-click one in Finder (Open With), or press ⇧⌘I
and paste text.

### Generating a list with an LLM

Paste something like this into your LLM of choice, then save or paste the result into the app:

```text
Write a task list in Markdown using exactly this format: "# " for the list name, "## " for categories,
"- [ ] " for tasks. Under a task you may add indented metadata lines: "  - due: YYYY-MM-DD" (optionally
"YYYY-MM-DD HH:mm"), "  - repeat: daily|weekly|monthly|weekly on mon,thu|every 3 days",
"  - priority: high|medium|low", "  - notify: daily 09:00" and "  - notes: text".
Topic: <describe what you need to get done>
```

## Using the app

| Action | How |
| --- | --- |
| New task / category / list | ⌘N / ⇧⌘N / ⌥⌘N, or the toolbar |
| Edit a title | Click it; Return commits |
| Complete | Click the circle, or ⌘↩ for the selection |
| Move tasks | Drag onto a category header or another task; multi-select with ⌘/⇧-click |
| Reorder lists and categories | Drag them, or use the context menu |
| Collapse a category | Click its header (remembered) |
| Hide completed | ⇧⌘H or the eye button |
| Task details | ⌥⌘I: due date, recurrence, priority, notification, notes |
| Undo / redo | ⌘Z / ⇧⌘Z |
| Export | ⌘E (file) or ⇧⌘E (copy to clipboard) |
| Backup / restore | File > Back Up Data… / Restore from Backup… |

Sidebar views: **Today**, **Upcoming**, **All**, **Completed** (with recurring-task history), plus your lists.

### Reminders

- Select tasks and choose **Set Reminder…** (context menu or details panel) to set a date, time and
  "keep reminding daily/weekly until done". When importing, tick **Remind daily until done** to apply this to
  tasks without their own `notify:`.
- A weekly review notification for any list is configured in Settings (⌘,) > Weekly Review.
- macOS asks for notification permission the first time one is needed. Banners disappear after a few seconds by
  default; for notifications that stay until dismissed, set the app's alert style to **Alerts** in
  System Settings > Notifications.

### Desktop widget, Dock badge and menu bar

- Toggle the widget with the toolbar button or ⌥⌘W. Drag it to move it and drag its edges to resize it.
  Choose which list it shows in Settings > Desktop.
- Choose the primary list in Settings > General, or right-click a list > Set as Primary List.
- The app keeps running when you close its window (quit with ⌘Q) so the widget, badge and reminders stay live.
  Clicking the Dock icon always brings the main window back.
- Enable **Open at login** in Settings > Desktop so this survives a restart.

## Markdown format

```markdown
# List name                      <- list (a file may contain several)
## Category                      <- category
- [ ] Task                       <- outstanding task
- [x] Finished task              <- completed task
- [ ] Task with metadata
  - due: 2026-12-05              <- or 2026-12-05 09:30 (local time)
  - repeat: weekly on mon,thu    <- daily | weekly | monthly | yearly | every 3 days | every 2 weeks on tue
  - priority: high               <- high | medium | low
  - notify: daily 09:00          <- on | daily | weekly, optional HH:mm; needs a due date
  - done: 2026-12-01 08:30       <- completion time of a checked task
  - notes: free text
    more notes on indented lines
```

Parsing is lenient and nothing is silently dropped:

- Plain checklists without headings work. Bullets without checkboxes and loose paragraphs become tasks, with a notice.
- Indented text under a task becomes notes.
- Invalid metadata (for example `due: next tuesday`) is reported in the preview and kept in the task's notes.
- A recurring task without `due` starts today (or on its next selected weekday).
- Duplicates (same title ignoring case, spacing and punctuation, within the target list) are skipped by default,
  so re-importing a file is safe.
- Known limitation: blank lines inside notes are collapsed on export.

## Recurrence vs. notifications

- **Recurrence** (`repeat:`) describes the activity. Completing a recurring task records the completion and moves
  the same task to its next future occurrence.
- **Notification repeats** ("keep reminding") only repeat the alert for a one-time task until it is completed.
  They never create extra tasks.
- Notifications fire at the due time (09:00 by default for date-only due dates), are replaced whenever you edit,
  complete or delete a task, and are rebuilt on app activation and hourly while running, which keeps them
  correct across time-zone and daylight-saving changes.

## Data and privacy

- Data: `~/Library/Application Support/Reminders/reminders.json`, saved automatically a moment after each
  change and on quit. Nothing is sent anywhere.
- Backups: the newest 20 are kept in `Backups/` (at launch, and before every import and restore). Manual
  backup and restore are under the File menu. A corrupt data file is moved aside, never deleted, and the
  latest valid backup is loaded. Data from a newer app version is never overwritten.
- Updating or reinstalling the app never touches your data.

## Troubleshooting

- **No notifications:** check System Settings > Notifications > Personal Reminders, and Settings > Notifications
  in the app. A task needs a due date for its notification to fire.
- **Badge or widget gone after a restart:** the app has to be running. Enable Open at login.
- **Dock icon shows an old number while the app is closed:** the Dock can only draw a live count while the app
  is running; when closed it shows the count from the last quit.
- **Gatekeeper warning:** see Install.

## Development

```sh
swift test                 # parser, round trips, recurrence, duplicates, store, notifications, panel logic
swift build                # debug build
./scripts/build_app.sh     # release .app in build/
```

```
Sources/RemindersCore/     models, Markdown parser/exporter/import plan, recurrence, notification planning, persistence (no UI)
Sources/RemindersApp/      SwiftUI views, commands, notifications bridge, desktop widget, badges
Tests/RemindersCoreTests/  unit tests; Fixtures/PersonalAdmin.md
Examples/PersonalAdmin.md  demo list (also bundled into the app)
scripts/                   build_app.sh and the icon generator
```

Storage is a JSON file rather than SwiftData or Core Data: the dataset is small and document-shaped, JSON is
human-readable and easy to back up, and imports can be validated on a copy and swapped in only on success.

## License

[MIT](LICENSE)
