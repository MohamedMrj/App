# Roadmap

The priorities are the owner's. Each item ships with tests, an updated handbook section and a changelog entry.

| # | Area | Status |
|---|---|---|
| 1 | Verify and stabilize | **Done in 1.3.0:** version control, testable worker, cancellation, fast drive identity, 70 tests. Audit retention: **done in 1.5.0** (Settings: Tidy old storage checks). Remaining: scan performance (.NET enumeration), audit permission-error summary |
| 2 | Project Manager | **Done in 1.3.0:** discovery, types, Git state, source/dependency sizes, inactivity, verified archive/remove/restore, manifests. Next: nested project discovery, configurable roots in the UI, Git remote/push hints |
| 3 | Development Package Manager | **Started in 1.6.0:** Packages page (read-only inventory of all packages, who uses each, duplicate/older versions found locally, pipx, pip --user and conda, on-demand sizes, optional online check for one package; Update and Uninstall through uv, pipx, pnpm or npm with preview and verification), read-only Measure dev storage (sizes of caches, SDKs, environments, extensions, models). Planned: resolved paths and sizes for uv (Python versions, tools, cache), virtual environments, pip/npm/pnpm/NuGet/Gradle caches, global JS packages, VS Code extensions, WSL distros, Docker (only if installed), Unity editors, HF models. Official cleanup commands with previews |
| 4 | Duplicate File Finder | **Done in 1.6.0** (personal folders, Recycle Bin removal). Folder choice and keep rules added later in 1.6.0. Original plan: size grouping, then partial hash, then full SHA-256; hard-link detection; approved roots only; Recycle Bin deletion |
| 5 | Leftover Detector | **Report-only version done in 1.6.0.** Next: more evidence (leftover registry keys, services, scheduled tasks), per-item details. Original plan: evidence-based candidates with confidence levels; uses install snapshots and uninstall registry data |
| 6 | Storage Explorer | **Started in 1.5.0:** Browse folders (drill-down by size with share bars). Planned: logical vs allocated size, folder growth over time, treemap |
| 7 | Scheduled audits | **Done in 1.6.0** (daily or weekly quick check, retention, low-space warning, notification). Full scans added later in 1.6.0. Next: more thresholds. Original plan: Task Scheduler (no service), quick/full scans, retention, thresholds, notifications |
| 8 | System & Safety Center | **Started in 1.6.0:** read-only health check. Planned: processes, startup, drivers, update status, disk health, restore points, config backups |
| — | UI | Planned: left navigation in the order above, dark theme, charts |
| 9 | Scripts and Wi-Fi | **Done in 1.7.0:** 32-button Scripts page and a Wi-Fi and network page. Live signal graph and an Optimize group done in 1.8.0. Speed test and a startup manager (disable/enable) done in 1.9.0. Next: scheduled scripts, a per-script run log in the UI |
| 10 | Results you can act on | **Done in 1.12.0:** action buttons and tick lists in the results window; Update selected / Update all for winget upgrades (re-validated, one at a time, verified); open actions for Health check, Startup programs, Find leftovers, services, scheduled tasks, drivers and event logs; Update app on the Apps page; a Back button on every page. Next (from the plan inventory): Install from Search results, Turn off/on selected for Startup programs, moving the clean-up previews' confirmation into the results window. Plan: [Docs/Plan-Actionable-Results.md](Docs/Plan-Actionable-Results.md) |

## Known technical debt

- Audit `Folders.csv` stores every folder (about 8 MB per audit). Retention is manual (Tidy old storage checks); a scheduled policy comes with item 7.
- The audit enumerates with `Get-ChildItem`. A .NET enumerator would be faster, but this should be measured before claiming a gain.
- `Dashboard.ps1` is large. Split per tab once the navigation is redesigned.
