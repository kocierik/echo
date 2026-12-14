# Review: Apps (assistants with routines) and the Account sheet

Pictures checked: every picture in the brief's list, light, plus `-dark` and `-large` where they exist. Code: `lib/screens/apps/`, `account_sheet.dart`, `integrations_screen.dart`, `action_log_screen.dart`, `routine_runs_view.dart`, `lib/screens/settings/`, `widgets/routine_parts.dart`, `models/routine.dart`, `models/action_models.dart`. For the two tasks I also read the backend: `app_catalog.py`, `workers/routines.py`, `actions/agent.py`, `actions/phone_provider.py`, `services/phone/notifications.py`, `routers/routines.py`.

There is no Apps tab. The tabs are Today, Ask and Library (`widgets/echo_nav_bar.dart:62-64`). You reach Echo apps from Library → Apps (`library_screen.dart:270`), from Ask's assistant picker → "Get more apps", from Ask → "From your apps" → Browse apps, and from Today when it is empty.

## Findings

### 1. "App" has four meanings and "assistant" has two (high)
- **Screens:** apps-store, your-apps, connections, phones, phone-apps.
- **Code:**
  - `chat_composer.dart:203`: the composer's "Apps" opens Connections (`chat_screen.dart:336-341`).
  - `integrations_screen.dart:321`: "Search other apps".
  - `devices_screen.dart:252,262`: "CONNECTED APPS" and "Connect an assistant".
  - `phone_apps_screen.dart:102,104`: "connect … Google Calendar in Apps" and the header "APPS".
  - `account_sheet.dart:475`: "assistants that read your memory".
- **The problem:** "App" means:
  - an Echo app (an assistant plus its routines);
  - a service like Gmail;
  - an iPhone app (Reminders, Calendar);
  - an AI client such as Claude that reads your memory.

  "Assistant" means both an Echo app and that AI client. In Ask, the "+ → Apps" button opens a different Connections screen from the Account sheet's: it has no "On this iPhone" section and no Activity.

  This hurts every user, and it is the main reason both tasks below go wrong.
- **Fix:**
  - Use "app" only for Echo apps.
  - Call Gmail and the like "Connected accounts" (or "Services").
  - In Devices, title the MCP section "AI assistants (Claude, ChatGPT…)".
  - Rename the composer item to "Connections" and pass it the same extras and activity the Account sheet passes (`account_sheet.dart:341-350`).

  Effort **M**: strings in about 8 files, plus tests.
- **Checked in code:** yes.

### 2. Nothing explains how an app differs from a routine, and the same result lives in two places (high)
- **Screens:** your-apps, apps-store, installed-app, routine.
- **Code:** `your_apps_screen.dart:206,232,274-291`; `apps_screen.dart:16-18` (the definition exists only in a comment).
- **The problem:**
  - "Morning brief" (catalog app) and a voice routine saying "weather at 7" do the same thing. The first appears under "Installed", the second under "Made by voice".
  - No line says that an app = something you can chat with + things it does on its own, while a routine = one thing Echo does at a time you choose.
  - "Made by voice" also holds routines made with the "New routine" form or typed in Ask.
  - "Runs as Dieta" (routine) and "1 of 2 running" (installed-app) use the hidden model without explaining it.
- **Who it hurts:** new users. They can end up with both, and two 07:00 notifications.
- **Fix:**
  - Under "Installed", add: "Apps: you can chat with them, and they work on their own."
  - Rename "Made by voice" to "Your routines" and add: "One thing Echo does at a time you choose."
  - In store rows, add when the app runs ("Every day at 7").

  Effort **S**.
- **Checked in code:** yes.

### 3. An app's "Needs" is a dead end; installing never leads to connecting (high)
- **Screens:** app-page (from code; the picture is wrong, see notes), installed-app.
- **Code:**
  - `app_page_screen.dart:134-135`: "Needs: Calendar / to connect" is plain text.
  - `apps_screen.dart:87-99`: Get installs, turns the app on and opens it.
  - `InstalledAppScreen` never looks at needs again.
  - Backend: `app_catalog.py:140` has `needs=("Calendar",)`.
- **The problem:** "Morning brief" asks for "Calendar" but doesn't say which (Google or iPhone) and links to neither. After Get it runs at 07:00 with no calendar, and the user learns this the next morning.
- **Fix:**
  - Make the Needs cell a button that opens Connections.
  - When a need is not met, the installed app shows a row "Needs your calendar · Connect" above "What it does". Toolkits come from `getToolkits()`; the phone apps' state is known on the phone.

  Effort **M**.
- **Checked in code:** yes.

