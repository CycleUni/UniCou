# Web exam integrity: entry, cover, one device, paged paper, answer pairs

Status: direction approved by the owner (2026-12-31); this document awaits approval. Checked against `9ec6ea4`.
Builds on `2026-12-24-exam-integrity-design.md`, `2026-12-25-exam-rules-design.md` and SDD 22.28 / 22.68 / 22.70 / 22.93 / 22.94.

## Why

Most students sit exams in a browser, with nothing installed. There the exam monitor mostly records. What it leaves open:

| Gap today | Where |
| --- | --- |
| A window without the focus still shows the questions, so a second screen or window can be used beside the paper | `blur` is only a signal |
| A leaked question cannot be traced to anyone | no watermark |
| The exam page can be printed or saved as a PDF, unrecorded | no print handling |
| One account can write on two devices at once | `multi_device` is only recorded |
| The classroom network rule needs Safe Exam Browser (SEB) or Take a Test | the gate returns early when both are off |
| "Questions per page" is layout: the whole paper reaches the browser at the start | SDD 22.93 |
| Nothing compares two students' answers | SDD 22.55 has three single-paper rules |

## The rule this changes (D-07)

D-07 was "record only". It becomes: **UniCou may cover the questions and refuse entry. It never takes off points, hands a
paper in, ends an exam or calls anyone a cheat.** Those stay with the teacher. Three consequences hold everywhere below:

1. **Written answers are never lost to a protection.** Losing the focus or the classroom network never blocks saving or handing in.
2. **Every refusal has a way out** that a teacher in the room can use in seconds.
3. **The student is told before starting** what is limited and what is recorded.

## Goals, non-goals, anti-goals

**Goals:** close the seven gaps for an ordinary browser; keep one place where a teacher sets protection; keep an exam that uses
none of this exactly as it is.

**Non-goals:** camera, microphone or screen recording; AI proctoring; blocking paste (it stays recorded); detecting developer tools,
extensions or automation (easy to evade, many false alarms); keystroke analysis; device fingerprints; classroom questions and quizzes.

**Anti-goals:** an honest student locked out with nobody able to help; a covered paper that eats a click or an answer; a hint
worded as a verdict; a setting whose cost the teacher learns only during the exam.

**Still not solved, and said so to teachers:** a second phone, a photo or screenshot, someone nearby, a changed client, a live
relay of the entry code. High-stakes exams still need SEB or Take a Test and a person in the room.

## What the teacher sets

Everything sits on the existing exam security page, under the levels. The exam editor keeps its monitor and full-screen switches.

```
等級   [關閉] [標準] [完整] [嚴格]

入場
  現場動態碼                          ( )
  限定教室網路                        ( )
     203.0.113.0/24            [加入目前網路]

作答中
  全螢幕                              ( )
  失去焦點時遮住題目                  (•)
  浮水印                              (•)
  只能用一台裝置作答                  (•)
  逐頁發送題目                        ( )   需要連線才能換頁
     不能回上一頁                     ( )

不受限制的學生                        2 人 >
```

| Setting | Off | Standard | Full (SEB / Take a Test) | Strict |
| --- | --- | --- | --- | --- |
| Monitor (print handling comes with it) | – | on | on | on |
| Cover on lost focus, watermark, one device | – | on | on | on |
| Full screen | – | teacher | teacher | on |
| Entry code, classroom network, paged paper, no going back | teacher | teacher | teacher | teacher |

- A level is a preset applied when the teacher picks it, as today; the server stores no level. **Stored exams keep what they have**:
  every new setting reads as off when missing. Turning the monitor on in the exam editor applies the Standard preset too.
- Inside SEB or Take a Test the cover never shows: they hold the focus themselves.
- Cover and watermark need the monitor, as full screen does, because they are part of its notice. The others do not.
- Settings freeze when the exam opens. **While it is open they can only be loosened**: the entry code, the one-device rule and the
  cover can be turned off for everyone, never on. Network ranges can still be corrected, as today.

### Students without limits

One list per exam (it replaces no SEB exemption) with two switches per student:

- **Skip the entry check**: no code, no network. For a remote make-up or a broken code screen.
- **No limits while writing**: no cover, watermark or full screen; pages can be turned back. For a screen reader, a magnifier or
  other aid that takes the focus. Recording goes on, and the teacher sees this mark beside the student.

A student who is stuck at the entry shows as "not entered" on the monitor page with the reason and 「允許入場」, which sets the
first switch. The page is therefore reachable for an exam with an entry check also when its monitor is off; it then shows entry only.

