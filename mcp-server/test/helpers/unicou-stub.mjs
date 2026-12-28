// Stands in for the API's McpGateway (api/src/mcp/). What it answers is set per user, and what it was asked can be read back.
import { WorkerEntrypoint } from 'cloudflare:workers';

const users = new Map();
const wait = (ms) => new Promise((resolve) => setTimeout(resolve, ms));
const settings = { enabled: true, adminPasskeyRequired: true };
const of = (id) => {
  if (!users.has(id)) users.set(id, { kinds: ['student'], answers: {}, routes: {}, log: [] });
  return users.get(id);
};
const result = (user, method, data) => {
  const answer = user.answers[method];
  if (answer === 'throw') throw new Error('the API is down');
  return answer ? { ok: false, code: answer } : { ok: true, data };
};

export class McpGateway extends WorkerEntrypoint {
  settings() {
    return { ...settings };
  }
  // The code CycleUni would send is the user's id here.
  signIn(input) {
    const user = of(input.code);
    user.log.push({ rpc: 'signIn', input });
    return result(user, 'signIn', {
      identity: `identity:${input.code}:${user.log.length}`,
      userId: input.code,
      displayName: 'Test <Person>',
      locale: 'zh-TW',
      kinds: user.kinds,
    });
  }
  open(input) {
    const id = input.identity.split(':')[1];
    const user = of(id);
    user.log.push({ rpc: 'open', input });
    const ttl = user.answers.ttl ?? (input.scopes.some((s) => s.startsWith('admin:')) ? 8 * 3600 : 180 * 86400);
    return result(user, 'open', {
      ticket: `ticket-1:${id}`,
      userId: id,
      displayName: 'Test <Person>',
      locale: 'zh-TW',
      expiresAt: Math.floor(Date.now() / 1000) + ttl,
    });
  }
  // `checkAfter: 'call'`: answers only once a call has come in as well (unavailable after 2 s without one); a number: after so many ms.
  async check(ticket) {
    const id = ticket.split(':')[1];
    const user = of(id);
    const after = user.answers.checkAfter;
    if (typeof after === 'number') await wait(after);
    if (after === 'call') {
      const called = () => user.log.some((e) => e.rpc === 'call');
      for (let i = 0; i < 100 && !called(); i++) await wait(20);
      if (!called()) return { ok: false, code: 'unavailable' };
    }
    return result(user, 'check', { userId: id });
  }
  renew(ticket) {
    const [name, id] = ticket.split(':');
    const user = of(id);
    user.log.push({ rpc: 'renew', ticket });
    const n = Number(name.split('-')[1]) + 1;
    return result(user, 'renew', {
      ticket: `ticket-${n}:${id}`,
      userId: id,
      displayName: 'Test',
      locale: 'en',
      expiresAt: Math.floor(Date.now() / 1000) + (user.answers.renewedTtl ?? 180 * 86400),
    });
  }
  call(ticket, input) {
    const user = of(ticket.split(':')[1]);
    user.log.push({ rpc: 'call', ticket, input });
    return result(
      user,
      'call',
      user.routes[`${input.method} ${input.path}`] ?? { status: 404, body: { error: { code: 'common.errNotFound' } } },
    );
  }

  // For the tests only.
  testSettings(change) {
    Object.assign(settings, change);
  }
  testAnswer(id, answers) {
    Object.assign(of(id).answers, answers);
  }
  testKinds(id, kinds) {
    of(id).kinds = kinds;
  }
  testRoute(id, route, status, body) {
    of(id).routes[route] = { status, body };
  }
  testLog(id) {
    return of(id).log;
  }
}

export default {
  fetch() {
    return new Response(null, { status: 404 });
  },
};
