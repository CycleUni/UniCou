# Cache API coverage of the read endpoints

**Why.** Every statement counts toward the database allowance, and nobody may see stale results. Caching was already in
place for most heavy reads; this closes one invalidation gap and adds the endpoints that were left out.

**Goals**

1. Folder rename / reorder / delete / restore, and title / folder / tag edits of a closed activity, bump `courses.stats_rev`.
2. Cached: `GET /schools` (key holds the `school-periods` version), and through `viewerEdgeCache` `class-sessions`,
   `calibration`, `activities/{aid}/stats` (staff, closed activities only) and `me/attendance` (one entry per student).
   Ending a class session bumps `stats_rev`; creating, renaming or unlinking a school bumps `school-periods`.

**Non-goals.** Answers, keys, live state, admin lists, answer patterns, and the grade table (assignment grades do not move
`stats_rev`). A student's rename still takes up to 10 minutes to show in the statistics.

**Constraints.** Authorise before the cache lookup; browsers keep getting `private, no-store`; no migration, no new setting.

**Approaches**

- Reuse `viewerEdgeCache` / `edgeCached` with version keys (chosen): no new mechanism, invalidation is global.
- Short TTL without versions: simpler, but shows stale marks after a correction.
- `cache.delete` on write: clears one data center only.

**Decided by the user.** `me/attendance` is cached for 10 minutes like `me/stats`; SDD §12.1 is corrected to match §12.2.

**Tests.** `api/test/routes/edgeCoverage.test.ts`: miss then hit, sharing between staff, one entry per student, refusal before
the lookup, and every edit above making the next read a miss.
