# Releasing the Windows app

On 4 December 2026 the app closed on every laboratory computer when the Research Monitor opened, on the morning of a session. Every release since v1.4.3 had been built with a newer Flutter than v1.4.2 (the workflow took «the latest stable»), none had been tried on a real computer before becoming the latest release, and the self-test the workflow ran then did not show the failure. The rules below are there so that this cannot happen again.

## The rules

1. **A release is a pre-release until it has been tried on a laboratory computer.** `release-windows.yml` publishes every build as a pre-release. The latest release (what the laboratory installs) changes only through `promote-release.yml`, after the check below.
2. **What is tried is what is installed.** A pre-release is promoted as it is, never rebuilt. If it fails, it stays a pre-release and the fix gets a new version number.
3. **The tools are pinned.** Flutter is fixed in `release-windows.yml` (`FLUTTER_VERSION`) and the packages are those of `pubspec.lock` (`flutter pub get --enforce-lockfile`). A new Flutter is a change like any other: its own pull request, pre-release and check. The machine that builds cannot be pinned: it is GitHub's (`windows-latest`) and its image, with its compiler, changes about once a week. The log of every build says which image it ran on, and the self-test runs on each one. The image of 7 December 2026 no longer had `unzip`, which the Flutter step needs when Flutter is not in the cache (the first build of a new branch): the workflow now brings its own.
4. **No new version on a session day.** Install a new version on the laboratory computers at least the day before, do the check, and keep the installer of the version that was in use (`lab_protocol_timer_setup_<version>.exe`) to go back with it.

## Publishing a version

1. In the pull request: raise `version:` in `pubspec.yaml` and `appVersion` in `lib/app_version.dart` (a test keeps them equal) and add the entry to `CHANGELOG.md`. The run of the pull request must be green: tests, Windows build and self-test.
2. Publish the pre-release from the branch of the pull request: **Actions → Windows build and release → Run workflow**, choose the branch, tag `v<version>`. The tag is created on that commit. (Without a tag the workflow only builds and tests.)
3. Do the check on a laboratory computer (below) with the installer of the pre-release.
4. If it passes: merge the pull request, then **Actions → Promote a release to stable → Run workflow** with the tag and who tried it, where and what. The release becomes the latest one and the note is added to it.
5. If it fails: do not merge or promote. Attach the log (below) to the issue; the next attempt is a new version.

## The check on a laboratory computer

With the sensors and the camera of a real session, on a computer of the laboratory (not a development computer):

1. Install the pre-release and open the app. The start screen says the version at the bottom left.
2. Choose the protocol of the next sessions, type a test participant and press **PREPARAR SESIÓN**. The Research Monitor must open and stay open, with its devices.
3. Link the Polar sensors and open the camera in the monitor; start the session, let two activities pass, pause, resume and finish it. Check the participant's folder (video, Polar files, `session_events.csv`).
4. Close the app and open it again. Closing must leave no new «Application Error» of `lab_protocol_timer.exe` in the Event Viewer (see the last section).

## The self-test

With the environment variable `LPT_SELFTEST=1` the app opens the Research Monitor with RUN4HEALTH (base), keeps **both windows drawing on every frame** for 30 s (`LPT_SELFTEST_SECONDS` changes it), writes `[SELFTEST] OK` to the log and closes the app the way the evaluator does. The workflow runs it on every build and fails when the app closes before the end, one of the windows did not draw, the app does not close by itself or it ends with an error code.

Both windows drawing at once is what matters. The builds made with Flutter 3.50 close inside the graphics layer of the Flutter engine (ANGLE, `rx::StateManager11`) when the two windows draw at the same time, as when the monitor opens while the participant window is still changing. A first version of the self-test left the participant window still and passed with those builds; this one fails with Flutter 3.50.1 and passes with 3.47.9, on GitHub's own machines.

