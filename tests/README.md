# Tests

Four requirements, one directory each. `tests/run.sh` checks all of them in about 25 seconds, offline:
it never touches the screen, the pointer, the focus or the running agent.

| # | Directory | Requirement | How it is checked |
|---|---|---|---|
| 1 | `1-external/` | The external display is never affected | By default Matte works on the built-in display only, and sleeps while any external display is connected, lid open or closed (`Display.targets`): no capture, no analysis, no window, one once-a-second timer. The real `Controller` runs through plugging, unplugging and lid moves on simulated displays, half of them without the system notification; display changes recorded from macOS (`display-events.txt`, replayed event by event; `build/tests/checks replay <file>` prints each step) check that the placeholder macOS adds when the last display goes away never counts as an external display, whether it leaves before, after or never; the log lines that prove a stretch awake (`ENABLED`, `FIRST FILL`, `ASLEEP`) are checked too; the IINA plugin, with mpv mocked, takes no screenshot while Matte sleeps and writes its status only when it changes. A browser blacks out protected video whenever any capture runs anywhere, so while any browser (Chrome, Edge…; not Spotify) has a CDM process alive (protected video open: playing, paused or buffering) every capture is stopped (`ProtectedPlayback.isBrowserCDM`, `Session.captureAllowed`). Sessions are created only for target displays, and every refresh puts a window that drifted off its display back (`2-animation/structure.py`). On the real screen, `1-external/watch.swift` records every 0.1 s whether a Matte window is on the external display (read-only, safe while the computer is in use). |
| 2 | `2-animation/` | The built-in display's system animations stay exactly as they are and never drop a frame | No capture while the system zooms into or out of full screen or slides Spaces: every capture passes one gate, `Session.captureAllowed` (unit-tested state by state). `structure.py` checks the source: every capture start sits behind that gate, nothing writes a system setting or animation, Space calls stay in the approved places, window levels stay main menu + 1 (band) and normal + 1 (bars). `zoom-cases.txt`: the system's zoom out and in, frame by frame (1/30 s) over a dark desktop, must add no bar at any point, and a letterboxed video's bars must not change while it zooms out. |
| 3 | `3-color/` | On the built-in display every area the system paints black becomes the fill, in every case | Offline rendering of the real `BandView` / `BarsView`: menu bar hidden, menu bar shown (titles kept, black background replaced), menu bar gone, no capture (transition, DRM), encoded and player black in the bars, subtitles kept, band and bars the same fill. Bar detection against `bars/expected.txt` (16 cases, synthetic samples from `tools/bars-regression/synth.py`); static app screens (`--still`) never get bars. The menu bar is never covered (`Session.menuBarYield`): watched, the band mirrors its titles and yields to a menu bar with a background; not watchable (protected video), the pointer resting at the top yields the band. `2-animation/structure.py` checks the menu bar is watched as soon as the Space has switched and that the full-screen app is taken from the window filling the display. |
| 4 | `4-stability/` | Matte doesn't crash, and never restarts in a loop | The frame geometry that crashed `ShotAnalyzer.analyze` on 2026-12-21 (a logo on black, its lower dark run past the middle) plus 49 positions of a lit area on black. `CrashGuard`: after 3 crashes within 30 minutes the next start writes `~/Library/Logs/matte-fill/crash-stop.log` and parks, doing nothing, so launchd has nothing to restart; intended ends, rare crashes and a second running copy never count. |

## When to run

1. **After every change to `src/`**: `tests/run.sh`. A change is done only when it is all green.
2. **Before every push**: the git hooks run it again on commit and on push and refuse anything that isn't green
   (`tests/install-hooks.sh` once per clone links `tests/hook.sh` as `pre-commit` and `pre-push`; the push hook
   also refuses uncommitted changes in `src/`, `tests/`, `tools/`, so the pushed code is the tested code).
3. **An intended change to bar detection**: `tests/run.sh --bless-bars` rewrites `3-color/bars/expected.txt`;
   review its diff and say why each line changed in the commit message.
4. **A new requirement or a bug no check caught**: add the check first and confirm it fails on the broken
   code, then fix. Every check here was confirmed that way (13 deliberate bugs, all caught: an external display
   targeted, Spotify's CDM counted, DRM ignored, capture during the zoom, an ungated capture start, a system
   setting written, the screen blend dropped, a static dark UI given bars, bars adopted from the zoom animation, the band never yielding under protected video, no pointer fallback, the menu bar watch waiting for the window, the full-screen app taken at the start of the transition).

## Not covered offline

What only the real screen shows (frame pacing during the system zoom, the menu bar mirror's 1-2 frame lag, live
DRM behaviour) is checked live, and only while nobody is using the computer: the pointer, the focus and the
keyboard are shared by every display.
