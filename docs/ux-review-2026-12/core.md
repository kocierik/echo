# Review: the core screens (Today, Ask, conversation, transcript, pendant, welcome, shell)

I looked at all 29 pictures in my area and read the code behind each one. There is no `build/a11y.txt`, and `a11y-raw.txt` is empty, so the accessibility notes below come from the code.

Two places where the pictures do not match the real app:
- **The conversation screen does have "Ask about this conversation".** The tests open the screen without `onAsk`, so the button is missing from `conversation*.png`. The real app passes `onAsk` from Today, Library, Day, Person and Tasks (`conversation_detail_screen.dart:423-437`).
- **The real Ask tab has more controls than the pictures show.** `ApiService` has the routines and apps endpoints, so the app adds a "Chat | From your apps" switch, an assistant picker, the device pill and the account button (`chat_screen.dart:675-721`). `ask-*.png` shows none of these.

## The daily path, end to end

| Step | Taps | What happens |
|---|---|---|
| Open the app, see today | 0 | Today shows a two-line date, the pill, "Needs you", then "Your day". "Your day" is a panel that scrolls by itself, 320 pt tall and opened at its bottom. It shows about 3 conversations; earlier ones are hidden above with no sign they are there. |
| Open a conversation | 1 | Tap a block in the timeline. It opens on Summary, or on Transcript if the conversation is still live. |
| Ask Echo about it | 1 | "Ask about this conversation" sends a fixed question at once: *What did we say in "X" (Today, 12:30), and what did I agree to do?* It goes into the thread with Echo, after `popToTabs` has closed **every page in every tab**. To ask your own question you then tap the composer, type and send (+2 taps). Nothing lets you start your own question about this conversation from the conversation itself. |
| Come back | 2 | Tap Today, which is back at its first page because the conversation was closed. Then tap the conversation again. The Summary/Transcript choice and the scroll position are lost. Another way: tap the source under Echo's answer (1 tap), when Echo cited the conversation. That opens a second copy inside the Ask tab. |

**Total: 4 taps for the fixed question, and 6 taps plus typing for your own.** It could be 3: open, ask, then back with the tab or the swipe, landing on the conversation as you left it.

**Hidden or ambiguous along the way** (details in the findings):
- the timeline hides earlier conversations inside its own scroll (F9);
- blue versus grey blocks carry a meaning that nothing explains (F8);
- the pill says "On" or "82%" but never "Listening" (F7);
- the Ask button sends straight away and closes the page you were on (F4);
- the transcript reads newest-first (F3).

## Findings

### F1. "Done" on Today runs the action, such as sending the email (high)
- **Where:** `today-confirm.png`; `widgets/today_sections.dart:263` (`_DoneChip`) calls `_confirm` → `confirmPendingAction` (`home_screen.dart:513`).
- **Problem:** "Email Ada" with a **Done** button reads like a to-do you tick off. Tapping it actually has Echo carry out the action through Gmail or Calendar. In a chat, the same action says **Confirm** (`action_card.dart:87`). On Today, "Done" is also the label shown *after* the action has run (`ActionCard.statusLabel`). Anyone who has already emailed Ada by hand will send a second email. The card also does not show when the action expires.
- **Fix:** Name the button with the verb ("Send", "Add to calendar"), or use "Confirm" as the chat does. Keep the caption ("Gmail, asked by voice") and add "Expires 18:00". Change the label in `_DoneChip`. **Effort: S.**
- **Checked in code:** yes.

### F2. "Continue with Apple", the top sign-in button, leads nowhere (high)
- **Where:** `welcome-error*.png`; `screens/onboarding/welcome_step.dart:205-210`, `_comingSoon` at :101.
- **Problem:** On the very first screen, the largest and highest-contrast button opens a sheet saying "coming soon, continue with email". There is no Apple sign-in anywhere in the app or in pubspec. New users hit a dead end on their first tap. App Review is also likely to object: an app that offers Google sign-in must offer an equivalent private option (guideline 4.8).
- **Fix:** Hide the Apple button until it works and make Google the first button. Or implement `sign_in_with_apple`. **Effort: S to hide, L to implement.**
- **Checked in code:** yes.