## 1. Entry

**Code.** A six-digit code that changes every 10 seconds, on a projector page like the attendance code's (SDD 10.11), digits only.
The student types it on the entry page; the button starts the exam.

```
期中考　資料結構　王小明 B11200001　40 題　60 分鐘

        入場碼  [ _ _ _ _ _ _ ]
             [ 開始作答 ]
```

- Stateless HMAC with its own key label (`unicou/v1/exam-entry-code`) over activity, run and step; same step, grace and lead as
  attendance. The projector fetches batches (`GET /activities/{aid}/entry-code`, staff) from `scheduled` until the exam closes.
- 10 wrong codes in 10 minutes, then wait; the teacher can let the student in meanwhile.
- `personal` time starts when entry succeeds, not when the page opens.

**Classroom network.** The address list of the SEB settings (`ip_allow_json`) gains a flag that applies it without SEB
(`network_required`, default 0), so lists already stored for an exam without SEB do not start refusing anyone. The address is compared and never stored. 「加入目前網路」
adds the teacher's own public address (IPv4 `/32`, IPv6 `/64`) as an editable row. An empty list cannot be saved with the flag on.

- Checked when starting, moving to another device, reading the paper and its pictures, and turning a page. **Not** when saving a draft or handing in:
  a phone that falls back to mobile data keeps what is written. The first save from outside is noted once per paper (`outside_network`,
  monitor on, not suspicious).
- With SEB or Take a Test `required`, their stricter rule stays as it is. With them off or only recording, the flag alone decides.

**One door.** Today a paper is opened by three requests: reading it, saving a draft, and handing in without having read it. For an
exam with an entry check or the one-device rule, only a new request opens it:

`POST /activities/{aid}/start {code?, take_over?}` → 200 with the state the entry page needs.

| Answer | When |
| --- | --- |
| 403 `exam.errEntryCode` | code missing or wrong |
| 403 `exam.errEntryNetwork` | outside the ranges |
| 409 `exam.errOtherDevice` `{since, saved_at}` | the paper is open on another device (section 3) |

The other three then never create a paper: without one they answer 403 `exam.errEntryRequired`. The Durable Object enforces this
(`startExam`, `putExamDraft`, `submitExam`), not only the route. A student who has a paper is not asked for the code again on a reload.
Refusals are kept for staff in `seb_events` as `entry.code` / `entry.network`, without a browser string, at most one a minute per reason.

## 2. On the page

**Cover on lost focus.** While the paper can be answered and its window has no focus, the questions are covered like outside full
screen: neither visible, read out nor reachable by keyboard; state kept; time and drafts go on. The cover reuses `ExamFullscreenCover` with its own line
(「回到這個視窗以繼續作答」).

- It goes as soon as the focus is back. **The click that brings the focus back never lands on an answer.**
- A loss shorter than 300 ms does not cover, so a passing focus change does not flash. The threshold is to be confirmed in real browsers.
- UniCou's own file and camera picker is excused as today (2 minutes). An exam-only session (SEB, Take a Test) is not covered.
- Recorded as today: `blur` with its length, not suspicious.
- The Windows and macOS Apps cover too: they already report the same focus loss, and would otherwise be the way around it.

**Watermark.** The student number, or the display name without one, repeated diagonally over the whole paper, pictures and the
enlarged picture included. Very light in both themes; text keeps WCAG AA contrast; ignored by pointer and screen reader. The same widget
shows it in the native Apps. It deters and helps trace; a changed client can remove it.

**Print.** On a monitored paper a print or "save as PDF" gives a page with nothing but 「考試頁面無法列印」. Done with a print style that is
active only while the paper is on screen, so results and other pages still print.

**New records** (`POST …/monitor-events`, monitor on):

| Item | Meaning | Suspicious |
| --- | --- | --- |
| kind `print` | the browser's print was opened on the paper | yes |
| `clipboard` action `drop` | text dragged into an answer; `internal` when it came from this paper | as a paste |
| kind `multi_screen` | the browser says the desktop spans several screens (`screen.isExtended`; Chrome and Edge only, no prompt); once at the start and when it changes to so | no |
| event `items` | per question: time as the active question and number of changes, running totals | no |

- The *active* question is the one on the page when a page has one, else the one last touched or jumped to. Time stops while covered,
  away or idle for 60 seconds. It is an estimate and is called one.
- `items` goes with the five-minute fold and at the hand-in: one row per student and device, overwritten by a higher total, so it adds no feed rows.
- Suspicious marks keep a line of innocent causes (print: a mistaken Ctrl+P; several screens: a docked laptop).
- The teacher sees times and changes beside each answer of the paper, and nowhere as a ranking.

