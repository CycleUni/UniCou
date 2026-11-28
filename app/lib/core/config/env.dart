/// Build-time configuration (SDD §4.3, §16.1), injected with
/// `--dart-define-from-file=build/dart-defines.json`, which `tool/defines.dart`
/// writes from api/wrangler.jsonc vars (+ api/.dev.vars locally).
///
/// `API_BASE` is the API *origin* only (no path). An empty string means
/// same-origin: every Web build (tool/build_web.sh forces it, the Worker serves
/// App and API together). Native builds need the full origin. Every request
/// appends `/api/v1`.
library;

class Env {
  const Env._();

  static const String name = String.fromEnvironment('ENV', defaultValue: 'local');

  static const String apiBase = String.fromEnvironment('API_BASE', defaultValue: 'http://localhost:8787');

  static const String turnstileSiteKey = String.fromEnvironment('TURNSTILE_SITE_KEY');

  /// Path prefix every API call lives under, in every phase.
  static const String apiPrefix = '/api/v1';
}
