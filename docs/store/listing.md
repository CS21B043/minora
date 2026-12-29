# Microsoft Store listing for Minora

Product identity (Partner Center): Store ID `9PBKM4WL8JJF`,
package name `DhananjayanSudhakar.Minora`,
publisher `CN=500D96CF-A920-4967-86F2-E16220ADF49C`,
publisher display name `Dhananjayan Sudhakar`.

Copy these into Partner Center (Store listings → English). The limits
noted are Partner Center's.

## Product name

Minora

## Short description (shown at the top; up to 1,000 characters, keep it short)

Your day, one tap away. Put your everyday websites into moments, such as Morning, Work and Evening, and open them all with one tap, or let Minora open them for you.

## Description

Every morning you open the same eight tabs. Minora opens them for you.

Put the websites you use every day into moments, such as Morning, Work and Evening. Tap play and every website in that moment opens at once, in the browser you like.

Or let Minora do it on its own:
• when you sign in to Windows
• every day at a time you pick
• every 15, 30 or 60 minutes

Open them as tabs, in a new window, or in a private window. Minora works with your default browser, or with Chrome, Edge, Firefox, Brave, Opera or Vivaldi.

The sky in Minora follows your day: morning, afternoon, evening and night, with fireflies after dark.

Minora is tiny and fast. It is written entirely in assembly language, is about 100 KB, and when a schedule opens your websites it does so without a window and then quits, so nothing keeps running in the background.

Free and open source: github.com/CS21B043/minora

## What's new in this version

1.1: A Feedback button, to tell the developer what you think. Sharper on screens with different scaling, even when you move the window between them. A smaller download. After you've used Minora a few times, it asks whether you'd like to rate it (at most three times, and never again once you do).

(1.0: The first release of Minora.)

## Product features (up to 20, 200 characters each)

1. Open all the websites in a moment with one tap
2. Open moments automatically when you sign in to Windows
3. Open moments every day at a time you choose
4. Open moments every 15, 30 or 60 minutes
5. Open as tabs, in a new window, or in a private window
6. Works with your default browser, Chrome, Edge, Firefox, Brave, Opera and Vivaldi
7. A sky that changes with the time of day
8. About 100 KB, written entirely in assembly
9. Nothing runs in the background
10. No account, no ads, no tracking

## Search terms (up to 7)

open tabs, startup websites, morning routine, browser launcher, open multiple websites, daily websites, productivity

## Category

Productivity

## Privacy policy URL

https://github.com/CS21B043/minora/blob/main/PRIVACY.md

## Website

https://github.com/CS21B043/minora

## Support contact

https://github.com/CS21B043/minora/issues

## Copyright and trademark info

Copyright 2024-2026 Dhananjayan Sudhakar. Licensed under the Apache License 2.0.

## Age ratings questionnaire

Minora has no user-generated content, no sharing between users, no purchases,
no ads, no location access and no unrestricted web access of its own (it only
asks your browser to open the websites you typed). Answer "No" throughout; the
result should be suitable for everyone (3+ / Everyone).

## Submission options → restricted capability "runFullTrust"

Partner Center asks why the app needs it. Suggested answer:

> Minora is a classic Win32 desktop app (Windows.FullTrustApplication). It
> needs full trust to start the user's chosen web browser with the websites
> they saved, and to create the Task Scheduler entries for the schedules the
> user sets up in the app.

## Screenshots

`docs/store/screenshot-1.png` … `screenshot-4.png` (2560 × 1440, the real window, no added text), and `docs/store/app-tile-300.png` for the 1:1 app tile icon. `tools/make_store_shots.py` remakes them from the smoke test's 2x pictures.

## Package

`Minora-store.msix` from the release (or the build's `windows` artifact),
built with the identity above by `.github/workflows/build.yml`.
It is unsigned; the Store signs it.

## Submission options → Notes for certification

> Minora needs no account or sign-in. To test: open a moment's card (the
> pencil), add a website such as example.com, and tap the orange play
> button; the websites open in the selected browser. "Open it for me"
> schedules a moment at sign-in (the package's startup task), daily, or
> every 15/30/60 minutes (a Task Scheduler task that runs the app's alias
> minora.exe). The App Certification Kit's optional "Blocked executables"
> check lists ShellExecuteExW and CreateProcessW: Minora uses them only to
> open the user's chosen browser and to run schtasks.exe for those
> schedules.
