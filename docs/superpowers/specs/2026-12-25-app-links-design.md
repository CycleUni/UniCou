# Links that open the App

Status: approved 2026-12-25.

## Why

Scanning a projector QR code with the phone's camera always opens the Web App, even for someone who has the App. They may
have to sign in again in the browser while the check-in code lasts about 15 seconds. SDD §22.51.2 left native links out
because there was no production domain; `unicou.app` is live now.

## Behaviour

| Link on `unicou.app` | App installed | No App |
| --- | --- | --- |
| `/courses/join?code=…` | App, code filled in; the student still taps Join | Web App, as today |
| `/courses/{cid}/attendance/check-in?sheet=…&code=…&exp=…` | App, checks in by itself | Web App, as today |
| `/shared-questions?key=…` | App, the shared set | Web App, as today |
| `/@name?pass=…` (friend pass) and `/@name` (profile) | App, the profile; adding the friend stays a tap | Web App, as today |
| Anything else (exams, sign-in, `/admin`, `/about`, `/api`, `/mcp`) | Browser, as today | Browser, as today |

- Signed out in the App: sign in first, then the link's page, as on the web.
- Profile links come along with the friend pass: Android before 15 cannot tell them apart by `?pass=`, and both systems should
  behave alike.
- The page is already open and a newer QR is scanned: the new code is used. An expired code is still never sent.
- iPhone and iPad Safari show the system's App Store banner. Not when the address loaded is a check-in or exam page, and
  not in the demo.
- A link opened while another page is in front replaces it, as tapping a notification does today.

Unchanged: what the QR codes contain, the rules against checking in for others, the API, the database, the desktop Apps.

## Approaches

1. **Universal Links and Android App Links (chosen).** The QR codes stay as they are, and without the App nothing changes.
   Needs two files on the site and an App release.
2. App Clip. iPhone only (Google ended Play Instant in December 2025), signing in is still needed, and a clip opened from
   a QR code is limited to 15 MB, which is tight for Flutter.
3. A custom scheme (`unicou://`). Fails without the App, so the QR codes would need a page in between.

## Site

- `/.well-known/apple-app-site-association` (`B77T3HT7Y9.com.cycleuni.unicou`) and `/.well-known/assetlinks.json`
  (`com.cycleuni.unicou`), static files kept in `site/well-known/` and copied by `scripts/build-site.sh`. The Worker does not
  run for them. The Apple file has no extension, so `_headers` names its type, `application/json`.
- They list the four paths above and nothing else. `webcredentials` stays on `cycleuni.com`.
- The banner's tag is added by a small script, because every address is served the same `index.html` and the CSP allows no
  inline script.

## App

- iOS: `applinks:unicou.app` in the entitlements. Android: one verified intent filter with the four paths.
- **The router must accept a full address.** The system hands over `https://unicou.app/courses/…`, and go_router keeps the
  host. Today's rule for remembering the target takes only local paths, so a cold start would drop the link and open Home or
  sign-in. The redirect turns a full address into its path first.
- **An open page must take a new link.** The check-in page and the join page read the link only when first built. They must
  also read it when it changes.

## Order

1. Site files go live first: Apple's CDN may keep an old answer for about a day.
2. iOS and the site do not wait for Android.
3. The Android filter ships only with `assetlinks.json`. Unverified, Android 11 and older ask which app to use on every scan.

## Needed from the project owner

- The **App signing key** SHA-256 fingerprint from Play Console (not the upload key), the one UniAuth already has.
- A check on a real iPhone and a real Android phone: the links, a second scan, and the Safari banner. Tests cannot cover
  the system's part.

## Non-goals

App Clip, guest answering (P2-16), exam links, an install banner on Android, macOS and Windows.
