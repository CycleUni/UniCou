// What a real deploy must have in wrangler.jsonc's `vars` (docs/runbook-launch.md §1). Pure, so the tests can run it
// inside workerd; check-deploy-config.mjs reads the file.

const REQUIRED = {
  SITE_ORIGIN: 'the address of the site (native apps call it)',
  PRIVACY_URL: 'the published Privacy Policy',
  TERMS_URL: 'the published Terms of Service',
  ABOUT_BASE: 'the help centre the App links to',
};
const URL_VARS = ['SITE_ORIGIN', 'PRIVACY_URL', 'TERMS_URL', 'ABOUT_BASE'];

/** https, and not a machine of the developer's. */
function isPublicUrl(value) {
  try {
    const url = new URL(value);
    return url.protocol === 'https:' && !['localhost', '127.0.0.1', '[::1]'].includes(url.hostname);
  } catch {
    return false;
  }
}

/** One line per problem of a wrangler config (parsed); empty = good to deploy. */
export function deployProblems(cfg) {
  const problems = [];
  const scopes = [['vars', cfg.vars], ...Object.entries(cfg.env ?? {}).map(([name, e]) => [`env.${name}.vars`, e?.vars])];
  for (const [scope, vars] of scopes)
    for (const [k, v] of Object.entries(vars ?? {}))
      if (typeof v === 'string' && v.startsWith('TODO_') && !(scope === 'vars' && k in REQUIRED))
        problems.push(`${scope}.${k} is still the placeholder ${v}`);
  // Stack traces in 500 bodies are for a developer's machine; in a deployed config (any environment) they leak internals.
  for (const [scope, vars] of scopes)
    if (vars && String(vars.EXPOSE_STACK ?? '') !== '')
      problems.push(`${scope}.EXPOSE_STACK must not be set in a deployed config (stack traces in 500 responses)`);
  for (const [k, what] of Object.entries(REQUIRED)) {
    const v = String(cfg.vars?.[k] ?? '').trim();
    if (v === '' || v.startsWith('TODO_')) problems.push(`vars.${k} is missing: ${what}`);
    else if (URL_VARS.includes(k) && !isPublicUrl(v)) problems.push(`vars.${k} must be a public https URL`);
  }
  return problems;
}

/** wrangler.jsonc -> JSON: drop // and /* *\/ comments and trailing commas, leaving string contents alone. */
export function stripJsonc(src) {
  let out = '';
  for (let i = 0; i < src.length; i++) {
    const c = src[i];
    if (c === '"') {
      let j = i + 1;
      while (j < src.length && src[j] !== '"') j += src[j] === '\\' ? 2 : 1;
      out += src.slice(i, j + 1);
      i = j;
    } else if (c === '/' && src[i + 1] === '/') {
      while (i < src.length && src[i] !== '\n') i++;
      out += '\n';
    } else if (c === '/' && src[i + 1] === '*') {
      i = src.indexOf('*/', i + 2) + 1 || src.length;
    } else out += c;
  }
  return out.replace(/,(\s*[}\]])/g, '$1');
}
