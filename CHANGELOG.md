# Changelog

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
