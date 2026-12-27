# Grouped actions and picture zoom: implementation plan

**Goal:** every App screen follows the seven rules of the spec, and question pictures open full window.

**Spec:** `docs/superpowers/specs/2026-12-27-grouped-actions-design.md`

**Carried out by** the lead in one session, test first. Pushed only when the user asks.

## Constraints

- Only `lib/shared/ui` widgets in pages; strings in `app_zh.arb`, `app_zh_TW.arb` and `app_en.arb`.
- Existing widget keys stay; an action that moves into a menu keeps its key on the menu entry.
- Works at 200 % text and in the layout matrix (`test/layout`).

## Review focus

- An exam ends, or is covered for leaving full screen, while a picture is open: the picture closes.
- Tapping an option's picture must not choose the option; the "Enlarge" button of a hotspot must not answer.
- An archived course: no empty menu and no empty row.
- 200 % text on a phone: no overflow in the console's groups.
- A transparent or very small picture: readable ground, never drawn blurred by up-scaling the decode.

## Task 1: picture viewer

- Create `app/lib/features/activities/media_viewer.dart`:
  `Zoomable({required Uint8List? data, required String label, Widget Function(Widget picture)? overlay, required Widget Function(BuildContext, VoidCallback? open) builder})`.
- `MediaImage` and `HotspotImage` (`zoomable: true`; the projector passes false) use it.
- Test: `app/test/features/activities/media_viewer_test.dart`.

## Task 2: shared widgets

- `UMenuItem.section` (heading above the first entry of a section) and `UButtonMenu` (a labelled secondary button that
  opens a menu) in `app/lib/shared/ui/menu.dart`.
- `ActionBar(primary:, secondary:, menu:, padding:)`; phone cells filled. `PageAction` + `ActionBar.of(actions:, inline: 2)`
  puts the first two in the row and the rest in the menu.
- `ActionGroup(label:, children:)` for the console.
- Tests: `app/test/shared/widgets/action_bar_test.dart`, `app/test/shared/ui/`.

## Task 3: question detail and bank toolbar

## Task 4: live console, live tab, exam console bar, staff page navigation

## Task 5: assignment and announcement detail, exports, answer groups, question set

## Task 6: `docs/02-SDD.md` note, `lib/shared/ui/README.md`, screenshots before and after, all App checks from `CLAUDE.md`
