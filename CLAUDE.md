# Snowfall

Snow that falls and piles up on the real desktop. Mac app in `Sources/`, Windows app in `Windows/`.

## How to make changes (the user's standing rule)

- `~/Documents/Snowfall` is the only home of this project. Finished changes always go here.
- Work and build in a temporary copy outside this folder. Build both apps and run their tests there.
- Only if everything passes, replace the changed source files, `Snowfall.app` and `Snowfall.exe` here, under the same names.
- After that, update GitHub too: https://github.com/matasmartus/Snowfall (public, branch `main`). The user approved this for every change, but only when all tests pass:
  the Mac self-test and live test, and the Windows self-test and live test. Tell the user before the Mac live test, because it runs on their real desktop.
- Each GitHub update also replaces the two downloads in the `v1.2` release: `Snowfall.exe`, and `Snowfall-Mac.zip` made in a temporary folder with `ditto -c -k --keepParent Snowfall.app`.
  Use `gh release upload v1.2 --clobber`. Keep both file names, because the Download section at the bottom of the GitHub README links to them.
- If any test fails or could not be run, do not update GitHub. Say which one.
- Upload from a temporary clone, so no `.git` or `README.md` is added here. Keep the README that is on GitHub, and commit with the account's no-reply address.
- If something fails, leave this folder as it was and tell the user.
- Leave no extras here: no `build/`, `Snowfall-Mac.zip`, test pictures, logs, backups or numbered copies.

## Build and test

- Mac: `./build.sh`, then `build/Snowfall.app/Contents/MacOS/Snowfall --selftest <existing folder>` (33 checks).
  `--livetest` runs on the real desktop for about 25 seconds.
- Windows, after the Mac build: `ZIG=/path/to/zig Windows/build.sh`. Uses Zig 0.17.1 from the PyPI wheel `ziglang` (100 MB).
- Windows tests: `Snowfall.exe --selftest` (15 checks) and `--livetest` write `snowfall-test.txt` in the current folder.
  They run under Wine (`wine-devel-11.23-macos-x64.tar.xz`, Gcenx/macOS_Wine_builds on GitHub, 226 MB). Open Wine's Notepad first so the live test has a window.
- Zig and Wine were only unpacked in a temporary folder. If they are gone, ask the user before downloading them again.

## What the user asked for, in order

1. A Mac app for Apple silicon where snow falls on top of windows and the screen, piles up, and needs a scraper to remove. It must work on the windows you already use, not in a separate window of its own.
2. Snow that reacts to the cursor; dragging makes a snowball; three stacked snowballs become a snowman; a snowplow comes now and then along the tops of windows and clears the snow.
3. Two or more snowmen have a snowball fight; a better-looking snowplow; a Windows version; each app a single file that just opens.
4. Both apps in one zip that every account on the Mac can open (`/Users/Shared/Snowfall.zip`).
5. A handoff file (`/Users/Shared/Snowfall-Remake.md`), which this project was restored from on 2026-12-24.
6. This folder is the one home for Snowfall: finished changes replace the old files here, with no extra files.
7. Snow touched by the cursor goes to the side and keeps falling, instead of floating up.
8. The project is public on GitHub, updated only when a change passes all tests.

## Decisions to keep

- The cursor only pushes snow sideways. Falling flakes and brushed powder never rise or float; they keep falling.
- The snow layer never blocks clicks. Only two things catch the mouse: the scraper, and a small invisible patch kept under the pointer while it is over snow that can be grabbed.
- Snow piled above a window or over the desktop can be grabbed directly. Snow over a window's contents needs Option (Mac) or Ctrl (Windows).
- Windows with no room above them, such as maximised ones, get snow hanging down over the top instead.
- Minimised windows keep their snow; closed windows drop it. Windows in front hide snow behind them.
- The plow spares snowmen but pushes loose snowballs. The scraper smashes both. Snowball fights never destroy a snowman.
- No special permissions are needed on the Mac. `WindowManager`, `Dock` and `Window Server` windows are ignored, because one is invisible and covers the screen.
- The Mac app draws with Metal. The Windows app draws with Direct3D 11 and DirectComposition, falls back to a compatibility mode, then to drawing on the processor (`soft.hpp`).
- `Windows/sim.hpp` is a hand-made port of `Sim.swift`, `Toys.swift` and `Fight.swift`. Change behaviour in both places. Artwork is drawn once in Swift and packed into the .exe.
- Mac shortcut: Control-Option-S. Windows shortcut: Ctrl+Alt+S. Both bring the scraper to the pointer.

## Not yet tested or done

- All 15 Windows self-tests and the live test passed under Wine 11.23 on 2026-12-24, using processor drawing.
- The .exe has never run on a real Windows PC, so its normal graphics-card drawing is untested. "Compatibility Drawing" in its menu is the fallback.
- Rolling and stacking were tested with simulated drags, not a real mouse. Several monitors are untested.
- Neither app is signed with a paid developer account, so other computers show an unknown-developer warning.