After the self-test the workflow starts the app twice more, again as a self-test and with `LPT_CRASH_TEST` (`thread`, then `callback`), which makes it fail on purpose (after 5 s, or `LPT_CRASH_TEST_SECONDS`; the workflow waits until both windows are drawing), and checks that the crash report is written with its call stack and its dump. Last, it starts a copy of the app without its compiled Dart code (`data/app.so`) and checks that it ends by itself with a line in the log that says why, instead of opening nothing in silence.

It does not replace the check on a laboratory computer, which also tries the sensors, the camera and a whole session.

## Raising Flutter

1. Dispatch `release-windows.yml` on `main` with `flutter_version` set to the new one and no tag: it builds the code already in use with the new Flutter and runs the tests and the self-test, without publishing anything.
2. If that is green, dispatch it again with the tag `v<current version>-flutter<new>`: this publishes a trial pre-release. Do the check on a laboratory computer with it.
3. Only if it passes: change `FLUTTER_VERSION` in a pull request and publish the next version as usual.

Flutter 3.50.0 and 3.50.1 are known to fail (v1.4.3 to v1.5.3); 3.47.9 is the last one known to work.

### Why Flutter 3.50 fails

The app runs two Flutter engines in one process, one per window, and both draw through the same Direct3D 11 renderer of ANGLE, which keeps a single cache of the state in use for all of them (`rx::StateManager11`). Every time an engine makes its surface current (`eglMakeCurrent`: each engine on every frame, and the main thread when a window is created), ANGLE empties part of that cache (`StateManager11::onMakeCurrent`).

Up to Flutter 3.47.9, ANGLE ran `eglMakeCurrent` and the drawing calls under the same global lock, so the cache was never emptied in the middle of a drawing call of the other engine. In the ANGLE of Flutter 3.50, `eglMakeCurrent` takes a lock of the display only, while the drawing calls still take the global one: one engine can empty the cache while the other is drawing, which then reads a null pointer (`rx::Renderer11::drawArrays`, `rx::StateManager11::updateState`, `syncProgram`, `applyUniformsForShader`). This was read in the two engines' binaries, with their public symbols, on 4 December 2026.

So an app with one window is not affected, and neither is this one while a single window draws. A newer Flutter is safe for this app only when ANGLE serializes those calls again, or when its two engines stop sharing a display. The self-test is what tells.

## When the app closes unexpectedly

- The log is in `%APPDATA%\com.example\training_timer\logs\lpt_<date>.log` (paste that path in the address bar of the file explorer, or press «Carpeta del registro» next to the version on the start page, from v1.5.8). It belongs to that computer and that Windows user. Each line has the time and the window (`[w0]` participant window, `[w1]` Research Monitor); the first line of each start says the version. Logs are kept 14 days.
- When the app closes because of an error, it leaves a report in the same folder and names it in the log (`[app] [ERROR] La app se cerró por un error…`). `lpt_crash_<date>_<time>_<pid>.txt` says what failed and the calls that led there, each as `module+offset`; the `.dmp` next to it holds the stack of every thread and opens with WinDbg. Send both with the log. The dump can hold a participant code that was in memory, so it stays inside the team.
- Each release carries `lab_protocol_timer_<version>_symbols.zip`: the symbols (PDB) of the runner and the plugins of that build, which are not installed.
- `python tool/symbolize_crash.py <report.txt> --symbols lab_protocol_timer_<version>_symbols.zip` adds the function names to a report: those of the runner and the plugins from the zip, and those of the Flutter engine from the symbols of that engine, which it downloads (about 250 MB; it needs the LLVM tools). For a release without the zip (up to v1.5.4), `--flutter <version>` names the calls of the engine only.
- With the same zip WinDbg shows the functions and the lines of the runner and the plugins in the `.dmp` (`.sympath+ <folder where the zip was unpacked>`, then `.reload`).
- Windows keeps the crash in the Event Viewer too: **Windows Logs → Application**, source «Application Error», `lab_protocol_timer.exe`, with the module and the offset where it happened. An error that Windows records with the code `0xc0000409` leaves no report of the app.
- Go back to the previous version with its installer (it installs over the newer one), and mark the failing release as a pre-release on GitHub so nobody else installs it.
