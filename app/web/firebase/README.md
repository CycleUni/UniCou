Firebase JS SDK 13.3.0 (the version firebase_core_web 4.2.0 is tested against), `firebase-app.js` and `firebase-messaging.js`
from https://www.gstatic.com/firebasejs/13.3.0/, self-hosted so the Web App loads nothing from gstatic (SDD §7.1).
The only edit: `firebase-messaging.js` imports `./firebase-app.js` instead of the gstatic URL. To upgrade, download both
files for the version in firebase_core_web's `supportedFirebaseJsSdkVersion` and repeat that one replacement.
Loaded only when push is turned on (lib/core/push/web_firebase_sdk_web.dart).
