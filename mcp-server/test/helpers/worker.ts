/** The tests' Worker: only there for the Durable Object. */
export { OAuthStore } from '../../src/store';

export default { fetch: () => new Response(null, { status: 404 }) } satisfies ExportedHandler;