### F3. The transcript reads newest-first, even when the conversation is over (high)
- **Where:** `who-was-there*.png`; `screens/conversation_detail_screen.dart:618` (`detail.lines.reversed`; the doc comment at :37 says "newest first").
- **Problem:** On a finished 45-minute conversation, the reader starts at the end and goes upward, so every answer comes before its question ("Va bene" above the proposal it accepts). Newest-first only makes sense while the conversation is still live. Every reader of every conversation is affected.
- **Fix:** Show lines oldest-first when `!detail.card.isOpen`. Keep newest-first only while live. The photo interleaving in the same loop needs the same flip. **Effort: S.**
- **Checked in code:** yes.

### F4. "Ask about this conversation" asks a fixed question and closes every tab's pages (medium)
- **Where:**
  - `conversation_detail_screen.dart:423-437`;
  - `screens/navigation.dart:10-31` (`askFromAnywhere` → `popToTabs`);
  - `chat_screen.dart:361-370` (sends at once).
- **Problem:** This is the core path, and it costs the user their place. The question is sent before they can change it. The conversation is closed, and so is any deep page in Library. The comment at `navigation.dart:6` says "in a new chat", but it goes into the thread with Echo.
- **Fix:**
  - Pop only the root navigator (sheets and dialogs), not the tab navigators. Then Today still shows the conversation when the user comes back, and the tab stacks keep doing their job.
  - Put the question in the composer with the keyboard up, instead of sending it. Show the conversation's title as context so the user can edit before sending.
  - **Effort:** S for keeping the pages; M for the editable question.
- **Checked in code:** yes.

### F5. Raw technical errors are shown to users (medium)
- **Where:** `shell-person-dark.png` shows "Request failed with HTTP 400."; `services/api/api_client.dart:320` and `:354` ("The server could not be reached: $error", which can print a SocketException or "no copy on this phone"); `services/api/api_exception.dart:22-26`.
- **Problem:** Every screen that calls `userMessage` shows these texts. They do not tell the user what happened or what to do next. Retry is the only way out.
- **Fix:** In `userMessage`, map the error code to plain words when the server sent no detail:
  - offline → "No connection. Check the internet and try again.";
  - timeout → "Echo is taking too long. Try again.";
  - http or server → the screen's own fallback ("Could not load your memories.").
  - Also drop `$error` from `offlineException`.
  - **Effort: S** (one shared function).
- **Checked in code:** yes.

### F6. At large text, two shared widgets break: Retry is cut off and times wrap (medium)
- **Where:**
  - `shell-person-large.png`: "Retry" is cut in half (`widgets/sections.dart:94`, `SizedBox(height: 44)`).
  - `topic-large.png`: "09:0 / 0". The time column is fixed at 46 pt in `widgets/conversation_card.dart:182` and `widgets/your_day_panel.dart:247`.
- **Problem:** Users with large text cannot read the time of any conversation in Today, Day, Library or Topic lists, and Retry is half hidden.
- **Fix:**
  - Use `ConstrainedBox(minHeight: 44)` instead of `SizedBox(height: 44)`. The same pattern is in `SectionHeader` at :21.
  - Size the time column as `MediaQuery.textScalerOf(context).scale(46)`, or let the time sit above the title when the text is scaled.
  - **Effort: S.**
- **Checked in code:** yes.

### F7. The pendant pill never says "Listening" (medium)
- **Where:** `shell-person*.png` ("● On"); `widgets/device_pill.dart:85-90`. Placement: `home_screen.dart:806-812`.
- **Problem:** While the pendant records, the pill shows "On", or just "82%" once the battery is known. The recording state is carried only by the blue dot's colour. For a device that hears other people, the wearer must see at a glance that it is recording. The Echo screen and VoiceOver already say "Listening". Mute is a hidden long press. The pill sits on the left under the title on Today, but on the right of the header in Ask, while its doc comment says "top right of every tab".
- **Fix:**
  - Label it "Listening" or "Listening · 82%".
  - Put the pill in the same place on every tab: top right, next to the account button.
  - Keep the long-press mute, and also offer Mute on the Echo screen, which it already has.
  - **Effort: S.**
