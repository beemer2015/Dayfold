# Dayfold

A daily planner for the Mac, iPhone and iPad: calendar, tasks, notes and habits in one place. The Mac adds a menu bar panel for a quick look at the day.

![Today](screenshots/today.png)

## What it does

- **Today** – a summary ring, the day's schedule, tasks and habits on one screen, with how much room the day still has and how full the coming week is. Or see it as a timeline: the day in order with its free gaps, a button to push a task back or start on it, and free times to give a task that has none yet.
- **Calendar** – day, 3-day, week and month views; drag to move or resize events, and drag a task from the side strip onto an hour to give it a time. The grid opens at the present moment, with the hours already gone shaded and the time marked across the week. A small month in the sidebar jumps to any day.
- **Plan my day** – give tasks a time estimate, and Dayfold proposes a time for each in the gaps between your events. You see the plan first; nothing moves until you apply it, and one Undo puts it back.
- **Focus timer** – start a 25- or 50-minute session on a task. The countdown sits in the menu bar, and the time spent shows up in the weekly review.
- **Tasks** – folders, tags, priorities, subtasks, due dates and time estimates. Task notes take bold, italics and lists, saved as Markdown so they also show in Reminders. Work a list from the keyboard: ↑ ↓ to move, Space to tick off, Esc to let go.
- **Projects** – for anything that takes more than a few tasks. Give it a finish day and phases such as Plan, Do and Finish, then see it as a list, as a board with a column for each phase, or as a roadmap over the days, where you drag a bar to move a task and either end to change its first or last day. A task can be in progress, take several days, wait for another one, or be a milestone.
- **Templates** – keep a set of tasks you make again and again (a packing list, a weekly reset) and add the whole set, steps included, in one go. Write one as a plain outline, or save an existing task or folder as one.
- **Repeating tasks and events** – daily, weekdays, weekly, fortnightly, monthly or yearly, or set up your own: every 3 days, Mon, Wed and Fri, or the last Friday of the month. Change or delete one occurrence, or that one and all later ones.
- **Quick add** – press ⌘K and type plain English, such as "Lunch with Maya 12:30 for 1h", "Water the plants every week", "Gym every mon and thu 7am" or "Write the report tomorrow for 45 min". Or type just the name and set the date, time, repeat, priority and list with the buttons under the field before pressing Return.
- **Quick capture from any app** – a system-wide shortcut (⌃⌥K by default) opens a small floating field.
- **Notes** – rich text or Markdown, both with a formatting bar, a Format menu and a Format item on right-click; voice notes transcribed on the device, and a one-way import from Apple Notes.
- **Habits** – daily check-offs with streaks.
- **Menu bar panel** – today's agenda with a line at the present moment, habits to tick off, a week strip that opens into a month, and quick entry. The bell in it sets a reminder: in an hour, this evening, tomorrow, or any date and time. Close the window and Dayfold stays in the menu bar, out of the Dock. It can open at login.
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
| ![Today as a timeline](screenshots/today-timeline.png) | ![Calendar](screenshots/calendar-week.png) |
| ![A project as a board](screenshots/project-board.png) | ![The same project as a roadmap](screenshots/project-roadmap.png) |
| ![Plan my day](screenshots/plan-my-day.png) | ![Focus timer](screenshots/focus.png) |
| ![Notes](screenshots/notes-rich-text.png) | ![Assistant](screenshots/assistant.png) |
| ![Templates](screenshots/templates.png) | ![Print or PDF](screenshots/print.png) |
| ![Review](screenshots/review.png) | ![Widgets](screenshots/widgets.png) |

<img src="screenshots/menu-bar-panel.png" alt="Menu bar panel with the reminder open" width="560">

## On iPhone and iPad

![Today, Calendar, Tasks and a note on an iPhone](screenshots/iphone.png)

- **iPhone** – tabs along the bottom for Today, Calendar, Tasks, Notes and Habits. A bar above them adds a task, event or note, starts a voice note, and shows a running focus session or recording. Swipe a task to tick it off, move it to tomorrow or delete it.
- **iPad** – the Mac's sidebar and side panel. In a small window it switches to the iPhone's tabs.
- **The rest works as on the Mac** – Plan My Day, templates, repeats, the focus timer, rich text and Markdown notes, voice notes, reminders, the assistant, Spotlight, Shortcuts and backups.
- **Only on the Mac** – projects, the menu bar panel, the timeline and the room left in Today, the system-wide quick capture shortcut, desktop widgets, printing and the import from Apple Notes.

![A note on an iPad](screenshots/ipad.png)

Each device keeps its own data for now. If Dayfold shows your Apple Calendar and Reminders, those reach every device through iCloud as usual; notes, habits, projects, tags, subtasks and time estimates stay on the device they were made on. To bring your notes and habits to an iPhone or iPad, make a backup on the Mac and restore it there. Restoring replaces what is on that device.

## Building it

You need a Mac on macOS 26 or later and a recent Xcode (the project is built with Xcode 27.3).

1. Clone the repository and open `Dayfold.xcodeproj`.
2. Choose the **Dayfold** scheme and press Run.

The Mac app is signed to run locally, so no Apple developer account is needed. Built that way, macOS asks for Calendar and Reminders access again after each rebuild; to stop that, sign with your own (free) Apple ID as described in `Config/Signing.xcconfig`. There is no ready-made download: the app is not notarised, so macOS would block a copy built on someone else's Mac.

To try it with sample data and leave your own untouched, add `--demo` to the scheme's launch arguments.

The assistant needs a device with Apple Intelligence turned on. Voice note transcription uses Apple's on-device speech model.

### On an iPhone or iPad

Choose the **DayfoldMobile** scheme (iOS or iPadOS 26 or later). In the Simulator, press Run and that's all. On your own device:

1. Add your Apple ID in Xcode › Settings › Accounts; a free one will do. Then create `Config/Local.xcconfig` with your team's ID, as described in `Config/Signing.xcconfig`.
2. Connect the device, choose it next to the scheme and press Run. The first time, the device needs Developer Mode turned on (Settings › Privacy & Security) and your Apple ID trusted (Settings › General › VPN & Device Management).
3. If Xcode says the bundle identifier isn't available, change it to one of your own under Signing & Capabilities.

Installed with a free Apple ID, the app stops opening after seven days. Press Run again to renew it; your data stays as long as you don't delete the app.

## Tests

```bash
xcodebuild -project Dayfold.xcodeproj -scheme Dayfold test
xcodebuild -project Dayfold.xcodeproj -scheme DayfoldMobile -destination 'platform=iOS Simulator,name=iPhone 17' test
```

## Not built yet

iCloud sync, sharing between people, and an Apple Watch app, which need a paid Apple Developer Program membership. Widgets and projects on iPhone and iPad.
