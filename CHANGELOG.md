# Changelog

## 1.4.1 — 2 December 2026

### Fixed
- **Black terminal window at start-up.** `powershell.exe` is a console program, so Windows 11 opens a terminal for it, often in Windows Terminal, before `-WindowStyle Hidden` can take effect. The new `PC Control Center.exe` launcher is a Windows-subsystem program that starts PowerShell with no window at all. Verified: the only window that appears is the dashboard.
- **Desktop shortcut "PC Control Center - Local" opened the old 1.2.0.** It now starts the current version through the launcher and has an icon. **Create desktop shortcut** updates an existing PC Control Center shortcut instead of adding a second one.

### Added
- `Launcher\Launcher.cs` and `Launcher\Build-Launcher.ps1`. The build uses the in-box .NET Framework compiler; the icon is drawn by the script. If the dashboard fails to start, the launcher shows the error and writes `Logs\Dashboard\Launcher-last-error.txt`.
- `Launch Dashboard.cmd` uses the launcher when it is present.

## 1.4.0 — 2 December 2026 (new look)

### Added
- **Dashboard design:**
  - left sidebar navigation with icons;
  - a page header with a plain-language title, a subtitle, and Refresh and Help (F1);
  - light and dark themes, remembered between sessions;
  - rounded cards and modern tables.
- **Home dashboard:**
  - number tiles: free space, external drive, projects, last storage check;
  - drive ring charts and a used-space-over-time line chart;
  - a "What uses space on C:" bar chart;
  - a **Needs your attention** list with shortcut buttons;
  - large action tiles.
- **Projects:** total size, rebuildable dependencies, and a stacked chart (source / dependencies / Git history).
- **Clean up:** "You could free up to" plus a chart of the largest rebuildable folders.
- **Settings page:** external drive registration and status, theme, desktop shortcut, history import, **Run self-test**, about.
- **Status bar:**
  - live progress (the latest step of the running operation), Show details and Cancel, from any page;
  - long operations keep you on the current page;
  - failures always ask whether to show the details.
- `Engine\UiKit.ps1`: theme palettes, cards, KPI tiles, GDI+ charts. No chart library or framework.
- Friendly column headers, e.g. "Change from baseline (GB)" instead of `ChangeFromBaselineGiB`.
- UI smoke test option `-Screenshots`: a PNG of every page in both themes. 5 new toolkit tests (75 in total).

### Fixed (found while building)
- Chart data on hashtables under StrictMode, read through `Opt`.
- History points sorted with `Sort-Object { $_.X }`: `Sort-Object X` silently does nothing on hashtables.

### Verified on the real machine
- Archive → refusal while a terminal is open → refusal with wrong name → remove → verify → restore → refusal to overwrite. This ran with a throw-away project on C: and the Seagate, which was then removed.
- Quick audit of C:.
- Dashboard with the registered drive unreachable (offline simulation).

## 1.3.0 — 2 December 2026

### Added
- **Project Manager** (Projects tab):
  - scan of active, external and archived projects (type, package manager, lockfiles, Unity version, Git branch and state, source / dependencies / Git history sizes, last activity, inactivity);
  - project details;
  - **verified archive** to the external drive (preflight, SHA-256 copy, re-read verification, staging folder, manifests on C: and D:);
  - **guarded local removal** (re-verification, rename-first in-use check, local re-hash, rename back on any mismatch);
  - **verified restore**, and external copy to C:;
  - Archives view that works offline.
- **Help** tab: the PC Management Handbook with search, highlighting, command copy buttons, and F1 contextual help on every tab.
- **Cancel operation** in Activity: stops the worker and its child processes, and reports *Cancelled*.
- **Register external drive**: identity by volume GUID + serial number, with a hint when the drive is mounted under another letter.
- **Quick audit (C: only)**. Completed audits now record their scope, drives and version.
- `pnpm install --frozen-lockfile` support in Restore dependencies.
- Git repository, documentation set, 70 automated tests, UI smoke test.

### Changed
- External drive check takes about 30 ms instead of about 1.3 s (Win32 instead of `Get-Volume`). The dashboard no longer freezes for seconds on refresh.
- Worker / CLIXML / completion logic moved to `Engine\Worker.ps1` (same behaviour, now tested).
- Grids sort numeric columns numerically.
- The Portable apps folder button opens `C:\Software\Portable`.

### Fixed
- Change colouring in comparisons could fail to parse numbers under cultures with a decimal comma. Sorting now uses invariant parsing.

### Safety review
An independent review found eight issues in the first archive implementation, all fixed before release. Regression tests were added for each: restore of staging folders, folders in use, files written during deletion, same-size edits, write-through, unregistered archive volume, misleading failure messages, and StrictMode error masking.

## 1.2.0
- Application, logs and configuration moved from D: to `%LOCALAPPDATA%\SystemManagement` (offline-safe). Optional D: integration and history import.

## 1.1.x
- Fixed: PS 5.1 JSON array comparisons, CLIXML on stderr, missing exit codes (explicit worker completion marker).
