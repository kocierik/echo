# Library review: finding what Echo remembers

Area: Library tab, People, Person, Memory map, About you, Folders, a folder (checklist, notes), saved thing, To do, Places visited, Health.
Pictures: all 29 matching ones looked at. Paths are under `mobile/`.

Not seen in any picture: Library's THIS WEEK / Earlier rows (the test has no conversations), Library at large text, the folder editor, and dark mode for every screen except About you. `people-empty-dark.png` is drawn in the light theme, so the test never applied dark there. No `build/a11y.txt` (only an empty `a11y-raw.txt`).

## 1. Findings

### 1. The Library search misses folders, matches the whole query as one phrase, and dead-ends with "Nothing in your memory"
- Screens: library.png, folders.png, people.png. Code: `lib/screens/library_screen.dart:371-401` ("Search what you heard"), `lib/widgets/memory_sections.dart:142-147` (no results), `backend/app/routers/search.py:48-49` ("Words are matched as one phrase", top 20, newest first), `lib/screens/folders_screen.dart:251-256`, `lib/screens/people_screen.dart:126-131`.
- Problem: there are three search fields with three scopes, and none of them says what it leaves out:
  - Library: conversations and entities;
  - Folders: saved things only;
  - People: names only.

  Typing "wine Marco" in Library finds nothing, because the words must appear together. It also never finds the Barolo saved in Wines. It then tells the user "Nothing in your memory matches", which is false. Ask could answer the question, but the search never offers it. This hurts everyone who uses search to remember something, which is the main reason to open Library.
- Severity: **high** (it misleads).
- Fix:
  - S: under the results, and in place of "No results", add a row "Ask Echo: '<query>'" that hands the text to `onAsk` (LibraryScreen already has it). Change the empty message to "No conversation says '<query>'".
  - M: in `search.py`, match each word on its own (AND of the words), and add saved things to the results as a "Saved" section.
- Checked in code: yes.

### 2. Tasks are hidden inside Folders, and "to do" names two different things
- Screens: library.png, folders.png, tasks.png, folder-checklist.png. Code: `library_screen.dart:217-285` (tiles: People, Folders, Places, Apps), `library_screen.dart:245` (To do opens only from inside Folders), `folders_screen.dart:319-337`, `folder_screen.dart:317` and `:443` ("To do", "2 to do" in a checklist).
- Problem: someone asking "what did I promise?" has no To do tile in Library and has to guess "Folders". Inside Folders, "To do · From your conversations · 3 open" sits beside a Shopping checklist whose summary is also "2 to do". The user can't tell whether Milk is a task, or whether the tasks are a folder.
- Severity: **high** (it misleads and blocks a core question).
- Fix: S.
  - Add a fifth Library tile, "To do", with "3 open" (or "1 overdue" in red). It reuses the TasksPage push that already exists at line 245.
  - Take the To do card out of Folders.
  - In checklists, say "2 left" and "Not done", so "To do" means only Echo's tasks.
- Checked in code: yes.

