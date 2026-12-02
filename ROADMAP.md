# Roadmap

The priorities are the owner's. Each item ships with tests, an updated handbook section and a changelog entry.

| # | Area | Status |
|---|---|---|
| 1 | Verify and stabilize | **Done in 1.3.0:** version control, testable worker, cancellation, fast drive identity, 70 tests. Remaining: audit retention, scan performance (.NET enumeration), audit permission-error summary |
| 2 | Project Manager | **Done in 1.3.0:** discovery, types, Git state, source/dependency sizes, inactivity, verified archive/remove/restore, manifests. Next: nested project discovery, configurable roots in the UI, Git remote/push hints |
| 3 | Development Package Manager | Planned: resolved paths and sizes for uv (Python versions, tools, cache), virtual environments, pip/npm/pnpm/NuGet/Gradle caches, global JS packages, VS Code extensions, WSL distros, Docker (only if installed), Unity editors, HF models. Official cleanup commands with previews |
| 4 | Duplicate File Finder | Planned: size grouping, then partial hash, then full SHA-256; hard-link detection; approved roots only; Recycle Bin deletion |
| 5 | Leftover Detector | Planned: evidence-based candidates with confidence levels; uses install snapshots and uninstall registry data |
| 6 | Storage Explorer | Planned: tree view, logical vs allocated size, history charts, folder growth |
| 7 | Scheduled audits | Planned: Task Scheduler (no service), quick/full scans, retention, thresholds, notifications |
| 8 | System & Safety Center | Planned: processes, startup, drivers, update status, disk health, restore points, config backups |
| — | UI | Planned: left navigation in the order above, dark theme, charts |

## Known technical debt

- Audit `Folders.csv` stores every folder (about 8 MB per audit), with no retention yet.
- The audit enumerates with `Get-ChildItem`. A .NET enumerator would be faster, but this should be measured before claiming a gain.
- `Dashboard.ps1` is large. Split per tab once the navigation is redesigned.
