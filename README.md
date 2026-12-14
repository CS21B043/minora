# Minora

**Your day, one tap away.**

Minora keeps your everyday websites in *moments*: Morning, Work, Evening,
or whatever you name them. Tap play and every website in that moment opens
at once. You can also let it open them for you each time you sign in, every
day at a set time, or every 15, 30 or 60 minutes.

- **Open as** tabs, in a new window, or in a private window.
- **Pick a browser:** your default one, or another one installed on your computer, shown by its own icon.
- **Typing websites:** type `news.com` and Minora adds the `https://` for you. You can also paste several at once.
- **The sky changes** with the time of day: morning, afternoon, evening, night.

Minora runs on **Windows** and **macOS** (Apple silicon) with the same look on both.
It's written entirely in assembly (x86-64 on Windows, ARM64 on the Mac) and
draws its own window. There's no framework, no web view and no C runtime, so
the whole app is about 100 KB.

### Download

Get `Minora-windows.zip` or `Minora-mac.zip` from [Releases](../../releases),
or build it yourself (below). Neither is signed with a paid certificate, so
the first launch needs one extra click:

- **Windows** SmartScreen: *More info → Run anyway*.
- **macOS**: right-click the app → *Open* → *Open*. If macOS says the app is damaged,
  run `xattr -dr com.apple.quarantine Minora.app`.

## Build

| | Needs | Command |
|---|---|---|
| Windows `.exe` (from macOS/Linux) | `nasm`, `mingw-w64` (`brew install nasm mingw-w64` / `apt install nasm mingw-w64`) | `windows/build.sh` |
| Windows `.exe` (on Windows) | `nasm` + mingw-w64 on PATH (e.g. MSYS2: `pacman -S nasm mingw-w64-x86_64-gcc`) | `windows\build.bat` |
| macOS `.app` (Apple silicon) | Xcode command line tools | `macos/build.sh` |

`gcc`/`clang` appear in the build scripts only as linker front ends. There is
no C source. `tools/make_icon.py` draws the icon (`assets/minora.ico`,
`assets/Minora.icns`).

## How it's built

| | Windows | macOS |
|---|---|---|
| Source | [`windows/minora.asm`](windows/minora.asm), x86-64, NASM | [`macos/minora.s`](macos/minora.s), ARM64 |
| Drawing | GDI+ into one off-screen bitmap, scaled to the screen's DPI | Core Graphics in a custom `NSView`, built at run time through `objc_msgSend` |
| Icons | our own vector shapes on a 24-unit grid; browser icons from the browsers themselves | the same shapes |
| Text boxes | two `EDIT` controls, made only when a moment is edited | two `NSTextField`s, likewise |
| Saved in | `HKEY_CURRENT_USER\Software\Minora` | preferences `io.github.cs21b043.minora` |
| At sign-in | a `Minora N` value under the `Run` key | one LaunchAgent per moment |
| Daily / repeating | Task Scheduler task `Minora\Moment N` (runs on battery, catches up after sleep) | the same LaunchAgent, with a calendar or interval |

A schedule runs `Minora --open N`: it opens moment N with no window and
exits within milliseconds, so nothing stays running in the background.
`Minora --shot file.png [edit|toast]` draws the window into a PNG, which is
how the design is checked without a screen (`MINORA_HOUR` picks the sky).

Memory: the Mac app uses about 19 MB when open. Most of that is the
system's own cost for a window (AppKit, the window's picture, the window
server), and the next work is to cut each of those down.

`tests/smoke.ps1` runs the Windows build on a real Windows machine in CI (see
`.github/workflows/build.yml`). It saves pictures of every screen, opens
websites in Edge with and without a window, clicks through play, edit and all
the schedules, and checks the registry, the `Run` key and Task Scheduler.

## The original batch files

The first version of this was three batch files, kept in [`batch/`](batch/).
Each one opens every line of `urls.txt` in one browser:

```bat
for /f "tokens=*" %%a in (urls.txt) do start chrome "%%a"
```