### 4. Two calendars side by side, with nothing to help choose (medium-high)
- **Screens:** connections (the real screen adds "ON THIS PHONE" above "OTHER APPS", `integrations_screen.dart:260-264`), phone-apps.
- **Code:**
  - `account_sheet.dart:225-238`: the "On this iPhone" row.
  - `phone_apps_screen.dart:136-139`: "while the app is running".
  - Backend: `workers/routines.py` (routines run on the server) and `actions/phone_provider.py` (phone calendar = a command the app must pick up).
- **The problem:** "On this iPhone → Calendar" and "Google Calendar → Connect" are on one screen.
  - Google Calendar works server-side at any hour.
  - The iPhone calendar works only while the app runs.

  A user whose Google calendar already shows in iOS Calendar will flip the iPhone toggle and get unreliable 07:00 briefs. The "Briefings" text names both and doesn't choose.
- **Fix:** add a subtitle on each.
  - Google Calendar: "Works even when the phone is asleep: best for routines and briefings."
  - iPhone Calendar: "Only while Echo is connected."

  Effort **S**.
- **Checked in code:** yes (the backend paths were read; runtime timing not tested).

### 5. Activity shows raw tool output (high for task 2)
- **Screens:** activity, activity-large.
- **Code:** `action_log_screen.dart`:
  - 112-113: the date is `formatShortDate` + `formatTimeOfDay`.
  - 134-138: the raw slug `entry.toolkit`.
  - 139-144: the raw `argumentsSummary`.
- **The problem:**
  - In real data each row reads like "googlecalendar / calendar_id=primary, time_min=2026-12-13T00:00…".
  - Dates are US-style "Oct 13, 2026 10:00 AM", while the rest of the app uses 24-hour time (`utils/formatting.dart:13`, "18:00").
  - You can't filter by app, rows can't be tapped, and nothing links to the chat or routine that caused an action.
  - A success looks the same as nothing happening; only errors get a line.

  The Connections preview already does this well with `entry.subject` and a short date (`integrations_screen.dart:248-256`).
- **Fix:**
  - Reuse `subject`.
  - Map the slug to the toolkit's display name.
  - Group by day with `dayLabel` + `formatTime`.
  - Add a filter for one app, opened from that app's row in Connections.

  Effort **M**.
- **Checked in code:** yes.

### 6. Google Calendar's main job never appears in Activity, and a connected app has no page (medium)
- **Screens:** connections, activity.
- **Code:**
  - Backend `services/phone/notifications.py:41,189`: briefings read the calendar through `provider.execute` and are never logged.
  - Only agent tool calls are logged (`actions/agent.py:685,706`).
  - Mobile `integrations_screen.dart:371-385`: a connected row offers only ⋮ → Disconnect.
- **The problem:** after connecting Google Calendar, "what did Echo do with it?" has no answer unless Echo created an event from a chat. The briefings it powers leave no trace.
- **Fix:**
  - Tapping a connected app opens a short page: what Echo uses it for (briefings, answers, routines), its last actions (the filtered Activity), and Disconnect.
  - Optionally, log a daily "Read your calendar for briefings" line.

  Effort **M/L**.
- **Checked in code:** yes.

### 7. Explanations are painted green, the color for "done" (medium)
- **Screens:** languages, notifications, phone-apps, example-data (the intro text).
- **Code:** `settings_components.dart:190` (`error ? red : green`).
- **The problem:** every neutral help text in `SettingsMessage` is green. The same green means Connected, On and "running" elsewhere. Help reads as status and steals attention from the controls.
- **Fix:** default to `text2`; add an explicit `success:` flag for real confirmations, like Example data's "Added…".

  Effort **S** (one widget plus a few call sites).
- **Checked in code:** yes.

### 8. Briefings text is cut off, and three strings point to a "Profile" that doesn't exist (medium)
- **Screens:** notifications, notifications-large.
- **Code:**
  - `notification_settings_screen.dart:64-69`: a two-paragraph subtitle, cut by `maxLines: 4` (`settings_components.dart:163`).
  - "Profile → On this iPhone" at `notification_settings_screen.dart:66` and `capabilities_screen.dart:68`.
  - "Profile → Memory" at `assistant_editor_screen.dart:279`.
- **The problem:**
  - The second behavior, a briefing when a known voice starts talking, can never be read. At large text even the first paragraph is cut.
  - The paths send people to a screen that doesn't exist. The real path is Account → Connections → On this iPhone.
- **Fix:**
  - Split into two rows ("Before a meeting", "When someone you know talks") with one-line subtitles.
  - Fix the three paths.

  Effort **S**.
- **Checked in code:** yes.