### 3. Grouped panels don't stretch their rows: saved notes look broken and only the text can be tapped
- Screens: folder-notes.png ("Wine 0 / today" centred in each row), saved-item.png (the "Marco" chip and the conversation card centred, the "What Echo read" panel narrower than the rest). Search results in Folders are hit the same way. Code: `lib/widgets/echo_grouped.dart:20-21` and `:37` (the Columns don't stretch), `lib/widgets/saved_sections.dart:119-124` (the row has no width of its own).
- Problem: any EchoGroup child that doesn't fill the width by itself shrinks to its content and is centred. Notes look misaligned, and the tap area is only as wide as the title. This hurts everyone, worst for motor-impaired users.
- Severity: **high** (it looks broken, and the tap area is too small).
- Fix: S. Put `crossAxisAlignment: CrossAxisAlignment.stretch` on both Columns in EchoGroup, fixing the root cause once, then re-run the screenshot tests: rows that already fill the width, such as tasks, are unchanged.
- Checked in code: yes.

### 4. Taps that delete at once, with no undo
- Screens: folders.png ("Found it" on Your car), tasks.png ("…" → Not a task), about-you.png (trash icons). Code: `folders_screen.dart:168-178` + `saved_sections.dart:74-80`, `widgets/task_tile.dart:137-142` → `services/memory/tasks_controller.dart:182-191` (`deleteEntity`), `settings/about_you_screen.dart:235-240`.
- Problem: "Found it" is the same size as "Directions" and sits right next to it. One mis-tap erases where the car is parked, with no confirmation and no undo. "Not a task" and the About-you trash also delete for good. Ticking a task done does get an Undo (tasks_screen.dart:89-98), so the app already has the pattern.
- Severity: **high** for Found it (loses data); **medium** for the other two.
- Fix: S–M. Hide the thing at once and show a SnackBar "Removed · Undo". Send the delete only when the SnackBar closes without Undo. Use the same approach for all three.
- Checked in code: yes.

### 5. A saved thing's page is titled with its folder; a person's name appears twice
- Screens: saved-item.png (large title "Wines", the thing itself, "Barolo 2019", smaller below), person.png and person-large.png ("Marco Rossi" as the large title and again at 28 pt). Code: `saved_item_screen.dart:164`, `:213`; `person_screen.dart:225`, `:415`.
- Problem: the user came for the Barolo, and the biggest word on the page is the container's name. On Person, the name takes the top third of the screen twice before anything Echo knows appears.
- Severity: **medium**.
- Fix: S.
  - Saved thing: make `item.title` the title and add an "In Wines" line under it that opens the folder.
  - Person: keep the name only in the header (it wraps, as 5649918 intended). Give the bar an empty large title, so the name shows only once the bar collapses.
- Checked in code: yes.

### 6. A person's page leaves out what was saved with them, hides "Not true", and can't fix a misheard name
- Screens: person.png, saved-item.png. Code: `models/person.dart:85-115` (PersonDetail has no saved things), `person_screen.dart:139` (a long press rejects a fact), `:181-217` (delete is the only fix).
- Problem: to find "the wine Marco recommended", the natural place to go is Marco's page. The Barolo saved "with Marco" links to Marco, but Marco's page doesn't link back. Rejecting a wrong fact needs a long press that nothing on screen hints at, and VoiceOver users can't really reach it. If Echo heard "Marko" for "Marco", the only cure is to delete the person.
- Severity: **medium**.
- Fix:
  - M: a "Saved with Marco" group (needs a backend field).
  - S: a visible "…" on each fact with "Not true".
  - M: Rename, and later Merge, in a "…" menu beside Delete.
- Checked in code: yes.

### 7. Large text: fixed heights clip labels
- Screens: people-large.png ("Add person" cut in half), memory-map-large.png (overflow stripes on every node label; a release build cuts "Atlas", "Marco", "You"). Code: `lib/widgets/sections.dart:181-182` (empty and error state action in `SizedBox(height: 44)`, used by every Retry and empty state), `sections.dart:21-22` (SectionHeader, same), `memory_graph_screen.dart:226` (`height: diameter + 24`).
- Problem: at 160 % text, buttons and names are cut. This hurts low-vision users on every empty and error screen.
- Severity: **medium**.
- Fix: S. Use `ConstrainedBox(constraints: BoxConstraints(minHeight: 44))` in place of the fixed SizedBox. Remove `height:` from the node's `Positioned`.
- Checked in code: yes.

### 8. What Echo knows about you is not in Library; "About you" contains a row called "About you"
- Screens: about-you-page.png, about-you-page-dark.png, about-you.png. Code: `account_sheet.dart:391-452` (About you; Privacy → Places, Health), `settings/memory_screen.dart:73`, `:93`.
- Problem: Library is "where you find what Echo remembers". Facts about the user and Health data sit two or three levels deep in the Account sheet, and Places is in both places. On the page titled "About you", the second row is also "About you", so the user can't tell which is the real one.
- Severity: **medium**.
- Fix: S.
  - Call the inner row "Facts about you" (or retitle the page "You").
  - Add a "You" row or tile to Library that opens it. Settings can keep its entry.
- Checked in code: yes.

### 9. Places visited reads as a deletion tool, and visits lead nowhere
- Screens: places.png, places-large.png. Code: `settings/places_visited_screen.dart:270-292` (every visit has a trash icon and no onTap), `:197` + `settings/settings_components.dart:176-193` (SettingsMessage is green by default, so the plain intro looks like a success message).
- Problem:
  - Each visit shows its conversation ("Lunch with Ada"), but the row can't be opened, so "where was I when…" stops there.
  - The screen shows three kinds of delete at rest: per-visit trash, "Delete day", "Delete all".
  - The confirm button is a blue "Delete", not red.
- Severity: **medium**.
- Fix: S–M.
  - Tapping a visit opens its conversation or day.
  - Move the per-visit delete to a swipe or an Edit mode.
  - Make SettingsMessage text2 by default and green only on request.
- Checked in code: yes.

### 10. Health is set up with developer instructions, and its numbers have no labels
- Screens: health.png, health-large.png. Code: `settings/health_screen.dart:246-251` (JSON fields, "Get contents of URL", the repo path `docs/HEALTH-SHORTCUT.md`), `:230` ("Header X-API-Key"), `:184-188` + `:263-279` (icon + number, no unit, no semantic label).
- Problem: a person who isn't a developer can't build the shortcut from this text, and can't open the guide it points to. "8421" has no unit. VoiceOver reads "Nov 5, 6 h 50, 8421, 32 min".
- Severity: **medium** (it blocks setup for most people).
- Fix:
  - M: an "Add the shortcut" button that opens a shared iCloud Shortcut, then pastes the key.
  - S: "8421 steps", plus `Semantics(label: 'Sleep 6 h 50')` and `'32 min exercise'` on each stat.
- Checked in code: yes.

### 11. A task row can't be opened by tapping it
- Screens: tasks.png, person.png. Code: `widgets/task_tile.dart:46-147` (only the circle and the "…" respond; "Open conversation" is inside the menu).
- Problem: the obvious tap, on the text, does nothing. To see where "Call Ada" came from, the user has to find the "…" menu. To do also has no filter, such as "Promises" or by person, so "what did I promise Ada" means scanning every due-date group.
- Severity: **medium**.
- Fix:
  - S: wrap the Expanded text in an InkWell that opens the conversation. Keep "…" for "Not a task".
  - M: a "Promises" filter at the top of To do.
- Checked in code: yes.

### 12. Mixed words: list or folder, and counts written three ways
- Screens: saved-item.png (Move to…), folder-notes.png ("Notes · 5, 1 document"), folders.png ("5 notes · 1 document"), library.png ("Folders —"). Code: `saved_item_screen.dart:75`, `:98`, `:380` ("New list…", "Could not load the lists"), `folder_screen.dart:444-448`, `library_screen.dart:214-215`.
- Problem:
  - The same container is called a "folder" everywhere except in "Move to…", where it becomes a "list".
  - The folder header and the folder tile word the same counts differently.
  - A count that failed to load shows as "—", which reads as "nothing".
- Severity: **low**.
- Fix: S. Say "New folder…" and "Could not load your folders". Reuse `folder.summary` in the header. Show the subtitle with no count when it is unknown.
- Checked in code: yes.

### 13. Some pages drop the iOS pattern the rest of Library follows
- Screens: folder-checklist.png and folder-notes.png (no title in the bar), memory-map.png (Material chips with check marks), people-empty.png and places.png (Material dialogs, blue filled "Delete"). Code: `folder_screen.dart:195-206`, `memory_graph_screen.dart:90-115` and `:141-148`, `memory_search_screen.dart:57`, `person_screen.dart:195-198`, `folder_edit_screen.dart:96`, `places_visited_screen.dart:130-134`.
- Problem:
  - Scrolled down a long folder, nothing says which folder it is.
  - The 1 month / 3 months / All chips look like Android filters.
  - Destructive confirms are blue and filled, the same as a safe primary action.
- Severity: **low**.
- Fix: S–M.
  - FolderScreen on EchoLargeTitlePage, with the header as the large title.
  - CupertinoSlidingSegmentedControl for the time range.
  - Red text or `isDestructiveAction` for Delete; `showCupertinoDialog` where a dialog only confirms.
- Checked in code: yes.

### 14. VoiceOver: checklist rows don't say whether they're ticked, and some tiles have no tap action
- Screens: folder-checklist.png, folders.png, people.png. Code: `folder_screen.dart:250-269` (the icon's label is "To do" or "Done"; no `checked` state), `folders_screen.dart:423-426` and `person_screen.dart:455-459` (`Semantics(excludeSemantics: true)` without `onTap`, unlike EchoTile and Library's rows, which pass it).
- Problem: VoiceOver reads "To do, Milk" rather than "Milk, checkbox, not checked". The folder tile and the person row hide the InkWell's tap action. iOS probably still opens them with a fallback tap, but Voice Control, Switch Control and the a11y tests can't see the action. Not verified on a device.
- Severity: **low**.
- Fix: S. Wrap the checklist row in `Semantics(checked: item.done, …)`, and pass `onTap` to the two Semantics wrappers.
- Checked in code: yes (behaviour on a device: no).

### 15. Memory map: lines cross the names, and the list shows dead rows
- Screens: memory-map.png ("At|las", "Ma|rco": the edge runs through the label). Code: `memory_graph_screen.dart:164-176` ("You · N conversations" can't be tapped; topics are counted in "conversations"), `widgets/radial_graph.dart`.
- Problem: the names are hard to read, and the list view's first row does nothing.
- Severity: **low**.
- Fix: S. Stop each edge at the node's radius, or give labels a background pad. Leave "You" out of the list.
- Checked in code: yes.

## Finding things: the two walks

**"The wine Marco recommended last month"**
- **If it was saved** ("Echo, salvami questo vino"): Library → Folders → Wines → the row, **3 taps**. This works only if the user remembers that it was saved and in which folder. The rows show "With Marco · Oct 18" when the server sends it. Library's own search never finds it (finding 1).
- **If Marco only said it**:
  - Library search: the user has to type the Italian word ("vino") on its own. They get the 20 newest conversations containing it, with no date filter, then open and read transcripts: **3+ taps plus reading**. Typing "wine Marco" gets "Nothing in your memory matches": **lost**.
  - Library → People → Marco: **2 taps**, then scroll every conversation with him. The saved Barolo isn't on his page. "Ask about Marco Rossi" asks a fixed question about recent talk, not about the wine.
- **Best route**: the Ask tab, in 1 tap plus a sentence. Library never points there (finding 1).

**"What did I promise Ada"**
- **If Ada was added in People** (people are opt-in): Library → People → Ada, **2 taps**. "Open tasks" lists the task with "Promised to Ada". This works well.
- **Otherwise**:
  - Library → Folders → To do, **2 taps**. The user then scans every due-date group for "Promised to Ada", with no filter or search (findings 2 and 11).
  - Library search "Ada" finds tasks only when "Ada" is in their name. Who the promise was made to isn't searched. A task in the results opens its conversation, not the task.
- **Where they get lost**: looking for tasks under "Folders" at all, and telling Echo's "To do" from a checklist's "to do".

**Is it clear what each thing is?** Not yet:
- A *folder* is the container, and it comes in two kinds: *Notes* (saved things and files) and *Checklist*. "Move to…" calls it a *list*.
- A *task* is something Echo heard you commit to. It lives in a card inside Folders that isn't a folder.
- A *checklist item* is also "to do".
- A *saved thing* (Barolo) opens on a page titled with its folder.
- "Your car" is a saved thing in a "keep only the latest" folder. It shows above "Your folders" and never says which folder holds it.

Fixing findings 1, 2, 5 and 12 settles most of this.

## 2. Keep

1. **Where each thing came from, shown on it.** A task shows the sentence it came from ("Oggi devo chiamare Ada."). A checklist item says "By voice · Today" or "From a conversation". A saved thing has "The moment": when, where, who was there, the exact request and its conversation. This is what makes the memory trustworthy, so keep it in any redesign.
2. **A person's page as the place for "what's open with them"**: "Ask about Marco", Open tasks with "Promised to …", events with "Add to calendar", then conversations. Two taps from Library answer "what did I promise Ada".
3. **Copy that teaches and reassures.** The Folders hint ("Or just say it: 'Hey Echo, add milk to Shopping'…"), empty states that say what to do and what to say, and confirmations that say what stays ("The conversations they came up in stay.", "Its photo and its conversation stay in your memory."). Also the car card: Directions, distance, "Kept until the next one, or for a week."
