# iPhone app: where it stands

Paused on 2026-12-12 after steps 1 to 8 of the revival plan. Everything is on the `revival` branch, [PR #1](https://github.com/itsHendri/ShhhcribbleiOS/pull/1) into `main` (open, mergeable, builds and passes all tests from fresh clones of both repos). The keyboard (step 9) is not started.

## Done

| Step | What the phone does now |
|---|---|
| 1. Building again | Paid team, iOS 26, bundle `com.shhhcribble.ios`, FluidAudio 0.18.3 pinned, App Group. Stop and Cancel on the Live Activity work from the lock screen. Test target. |
| 2. Widget design | Direction D picked: a large "To do" widget and a medium "Record" widget (`docs/design/tasks-widget.md`). |
| 3. Groundwork | `Library` seam, audio files become notes, the real trigger is recorded. |
| 4. Shared core | Notes, tasks and the dictionary live in the Mac's SQLite library (`../mac-app/Core`) in the App Group. SwiftData is gone. |
| 5. Sync | Your own iCloud, off by default, Settings › Sync. Held mass deletes ask first. |
| 6. Tasks and alerts | Tasks tab, spoken "Reminder" / "To-do" become tasks with Undo, alerts with Done and Snooze, both widgets. Spoken "Meeting" becomes a card to confirm, with Add to Calendar. |
| 7. Cleanup and summaries | On-device cleanup after Stop (switchable), summaries on request, to-dos from a summary go to Tasks once. |
| 8. Pocket recorder | Recordings in your mailbox become notes when the app opens or from Check Now. The mailbox address and token come from the Mac through iCloud Keychain. |

Also done: the Mac and iPhone look the same (one blue, day-grouped notes, Undo line after every delete, Recently Deleted words). Done tasks clear after 30 days; Recently Deleted is for notes only. A silence gate stops phantom words on silence. The streaming engine no longer drops the last word.

## To test on the iPhone

Each with AirPods and music playing where it records.

- [ ] Record from the app, Control Center, Siri ("Start Shhhcribble") and Back Tap. Music pauses, then resumes.
- [ ] A silent recording on the phone's own mic says "No speech detected" and makes no note. (The gate was tuned on the Mac's mic.)
- [ ] "Remind me to call Ana at five": a task with a time and an alert when it is due. Done and Snooze work from the alert.
- [ ] "Meeting with Ana tomorrow at three": a card under "To confirm" in Tasks. Add to Calendar puts it in Calendar.
- [ ] Tick a task in the large widget: it moves to Done in the app and on the Mac.
- [ ] Delete a note, tap Undo: it comes back. Delete one and wait: it is in Recently Deleted (top of Notes).
- [ ] Sync on (Settings › Sync): a note made on the Mac shows on the phone, and back.
- [ ] Pocket recorder: open the app before the Mac picks a recording up. It shows in Notes, marked "Recorder". Settings › Pocket recorder says "Mailbox connected".
- [ ] Open a long note, tap Summarize, add a to-do to Tasks: it shows "In Tasks" after.

## Left

- Merge PR #1 (Hendri).
- Step 9, the keyboard: its own session, from `main` after the merge. The design is "Phase 2" in `CLAUDE.md`.
- Mac track: the keychain-access-groups key in the release profile (until then only the Mac's sync test build shares the mailbox), and the CloudKit schema deployed to Production before any release.
- Optional, core: spoken meeting titles keep their time words ("Anna tomorrow at three").
