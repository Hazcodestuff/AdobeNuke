# AdobeNuke

> **Not affiliated with, endorsed by, or sponsored by Adobe Inc.** "Adobe" and related product names are trademarks of their owners. This is an independent community tool.

> **Warning:** this permanently deletes files and registry entries. Run `AdobeNuke.exe -ScanOnly` first. It has not been tested against a real Creative Cloud install.

Adobe's own uninstaller leaves stuff everywhere. AdobeNuke doesn't.

A small Windows tool that hunts down everything Adobe on your PC - apps,
background services, scheduled tasks, registry entries, leftover folders -
and deletes the lot. One .exe, no installer, no dependencies.

## How to run

1. Double-click `AdobeNuke.exe`.
2. Windows shows a UAC prompt - click **Yes** (it needs admin).
3. Read the warning and type `YES` (uppercase) to begin.
4. When it finishes, choose `y` to reboot now, or reboot later yourself.
5. After the reboot, run it a **second time** to catch anything Windows had
   locked during the first pass.

## Scan first (changes nothing)

Open a Command Prompt in the folder and run:

```
AdobeNuke.exe -ScanOnly
```

This lists everything the tool *would* remove without touching your system.
Worth doing before you commit.

## What it removes (6 phases)

| Phase | What |
|-------|------|
| 1 | **Processes** - running Adobe/CC/Acrobat/Photoshop/Premiere/etc. processes. The tool protects its own launcher and host so it can't kill itself. |
| 2 | **Services** - any Adobe-related service (stopped, disabled, deleted). |
| 3 | **Scheduled tasks** - any task whose name, path or command references Adobe. |
| 4 | **Registry** - uninstall entries, `Software\Adobe` keys (HKLM + HKCU + WOW6432Node), HKCR file associations and COM classes, Run/RunOnce startup entries, App Paths, and Adobe folders in your `PATH`. |
| 5 | **Files & folders** - Program Files, Common Files, ProgramData, AppData, LocalLow, Creative Cloud caches, Adobe Fonts, temp folders, Start Menu shortcuts, plus a recursive sweep for anything Adobe-named in install/profile locations. |
| 6 | **Final sweep** - re-kills anything that respawned and retries files that were locked (takeown + icacls + long-path fallback). |

## Safety notes (read this)

* **Everything deleted is permanent.** There is no undo. Adobe presets and
  actions inside Adobe folders go with them. Back up what you need.
* **Run `-ScanOnly` first.** It shows you exactly what's on the hit list.
* **Your Desktop and Documents are yours.** The sweep does not delete your
  own files or folders there, even if they have "Adobe" in the name - only
  Adobe shortcuts (.lnk) on the Desktop are removed.
* Inside Program Files / ProgramData / AppData, anything with "Adobe" in the
  name **is** deleted. If another app stores data in an Adobe-named folder
  there, move it first (or add it to the skip list in the .ps1).
* Windows CloudStore/INetCache/WER caches, PDF viewer character maps
  (poppler `cMap\Adobe-*`) and TeX distributions (MiKTeX/TeX Live) are
  deliberately skipped - they contain the word "Adobe" but aren't Adobe
  software.
* Some Adobe components (e.g. the MSI installer cache) are Windows-managed
  and only disappear after a reboot; run the tool again afterwards.

## Files

| File | What |
|------|------|
| `AdobeNuke.exe` | The self-contained executable (engine embedded inside). |
| `AdobeNuke.ps1` | The cleanup engine, human-readable. Edit this to change behaviour. |
| `Program.cs` | C# launcher source (self-elevation + embedded engine). |
| `Build.bat` | Rebuilds the .exe after you edit the .ps1 or .cs. Uses the .NET Framework compiler that ships with Windows - no Visual Studio needed. |

A detailed log (`AdobeRemoval_Log_<date>_<time>.txt`) is created next to the
exe on every run.

## Build it yourself

```
Build.bat
```

That's it. It calls `csc.exe` from .NET Framework 4.x, which is already on
your PC.

## License

MIT - see [LICENSE](LICENSE). Do what you want, but the "permanent deletion"
part is on you.
