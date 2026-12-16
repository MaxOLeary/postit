# Postit phone scratch note

Written 2026-11-12 from Max's answers. One plain-text note, the same one every time, synced with iCloud, opened on an iPhone 13 mini by a back tap or by tapping a Home Screen widget. The Mac app already shows that note in the drawer.

Status: **spec only. Not started.**

## Goal

Double-tap the back of the iPhone 13 mini, or tap the Home Screen widget. Postit opens on one note with the keyboard up, cursor at the end. Type, leave, and the words are the same note on the Mac. Edit it on the Mac and the phone shows that text the next time it opens.

## Decisions (2026-11-12)

- One scratch note. The rest of the library stays in `~/Library/Application Support/Postit/notes/` and does not go to iCloud.
- Plain text only. This note has no ink, checkboxes, images, columns, or sections. A color or a checkbox applied on the Mac does not stick. The next save rewrites the body as plain words.
- iCloud, from anywhere. This needs the paid Apple Developer Program. [[Ship the apps]] still says that enrollment is not done. Code can land before the account exists. A real phone sync cannot.
- Last save wins. The device that saves last replaces the whole text.
- The widget shows the words. Tapping it opens the app. iOS still has no text field inside a widget, so nobody types on the Home Screen.
- Back tap is a one-time setting Max turns on. An app cannot register it.

## Out of scope

- Syncing every note, Windows, Linux, or Omarchy.
- Typing inside the widget. A Lock Screen widget. An App Store release.
- Ink, checklists, images, columns, sections, or `:math` on this note.
- Moving the Mac build from `Swift/build.sh` and the Postit Dev cert onto Xcode.

## Reuse

No new sync library. One JSON file in an iCloud Documents container, coordinated with `NSFileCoordinator`. The phone widget reads a copy in an App Group. The Mac loader keeps using `NoteStore` and `NoteData` in `Swift/main.swift`.

## The file

Stable id, both apps: `2323FA04-C02F-4C2A-8BBE-9AF39FEDF66B`.

iCloud container `iCloud.com.maxoleary.postit`, file `Documents/scratch.json`. That file is the source of truth once the container exists.

Mac drawer copy, so the note shows up with the others: `~/Library/Application Support/Postit/notes/2323FA04-C02F-4C2A-8BBE-9AF39FEDF66B.json`.

Phone widget copy: App Group `group.com.maxoleary.postit`.

Same shape as `NoteData` / `snapshot()` in `Swift/main.swift`, plus one key:

- `id` is the stable id above.
- `blocks` is one text block. `blocks[0].text` is the whole note. `text` is the switcher summary `snapshot()` already writes (first non-empty line, capped).
- `blocks[0].rtf` and the legacy top-level `rtf` are one uncolored RTF run of that plain text, base64. A save rebuilds both from the plain string.
- `updatedAt` is ISO-8601 UTC. New optional field on `NoteData`. Nil on every other note, and synthesized JSON already omits a nil optional, so old notes do not change shape.
- The phone, when it saves, keeps `frame`, `fontSize`, and `space` from the file it read. It does not invent a window position. It does not write `columns`, `columnWeights`, or `images`.

Empty is allowed. `NoteStore.deleteBlankSaved()` and the close-an-empty-note delete both skip this id. The file stays so the phone always has a note to open. The switcher title stays the existing "Untitled note".

The markdown mirror runs as it does for any other save. Agents do not open that folder.

## Sync rule

Each side remembers the `updatedAt` it loaded.

- A local edit saves the plain text, sets `updatedAt` to now, and writes the file. That save wins, even if the other device wrote in between.
- No local edit, and the file's `updatedAt` is newer: replace the text on screen. Do not write.
- The Mac already saves 0.4s after a real edit and on close. An open note that nobody typed in must not write.
- If iCloud leaves a conflict copy, the newer `updatedAt` wins and the other file is removed.

When the ubiquity container is nil (today's Postit Dev signature, or iCloud signed out), the Mac keeps using the Application Support file and skips iCloud. The phone keeps the App Group copy. They do not sync until the container exists.

## Phone

New Xcode project at `projects/postit/iOS/`. It does not replace `Swift/build.sh`.

Bundle id `com.maxoleary.postit.phone`. URL scheme `postit://scratch`. One screen. Dark, the words, keyboard up, cursor at the end. No drawer, no ink, no toolbar.

Widget extension, systemSmall and systemMedium. It shows the plain text and links to `postit://scratch`.

Back tap, once the app is on the phone: Shortcuts, new shortcut, Open URLs, `postit://scratch`, name it Postit. Then Settings, Accessibility, Touch, Back Tap, Double Tap, that shortcut. From the lock screen the phone unlocks, then the note is there. A Peel case is thin enough. Tap the middle of the back.

## Stages

- [ ] 1. Mac. Add `updatedAt`. Exempt this id from blank-note deletion. Plain-text save for this id only, rebuilding RTF from the string. Copy the newer `updatedAt` between the drawer file and the iCloud file, and no-op when the container is nil. A temp-folder stand-in covers the two-writer check before an Apple account exists.
- [ ] 2. iOS app. One screen, same JSON, `postit://scratch`, keyboard up. Simulator uses the stand-in folder.
- [ ] 3. Widget. App Group copy, two sizes, tap opens the app.
- [ ] 4. Device. Blocked until the paid Apple Developer Program is active. Sign the Mac iCloud build and the iOS app with that team. Install on the 13 mini. Turn on the Back Tap shortcut. Edit on the phone, see it on the Mac, then the other way.

## Verification

Stage 1, on this Mac, no account: two writers on the stand-in folder. The later save replaces the text. A writer with no local edit reloads. A blank scratch file is not deleted. Any other note's JSON is unchanged, including a note with no `updatedAt`. An idle open scratch note does not rewrite the file.

Stage 2, simulator: cold launch and `postit://scratch` both focus the end of the text. A save round-trips through the stand-in and stage 1's Mac reader shows the same words.

Stage 3, simulator: the widget shows the text. A tap opens the app at the end of the note.

Stage 4, on the 13 mini with the Peel case, only after the developer account exists: back tap from the Home Screen and from the lock screen opens the note with the keyboard up. Type on the phone, see it in the Mac drawer without relaunching. Type on the Mac, reopen the phone, see those words. Turn on Airplane Mode, edit both, reconnect: the last save is the note.

## Current stage

Waiting for Max to read this and say go. Next is stage 1.
