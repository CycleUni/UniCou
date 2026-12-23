#!/usr/bin/env node
// npm run migrate: apply the migrations to the database in DATABASE_URL. Use Neon's DIRECT connection string (not the pooled one and
// not Hyperdrive): a migration runs many statements in one transaction.
import postgres from 'postgres';
import { applyMigrations } from './migrations.mjs';

// Workers Builds runs the same command for every pushed branch, with the production DATABASE_URL. Only `main` may use it: any other
// branch stops here, before a connection is opened, and the `&& wrangler deploy` after it does not run either.
const { WORKERS_CI, WORKERS_CI_BRANCH } = process.env;
if (WORKERS_CI && WORKERS_CI_BRANCH !== 'main') {
  console.error(`Workers Builds: branch "${WORKERS_CI_BRANCH ?? 'unknown'}" is not main, so nothing is migrated or deployed`);
  process.exit(1);
}

const url = process.env.DATABASE_URL;
if (!url) {
  console.error('DATABASE_URL is not set (Neon → Connection details → direct connection string)');
  process.exit(2);
}
const sql = postgres(url, { max: 1, onnotice: () => {} });
try {
  await applyMigrations(sql, undefined, console.log);
} finally {
  await sql.end();
}