### 9. The Account sheet's grouping doesn't match where people look (medium)
- **Screens:** account, account-dark.
- **Code:** `account_sheet.dart:330-550`; `about_settings_screen.dart:58-61`.
- **What a person looks for:**
  - **"ECHO" under the "Echo" card:** the card is the pendant, the section is about assistant behavior. Two things share one name, and the card has no chevron to show it opens the pendant screen (`_PendantCard`, 559-678).
  - **No ACCOUNT section in the "Account" sheet:**
    - Sign out and Delete account are behind APP → About → ACCOUNT, and Sign out also sits in Devices.
    - Plan sits under APP.
  - **Phone data sources are split:**
    - Reminders, Calendar and WhatsApp are under Connections.
    - Health and Places are under YOUR DATA → Privacy (429-451). Yet the "Workout log" app needs Apple Health, which people will look for under Connections.
  - **AI assistants that read your memory** are under APP → Devices, not with Connections or privacy.
  - **YOUR DATA holds a single row.**
- **Proposal:**
  1. The pendant card, with a chevron.
  2. **YOU:** About you, Language, Notifications, Spoken answers.
  3. **CONNECTED:** Connections (accounts, this iPhone, WhatsApp, Health), AI assistants.
  4. **PRIVACY:** Privacy (places, what Echo keeps, export).
  5. **ACCOUNT:** Plan, Devices, Sign out, About.
  6. Appearance and What Echo can do, last.

  Effort **S** (reorder) to **M** (move Health and AI assistants).
- **Checked in code:** yes.

### 10. A routine's page has a different name from its list row, and what it does can't be edited (medium)
- **Screens:** routine, routine-large, your-apps.
- **Code:**
  - `routine_detail_screen.dart:267-268`: the title is `routine.instruction`.
  - `your_apps_screen.dart:254`: the list uses `routine.label`.
  - `routines_api.dart:36`: `updateRoutine` takes only schedule and mode.
  - Backend `routers/routines.py:62-65`: `RoutineUpdate` has no instruction.
- **The problem:**
  - You tap "Weather in Milan" and land on "dimmi che tempo fa a Milano".
  - To add "and my calendar" to a voice routine, you must delete it and make it again. Only routines inside an app can be edited, through Edit app.
- **Fix:**
  - Title = `label`.
  - Add a "What Echo does" block showing the instruction, editable (PATCH `instruction`).

  Effort **S** (title) / **M** (edit).
- **Checked in code:** yes.

### 11. Language choices show chevrons, as if each opened a page (medium-low)
- **Screens:** languages, languages-large.
- **Code:**
  - `settings_components.dart:171` adds a chevron whenever a row has `onTap` and no trailing.
  - `language_settings_screen.dart:109-117` passes `null` for unselected rows.
- **The problem:**
  - "English >" reads as navigation in a one-choice list.
  - VoiceOver hears "Selected" only on the check icon; the row has no selected trait.
- **Fix:**
  - For unselected rows, pass `trailing: SizedBox(width: 24)`.
  - Wrap each row in `Semantics(selected: …, inMutuallyExclusiveGroup: true)`.

  Effort **S**.
- **Checked in code:** yes.

### 12. "Headphones" breaks in the middle of the word (medium-low)
- **Screens:** spoken-answers, spoken-answers-large.
- **Code:** `spoken_answers_screen.dart:65-78`.
- **The problem:** icon + selected check + label share a third of the width. At normal text size this gives "Headphon / es", and "Headph / ones" at large text. With SF the width is about the same, so the iPhone breaks it too.
- **Fix:** `showSelectedIcon: false` and drop the icons, or use the radio list that New routine uses (`new_routine_screen.dart:159-173`).

  Effort **S**.
- **Checked in code:** yes.

### 13. Switches in app and routine rows have no label for VoiceOver (medium)
- **Screens:** your-apps, installed-app, make-an-app, notifications.
- **Code:**
  - `your_apps_screen.dart:264`
  - `installed_app_screen.dart:257`
  - `make_app_screen.dart:164`
  - `SettingsRow` trailing switches
- **The problem:** each `Switch` sits beside its `Text` with no `MergeSemantics` or label, so VoiceOver says "Switch, on" without saying which routine or part. Mute is labeled correctly (`account_sheet.dart:662`); copy that.
- **Fix:** wrap each row in `MergeSemantics`, or give the switch `Semantics(label: routine.label)`. Add a `labeledTapTargetGuideline` expectation.

  Effort **S**.
- **Checked in code:** the widget tree, yes. Not verified at runtime, because `build/a11y.txt` is missing.

### 14. Store: "Essentials" means everything, and the "Your apps" icon is a riddle (low)
- **Screens:** apps-store, apps-store-large.
- **Code:**
  - `apps_screen.dart:219`: the heading is "Essentials" when All is selected.
  - `apps_screen.dart:269-273`: the grid icon has only a tooltip, which on iOS appears only on long-press.
  - `your_apps_screen.dart:121` and `apps_screen.dart:140`: the store and Your apps push each other with no end.
- **Fix:**
  - Heading "All apps".
  - Replace the grid with a text button "Yours", or list installed apps at the top of the store.
  - Pop back when the other screen is already underneath.

  Effort **S**.
