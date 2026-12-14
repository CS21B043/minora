# Open Multiple Tabs

Paste a list of URLs, pick a browser, click **Open all**. Every link opens as a tab.

A tiny native app for **Windows** and **macOS**, written entirely in assembly:
x86-64 on Windows, ARM64 on the Mac. No C runtime, no Electron, no framework
of its own. It calls the operating system's GUI APIs directly.

```
┌ Open Multiple Tabs ──────────────────────────────────────────┐
│ One URL per line. Lines starting with # are skipped.         │
│ ┌──────────────────────────────────────────────────────────┐ │
│ │ # morning                                                │ │
│ │ github.com/CS21B043                                      │ │
│ │ https://news.ycombinator.com                             │ │
│ └──────────────────────────────────────────────────────────┘ │
│ Browser: [Google Chrome  ▾]          [Load list...][Open all] │
│ Opened 2 tabs in Chrome.                                     │
└──────────────────────────────────────────────────────────────┘
```

## Use it

- **One URL per line.** `github.com` works: anything without a scheme gets `https://`.
- Blank lines and lines starting with `#` are ignored, so you can keep notes in the list.
- **Browser:** your default browser, Chrome, Firefox, Edge, Brave, Opera or Vivaldi (and Safari on the Mac).
  If the browser isn't installed, the status line says so.
- **Open all** (or **Ctrl+Enter** on Windows, **⌘↩** on the Mac) opens everything.
  A named browser gets every URL in a single launch, so they arrive as tabs of one window.
- **Load list...** imports a `.txt` file (UTF-8, UTF-16 or ANSI; any line endings).
  On Windows you can also drag a `.txt` onto the window.
- Your list and browser choice are remembered:
  - Windows: `urls.txt` and `OpenTabs.ini` next to `OpenTabs.exe`, so the app stays portable.
    You can edit `urls.txt` by hand.
  - macOS: the app's preferences (`io.github.cs21b043.opentabs`).

### Download

Get `OpenTabs.exe` (Windows) or `OpenTabs-mac.zip` (Apple silicon Macs) from
[Releases](../../releases), or build it yourself (below). Neither download is
signed by a paid developer certificate, so the first launch needs one extra click:

- **Windows** SmartScreen: *More info → Run anyway*.
- **macOS**: right-click the app → *Open* → *Open*. If macOS says the app is damaged,
  run `xattr -dr com.apple.quarantine "Open Multiple Tabs.app"`.

## Build

| | Needs | Command |
|---|---|---|
| Windows `.exe` (from macOS/Linux) | `nasm`, `mingw-w64` (`brew install nasm mingw-w64` / `apt install nasm mingw-w64`) | `windows/build.sh` |
| Windows `.exe` (on Windows) | `nasm` + mingw-w64 on PATH (e.g. MSYS2: `pacman -S nasm mingw-w64-x86_64-gcc`) | `windows\build.bat` |
| macOS `.app` (Apple silicon) | Xcode command line tools | `macos/build.sh` |

`gcc`/`clang` appear in the build scripts only as linker front ends. There is no C source.

## How it's built

| | Windows | macOS |
|---|---|---|
| Source | [`windows/opentabs.asm`](windows/opentabs.asm), x86-64, NASM | [`macos/opentabs.s`](macos/opentabs.s), ARM64 |
| UI | Win32 controls (`CreateWindowExW`), themed via the manifest, DPI-scaled | AppKit through `objc_msgSend` |
| Launching | `ShellExecuteExW` with all URLs on one command line (chunked under the 32K limit) | `NSWorkspace openURLs:withApplicationAtURL:` |
| Libraries | kernel32, user32, gdi32, shell32, comdlg32, comctl32, ole32 | AppKit, Foundation, libobjc |

On the Mac, selector, class and string references live in the same Mach-O
sections a compiler would emit (`__objc_selrefs`, `__objc_classrefs`,
`__cfstring`), so dyld resolves them at load time and the app does no runtime
lookups. The whole program is about 3.3 KB of machine code.

`tests/smoke.ps1` drives the Windows build through UI Automation on a real
Windows machine in CI (see `.github/workflows/build.yml`). It loads a list,
opens tabs in Edge, checks the missing-browser error, and checks that the list
and browser choice are saved.

## The original batch files

The first version of this was three batch files, kept in [`batch/`](batch/).
Each one opens every line of `urls.txt` in one browser:

```bat
for /f "tokens=*" %%a in (urls.txt) do start chrome "%%a"
```
