# Minora in the Microsoft Store

Minora is in the [Microsoft Store](https://apps.microsoft.com/detail/9PBKM4WL8JJF). It's the same app as the
GitHub download, but the Store copy works a little differently.

## Store version vs. GitHub download

| | GitHub download | Microsoft Store |
|---|---|---|
| **What you get** | `Minora.exe`, 103 KB | A package, about 590 KB |
| **First launch** | SmartScreen asks once | No warning: Microsoft signs it |
| **Updates** | Download the new version yourself | Automatic |
| **"When I sign in"** | A sign-in entry in Windows' Run list | The package's startup task (shown in Settings → Apps → Startup) |
| **Daily and every-few-minutes schedules** | Task Scheduler runs `Minora.exe` | Task Scheduler runs the Store app's `minora.exe` shortcut |

## Why the Store package is bigger

The app inside is still 103 KB. The rest is:

| Part | Size (compressed) | Why |
|---|---|---|
| Tile, Start menu and taskbar icons (22 pictures) | ~420 KB | Windows wants each icon at many sizes. The four largest (for 400% screens) are 196 KB of that. |
| `Minora.exe` | 78 KB | The app |
| `MinoraStart.exe` | 78 KB | A second copy of the app that the startup task runs to open your sign-in moments |
| Licence, manifest, resource index | ~8 KB | Required by the Store |

It could come down to about 200–250 KB: a tiny starter instead of the second
copy, no 400% icons (Windows scales the 200% ones up), and tighter PNG
compression. That's for a later update.

## Known limits

- If you uninstall it while a daily or every-few-minutes schedule is set, that
  task stays in Task Scheduler (in the **Minora** folder). It does nothing once
  Minora is gone. To avoid it, set your moments to "When I tap play" before
  uninstalling. [PRIVACY.md](../../PRIVACY.md) has the details.
- On a second monitor with different scaling, the window can look slightly soft.

## In this folder

- [listing.md](listing.md): the text for the Store listing in Partner Center (description, features, search terms, age rating, certification notes)
- `screenshot-1.png` … `screenshot-4.png`: the Store screenshots, made by `tools/make_store_shots.py`
- `app-tile-300.png`: the 1:1 app tile icon

The package itself is built by `windows/msix/make.ps1` and tested by `tests/smoke-msix.ps1`, both run by GitHub Actions.