- **Checked in code:** yes.

### 15. The Account sheet keeps a light band in dark mode (low)
- **Screens:** account-dark (top 140 px light, with the light drag handle).
- **Code:** `account_sheet.dart:75`: `backgroundColor` is read once, from the page's palette, when the sheet opens.
- **The problem:** the content follows the theme but the sheet itself doesn't. You see this if Appearance (pushed from the sheet) or the system's dusk switch changes the theme while the sheet is open.
- **Fix:** drop the parameter and set `bottomSheetTheme.backgroundColor` in `AppTheme.light/dark`.

  Effort **S**.
- **Checked in code:** yes. The rare real case was inferred from the code, not reproduced.

## The two tasks, end to end

### Task 1: "every morning tell me the weather and my calendar" (new user)
- **Say it, or type it in Ask** (Ask tab, type, send: 2 taps):
  - Echo makes a routine.
  - To find it: Library → Apps (2 more taps), under "Made by voice".
  - The hint exists only at the bottom of that page and in What Echo can do.
  - Nothing warns that no calendar is connected.
- **Catalog app** (Library → Apps → Get more apps → Get on "Morning brief": 4 taps; from Ask, picker → Get more apps → Get: 3 taps):
  - Installed and on at 07:00.
  - "Needs: Calendar" leads nowhere (finding 3).
  - Connecting the calendar costs 4-6 more taps, through a path nothing points to: avatar → Connections → On this iPhone → Calendar → iOS Allow, or Google Calendar → Connect → browser → back.
- **Form** (Library → Apps → New routine → "Weather" idea → type "and my calendar" → Create routine: 5 taps plus typing):
  - The "My agenda" idea replaces the text instead of adding to it.
- **Hidden or ambiguous:**
  - Which path is "right".
  - That the catalog app also gives you a chat persona and the routine doesn't (finding 2).
  - Which calendar to connect (finding 4).
  - That an existing routine's words can't be changed later (finding 10).

### Task 2: connect Google Calendar, then check what Echo did with it
- **Connect:** avatar → Connections, scroll past "WHAT ECHO DID" and "ON THIS PHONE" (which holds another Calendar) → Connect → browser: choose account, Allow → switch back to Echo.
  - About 6 taps.
  - On return a clear snackbar says "Google Calendar connected. Echo can use it now."
  - From Ask's "+ → Apps" it is 2 taps to a Connections without the phone section or Activity (finding 1).
- **Check:** the top of Connections shows the last 3 actions across all apps; the rows can't be tapped → "Activity" (+1 tap, about 7 in all).
  - The log isn't filtered, names "googlecalendar" and shows raw arguments (finding 5).
  - Calendar reads for briefings never appear (finding 6).
  - So the honest answer the app gives is "nothing", even when Echo used the calendar all day.

### Is ECHO / YOU / YOUR DATA / APP where people look?
Partly.
- **Works:** Notifications, Language, Privacy and Appearance are where expected.
- **Doesn't work:**
  - "ECHO" clashes with the pendant card above it.
  - Account actions (sign out, delete, plan) have no ACCOUNT header.
  - Data sources are split between Connections and Privacy.
  - AI assistants that read your memory hide in Devices.

  The proposal is in finding 9.

## Keep
1. **Routine page layout and run statuses** (`routine_detail_screen.dart:244-249,289-368`): When / How it tells you / History, with plain statuses ("Checked, nothing new", "Missed, Echo was offline"), plus Pause and Delete with a confirmation that quotes the routine.
2. **Connections' honesty:** "WHAT ECHO DID" in words ("Create task · Call Giulia"), and the snackbars after the browser ("connected… / not connected yet. Finish in the browser, or tap Connect again", `integrations_screen.dart:152-162`). Fix Activity by copying this, not by replacing it.
3. **Plain-sentence guidance:** "Or just say it: 'Hey Echo, every morning at 7 tell me the weather.' It shows up here", New routine's live summary ("Every day at 07:00, Echo will: …"), and Make app's "Write it", which fills in the parts from one sentence.

## Not findings (test artifacts seen in the pictures)
- `app-page.png` is the store: the test takes the picture before tapping the row (`apps_screen_test.dart:280`). Finding 3 is judged from code.
- The Get/Open buttons show as blue blocks because `AppGetButton`'s `textStyle` has no `fontFamily` (`app_tile.dart:46`), so the test font drew boxes. On the iPhone it uses SF.
- The centered "Activity" in connections is a bare `Text` the test passes (`integrations_screen_test.dart:116,132`). The app passes a full row with an icon.
- "Android needs it…" under ON THE LOCK SCREEN: the tests run as Android. On the iPhone the Live Activity row shows instead.
- "x", "boom", "args of X", "Dieta", "Slack post / gmail" are test data.
