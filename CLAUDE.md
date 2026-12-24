# UniCou working agreement

## Who this applies to

- **Lead** = the main Claude Code session. It plans, delegates, reviews, integrates and commits.
- **Worker** = anything the lead dispatches: an `agy` or `opencode` run, or a Claude subagent.
- If you were given a brief by the lead, you are a worker: do only that brief, follow "Language" below, and
  ignore the routing rules. Never call `agy` or `opencode`, start further agents, commit, push, deploy, or
  touch a remote database.

## Language

- Write code, comments, commit messages and new documents in English unless there is a specific reason not to.
- Exceptions: user-facing copy and l10n strings, and edits inside an existing Chinese document (keep its
  language). Do not translate existing files as a side effect of other work.
- Reply to the user in Traditional Chinese.

## Model routing

Pick by difficulty and volume. Small edits that cost less than writing a brief stay with the lead.

| Work | Assigned to | Fallback subagent |
| --- | --- | --- |
| Requirements, architecture, briefs, diff review, running checks, integration, commits | Lead | none |
| Design decisions on auth, permissions, scoring, migrations, Durable Object concurrency | Lead decides; `gemini-4-carbon-high` gives a second opinion | `opus` |
| Hard implementation: cross-module changes, concurrency, difficult debugging | `agy`, `gemini-4-neon-high` | `opus` |
| Ordinary features, screens and fixes with a clear spec | `agy`, `gemini-4-hydrogen-medium` (`-high` if the first attempt falls short) | `sonnet` |
| High volume, low ambiguity: test backfill, repetitive refactors, l10n keys, fixtures, bulk reading and summaries, doc drafts | `opencode`, Nemotron 550b | `sonnet` |
| The same high-volume work when 550b keeps getting cut off | `opencode`, Nemotron 120b | `sonnet` |

- NVIDIA NIM has no usage cap but can stop mid-run; `agy` has a quota. Send volume to NIM and keep `agy` for
  work that needs the stronger model.
- Cut NIM work into small batches (a few files each) so an interruption loses little.
- Work that fails review twice moves up one row instead of being retried on the same model.
- Model IDs change. `agy models` and `opencode models` are authoritative; update this table when they differ.
- The opus/sonnet labels in `docs/03-dev-plan.md` describe difficulty: opus maps to the hard row, sonnet to
  the ordinary or high-volume row.

### Fallback

1. **Quota exhausted, outage, or model unavailable**: hand the task to a Claude subagent at the level in the
   table, without asking. Mention the switch in the final report.
2. **NIM interrupted**: inspect the partial diff, then continue or restart 550b once. After a second
   interruption on the same task use 120b; if that is also cut off twice, use a `sonnet` subagent.
3. **CLI not installed, not signed in, or cannot be started**: stop and ask the user before doing anything else.

## Dispatching a worker

Run from the worker's own worktree, in the background for anything long:

```bash
agy -p "$(cat "$BRIEF")" --model gemini-4-neon-high --mode accept-edits </dev/null
opencode run -m nvidia/nvidia/nemotron-3-ultra-550b-a55b "$(cat "$BRIEF")" </dev/null
opencode run -m nvidia/nvidia/nemotron-3.5-super-vl-120b-a12b "$(cat "$BRIEF")" </dev/null
```

- Check `agy usage` before sending a large task to `agy`.
- Never pass `--dangerously-skip-permissions` (`agy`) or `--auto` (`opencode`).
- Headless `agy` cannot run shell commands: it is denied, prints nothing, and still exits 0. Tell it to run
  none and that the lead runs the checks.
- `opencode run` does execute shell commands without asking, so its brief must state the worker limits above.
- At most three workers at once, counting subagents. Each one that writes gets its own git worktree and
  branch, with no file shared between workers. For one feature, do the backend before the frontend.
- Never give an external model secrets, `.dev.vars*` contents, or real student data. A fresh worktree has no
  ignored files; do not copy them in.

A brief contains: the goal, files in scope and out of scope, relevant conventions and an example to follow,
acceptance criteria, the worker limits, and a request for a short summary of changed files.

## Reviewing a worker

- Exit code 0 and the worker's own summary prove nothing. Read stderr and the whole `git diff`.
- The lead reruns the relevant checks itself; a worker's "tests pass" does not count.
- Reject out-of-scope edits, weakened or deleted tests, and invented APIs.
- The lead commits, only after review and checks pass.

## Before pushing

Push only when the user asks, and only after every check below passes locally on the exact commit being pushed,
in a clean worktree. If anything fails or cannot run, do not push; report it. `.github/workflows/ci.yml` is the
source of truth: if it differs from this list, follow it and fix the list.

Setup: Docker running, Postgres 17 on port 5432 (`dev`/`dev`), then `npm ci` in `api/` and `admin/` (`mcp-server/node_modules` is a
link to the API's; never run `npm install` there) and
`flutter pub get` in `app/`. The four groups below are independent and can run in parallel; keep the commands
inside a group in order. API test runs in different worktrees need different `TEST_DATABASE_URL` databases.

```bash
# api/
npm run check && npm run error-codes:check && npm audit --omit=dev --audit-level=high && npm run actionlint

# app/
dart format --set-exit-if-changed lib test tool && flutter analyze \
  && flutter test --exclude-tags golden && flutter test --tags golden \
  && dart run tool/check_error_codes.dart --codes ../api/error-codes.json && dart run tool/check_l10n.dart \
  && node ../api/scripts/export-contract-fixtures.mjs --check && flutter test test/contract

# admin/
npm run check && npm audit --omit=dev --audit-level=high

# mcp-server/ (after `npm ci` in api/)
npm run check
```

Then, once those pass:

1. Integration, in `app/`: `flutter test integration_test -d flutter-tester`, against a migrated and seeded
   local API on port 8787 (setup steps are in the `integration` job).
2. Bundle, in `api/`: `npm run build:site && npx wrangler deploy --dry-run --outdir dist`. Never drop `--dry-run`.
3. Secret scan: the `gitleaks` command from the `secrets` job, run from the main checkout (a linked worktree's
   `.git` does not resolve inside the container).
