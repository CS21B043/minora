# Minora privacy policy

*Last updated: 23 December 2026*

Minora does not collect, send or sell any information about you.

- **What it keeps:** your moments (their names, the websites in them, and when they open), your chosen browser and how to open them (tabs, a new window or private). This stays on your computer: in the Windows registry under `HKEY_CURRENT_USER\Software\Minora`, or in the app's preferences on a Mac.
- **What it sends:** nothing. Minora has no accounts, no analytics, no ads and no network code of its own. When you open a moment, your browser opens those websites, and from then on that browser's own privacy policy applies.
- **Schedules:** if you ask Minora to open a moment at sign-in, every day or every few minutes, it adds an entry for that to Windows (Task Scheduler or the startup list) or to macOS (a LaunchAgent). Choosing "When I tap play" removes it again. If you uninstall Minora while a daily or repeating schedule is set, Windows keeps that task, which then does nothing; set your moments to "When I tap play" before uninstalling to remove it.
- **Removing your data:** uninstalling Minora from the Microsoft Store removes its settings. To clear them yourself, set each moment to "When I tap play" and delete the `Software\Minora` registry key (Windows) or run `defaults delete io.github.cs21b043.minora` (Mac).

Questions: [open an issue](https://github.com/CS21B043/minora/issues).
