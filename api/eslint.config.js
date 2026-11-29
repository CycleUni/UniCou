// @ts-check
import js from '@eslint/js';
import tseslint from 'typescript-eslint';
import globals from 'globals';

export default tseslint.config(
  { ignores: ['node_modules', 'dist', '.wrangler', 'coverage'] },
  js.configs.recommended,
  ...tseslint.configs.strictTypeChecked,
  {
    languageOptions: {
      parserOptions: { projectService: true, tsconfigRootDir: import.meta.dirname },
      globals: { ...globals.node },
    },
    rules: {
      '@typescript-eslint/no-explicit-any': 'error',
      '@typescript-eslint/consistent-type-imports': 'error',
      '@typescript-eslint/restrict-template-expressions': ['error', { allowNumber: true }],
      '@typescript-eslint/no-unused-vars': ['error', { argsIgnorePattern: '^_', varsIgnorePattern: '^_' }],
    },
  },
  // SDD §5.1 / §7 #35: routes must not touch the DB layer directly.
  {
    files: ['src/routes/**/*.ts'],
    rules: {
      'no-restricted-imports': [
        'error',
        { patterns: [{ group: ['**/db/*', '**/db'], message: 'routes must call services, not db (SDD §5.1)' }] },
      ],
    },
  },
  // docs/database.md: SQLite-only JSON functions in D1 queries go through src/lib/sql.ts, so a move to Postgres
  // rewrites one file. The DO's own storage (live/store.ts) is SQLite for good.
  {
    files: ['src/**/*.ts'],
    ignores: ['src/lib/sql.ts', 'src/durable-objects/live/store.ts'],
    rules: {
      'no-restricted-syntax': [
        'error',
        {
          selector: 'TemplateElement[value.raw=/json_(each|extract)\\s*\\(/i]',
          message: 'Use the JSON helpers in src/lib/sql.ts (jsonRows, jsonCol, jsonField…), see docs/database.md',
        },
      ],
    },
  },
  {
    files: ['**/*.js', '**/*.mjs'],
    ...tseslint.configs.disableTypeChecked,
  },
  // k6 scripts run in k6's runtime, not Node.
  {
    files: ['loadtest/**/*.js'],
    languageOptions: { globals: { __ENV: 'readonly', __VU: 'readonly', __ITER: 'readonly', open: 'readonly' } },
  },
);
