# Changelog

## v0.5.7 (2027-01-01)
- Ignoring a player puts "Ignored - 1 Jan 2027 22:41" in front of their note, or makes it their note. It works however you ignore: /ignore, the right-click menu, the friends window or another addon. Stop ignoring them and that line comes off again; what you wrote yourself stays. Players who were already on your ignore list get just "Ignored", because the game doesn't say when you ignored them. Turn it off in Settings > Automatic notes, or with /note set ignored off.
- The picture sits behind the heading of the notes window now, so the list starts higher.
- The line on it says what you have: "12 notes, 3 of them this week". The card in /edb says the same. While you search it says how many match, so the count row under the target button is gone.
- A search that finds nothing says so ("No note has ... in it"), and a name without a note says that Enter adds one. Before, both said "No notes yet".
- A note from the last 30 days says how old it is ("3 days ago") in the list; older ones show the date. The tooltip on a row shows the date as before.
- Lighter in a raid: when the group changes, a member who is still the same player is not worked out again.
- The notes list is read once per change, not twice per redraw, and a long list fills in small pieces.

## v0.5.6 (2026-12-19)
- Buttons keep their whole border now. At some UI scales, a side of the Edit and Delete buttons could go missing.

## v0.5.5 (2026-12-08)
- Windows no longer jump when you drag them: the notes window and the note editor follow your mouse and stay where you put them.

## v0.5.4 (2026-12-08)
- Escape in the notes search box clears the search (there is a small x in the box too); Escape again leaves the box.

## v0.5.3 (2026-12-08)
- The note editor has a Cancel button, and says that Escape cancels.
- Cancelling a new note leaves the notes window as it was: the name you typed and your search are still there.

## v0.5.2 (2026-12-08)
- "Note on my target" on the /edb page is now a link at the top, so opening the page never starts a note by itself.

## v0.5.1 (2026-12-08)
- A picture at the top of Notes and of its page in the EverlookDB window (/edb): a journal by candlelight.

## v0.5.0 (2026-12-08)

- The note editor and the notes window share the same slim title bar: drag it to move the window; close sits on the right.

## v0.4.0 (2026-12-08)

- Has its own page in the EverlookDB window (/edb): how many notes you have, your notes list, and a note on your target in one click.

## v0.3.3 (2026-12-08)

- The options page is now called Settings, like in every EverlookDB addon, and the sidebar says "Notes on players".

## v0.3.2 (2026-12-06)

- Fixed: an open window could sometimes stop movement and key bindings from working.

## v0.3.1 (2026-11-27)
- Small fixes to tooltips and the settings window: whichever window you click now comes to the front, and the settings list follows your search.

## v0.3.0 (2026-11-22)
- Notes now show when you hover a player on party and raid frames, also inside dungeons.
- Tooltip: the note line matches the other EverlookDB addons. New setting "Solid tooltip background" (on by default).

## v0.2.1 (2026-11-21)
- Notes on players from your own realm work again after the latest WoW Forever client update. Older notes on them show again once the game reports realm names again.

## v0.2.0 (2026-11-20)
- Settings window: switches, buttons and sliders use a softer shade of the accent colour, an on switch has a dark knob so it stands out, and boxes have cleaner rounded edges.

- Notes window: one box instead of two. Type to search your notes; click "Add / edit note" (or press Enter on a player's name) to add a note on whoever you typed.
- The note editor remembers where you dragged it, and uses the same colours as the notes window instead of its own orange.
- A mistyped command like `/note hepl` no longer becomes a note on your target: it asks "Did you mean /note help?" and shows how to make a one-word note if that is what you wanted (`/note @Name hepl`).
- Less chat spam: saving or deleting a note in the editor or the notes window no longer prints a chat line, and when several noted players join your group at once (a raid) you get one line naming them all instead of one line each.
- Lighter on chat: with no notes yet, chat messages are passed straight through without being checked.
- Lighter on your game: the note box beside the friends, who, guild and group finder lists only watches the mouse while one of those windows is open, never in the rest of play or in combat.

## v0.1.0 (2026-11-19)

- Settings: an AI help button copies a description of every setting for an AI assistant, and `/note apply` runs the commands it gives back.
- Chat commands now follow one pattern across all EverlookDB addons: `/note help` (or `?`) lists them in the same format as the others; `/note get` and `/note get chat`; `/note status` (how many notes) and `/note version`; `/note search` opens the window's search box. On their own only, so `/note status is unknown` is still a note on your target.
- Tooltip lines now share one tidy layout with the other EverlookDB addons: the note sits last in the EverlookDB block after a blank line, as "Note  cool healer" with the label in the shared label colour and the note in your note colour.
- The settings window has a search box at the top: type to find any setting.
- Note editor: pressing Enter on an empty box for a player with no note no longer says it deleted a note.
- Saving a note without changing it keeps the date it was set.
- Notes window: the "N of M match" count follows the search as you type.
- Options: the chat length slider explains that a longer note is cut short in chat only.
- `/note` opens the notes window: every note with search, edit and delete, and adding a note by name or on your target. Options choose where notes show (tooltips, chat and how much of the note the chat tag shows, right-click menus, group joins, list hints) and the note colour; all on, as before. Also under Settings > AddOns. Settings from chat: `/note set chat off`, `/note settings`. With a player targeted, a bare `/note` used to open that player's note: now use the window's "Note on ..." button, right-click > Edit note, or `/note <text>`.
- Note window: the hint line under the box is a size larger, easier to read.
- The "Note on <target>" button follows your target while the window is open.
- Adding a note by name: Enter works like the button, and a bad name says why, with an example.
- The note editor stays above the notes window, and its Delete asks for a second click like the list's.
- Settings window: Escape closes an open dropdown list first, then the window; Escape in a text box puts the old text back; a number typed next to a slider snaps to the slider's steps; a Delete or Reset that asks for a second click no longer forgets it early.

## v0.1.0 (2026-11-16)

- First version: notes on players from the right-click menu (portraits, unit frames, chat names, friends, guild) or `/note`.
- Notes show in unit tooltips, in front of chat messages, in the right-click menu, when a noted player joins your group, and beside the group finder, who, friends and guild lists.
- Notes are stored only on your computer and never sent anywhere.
