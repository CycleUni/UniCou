# Student group sign-up

Status: draft, waiting for the user's approval. The user handed the choice of approach to the lead and a reviewing agent; every choice
below is theirs and can be overruled.

## Why

Only teachers and TAs can put students in groups. In most classes students already know who they want to work with, so staff collect
names elsewhere and type them in. Students should be able to pick their own group in the app.

## Goals

1. Staff open a sign-up period for a course: places per group, number of groups, optional deadline. They can close it at any time.
2. While it is open, a student sees every group, who is in it and the free places, and can join, switch or leave.
3. The last place goes to exactly one student. A failed switch keeps the old place.
4. Staff keep everything they can do today, and can place the students who are left over without moving anyone.
5. The groups are the ones group answers, draws and peer review already use.

## Not in this version

Groups made or renamed by students, leaders, approval, invitations, joining as a set of friends, several groupings per course, a
names/counts setting, a push notification of its own, a prompt on the home page, MCP tools.

Failure even if it works: a student silently in no group, a student moved without asking by another student, or an installed app showing
somebody else's group as "my group".

## Approaches

- **Which groupings.** One per course (chosen): all group features work unchanged. Several per course (rejected for now): touches both unique
  indexes, import, restore, draws, peer review, activity settings and MCP, and nothing in `docs/` shows a need. Its cost: regrouping for one
  purpose replaces the teams of another. It can be added later with the present groups as the first grouping.
- **Who makes groups.** Staff give a number and the server makes empty groups (chosen): one step, enough places for all, no name moderation, no
  clean-up of abandoned groups. Students make them (rejected for now): needs an origin per group, deletion rules and abuse limits.
- **What students see.** Names (chosen): people choose a group by who is in it. Counts only (rejected): does not answer that question.
- **How to join.** At once (chosen). Leader approval (rejected): stalls when the leader does not answer. Preferences that staff settle
  (rejected): students would not be running it themselves.

## Rules

- **Open** means: switched on, deadline not passed, course not archived. Computed on every read and write; no cron.
- Only active students join, auditing students included (staff grouping includes them already).
- Names are sent to students only while open, without student or seat numbers. No list of ungrouped classmates. A pending invitation
  placed by staff takes a place and shows as not signed in yet. A block neither prevents a join nor is revealed by one.
- Staff may go over the limit. Such a group is full (`places_left` 0) and nobody is moved out; the same when the limit is lowered.
- A group activity already opened keeps its snapshot (D-14).

| Event | Effect on the period |
| --- | --- |
| Copy course | Not copied |
| Archive | Not open while archived; switched off on unarchive, so an old period cannot resume |
| Disband all, random groups | Switched off in the same write; the confirmation says so |
| Import, manual edits, layout undo | Unchanged |

## API contract

Table `course_group_settings` (next migration; add it to the course purge): `course_id` PK, `is_open` 0/1, `max_size` 1-1000, `closes_at`
epoch ms or NULL, `updated_by`, `updated_at`.

| Under `/courses/{cid}` | Who | Limit |
| --- | --- | --- |
| `GET /group-signup` | member | none |
| `PUT /group-signup` | staff | 10/min |
| `PUT /group-signup/membership` `{group_id}` | student | 30/min |
| `DELETE /group-signup/membership` | student | 30/min |
| `POST /groups/place-ungrouped` `{max_size}` | staff | 10/min |

- The four `/group-signup` calls answer `{open, max_size, closes_at, server_now, my_group_id, groups: [{id, name, member_count, places_left,
  members: [{user_id, display_name, pending}]}]}`. For a student, `groups` is `[]` when not open. Without a settings row, `open` is false and
  `max_size` and `closes_at` are null.
- `PUT /group-signup`: `{open: true, max_size, closes_at, group_count?}` or `{open: false}`. `group_count` (1-100) means "at least this many
  groups": missing ones are made with default names, none is deleted, so a repeat is harmless.
- `PUT membership`: joins or switches. Joining one's own group again answers 200. `DELETE` when in no group answers 200.
- `place-ungrouped`: random students into the smallest groups first, up to `max_size`. Answers `{placed, unplaced}`; makes no groups. Works
  whether or not the period is open.
- Errors: 409 `group.errSignupClosed`, 409 `group.errFull` (both new), 409 `courses.errArchived`, 404 `common.errNotFound` (group gone), 400
  `common.errValidation` with `fields`, 409 `group.errTooMany`. All writes refuse archived courses.
- `GET /groups` does not change: installed apps read its first group as the student's own.
- Audit: `group.signup`, `group.join`, `group.leave`, `group.place`. Every write sends the `groups` hint.

## Concurrency

- Join is one transaction: `lockCourse`, then check again that the period is open, the course is active, the caller is an active student, the
  group is live and in this course, and its active members without the caller are below the limit; then the upsert.
- The lock only helps if every writer takes it. Today `setGroupMembers`, `deleteGroup`, `disbandAll` and most member removals do not. They will,
  and `setGroupMembers` will check in the write that the group is live. `autoGroups` will take active members inside its write. Without
  this a student can end up in a deleted group, which lists them neither in a group nor as ungrouped.
- Account linking, account deletion and invitation expiry also touch members; check them in step 1.

## App

- **Student.** A page `my-group` with the deadline, the groups and one button each. The app bar's "my group" opens it while open, and today's
  dialog otherwise. A banner on the course: "Choose your group by …" without a group, quiet with one. The page says classmates see your name.
  On "full" it reads again at once; otherwise at most every 5 s. A local timer from `server_now` ends the period on screen.

      Choose a group                    until 15 Oct 23:59
      Classmates can see your name.
      Group 01   3/4   Ming, Hua, Mei            [Join]
      Group 02   4/4   …                          Full
      Group 03   2/4   You, Jie                  [Leave]

- **Staff.** On the groups page: "Let students choose", with places per group and the number of groups prefilled as students / places, rounded
  up. A warning when the places do not cover the class, and a note that students will see names. While open: status, deadline, how many have
  no group, edit, close. "Place the rest" is always there. After opening, an offer to post an announcement, which already notifies students.
- Opening a group activity or peer review while the period is open warns that groups may still change.

## Privacy

`docs/security-privacy.md` says classmates see a name in discussions, in one's own group, or as friends. Add: in the group list while sign-up is
open. This ships with the staff switch. Check the public privacy page for the same sentence.

## Steps

1. Locks on every writer, with race tests. Fixes a gap that exists today.
2. Place ungrouped students (API and staff button).
3. Sign-up API: migration, purge, lifecycle, permission matrix, SDD.
4. Student page and banner, demo data, both languages. Unseen until a period opens.
5. Staff switch and the privacy text. Students on an older app have no page and must update; the staff dialog says so.

## Tests that matter

Two students and one last place; join against delete, disband, removal and the deadline; failed switch keeps the place; `GET /groups`
unchanged; a student never gets names while closed; TA, outsider and archived-course refusals; period off after unarchive.

## Left to the builder

SQL shape, widget structure, exact wording in both languages, and which existing helpers to reuse.
