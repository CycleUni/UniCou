# The shareable profile page: the week leads

Status: direction (approach 3) chosen by the owner 2026-12-31; this document awaits approval.

## Why

The owner finds `/@username` unattractive and wants a page people like to share. Today it looks like a settings row above
a week. New accounts keep their week private, so most visitors see a large "not public" notice that reads as an error,
and signed-out visitors are offered sign-in twice.

## Goals

- A visitor from a chat link sees whose page it is, and the week when it is public, without scrolling past a card.
- The page looks finished without a week.
- One sign-in action, never in the top bar.

## Non-goals

- API and database changes, new profile fields (bio, school, counts), app-download banners.
- Two follow-ups, each its own decision: hiding rooms and teachers from people who are not friends (server), and link
  previews per person (Worker).

## Approaches

1. Exercise-book cover: name on a coloured cover. Complete without a week, but pushes the week down.
2. Plain card: smallest change, still ordinary.
3. **The week leads (chosen).** Small identity line, large week, action at the bottom. Empty without a week, so that
   state gets its own layout below.

## Design

**With a visible week, phone.** A 56 px picture, serif name and `@username` on one line, the UniCou mark at its end. The
week fills the rest and scrolls by itself as today. The action is in a bar at the bottom, always in reach.

**With a visible week, wide window.** The action moves to the end of the identity line; there is no bottom bar.

**Without a visible week.** No week, notice or icon: a large picture, name, `@username` and the action, centred, with the
UniCou name at the foot. Accepted friends also get one muted line that the week is not public. A visible week with no
classes uses this layout too, with a muted line saying so.

**The action.**

| Viewer | Shown |
| --- | --- |
| Signed out, requests open or a friend pass in the link | Sign in to add friend (comes back to this page, pass kept) |
| Signed out, requests closed, no pass | "Only in person" text, no button |
| Signed in, not friends | Add friend, or the same text |
| Request sent | Sent tag, cancel |
| Request received | Accept, decline |
| Friends | Friends tag; removing moves to the ⋯ menu, still with a confirmation |
| Blocked by the viewer | Tag, unblock |
| Own page | Copy link, edit settings, and one line on who can see the week |

**Top bar.** Signed out from a link: none. Signed in from a link: Home, and ⋯ on someone else's page. Opened inside the
app: back, as today.

**Names** wrap and are never cut off. Works at 360 px, with large text, in both themes, using existing colours only.

## Left to the builder

Exact sizes and spacing on the token scale, how the bottom bar gives way with large text, and the wording of new lines in
each language.

## Checks

Widget tests for every row of the table, no sign-in in the top bar, both week states and both widths. Existing keys
(`profile-login`, `profile-add`, `profile-timetable`, ...) stay. SDD 22.13 is updated.
