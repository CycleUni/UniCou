# Profile page implementation plan

**Goal:** `/@username` leads with the week, and looks finished without one.

**Architecture:** App only. `ProfilePage` keeps loading, menu and requests; it works out what the viewer may do as one value (tag,
note, buttons), which two layouts draw: the week, or the person alone.

**Spec:** `docs/superpowers/specs/2026-12-31-profile-page-design.md`

**Execution:** by the lead in this session (the owner asked for it), one reviewable change.

## Global constraints

- No API change, no new colours, existing keys stay, copy in `app_zh.arb` and `app_en.arb`.
- `ReadOnlyWeek` is used as it is: it scrolls by itself.

## Review focus

- A long name at 360 px with large text: wraps, no overflow, the action can be reached.
- A phone on its side: identity, week and action all fit.
- Reload fails after a first success: no action bar under an error.
- Signed out with requests closed: no sign-in promise, unless the link carries a pass.
- The owner's own private week is shown to them: the page says who else sees it.

## Task: the page

**Files:** `app/lib/features/friends/profile_page.dart`, `app/lib/l10n/*`, `app/test/features/friends/profile_page_test.dart`
(new), `friends_social_test.dart`, `docs/02-SDD.md` (22.13).

- [ ] Tests for each row of the spec's table, both week states, both widths and the review focus; see them fail.
- [ ] Copy: `profileSelfPrivate`, `profileSelfFriends`, `profileSelfPublic` replace `profileThisIsYou`.
- [ ] Page: no `leading` when signed out; remove friend in the menu (`profile-remove`); copy link (`profile-copy-link`).
      The action is in `UPage.bottomBar` below 600 px, else at the end of the identity line.
- [ ] Existing tests follow the changed places (remove in the menu, own-page text, hidden week for strangers).
- [ ] SDD 22.13, then every check of `CLAUDE.md` for `app/`.
