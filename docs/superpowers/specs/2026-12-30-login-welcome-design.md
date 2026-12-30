# The welcome page's introduction on the sign-in page

Status: approved 2026-12-30.

## Why

The welcome page looks good and the sign-in page looks plain. The first thing a person sees should be the good one, and a
new student should not be introduced to UniCou after having signed in.

## Design

- The sign-in page takes over the welcome page's first step: the scene, "Welcome to UniCou", one line of text. The sign-in
  buttons stand where "Next" was. Ways to sign in, their order and what they do stay as they are.
- Everyone signed out sees the same page. Before sign-in the App cannot tell a new person from a returning one.
- Notifications and "student or teacher" stay after sign-in: both belong to an account. With one step left there is no
  progress bar.
- The scene is beside the buttons in wide windows and above them otherwise. Above them it has all the space the text
  and buttons, at the bottom of the screen, leave; a message moves the scene, not the buttons. On small screens and with large text it gives way, so that the buttons stay in reach.
- The demo has no sign-in page and keeps the introduction as its first step.

## Approaches

1. **The introduction on the sign-in page (chosen).** One screen for everyone, one tap fewer for new students. Returning
   people read "Welcome" each time; the wording is neutral.
2. The scene on wide windows only. Smaller, but phones keep the plain page.
3. A separate introduction before sign-in, once per device. One more tap, and the sign-in page stays plain.

## Not included

The consent page, the dialogs that ask to sign in again, and the legal notice, which the page shows without shared accounts only.

## Plan

1. Move the scene to `shared/welcome/`; `LoginFrame` in `features/auth/`, used by all three states of the sign-in page.
2. `WelcomePage`: the introduction for the demo only, no bar for a single step, nothing shown until push is known.
3. Tests for both, SDD 22.109 and 22.113.