## 3. One device

The Durable Object keeps which device a paper is open on, per run and student. The App sends its existing per-install id as
`X-UniCou-Device` with start, paper, draft, page and hand-in requests. Tabs of one browser are one device, as today.

Opening the paper elsewhere asks first:

```
這份考卷正在另一台裝置作答
最後儲存 10:42

[ 改用這台裝置 ]   返回
```

- Moving repeats the entry check where there is one: a shared login cannot continue the paper outside the room. An exam-only
  session moves without a question or code, since each launch already ends the one before.
- The other device hears it over the live channel (`exam.device`, to that student only), sends what it has not saved, then covers the paper and
  says where it went. Its drafts are taken for 10 more seconds under the usual `base` / `stale` rules; the new device merges as it does now.
- After that its drafts, page turns and hand-ins get 409 `exam.errOtherDevice`, also a hand-in that waited offline. Its answers stay on that
  device, and it says so. It never hands in by itself.
- At the end of the time the server's draft becomes the paper, as today, whichever device wrote it.
- Any number of moves is allowed. With the monitor on, each is recorded and suspicious, like a second device today, with the innocent
  causes (dead battery, broken browser).
- The rule ends with the hand-in: the paper can be reviewed anywhere.

## 4. Paged paper

Off by default. Needs "questions per page". Two steps:

- **Page by page**: the server gives the first page at the start and each next one when asked for. Earlier pages stay open.
- **No going back** (needs the first): turning the page fixes the answers on it.

`POST /activities/{aid}/pages {to, seq, answers, base?, run_no?}` saves the draft and opens the page in one step.

- `to` is at most one past the furthest page. A page already open is answered again and changes nothing, so a retry is safe.
- A `stale` draft does not turn the page: the App merges and asks again. Pictures still uploading are waited for first.
- The order is the student's own (drawn, then shuffled). The Durable Object works it out with the same functions as the paper view.
- `GET /activities/{aid}` holds the opened pages only (with no going back, the current one) and
  `exam.pages {count, reached, sizes}`. Answers to a question not opened yet are refused with `exam.errItemNotAssigned`.
- With no going back, a question on an earlier page keeps the held draft's answer whatever a later draft or hand-in says; the rest is accepted.
- **Every other way to a question follows**: live frames and snapshots carry no questions of such an exam to students, and the
  picture links of unopened pages are refused.
- The overview shows unopened pages as numbers that cannot be pressed; the final check with no going back only counts.
- After the hand-in, `exam.review` decides as today, over the whole paper.

**The price, shown to the teacher in the setting:** turning a page needs a connection. Today a student whose Wi-Fi drops can finish the whole
paper. Here they can finish the page; the time runs on. The button says 「等待連線」 and tries again by itself.
Page by page alone only slows down someone who flips through; the real effect comes from no going back.

## 5. Similar wrong answers

The page of answers worth a look (SDD 22.55) gets a second list: pairs whose **identical wrong answers** are more than chance explains. It is
a hint to look at two papers: no score, no ranking, no word like "copied", nothing shown to students, nothing stored.

- Only automatically scored single and multiple choice, only questions both students had and both got wrong (blank is not wrong).
- For each such question the chance of the same wrong answer comes from the rest of the class, without these two, add-half smoothed. A mistake
  half the class made therefore counts for little.
- The chance of at least this many matches is a Poisson-binomial tail. A pair is listed when there are at least 6 matches and
  that chance times the number of pairs is below 0.1.
- At least 20 papers, at most 400 (above that the list says the class is too large).
- Shown per pair: both names and seats, "same wrong answers 12 of 14", a line on innocent causes (studied together, taught the same
  mistake), and both papers side by side. Ordered by seat.

**Checked by simulation** (60 made-up classes per case; Rasch answers, four options; classes of 30–120, 25–50 questions). Not real exams.

| Case | Result at 0.1 |
| --- | --- |
| Pairs wrongly listed per exam | 0–0.02 |
| The same, 12 students taught the same mistakes | 0.02–0.28 |
| Everything copied, 10 or more wrong answers in common | 81–93 % found |
| 70 % copied, 10 or more in common | 30–44 % found |
| Fewer than 10 in common | practically never found |

So an empty list proves nothing, and two strong students are never listed. The page says so. The thresholds need real exams before they
are called tuned.

## Data

