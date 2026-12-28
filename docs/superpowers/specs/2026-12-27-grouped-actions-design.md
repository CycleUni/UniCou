# Grouped actions and picture zoom

Status: approved 2026-12-27 in conversation ("evaluate it from the screens yourself; finish the Flutter App first, then
the admin console, UniAuth last").

## Why

Teachers have to look for the button they need in class: actions are dropped into wrapping rows in the order they were
added. Pictures in questions can hardly be enlarged on a phone.

## What the screens show (demo build, 390 and 1280 px, every page)

| Screen | Problem |
| --- | --- |
| Question detail, ended exam | Nine controls over three rows, two of them primary, two different exports, a lone "…" |
| Live console | Buttons, text buttons and chips over three to four rows; "clear records" alone in red |
| Exam staff pages | Two rows of identical chips, "Grading" inside "Grading" |
| Question bank | Three icons without a name next to a filter; "New question" alone on the right |
| Assignment detail | "…" in the middle of the row, one button left over below it |
| Attendance, statistics, groups (phone) | Secondary buttons of unequal width float in their cells |
| Export, answer groups, question set | Unrelated actions wrap into one another |
| Announcement detail | Edit and delete look the same and equally important |

## Rules

1. A screen has at most one primary button, chosen by the state it is in.
2. Beside it at most two frequent actions. The rest goes into one "…" menu whose entries stand under headings.
3. What cannot be undone is last in the menu, behind a rule, in red.
4. Status text is never a member of a button row.
5. The live console hides nothing used in class: its controls stand in labelled groups instead.
6. On a phone the primary button takes the row (with "…" at its end); the secondary ones share the next row equally.
7. No function is removed.

## Pictures

- A tap opens the picture over the whole window at its own resolution (up to 4096 px a side): pinch, wheel, double tap,
  and buttons for in, out and close. Esc and Back close it.
- A mark in the corner says that it can be enlarged.
- An option's picture enlarges; the option's text chooses the option.
- A "tap the picture" question answers on tap, so it has its own "Enlarge" button below the picture. The enlarged picture
  shows the marks and takes no answer.
- The picture closes when the page under it goes away or is covered (an exam that ends, or that asks for full screen).
- Projector pages are unchanged.

## Approaches

1. **Shared rules in shared widgets (chosen).** One action bar and one sectioned menu, used by every screen. Screens stay
   consistent later; many call sites change once.
2. Rearrange each screen by hand. Smaller steps, but the next added button brings the problem back.
3. Every action behind a menu. Tidy, but costs a tap in the middle of a class.

## Order

App, then `admin/`, then UniAuth. Each part is looked at on screen first and gets its own notes.