- **Checked in code:** yes.

### F8. Blue versus grey blocks on the timeline: the colour means "has tasks", and nothing says so (medium)
- **Where:** `today.png`, `today-confirm.png`; `widgets/your_day_panel.dart:285-287`.
- **Problem:** "Lunch with Ada" is blue and "Standup" is grey. The only difference is that one of them left a task, and only the colour shows it. The VoiceOver label (`:296`) does not mention the task either. Colour-blind and VoiceOver users miss it, and everyone else has to guess.
- **Fix:** Add the "1 task" chip that `conversation_card.dart:154` already draws, or a "1 task" line in the meta row. Add it to the semantics label too. The tint can stay as a bonus. **Effort: S.**
- **Checked in code:** yes.

### F9. "Your day" scrolls inside the scrolling page and hides the morning (medium)
- **Where:** `today.png`; `widgets/your_day_panel.dart:146-151` (`maxHeight: 320`, `reverse: true`, `shrinkWrap`).
- **Problem:** On a busy day, the earlier conversations sit above the fold inside a 320 pt inner list with no hint that they are there. Dragging over the panel scrolls the panel, not the page. Scroll areas nested like this are an iOS anti-pattern, and "See the whole day" is the only clear way to reach the rest.
- **Fix:** Drop the inner scroll. Show the latest N items, about 4, plus "N earlier today" as a row that opens the Day screen. **Effort: M.**
- **Checked in code:** yes.

### F10. The transcript line editor drops edits on Back and offers to delete the whole conversation (medium)
- **Where:** `transcript-edit*.png`; `screens/transcript_detail_screen.dart:236-254` (Delete conversation), `:445-461` ("No reprocessing needed"). The screen has no `PopScope`.
- **Problem:**
  - A typed correction is lost on an accidental edge swipe.
  - The only destructive button on a one-line editor deletes the **whole conversation**. Someone trying to remove one wrong line gets a dialog about something much bigger.
  - "No reprocessing needed" and "reprocessing needs retry or attention" are server jargon.
- **Fix:**
  - Wrap the editor in `PopScope(canPop: !_canSave)` with a "Discard changes?" dialog.
  - Remove Delete conversation from this screen; the conversation's ⋯ menu already has it.
  - Reword the status: "Saved. Echo updated what it learned." / "Saved. Updating what Echo learned…".
  - **Effort: S.**
- **Checked in code:** yes.

### F11. "Who was there?" relabels across conversations in one tap, with no undo (medium)
- **Where:** `who-was-there*.png`; `widgets/who_was_there.dart:171-178`; `conversation_detail_screen.dart:263-280` (`_voiceAction`).
- **Problem:** A tap on "Sara" or "Me" right away teaches Echo the voice and relabels lines in other conversations ("Also recognised in N more lines"). One mistaken tap spreads a wrong name through the memory, and the snackbar has no Undo. The chip says "Me" while the panel above it says "You · 2 lines".
- **Fix:**
  - Add an Undo action to the snackbar, using rename back or the reject call that already exists for suggestions.
  - Rename the chip "Me" to "You", as in the panel.
  - **Effort: M.**
- **Checked in code:** yes.

### F12. Ask's header: up to 5 controls in 3 rows, two "+" buttons with different meanings, and a clock on both Today and History (medium)
- **Where:**
  - `ask-*.png` and `chat-who-answers*.png`;
  - `chat_screen.dart:680-721` (header; `SegmentedButton` "Chat | From your apps"; `AssistantPicker`);
  - `chat_composer.dart:176`;
  - `echo_nav_bar.dart:62`.
