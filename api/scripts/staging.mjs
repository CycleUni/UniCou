#!/usr/bin/env node
// The one shared staging environment (docs/staging.md).
//   node scripts/staging.mjs config [--deploy]   writes wrangler.staging.json; --deploy: refuses while staging.json lacks an id
//   node --env-file=.dev.vars.staging scripts/staging.mjs migrate   applies this checkout's new migrations
//   node --env-file=.dev.vars.staging scripts/staging.mjs reset     empties the staging database, migrates it and puts the test data back
import { readFileSync, writeFileSync } from 'node:fs';
import postgres from 'postgres';
import { stripJsonc } from './deploy-config.mjs';
import { applyMigrations } from './migrations.mjs';
import { ACCOUNTS, accountsSql, sampleCourseSql, STAGING_IDS } from './seed-accounts.mjs';
import { assertStagingDatabase, missingStagingIds, stagingConfig } from './staging-config.mjs';

const read = (name) => readFileSync(new URL(`../${name}`, import.meta.url), 'utf8');
const staging = JSON.parse(read('staging.json'));
const [command, flag] = process.argv.slice(2);

async function withDatabase(run) {
  const url = process.env.DATABASE_URL;
  assertStagingDatabase(url, staging);
  const sql = postgres(url, { max: 1, onnotice: () => {} });
  try {
    await run(sql);
  } finally {
    await sql.end();
  }
}

const commands = {
  config() {
    const missing = missingStagingIds(staging);
    if (flag === '--deploy' && missing.length > 0) throw new Error(`staging: fill in ${missing.join(', ')} in api/staging.json first`);
    const config = stagingConfig(JSON.parse(stripJsonc(read('wrangler.jsonc'))), staging);
    writeFileSync(new URL('../wrangler.staging.json', import.meta.url), `${JSON.stringify(config, null, 2)}\n`);
    console.log(`wrote wrangler.staging.json (${config.name})`);
  },
  migrate: () => withDatabase((sql) => applyMigrations(sql, undefined, console.log)),
  reset: () =>
    withDatabase(async (sql) => {
      await sql.unsafe('DROP SCHEMA public CASCADE; CREATE SCHEMA public;');
      await applyMigrations(sql, undefined, console.log);
      await sql.unsafe(accountsSql({ ids: STAGING_IDS }));
      await sql.unsafe(sampleCourseSql());
      console.log(`staging database reset; accounts: ${ACCOUNTS.map((a) => a[0]).join(', ')} (passwords: UniAuth's staging:reset)`);
    }),
};

if (!Object.hasOwn(commands, command ?? '')) {
  console.error('usage: node scripts/staging.mjs config [--deploy] | migrate | reset');
  process.exit(64);
}
try {
  await commands[command]();
} catch (e) {
  console.error(e.message);
  process.exit(1);
}
