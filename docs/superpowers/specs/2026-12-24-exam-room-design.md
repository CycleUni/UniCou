# Exam room: a paper that does not look like a live question

Status: approved by the owner (2026-12-24). Direction B chosen by the owner, with the page size set by the
teacher.

## Why

The exam paper and a live question share one skeleton: a centred title, one scrolling column, the same option rows, one
button at the bottom and the same green receipt. An exam should be told apart at once, and a student should find their
way around a long paper: what is unanswered, what to come back to, what is about to be handed in.

## Goals

- An exam has its own frame, used by nothing else in the App.
- The teacher sets how many questions a page shows.
- Free movement at any time; nothing locks.
- Before handing in, the student sees which questions are unanswered or marked, by number.

Not goals: sections that lock, split panes for reading passages, an option eliminator, a calculator, notes. No change to
scoring, drawing, shuffling, monitoring, SEB or Take a Test.

## Approaches

| | What | Trade-off |
| --- | --- | --- |
| A. Formal paper | One scroll, restyled, with navigator and review | Cheapest; still the closest to a live question set |
| **B. Exam room (chosen)** | A fixed frame, pages, navigator, review page | More taps, more tests to change |
| C. Sectioned test | B plus locked sections and passages | Large server and editor work; too heavy for course exams |

The owner changed B's fixed "one question a page" to a page size the teacher chooses.

## Teacher: questions per page

- A new exam setting 「每頁題數」, next to the shuffle settings: 「全部同一頁」, 1, 2, 5, 10, or a number of their own (1-50).
- Default 「全部同一頁」, for new exams too, so nothing changes for a class unless its teacher decides so. (My call.)
- Stored as `settings_json.page_size` (null = all). No migration. It can be changed when the other exam settings can.
- Pages are cut from the student's own paper, after drawing and shuffling.
- An older App ignores the setting and shows everything on one page.

## Student: the frame

```
期中考 · 林同學 S001                剩餘 42:10 [隱藏]
草稿已儲存 18:43
------------------------------------------------------
 第 6 題                       3 分       [標記]
 ...
 第 7 題                       3 分       [已標記]
 ...
------------------------------------------------------
[上一頁]        題目一覽 12/20        [下一頁]
```

- **Top bar**, always there: the exam's title, the student's name and number, the time left, when the draft was saved.
  On a phone the name goes to a second line.
- **Hide the time**: hides the digits only; automatic hand-in keeps running. It comes back for the last 5 minutes and can
  not be hidden then. The spoken notices stay.
- **Bottom bar**: previous, question list, next. The last page's next is 「檢查並交卷」. With everything on one page there is no
  previous or next: the question list and 「檢查並交卷」 remain.
- **Mark** (per question): "come back to this". Kept with the draft on this device, not on the server, so marks do not
  follow a change of device. The teacher never sees them.
- **Question list**: numbers in the student's own order, each answered, unanswered or marked, and which are on this page;
  never by colour alone. A tap goes to that page and that question. A sheet on phones, a side panel on wide screens.
- Questions are ruled off like a printed paper instead of sitting in cards.

## Student: review and hand in

- The review page lists the unanswered and the marked questions by number, each a way back, and says whether the paper
  can be changed after handing in. Its button hands in: it replaces today's dialog.
- Time up or ended by the teacher on any page, the review page included: handed in as today.
- Afterwards the receipt fills the page, with the time of handing in; below it the student's answers, all on one page.

## What must not break

- A mark or a page change is not an answer. It must not count as written: when the teacher ends an exam, a page nothing
  was written on sends nothing, because the paper may be open on another device.
- The countdown and the monitor stay mounted on every page, on the review page and with the time hidden.
- Answers on pages not shown stay in memory, in the draft and in what is handed in.
- After a reload the student is back on the page they were on, with answers and marks.
- The new entry page, extensions, make-ups, revising and the offline outbox work as now.

## Fixed along the way

Exam options do not tell a screen reader which one is chosen (`_ExamOptionTile`); live questions do.

## Order of work

1. Setting `page_size`: API schema, settings, student view, editor field, documents.
2. The frame, pages, marks and question list; the option fix.
3. The review page and the full-page receipt.

Each step has its tests first. It starts after the work on page titles is done: both touch the exam pages.

## Left to the builder

Widths at which the list becomes a side panel, exact spacing, and icons, within the App's existing components.
