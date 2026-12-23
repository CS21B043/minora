<div align="center">

<img src="assets/readme/hero.svg" width="100%" alt="Minora: your day, one tap away">

<br>

[![build](https://github.com/CS21B043/minora/actions/workflows/build.yml/badge.svg?branch=main)](https://github.com/CS21B043/minora/actions/workflows/build.yml)
![macOS](https://img.shields.io/badge/macOS-Apple%20silicon-1E2650?logo=apple&logoColor=white)
![Windows](https://img.shields.io/badge/Windows-x64-1E2650?logo=windows&logoColor=white)
![size](https://img.shields.io/badge/size-~100%20KB-E8590C)
![assembly](https://img.shields.io/badge/written%20in-assembly-6D4F9C)
[![license](https://img.shields.io/badge/license-Apache%202.0-2563EB)](LICENSE)

### Every morning you open the same eight tabs.<br>Minora opens them for you.

Put your everyday websites into **moments** (Morning, Work, Evening),
then tap play, or let Minora open them on its own when you sign in or at 8:00 every day.

**[Download for Mac](https://github.com/CS21B043/minora/releases/latest)** &nbsp;·&nbsp;
**[Download for Windows](https://github.com/CS21B043/minora/releases/latest)** &nbsp;·&nbsp;
[Build it yourself](#build-it-yourself)

<img src="assets/readme/mac.png" width="760" alt="Minora on a Mac: three moment cards, Morning, Work and Evening, under an animated morning sky">

</div>

## What it does

<img src="assets/readme/features.svg" width="100%" alt="One tap; on its own, daily or every 30 minutes; when you sign in; tabs or a window; private too; your browser">

## The sky follows your day

Morning, afternoon, evening and night each have their own sky, with fireflies
(*minmini*) once it gets dark. Small things that make a tool feel like yours.

<img src="assets/readme/skies.png" width="100%" alt="Minora's header at 8 AM, 2 PM, 7 PM and 11 PM">

## Same look on Mac and Windows

<table>
<tr>
<td width="50%"><img src="assets/readme/mac-edit.png" alt="Editing a moment on the Mac: its websites, and when it opens by itself"></td>
<td width="50%"><img src="assets/readme/windows.png" alt="Minora on Windows, captured on a real Windows machine by the test suite"></td>
</tr>
<tr>
<td align="center"><sub>Choosing when a moment opens, on a Mac</sub></td>
<td align="center"><sub>On Windows, captured by the test suite on GitHub's Windows runner</sub></td>
</tr>
</table>

## Tiny, on purpose

<img src="assets/readme/numbers.svg" width="100%" alt="102 KB Windows app, 107 KB Mac program, 0 lines of C, about 19 MB of memory with the window open">

Minora is written **entirely in assembly**: x86-64 on Windows, ARM64 on the Mac.
It doesn't use Electron, a web view, a cross-platform toolkit or the C runtime.
It draws every pixel itself and talks to the operating system directly. The
download is smaller than most of the images on this page.

When a schedule fires, Minora starts **without a window**, opens your
websites and quits within milliseconds. Nothing waits in the background.

## Download

Get **Minora** from [Releases](https://github.com/CS21B043/minora/releases/latest).
Minora isn't signed with a paid certificate yet, so the first launch needs one extra click:

| | First launch |
|---|---|
| **Mac** (Apple silicon) | Right-click **Minora.app** → **Open** → **Open**. If macOS says it's damaged: `xattr -dr com.apple.quarantine Minora.app` |
| **Windows** | SmartScreen: **More info** → **Run anyway** |

### Microsoft Store version

Minora 1.0 is also going to the Microsoft Store (in review now). It's the same
app, but the Store copy works a little differently:

| | GitHub download | Microsoft Store |
|---|---|---|
| **What you get** | `Minora.exe`, 103 KB | A package, about 590 KB |
| **First launch** | SmartScreen asks once | No warning: Microsoft signs it |
| **Updates** | Download the new version yourself | Automatic |
| **"When I sign in"** | A sign-in entry in Windows' Run list | The package's startup task (shown in Settings → Apps → Startup) |
| **Daily and every-few-minutes schedules** | Task Scheduler runs `Minora.exe` | Task Scheduler runs the Store app's `minora.exe` shortcut |

**Why the Store package is bigger.** The app inside is still 103 KB. The rest is:

| Part | Size (compressed) | Why |
|---|---|---|
| Tile, Start menu and taskbar icons (22 pictures) | ~420 KB | Windows wants each icon at many sizes. The four largest (for 400% screens) are 196 KB of that. |
| `Minora.exe` | 78 KB | The app |
| `MinoraStart.exe` | 78 KB | A second copy of the app that the startup task runs to open your sign-in moments |
| Licence, manifest, resource index | ~8 KB | Required by the Store |

It could come down to about 200–250 KB: a tiny starter instead of the second
copy, no 400% icons (Windows scales the 200% ones up), and tighter PNG
compression. That's for a later update.

**Known limits of the Store version**
- If you uninstall it while a daily or every-few-minutes schedule is set, that
  task stays in Task Scheduler (in the **Minora** folder). It does nothing once
  Minora is gone. To avoid it, set your moments to "When I tap play" before
  uninstalling. [PRIVACY.md](PRIVACY.md) has the details.
- On a second monitor with different scaling, the window can look slightly soft.

## Build it yourself

| | Needs | Command |
|---|---|---|
| Windows `.exe` (from macOS/Linux) | `nasm`, `mingw-w64` (`brew install nasm mingw-w64` / `apt install nasm mingw-w64`) | `windows/build.sh` |
| Windows `.exe` (on Windows) | `nasm` + mingw-w64 on PATH (e.g. MSYS2: `pacman -S nasm mingw-w64-x86_64-gcc`) | `windows\build.bat` |
| macOS `.app` (Apple silicon) | Xcode command line tools | `macos/build.sh` |

`gcc`/`clang` appear in the build scripts only as linker front ends. There is no C source.

<details>
<summary><b>How it works</b></summary>

<br>

| | Windows | macOS |
|---|---|---|
| Source | [`windows/minora.asm`](windows/minora.asm), x86-64, NASM | [`macos/minora.s`](macos/minora.s), ARM64 |
| Drawing | GDI+ into one off-screen bitmap, scaled to the screen's DPI | Core Graphics in a custom `NSView`, built at run time through `objc_msgSend` |
| Icons | our own vector shapes on a 24-unit grid; browser icons from the browsers themselves | the same shapes |
| Text boxes | two `EDIT` controls, made only when a moment is edited | two `NSTextField`s, likewise |
| Saved in | `HKEY_CURRENT_USER\Software\Minora` | preferences `io.github.cs21b043.minora` |
| At sign-in | a `Minora N` value under the `Run` key | one LaunchAgent per moment |
| Daily / repeating | Task Scheduler task `Minora\Moment N` (runs on battery, catches up after sleep) | the same LaunchAgent, with a calendar or interval |

- `Minora --open N` opens moment N with no window and exits. This is what every schedule runs.
- `Minora --shot file.png [edit|toast]` draws the window into a PNG (`MINORA_HOUR` picks the sky).
  The pictures on this page come from it.
- Memory: about 19 MB with the Mac window open. Most of it is the system's own
  cost of a window (AppKit, the window's picture, the window server), and the
  next step is to cut each of those down.
- [`tests/smoke.ps1`](tests/smoke.ps1) runs on a real Windows machine in CI.
  It saves a picture of every screen, opens websites in Edge, and clicks
  through play, edit and every schedule, checking the registry, the `Run` key
  and Task Scheduler.
- [`tools/`](tools/) draws the icon and this page's artwork from the app's own design.

</details>

## It started as one line

Minora began as three batch files, still kept in [`batch/`](batch/):

```bat
for /f "tokens=*" %%a in (urls.txt) do start chrome "%%a"
```

It still does the same job: your websites, all at once. Now it has a sky.

## License

Minora is open source under the [Apache License 2.0](LICENSE).
You may use, change and share it, including in your own products, as long as
you keep the [notice](NOTICE) and say what you changed.

<div align="center">

<br>

**If Minora saves you a few clicks every morning, a ⭐ helps other people find it.**

<sub>Made with care, one instruction at a time.</sub>

</div>
