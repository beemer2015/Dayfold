# Dayfold

A daily planner for the Mac: calendar, tasks, notes and habits in one window, with a menu bar panel for a quick look at the day.

![Today](screenshots/today.png)

## What it does

- **Today** – a summary ring, the day's schedule, tasks and habits on one screen.
- **Calendar** – day, 3-day, week and month views; drag to move or resize events.
- **Tasks** – folders, tags, priorities, subtasks and due dates.
- **Quick add** – press ⌘K and type plain English, such as "Lunch with Maya 12:30 for 1h".
- **Notes** – rich text, with voice notes transcribed on the Mac.
- **Habits** – daily check-offs with streaks.
- **Menu bar panel** – today's agenda, a mini month and quick entry. Close the window and Dayfold stays in the menu bar, out of the Dock.
- **Reminders** – local notifications for events and tasks.
- **Assistant** – questions about your day answered by Apple's on-device model; it proposes changes and you approve them.

Dayfold can keep its own data on your Mac, or show and edit your Apple Calendar and Reminders.

| | |
|---|---|
| ![Calendar](screenshots/calendar-week.png) | ![Notes](screenshots/notes-rich-text.png) |
| ![Assistant](screenshots/assistant.png) | ![Dark mode](screenshots/today-dark-undo.png) |

## Building it

You need a Mac on macOS 26 or later and a recent Xcode (the project was made with Xcode 27.2).

1. Clone the repository and open `Dayfold.xcodeproj`.
2. Choose the **Dayfold** scheme and press Run.

The app is signed to run locally, so no Apple developer account is needed. There is no ready-made download: the app is not notarised, so macOS would block a copy built on someone else's Mac.

To try it with sample data and leave your own untouched, add `--demo` to the scheme's launch arguments.

The assistant needs a Mac with Apple Intelligence turned on. Voice note transcription uses Apple's on-device speech model.

## Tests

```bash
xcodebuild -project Dayfold.xcodeproj -scheme Dayfold test
```

## Not built yet

iCloud sync, sharing between people, and iPhone, iPad and Apple Watch apps. These need a paid Apple Developer Program membership.
