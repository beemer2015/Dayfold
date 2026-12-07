# Dayfold

A daily planner for the Mac: calendar, tasks, notes and habits in one window, with a menu bar panel for a quick look at the day.

![Today](screenshots/today.png)

## What it does

- **Today** – a summary ring, the day's schedule, tasks and habits on one screen.
- **Calendar** – day, 3-day, week and month views; drag to move or resize events, and drag a task from the side strip onto an hour to give it a time. A small month in the sidebar jumps to any day.
- **Plan my day** – give tasks a time estimate, and Dayfold proposes a time for each in the gaps between your events. You see the plan first; nothing moves until you apply it, and one Undo puts it back.
- **Focus timer** – start a 25- or 50-minute session on a task. The countdown sits in the menu bar, and the time spent shows up in the weekly review.
- **Tasks** – folders, tags, priorities, subtasks, due dates and time estimates. Work a list from the keyboard: ↑ ↓ to move, Space to tick off, Esc to let go.
- **Repeating tasks and events** – daily, weekdays, weekly, fortnightly, monthly or yearly. Change or delete one occurrence, or that one and all later ones.
- **Quick add** – press ⌘K and type plain English, such as "Lunch with Maya 12:30 for 1h", "Water the plants every week" or "Write the report tomorrow for 45 min".
- **Quick capture from any app** – a system-wide shortcut (⌃⌥K by default) opens a small floating field.
- **Notes** – rich text, with voice notes transcribed on the Mac, and a one-way import from Apple Notes.
- **Habits** – daily check-offs with streaks.
- **Menu bar panel** – today's agenda, a week strip and quick entry. Close the window and Dayfold stays in the menu bar, out of the Dock. It can open at login.
- **Desktop widget** – today's next events and open tasks, in three sizes. Tick a task off without opening the app.
- **Review** – a week at a glance: tasks ticked off each day, time spent in events by calendar, focused time by task, habits kept, and what slipped.
- **Reminders** – local notifications for events and tasks.
- **Assistant** – questions about your day answered by Apple's on-device model; it proposes changes and you approve them.
- **Shortcuts and Siri** – "Add to Dayfold", "Add Note to Dayfold" and "Get Today from Dayfold" actions.
- **Backup** – one folder with your notes as Markdown, voice recordings and the planner file; restore from it later.
- **Appearance** – light or dark, nine accent colours, comfortable or compact rows.

Dayfold can keep its own data on your Mac, or show and edit your Apple Calendar and Reminders.

![Quick capture](screenshots/quick-capture.png)

| | |
|---|---|
| ![Calendar](screenshots/calendar-week.png) | ![Review](screenshots/review.png) |
| ![Plan my day](screenshots/plan-my-day.png) | ![Focus timer](screenshots/focus.png) |
| ![Notes](screenshots/notes-rich-text.png) | ![Assistant](screenshots/assistant.png) |

## Building it

You need a Mac on macOS 26 or later and a recent Xcode (the project was made with Xcode 27.2).

1. Clone the repository and open `Dayfold.xcodeproj`.
2. Choose the **Dayfold** scheme and press Run.

The app is signed to run locally, so no Apple developer account is needed. Built that way, macOS asks for Calendar and Reminders access again after each rebuild; to stop that, sign with your own (free) Apple ID as described in `Config/Signing.xcconfig`. There is no ready-made download: the app is not notarised, so macOS would block a copy built on someone else's Mac.

To try it with sample data and leave your own untouched, add `--demo` to the scheme's launch arguments.

The assistant needs a Mac with Apple Intelligence turned on. Voice note transcription uses Apple's on-device speech model.

## Tests

```bash
xcodebuild -project Dayfold.xcodeproj -scheme Dayfold test
```

## Not built yet

iCloud sync, sharing between people, and iPhone, iPad and Apple Watch apps. These need a paid Apple Developer Program membership.
