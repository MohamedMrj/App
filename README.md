# PC Control Center

Personal Windows 11 storage, software and project management. It has a native Windows Forms dashboard over PowerShell 5.1 engines. There is no service, no web server, no Node/Python dependency and no database.

**Version:** 1.12.0. **User guide:** [Docs/Handbook.md](Docs/Handbook.md), also in the app's **Help** tab (F1).

## Run
On the first start, a short setup window asks a few questions (all optional, all changeable in Settings). It appears only on a fresh install.


Double-click **`PC Control Center.exe`**, or use the desktop shortcut (Settings → **Create desktop shortcut** creates or updates it). `Launch Dashboard.cmd` does the same thing. The external drive D: is optional.

`PC Control Center.exe` is a 100 KB launcher built on this PC from `Launcher\Launcher.cs`. It is a Windows program, not a console one, so no terminal window appears. It starts Windows PowerShell 5.1 hidden and shows an error dialog (logged to `Logs\Dashboard\Launcher-last-error.txt`) if the dashboard fails to start. It is a build output and is not in Git. To rebuild it after a fresh copy or a launcher change:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$env:LOCALAPPDATA\SystemManagement\App\Launcher\Build-Launcher.ps1"
```

The build uses the C# compiler that ships with the .NET Framework in Windows. Nothing is downloaded or installed.

## Layout

```
%LOCALAPPDATA%\SystemManagement\
  App\                         <- this repository (application code + docs + tests)
    Dashboard.ps1              UI
    Engine\                    engines (see ARCHITECTURE.md)
    Docs\Handbook.md           PC Management Handbook (shown in Help)
    Tests\                     Pester 3.4 tests + UI smoke test
  PC-Control-Center-v1.2.0\    previous release, kept untouched as a fallback
  Logs\  Archives\  Configuration\  Inventory\   user data (never in Git)
```

## Dependencies

None to install. The app uses components that ship with Windows 11 (Windows PowerShell 5.1, .NET Framework 4.x, Windows Forms, Pester 3.4.0 for tests). Optional tools are used only if present: git, winget, uv, npm/pnpm, code, wsl. Nothing is installed globally, and no environment variable or PATH entry is changed, except by the explicit **Development → Set offline-safe C: paths** button.

## Storage it uses

- Application: about 0.3 MB of code in `App\`.
- Audits: `Logs\Audits`, about 8 MB per full audit. Settings → **Tidy old storage checks** keeps the 10 newest, the first and named ones.
- Archive records: `Archives\`, one small manifest plus one file list per archived project.
- Project scan cache: `Logs\Projects\ProjectIndex.json`.

## Remove or recreate

- **Remove the application only:** delete `App\`. Your logs, archive records and configuration stay in the sibling folders. Delete `Archives\` only if you no longer need to verify or restore archives.
- **Remove everything:** delete `%LOCALAPPDATA%\SystemManagement` after copying anything you want to keep. Archived projects on D: are ordinary folders and remain usable.
- **Recreate:** clone or copy `App\` back (it is a Git repository; `git log` shows every change) and run `Launch Dashboard.cmd`.
- **Fall back to 1.2.0:** run `PC-Control-Center-v1.2.0\Launch Dashboard.cmd`. It reads the same logs. It ignores 1.3.0 additions (Archives, Settings.json).

## Sharing with other people

Run `New-SharePackage.ps1` (right-click, Run with PowerShell, or `powershell -ExecutionPolicy Bypass -File New-SharePackage.ps1`). It creates `PC-Control-Center-<version>.zip` on the Desktop with code and docs only: none of your logs, archive records, settings or history. The other person unzips it so that the files sit in `%LOCALAPPDATA%\SystemManagement\App`, then double-clicks `Launch Dashboard.cmd`. Nothing needs installing. Their development folder defaults to `<system drive>\Development`; to change it, add `"DevRoot": "E:\Code"` to their `Configuration\Settings.json`. An external drive is optional and is only ever used after they register it in Settings.

## Documentation

[ARCHITECTURE.md](ARCHITECTURE.md) · [SAFETY.md](SAFETY.md) · [TESTING.md](TESTING.md) · [ROADMAP.md](ROADMAP.md) · [CHANGELOG.md](CHANGELOG.md)

When functionality changes, update the matching section of `Docs/Handbook.md` in the same commit.
