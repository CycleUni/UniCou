/** The API for one tool, answered from a table; and running a tool that asks first. */
import { TOOLS } from '../src/tools';
import { ToolError, type Query, type ToolApi } from '../src/tools/api';
import type { Row } from '../src/tools/shape';

export const ID = (n: number) => `3f0c1a52-6d6e-4b8a-9a53-${String(n).padStart(12, '0')}`;

type Answer = Row | ToolError | ((query: Query) => Row);

/** Answers by `METHOD /path`, or by method alone. */
export function classroomApi(answers: Record<string, Answer>) {
  const calls: [string, string, unknown][] = [];
  const on = (method: string, path: string, body?: unknown, query: Query = {}): Promise<Row> => {
    calls.push([method, path, body]);
    const found = answers[`${method} ${path}`] ?? answers[method];
    if (found === undefined) return Promise.reject(new Error(`not expected: ${method} ${path}`));
    if (found instanceof ToolError) return Promise.reject(found);
    return Promise.resolve(typeof found === 'function' ? found(query) : found);
  };
  const api: ToolApi = {
    origin: 'https://unicou.app',
    scopes: [],
    get: (path, query) => on('GET', path, undefined, query),
    post: (path, body) => on('POST', path, body),
    put: (path, body) => on('PUT', path, body),
    patch: (path, body) => on('PATCH', path, body),
    delete: (path) => on('DELETE', path),
    seal: (text) => Promise.resolve(text),
  };
  return { api, calls, writes: () => calls.filter(([method]) => method !== 'GET') };
}

export async function runTool(name: string, args: Row, api: ToolApi): Promise<Row> {
  const tool = TOOLS.find((t) => t.name === name);
  if (tool === undefined) throw new Error(`no tool ${name}`);
  return tool.run(tool.input.parse(args), api);
}

/** Runs a tool that asks first: what it said it would do, and what came of it once the person agreed. */
export async function twice(name: string, args: Row, api: ToolApi, between: () => void = () => undefined) {
  const first = await runTool(name, args, api);
  if (first.needs_confirmation !== true) throw new Error(`${name} did not ask`);
  between();
  const tool = TOOLS.find((t) => t.name === name);
  const result = (await tool?.run({ ...(tool.input.parse(args) as Row), confirm: first.confirm }, api)) ?? {};
  return { will: first.will as Row, result };
}
