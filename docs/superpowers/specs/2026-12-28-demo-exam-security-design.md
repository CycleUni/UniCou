# Demo exams that trigger the real exam security

Status: approved 2026-12-28.

## Why

The demo (`/demo/`, SDD §22.79) has one exam, already over, and refuses to open Safe Exam Browser or Take a Test. A teacher
deciding on exam security should be able to meet it as a student does. My reading; the user did not correct it.

## Behaviour

The main demo course gets three exams, one per kind of security, with three easy questions each and no time limit:

| Exam | What happens |
| --- | --- |
| Full screen | Starting it enters the browser's real full screen; leaving it covers the paper until the student goes back |
| Take a Test | On Windows, opens the real Take a Test, locked down, on this exam |
| Safe Exam Browser | Opens the real SEB on this exam; the settings file can be downloaded too |

- **Student** (`?as=student`): the three are open, on the live and exams tabs.
- **Teacher**: the three are listed as ready, their security page shows the matching settings, and each row has "Try as a
  student" (以學生身分試考), which loads the demo again on that exam as a student. The browser's Back returns.
- **Getting in**: the page only looks at whether it runs inside SEB or Take a Test. Front end only: no keys, no server check
  (the user's decision).
- **Not trapped**: the SEB file has no quit password and allows quitting; "Leave" on the exam page quits SEB. Take a Test is left
  with Ctrl+Alt+Delete.
- **Devices without either**: the App's own "use a computer" screen. No way to skip.

Anti-goals: anything of this showing in the real App; any request outside `/demo/` made by the page itself.

## Limits

- SEB and Take a Test load a fresh demo: a paper handed in there is not seen in the browser it came from.
- The exam sign-in code, saving security settings and SEB templates stay refused in the demo.
- Real SEB and Take a Test cannot run in CI or in the development container. They need one manual try each after deployment.

## Approaches

1. **A static `.seb` made when the site is built (chosen).** SEB downloads the file itself from a `sebs://` link, so it must be at a
   real address. The file holds the site's origin, which `scripts/build-site.sh` knows.
2. Making the file in the page. Only the download would work, not the one-tap opening.
3. Serving it from the API. The demo would no longer be front end only.

## My calls

- One query parameter picks the exam: `?exam=fullscreen|tat|seb`, with `-en` for English. It implies the student. Take a Test and SEB
  get addresses without `&`, and Take a Test needs the `#` for itself, so the page cannot be in the hash.
- The SEB quit address is `/demo/?quit=seb` (`?quit=seb-en` in English); if SEB does not catch it, the demo shows the App's "close SEB yourself" page.
- The file allows `<origin>/demo` and `<origin>/demo/*` only, in full screen, as the real one does for its site.
