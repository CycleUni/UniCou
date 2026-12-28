# Staging

> Status (2026-12-27): deployed. The setup steps at the end are done; they are kept for rebuilding it.

One shared copy of UniCou and UniAuth for trying a branch before it is merged. There is **one** of everything, however many branches
there are: deploying a branch replaces what was there. Nothing is created per branch or per pull request.

| | UniCou | UniAuth |
| --- | --- | --- |
| Address | `https://staging.unicou.app` | `https://staging.cycleuni.com/account` |
| Worker | `unicou-staging` | `uniauth-staging` |
| Neon | branch `staging` of project `unicou` | branch `staging` of project `uniauth` |
| Hyperdrive, KV | `unicou-staging` | `uniauth-staging` |
| R2 | `unicou-files-staging`, `unicou-exports-staging` | `uniauth-student-ids-staging` |
| Queues | `unicou-push-staging`, `unicou-export-staging`, each with a `-dlq` | `uniauth-mail-staging`, `uniauth-events-unicou-staging`, each with a `-dlq`; `uniauth-events-unibooks-staging` |
| Durable Objects | the Worker's own (created with it) | the Worker's own |

Why not Cloudflare's branch previews (`wrangler preview`): each preview gets Durable Objects of its own, cannot consume a queue, and its
service binding calls the deployed `uniauth`, which is production. `"previews": {}` in `wrangler.jsonc` stays empty.

## How it is configured

`api/scripts/staging.mjs config` derives `api/wrangler.staging.json` (not committed) from `api/wrangler.jsonc` and `api/staging.json`
(ids and the vars that differ). A new binding in production therefore appears in staging by itself. A new *kind* of resource stops the
script until `api/scripts/staging-config.mjs` says what its staging counterpart is, so staging never points at production's. UniAuth has
the same files; `staging-config.mjs` is identical in both.

What differs from production:

- No crons (the account has five). The daily jobs do not run.
- No push and no analytics. Turnstile uses Cloudflare's test key, which always passes.
- Google and Apple sign-in use clients of their own: "CycleUni Web staging" in the Google Cloud project "CycleUni", and the
  Apple Services ID `com.cycleuni.auth.staging`. A person who signs in this way gets a new staging account.
- UniAuth sends no mail: it writes each one, with its link, to the Worker's log (`ENVIRONMENT` is `development` there).
- The staff rule "a password alone is not enough" is off in UniAuth, so that the test administrator can sign in.
- UniBooks is switched off (`CLIENTS_OFF`).

## Using it

In `api/` of the branch to try. Deploy UniAuth first when both changed.

```bash
npm run deploy:staging
```

It builds, applies the branch's new migrations to the staging database and deploys. Sign in as `admin@`, `school@`, `teacher@`,
`pending@` or `student@unicou.test` with `STAGING_PASSWORD`; the teacher and the student share a course with one assignment. The admin accounts have only a password, so `staging.json` keeps `ADMIN_PASSKEY_REQUIRED` at `"0"`.

Reset the database when the data is a mess, and before and after trying a branch with a new migration (two branches may both have a
`0033`, and an applied file that was edited since is refused):

```bash
npm run staging:reset
```

It empties the database, applies this checkout's migrations and puts the test data back. Reset **both** projects when accounts are
involved: they share the accounts' ids. It refuses any host but `database_host` of `staging.json`.

Only one branch with a new migration can be tried at a time. The same goes for a new Durable Object `migrations` tag in `wrangler.jsonc`:
deploying a branch without the tag afterwards may be refused, and a database reset does not undo it.

A reset empties Postgres only. Durable Objects, KV and R2 keep what they had, and the test course has a fixed id, so its live state may
be older than the database.

## Setting it up (once)

With wrangler signed in to the Cloudflare account that has `unicou.app` and `cycleuni.com`:

1. **Neon**: in each project create the branch `staging` as *schema only*, so that no production data is copied. Reset the password of
   its role: a branch starts with its parent's.
2. **Cloudflare Access**: protect `staging.unicou.app` and `staging.cycleuni.com` before the first deploy. The Workers answer to anyone
   otherwise. It is `staging_access.tf` of the `CycleUni/Cloudflare-Infra` repository, which also lists who may enter.
3. **Resources** in the table: `wrangler hyperdrive create <name> --connection-string=<direct URL of the staging branch> --caching-disabled`,
   `wrangler kv namespace create`, `wrangler r2 bucket create`, `wrangler queues create`.
4. **`api/staging.json`** in both: `account_id`, `hyperdrive_id`, `kv_id`, and `database_host` (the branch's direct host, without
   `-pooler`). None is a secret. Take the host from the new branch's own page: it is the only thing that keeps `staging:reset` away from
   production, whose database has the same name.
5. **`api/.dev.vars.staging`** in both (not committed): `DATABASE_URL` (direct). In UniAuth also `STAGING_PASSWORD`, 16 characters or more.
6. `npm run staging:reset` in both, then `npm run deploy:staging`, UniAuth first.
7. **Secrets**, with `-c wrangler.staging.json`: a new `SECRET_KEY` for each, and in UniAuth `TURNSTILE_SECRET` with Cloudflare's test
   secret (`api/.dev.vars.example`). Never production's values, and no Mailjet, FCM or Sentry key.
