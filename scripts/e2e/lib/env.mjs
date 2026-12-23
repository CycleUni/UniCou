import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

export const E2E = join(dirname(fileURLToPath(import.meta.url)), '..');
export const ROOT = join(E2E, '../..');
export const API = join(ROOT, 'api');
export const PORT = Number(process.env.E2E_PORT ?? 8791);
export const BASE = `http://localhost:${PORT}`;
export const DATABASE_URL = process.env.E2E_DATABASE_URL ?? 'postgres://dev:dev@127.0.0.1:5432/unicou_dev_qa';
export const ACCOUNTS_FILE = join(E2E, '.accounts.json');
export const STATE_DIR = join(E2E, '.state');
export const OUT = process.env.E2E_OUT ?? join(E2E, '.out');
