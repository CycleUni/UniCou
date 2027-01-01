# Long explanations live in the help centre

Status: approved 2026-12-31 in conversation.

## Why

Long explanations were compiled into the App. Changing a sentence needed an App release, and the help centre
(UniCou-About, `unicou.app/about`) kept a second FAQ that had started to disagree with the App's.

## Approaches

- **Pages in the help centre, shown with the existing `?embed` mode (chosen).** One place to edit; About, terms and
  privacy already work this way. Cost: not readable offline; Windows and the demo open a browser tab.
- Fetch Markdown and render it in the App: native look, but a second renderer, cache and offline story to maintain.
- Keep the text in the App and link to the help centre: the duplication stays.

For the exam protection and monitoring options the user chose one sentence with "Learn more" over leaving them as they were.

## What moves

| In the App | Help centre page |
| --- | --- |
| Teacher FAQ (`/help/teacher`); the sample course button stays above it | `faq-teachers` |
| Student FAQ | `faq-students` |
| "No third-party AI models" dialog | `student-data` |
| Question import: columns, Excel, Zuvio, QTI | `guide/teacher/question-import` |
| Exam monitoring and protection options | `guide/teacher/exam-security` |

Page names and heading anchors are a contract between the two repositories, listed in UniCou-About's README.

## What stays in the App

Button labels, errors, confirmations, the monitoring notice students see before an exam, and in every shortened
explanation the limit a teacher has to know before choosing (for example that cheating cannot be fully prevented).

## Also corrected

The App told teachers that students can merge two accounts in the account centre. UniAuth has the API but no screen for
it, so the duplicate-account dialog now says it is not available and no longer offers the account centre link.

## Order of release

UniCou-About first, then the App: otherwise the App opens pages that do not exist.
