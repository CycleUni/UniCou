// Stands in for the API's McpGateway (api/src/mcp/). What it answers is set per user, and what it was asked can be read back.
import { WorkerEntrypoint } from 'cloudflare:workers';

const users = new Map();
const settings = { enabled: true, adminPasskeyRequired: true };
const of = (id) => {
  if (!users.has(id)) users.set(id, { answers: {}, routes: {}, log: [] });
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
  redeem(input) {
    const user = of(input.code);
    user.log.push({ rpc: 'redeem', input });
    const ttl = user.answers.ttl ?? 30 * 86400;
    return result(user, 'redeem', {
      ticket: `ticket-1:${input.code}`,
      userId: input.code,
      displayName: 'Test',
      locale: 'zh-TW',
      expiresAt: Math.floor(Date.now() / 1000) + ttl,
    });
  }
  check(ticket) {
    const id = ticket.split(':')[1];
    return result(of(id), 'check', { userId: id });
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
      expiresAt: Math.floor(Date.now() / 1000) + 20 * 86400,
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