- **Problem:**
  - Header "+" means New chat; composer "+" means Add (camera, files, apps).
  - `CupertinoIcons.clock` is both the Today tab icon and Chat history.
  - Above the first message, the real app stacks: title, history, new chat, pill, account; then the Chat/From-your-apps switch; then the picker.
  - "From your apps" also exists as a Today tile.
  - The picker is 40 pt tall (`:1033`), under the 44 pt minimum, and its sheet has no title saying what it chooses.
- **Fix:**
  - Use `square_pencil` for New chat (Messages, Notes).
  - Use `sun_max` or `calendar_today` for the Today tab.
  - Give the picker `minHeight: 44` and a sheet title "Who answers".
  - Consider moving "From your apps" out of Ask, because Today's tile already leads there.
  - **Effort: S** for the icons and sizes; M to rethink the switch.
- **Checked in code:** yes.

### F13. With no pendant paired, three "Pair" calls stack on Today (low)
- **Where:** `today-first-days.png`, `today-unpaired.png`; `home_screen.dart:816` (DeviceProblemPanel) and `:889` (TodayStartPanel). The real app also shows the pill's "Set up Echo".
- **Problem:** "No Echo paired / Pair Echo" sits right above "Pair your Echo / Pair". It is noise on the screen that should guide a new user.
- **Fix:** Skip `DeviceProblemPanel` for `unpaired` when `firstDays` is true. **Effort: S.**
- **Checked in code:** yes.

### F14. The Echo (pendant) screen shows engineering counters (low)
- **Where:** `pendant.png`; `screens/echo_device_screen.dart:358-372` (BUFFER: segments, raw bytes as an integer, dropped segments), plus Protocol and "Battery: Not measured".
- **Problem:** "Buffered bytes 1048576" and "Dropped segments 3" with a warning icon mean nothing to a wearer, or alarm them.
- **Fix:**
  - Replace the section with one row: "Waiting to upload: 3 recordings (1 MB)".
  - Show "Lost: 3 recordings" in amber only when the count is above 0.
  - Move Protocol and the raw counts behind a "Diagnostics" row.
  - **Effort: S.**
- **Checked in code:** yes.

### F15. Layout polish on the main screens (low)
- **`EchoGroup` does not stretch its children** (`widgets/echo_grouped.dart:20-21` and `:37-38`). As a result, the "Needs you" card is half-width (`today-confirm.png`) and the day totals sit centred, misaligned with everything else (`today.png`). **Fix:** `crossAxisAlignment: stretch` on both Columns. **Effort: S.**
- **The Today title** "Wednesday 14 October" wraps to two lines next to the account button (`home_screen.dart:802`). **Fix:** "Today" as the large title with the date as a caption, or "Wed 14 Oct". **Effort: S.**
- **Material `Switch` everywhere.** No `Switch.adaptive` or `CupertinoSwitch` exists in `lib/`, so on iPhone the toggles look like Android (`edit_today_screen.dart:77`, `echo_device_screen.dart:386`). **Fix:** use `Switch.adaptive`. **Effort: S.**
- **People chips do nothing when tapped.** In the conversation header (`conversation_detail_screen.dart:721`) the chips look tappable, but they are plain `Chip`s. **Fix:** an `ActionChip` that opens the person. **Effort: S.**
- **Checked in code:** yes.

## Keep

1. **Echo's answers link back to the conversation they come from.** `message_bubble.dart` `_SourceTile`, with the VoiceOver hint "Opens the conversation". This closes the loop from answer to evidence, and it should stay when F4 is fixed.
2. **Quotes as proof.** Each task shows the sentence it came from ("Domani chiamo Ada per Atlas."), and each unknown voice shows its longest line. People can check Echo without opening the transcript.
3. **Each tab keeps its own page stack, and tapping the open tab returns to its first page.** See `echo_app_shell.dart` and `echo_nav_bar.dart`; the tab labels grow at most 1.2×, as in iOS. The empty and live states are also honest ("Echo is still listening. The summary is written a few minutes after…"). F4 should rely on these per-tab stacks instead of `popToTabs`.
