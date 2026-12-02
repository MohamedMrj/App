# Testing

## Automated tests (run before every commit)

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$env:LOCALAPPDATA\SystemManagement\App\Tests\Run-Tests.ps1"
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$env:LOCALAPPDATA\SystemManagement\App\Tests\Smoke-Dashboard.ps1"
```

- `Run-Tests.ps1` runs the Pester 3.4.0 suite (in-box with Windows; nothing is installed). It uses Windows PowerShell 5.1, the runtime the app uses. It sets `LOCALAPPDATA` to a temporary folder, so it never touches real logs, settings or archives, and it never uses D:. In archive tests, C: itself is registered as the "external" drive inside a temporary folder.
- `Smoke-Dashboard.ps1` opens the real dashboard minimized against real data, read-only views only. It exercises F1 help on every tab, the project and archive views, every report view, all three comparisons and handbook search, then closes itself.

v1.3.0 result: **70/70 tests passed; smoke test passed** (2 December 2026).

## Coverage

| Area | Tests |
|---|---|
| Fixed bug #1 (JSON arrays) | one-element and multi-element snapshot arrays, invalid rows |
| Fixed bugs #2-#4 (CLIXML, exit code, completion) | real worker processes: success, Write-Host capture, progress-only stderr suppressed, thrown errors kept, non-terminating errors kept, missing marker = Unverified, non-zero exit = Failed |
| Cancellation | worker and child processes stopped, reported as Cancelled |
| Offline external drive | identity accept/reject (wrong GUID, wrong serial, missing volume), offline drive omitted from snapshots (not zero), no run folders on an offline drive |
| Path validation | traversal, sibling prefixes, UNC, junction ancestors |
| Project analysis | type detection, source vs dependency split, credential detection, links not followed, Git porcelain parsing, real Git repository |
| Archive | byte-identical copy, timestamps, read-only attribute, empty folders, manifest on C: and D:, integrity verification |
| Removal guards | wrong confirmation, source changed, archive tampered, folder in use by a process, same-size/same-time content change, case-only rename, excluded folder changed, junction target survives |
| Restore | from archive, no overwrite, archive differs from manifest, external copy, refuses staging and recorded-archive folders |
| Preflight blockers | unregistered or mismatched drive, links in non-excluded dependencies, dot/space names, destination path length |

## Manual checks still required

Each release should be checked by hand on the real machine:

1. With D: **disconnected**: start the dashboard. It must open normally, with no errors. The D: card says offline, and Projects shows external projects greyed *Drive offline (last scan)*. A quick audit (C: only) completes.
2. With D: connected: **Register external drive**, then **Scan projects**.
3. Archive a small throw-away project from `C:\Development\ActiveProjects`. Check the preflight, the SUCCEEDED result and the Archives view.
4. Open a terminal inside that project, then try **Remove local copy**. It must refuse. Close the terminal and retry; it must succeed.
5. **Copy / restore to C:**, then **Restore dependencies**.
6. Disconnect D: during a long operation (optional, with a throw-away project). The task must fail clearly, and C: must be unchanged.

Not yet automated: the confirmation dialogs themselves (they are UI-only), winget installs, and Optimize-Windows.
