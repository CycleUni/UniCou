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

  /// The help centre's demo build (tool/build_demo.sh, SDD §22.79): documents open in a new tab, never in the page.
  static const bool demo = bool.fromEnvironment('UC_DEMO');

  static const String apiBase = String.fromEnvironment('API_BASE', defaultValue: 'http://localhost:8787');

  /// Google sign-in: the OAuth *web* client id (also the audience native ID tokens are issued for). `/config`
  /// overrides it at run time; empty = no Google button.
  static const String googleClientId = String.fromEnvironment('GOOGLE_CLIENT_ID');

  /// iOS only: the iOS OAuth client id (google_sign_in needs it; its reversed form is the URL scheme in
  /// Info.plist). Empty = no Google button on iOS.
  static const String googleIosClientId = String.fromEnvironment('GOOGLE_IOS_CLIENT_ID');

  /// Sign in with Apple on the web: the Services ID (Apple JS client id). Empty = no Apple button on the web, and
  /// the Web build's CSP does not allow Apple JS (tool/gen_headers.dart).
  static const String appleServicesId = String.fromEnvironment('APPLE_SERVICES_ID');

  /// Web analytics (like UniBooks): Google Analytics 4 measurement id and Microsoft Clarity project id. Empty = off.
  static const String gaMeasurementId = String.fromEnvironment('GA_MEASUREMENT_ID');

  /// The path on this origin where Cloudflare's Google tag gateway serves the tag. Empty = straight from Google.
  static const String gaGatewayPath = String.fromEnvironment('GA_GATEWAY_PATH');
  static const String clarityProjectId = String.fromEnvironment('CLARITY_PROJECT_ID');

  /// Cloudflare adds its own analytics script to the web pages (nothing in the App loads it).
  static const bool cloudflareAnalytics = String.fromEnvironment('CF_WEB_ANALYTICS') == '1';

  /// Web push (FCM web): the Firebase Web app's public config. Empty VAPID key = the Web App has no push.
  static const String fcmProjectId = String.fromEnvironment('FCM_PROJECT_ID');
  static const String fcmWebApiKey = String.fromEnvironment('FCM_WEB_API_KEY');
  static const String fcmWebAppId = String.fromEnvironment('FCM_WEB_APP_ID');
  static const String fcmWebSenderId = String.fromEnvironment('FCM_WEB_SENDER_ID');
  static const String fcmWebVapidKey = String.fromEnvironment('FCM_WEB_VAPID_KEY');
  static bool get webPushConfigured =>
      fcmWebVapidKey.isNotEmpty &&
      fcmWebApiKey.isNotEmpty &&
      fcmWebAppId.isNotEmpty &&
      fcmWebSenderId.isNotEmpty &&
      fcmProjectId.isNotEmpty;

  /// The help centre (UniCou-About, VitePress, served under `/about`): its About page is opened in the app.
  /// A local build defaults to that site's local preview (`npm run docs:dev`); a production build gets it from the
  /// `ABOUT_BASE` var, and without one it is empty: no About entry, and no help-centre fallback for the documents.
  static const String aboutBase = String.fromEnvironment(
    'ABOUT_BASE',
    defaultValue: name == 'production' ? '' : 'http://localhost:5173/about',
  );

  /// Store pages for the "please update" notices (SDD §22.32.5, §22.79): App Store (its address has a number Apple
  /// gives out with the listing) and Google Play (known from the application id). Empty = no store button.
  static const String appStoreUrl = String.fromEnvironment('APP_STORE_URL');
  static const String playStoreUrl = String.fromEnvironment(
    'PLAY_STORE_URL',
    defaultValue: 'https://play.google.com/store/apps/details?id=com.cycleuni.unicou',
  );

  /// Path prefix every API call lives under, in every phase.
  static const String apiPrefix = '/api/v1';
}
