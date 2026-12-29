# Minora privacy policy

*Last updated: 29 December 2026*

The Minora app does not collect, send or sell any information about you. If you choose to send feedback through Minora's website, that message reaches the developer, as described below.

- **What the app keeps:** your moments (their names, the websites in them, and when they open), your chosen browser and how to open them (tabs, a new window or private). The Microsoft Store version also counts how many times Minora has opened your websites, to decide when to ask for a rating. All of this stays on your computer: in the Windows registry under `HKEY_CURRENT_USER\Software\Minora`, or in the app's preferences on a Mac.
- **What the app sends:** nothing. Minora has no accounts, no analytics, no ads and no network code of its own. When you open a moment, your browser opens those websites, and from then on that browser's own privacy policy applies. "Rate it" opens Minora's page in the Microsoft Store, and "Feedback" opens Minora's website, only when you click them.
- **Feedback:** the Feedback button opens [minora.dhananjayan.com/feedback](https://minora.dhananjayan.com/feedback) in your browser. The link tells the page your Minora version and whether you use Windows or a Mac, so you don't have to type them. Nothing is sent unless you submit the form. If you do, the developer receives your message, the email address if you give one (it's optional), your Minora version and system. These are kept privately (in a private GitHub repository that only the developer can see), used only to reply to you and to improve Minora, and never sold or shared. To have your message deleted, ask through the same form.
- **The website:** minora.dhananjayan.com counts visits with Cloudflare Web Analytics, which uses no cookies and doesn't build a profile of you.
- **Schedules:** if you ask Minora to open a moment at sign-in, every day or every few minutes, it adds an entry for that to Windows (Task Scheduler or the startup list) or to macOS (a LaunchAgent). Choosing "When I tap play" removes it again. If you uninstall Minora while a daily or repeating schedule is set, Windows keeps that task, which then does nothing; set your moments to "When I tap play" before uninstalling to remove it.
- **Removing your data:** uninstalling Minora from the Microsoft Store removes its settings. To clear them yourself, set each moment to "When I tap play" and delete the `Software\Minora` registry key (Windows) or run `defaults delete io.github.cs21b043.minora` (Mac).

Questions: [the feedback form](https://minora.dhananjayan.com/feedback), or [open an issue](https://github.com/CS21B043/minora/issues) on GitHub.
