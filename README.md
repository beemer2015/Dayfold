# Dayfold

A daily planner for the Mac: calendar, tasks, notes and habits in one window, with a menu bar panel for a quick look at the day.

![Today](screenshots/today.png)

## What it does

- **Today** – a summary ring, the day's schedule, tasks and habits on one screen.
- **Calendar** – day, 3-day, week and month views; drag to move or resize events, and drag a task from the side strip onto an hour to give it a time. The grid opens at the present moment, with the hours already gone shaded and the time marked across the week. A small month in the sidebar jumps to any day.
- **Plan my day** – give tasks a time estimate, and Dayfold proposes a time for each in the gaps between your events. You see the plan first; nothing moves until you apply it, and one Undo puts it back.
- **Focus timer** – start a 25- or 50-minute session on a task. The countdown sits in the menu bar, and the time spent shows up in the weekly review.
- **Tasks** – folders, tags, priorities, subtasks, due dates and time estimates. Task notes take bold, italics and lists, saved as Markdown so they also show in Reminders. Work a list from the keyboard: ↑ ↓ to move, Space to tick off, Esc to let go.
- **Templates** – keep a set of tasks you make again and again (a packing list, a weekly reset) and add the whole set, steps included, in one go. Write one as a plain outline, or save an existing task or folder as one.
- **Repeating tasks and events** – daily, weekdays, weekly, fortnightly, monthly or yearly, or set up your own: every 3 days, Mon, Wed and Fri, or the last Friday of the month. Change or delete one occurrence, or that one and all later ones.
- **Quick add** – press ⌘K and type plain English, such as "Lunch with Maya 12:30 for 1h", "Water the plants every week", "Gym every mon and thu 7am" or "Write the report tomorrow for 45 min". Or type just the name and set the date, time, repeat, priority and list with the buttons under the field before pressing Return.
- **Quick capture from any app** – a system-wide shortcut (⌃⌥K by default) opens a small floating field.
- **Notes** – rich text or Markdown, both with a formatting bar, a Format menu and a Format item on right-click; voice notes transcribed on the Mac, and a one-way import from Apple Notes.
- **Habits** – daily check-offs with streaks.
- **Menu bar panel** – today's agenda with a line at the present moment, habits to tick off, a week strip that opens into a month, and quick entry. Close the window and Dayfold stays in the menu bar, out of the Dock. It can open at login.
- **Desktop widgets** – *Today* (next events and open tasks), *Next Up* (your next event and how long until it starts) and *Habits*. Tick a task or a habit off without opening the app.
- **Spotlight** – find a task, event or note from Spotlight and open it in Dayfold. The index stays on your Mac and can be switched off in Settings.
- **Print or PDF** – a day plan, a week plan or the weekly review on one sheet (⌘P).
- **Touch** – on a Mac with a touch screen, small controls take a fingertip, a slide scrolls the calendar, and touch-and-hold picks an event up to move it.
- **Review** – a week at a glance: tasks ticked off each day, time spent in events by calendar, focused time by task, habits kept, and what slipped.
- **Reminders** – local notifications for events and tasks; a task with a time can alert at that time or up to a day before. With Apple Calendar and Reminders, a task with a time and a new event also carry an alert there, so your iPhone and Apple Watch alert you too.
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
| ![Templates](screenshots/templates.png) | ![Print or PDF](screenshots/print.png) |
| ![Widgets](screenshots/widgets.png) | ![Menu bar panel](screenshots/menu-bar-panel.png) |

## Building it

You need a Mac on macOS 26 or later and a recent Xcode (the project is built with Xcode 27.3).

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