| What | Where |
| --- | --- |
| `entry_code`, `cover_on_blur`, `watermark`, `single_device`, `paged` (`off` / `page` / `no_back`) | `activities.settings_json`, beside `monitor`; optional on input (`exam.*`): missing keeps what is stored; copied with the exam |
| `network_required` | new column of `seb_settings`, default 0 |
| `exam_student_rules` (activity, student, two switches, who, when) | new table; outlives a run, as SEB exemptions do |
| `exam_item_activity` (activity, run, student, device, totals as JSON) | new table |
| `print`, `multi_screen`, `outside_network`, action `drop` | the two CHECK constraints of `exam_monitor_signals` |
| active device; furthest page | two Durable Object tables, cleared with the unit |

- One migration, additions only (next free number: 0041). The two new Postgres tables join the clean-up of deleted exams, account deletion and
  merging, and the student's own data export, wherever `exam_monitor_signals` is handled.
- Ordinary cost per student and exam: one start request; one `items` row, rewritten at most every five minutes with the fold; page turns
  replace draft saves. No Durable Object write per signal, as today.
- The exam-only session's allow list gains `POST …/start` and `POST …/pages`. The authorization matrix gains every new route.
- Native Apps: the server enforces entry, one device and pages for every client. No compatibility path is kept; `MIN_APP_VERSION` is raised with the release.
- The demo (SDD 22.79) shows the cover and watermark in its full-screen exam; its new write requests are refused or answered locally.

## Words that change with it

The notice before the paper lists only what the exam turns on: cover, watermark, print, several screens, time and changes per question, one device, network.
Also: 「僅記錄…不會自動處置」 becomes 「不會自動扣分或交卷」; `security-privacy.md` and the school's data review pack
(`trustPack.ts`); feature list T-EXAM-09 / 11 / 12, S-EXAM-03 and D-07; `05-seb-api.md` sections 2.8 and 9; new SDD section.

## Approaches

1. **Limit in the page and at the door, judge nothing (chosen).** Closes what a web page can close. Costs new ways for a
   student to get stuck, hence the two switches and 「允許入場」.
2. **Record only, more signals.** No one is ever blocked, but a second window, two devices and an open network stay possible. Rejected: the
   record already says these things happen.
3. **Act on what is recorded** (deduct, hand in). Strongest deterrent, but every signal comes from the student's own device, can be forged, and
   has innocent causes. Rejected.

Smaller choices inside 1:

| Choice | Picked | Instead of |
| --- | --- | --- |
| Entry | code checked by the start request | storing an admission: two states to keep in step |
| Second device | asks, then moves | refusing: a dead battery would end an exam |
| Network lost midway | reading stops, writing goes on | refusing everything: loses answers |
| Unopened pages | not sent | sent encrypted: the key would be in the page too |

## Order of delivery

Five parts, each planned, reviewed and released by itself. A setting appears only with its part.

1. **Page**: cover, watermark, print, new records, the "no limits" switch, new notice.
2. **Entry**: code, network without SEB, the start request, 「允許入場」.
3. **One device**: needs the start request.
4. **Similar wrong answers**: independent; can move anywhere.
5. **Paged paper**: last. Largest change, and the only one with a price for honest students.

## Done when

- An exam with none of the settings behaves and costs as before; the existing exam tests pass unchanged.
- No request, live frame or picture link gives a question to a student before entry, on a device that is not the active one, or from an unopened page.
  One test per way in, including draft-first and hand-in-first.
- Answers written before any refusal are in the handed-in paper: tested for lost focus, lost network, device change inside and after the 10 seconds, and
  a stale page turn.
- The first click back into the window changes no answer. Covered questions are absent from the accessibility tree.
- Planted pairs and clean classes give the rates above in a seeded test.

**Only real browsers can confirm**, before part 1 is released: focus events when using the address bar, a browser side panel, Split View on
an iPad and the Chinese input method; whether Flutter's text field accepts dropped text at all; printing from Chrome, Edge, Firefox and Safari;
`screen.isExtended`. If a browser reports focus loss in ordinary typing, the cover stays off there.

## My calls, for the owner to check

- Standard turns on cover, watermark and one device for newly set exams.
- Moving to another device asks for the entry code again.
- Outside the network, saving and handing in still work.
- Settings can be loosened, never tightened, while the exam runs.
- The desktop Apps get the cover and all Apps the watermark, though the request was about the web.
- Paged paper is off everywhere, also in Strict.

## Left to the builder

Names of widgets, l10n keys and Durable Object tables; opacity and spacing of the watermark; how the print style is attached under the present
content security policy; layout of the two papers side by side; the batch size of the entry code.
