# Architecture

## Principles

- Native and lightweight: Windows PowerShell 5.1 and Windows Forms. No Electron, web server, Node or Python runtime, database or resident service.
- Long operations run in a **child powershell.exe worker**, so the UI never blocks. The UI polls the worker's output every 1.2 s.
- Engines are plain scripts with functions, so they can be tested without the UI.
- User data lives outside the repository: `Logs\`, `Archives\`, `Configuration\`, `Inventory\` under `%LOCALAPPDATA%\SystemManagement`.

## Components

| File | Role |
|---|---|
| `Dashboard.ps1` | UI: shell (sidebar, page header, status bar), pages, Home dashboard, dialogs, task runner, Help viewer |
| `Engine\UiKit.ps1` | Light/dark palettes, theme application by control role (`Control.Name`: primary, danger, nav, card, muted...), cards, KPI tiles, GDI+ charts (donut, bars, stacked bars, line) |
| `Engine\Common.ps1` | Settings, volume identity (Win32), drive snapshots, path validation, JSON helpers, app inventory, folder index of a storage check (compiled `PCC.FolderIndex`), storage-check retention (`Get-AuditPrunePlan`, `Remove-AuditRuns`) |
| `Engine\Worker.ps1` | Worker script wrapper, completion marker, stderr/CLIXML filtering, outcome rules, cancellation |
| `Engine\Projects.ps1` | Project discovery, type/Git/size analysis, verified archive, guarded removal, verified restore |
| `Engine\Project-Manager.ps1` | CLI entry for project actions (used by the worker; usable from a terminal) |
| `Engine\Junk.ps1`, `Engine\Clean-Junk.ps1` | Everyday junk: current user's Temp folder (age limit, links never followed, files in use skipped) and the Recycle Bin. `Clean-Junk.ps1` is the worker entry point (Preview / Clean) |
| `Engine\Packages.ps1`, `Engine\List-Packages.ps1` | Read-only package inventory (dist-info, package.json, extension and NuGet folders, pipx, pip --user, conda), version comparison, usage list, on-demand sizes; never runs a package tool, no network code |
| `Engine\PackageActions.ps1`, `Engine\Package-Action.ps1` | Update/uninstall one package through uv, pipx, pnpm or npm: plan (read-only), run, verify by re-reading folders. Never deletes files itself; the worker re-validates everything |
| `Engine\PackagesOnline.ps1` | Optional single-package version lookup (pypi.org / registry.npmjs.org); only used by the Check online button after confirmation |
| `Engine\Scripts.ps1`, `Engine\Run-Script.ps1` | Fixed catalog of Scripts-page tools (id, group, risk, admin flag, description, command, body). `Run-Script.ps1` runs one entry by exact id, in the background worker or, for administrator scripts, in an elevated console with a transcript in `Logs\Scripts` |
| `Engine\Wifi.ps1`, `Engine\Wifi-Action.ps1` | Read-only Wi-Fi analysis: `netsh wlan` parsers (English and Swedish), channel congestion and advice, profile security rules, ping statistics, subnet sweep list. `Wifi-Action.ps1` is the worker entry point and writes `WifiResult.json` (title, verdict, columns, rows) for the page grid |
| `Engine\Help.ps1` | Parses `Docs\Handbook.md` into sections and commands; maps tabs to topics |
| `Engine\Audit-PC.ps1` | Read-only storage audit (full, or `-LocalOnly` for C: only) |
| `Engine\Cleanup-PC.ps1` | Guarded deletion of one regeneratable dependency folder |
| `Engine\Install-Tracked.ps1` | Winget install/uninstall/upgrade with before/after snapshots. `-Action upgrade` reads the installed version before and after and writes the outcome (`Get-UpgradeOutcome`) |
| `Engine\Winget.ps1` | Plain-language winget exit codes; language-independent table parser (`ConvertFrom-WingetTables`: columns from the header row above the dash rule); `Get-WingetUpgrades` (rows with Id, Version, Available, Section Normal/Explicit/Pinned, Unknown, InAll, Selectable, Note); `Get-WingetInstalledVersion` |
| `Engine\Update-Programs.ps1` | Worker entry for Update selected / Update all: re-reads the update list, refuses ids that left it, runs ids one at a time through Install-Tracked, writes `UpdateResult.json` |
| `Engine\Optimize-Windows.ps1` | One-time Windows debloat/privacy script (elevated, hidden; output shown in the app) |
| `Import-History.ps1` | Copies v1.0/1.1 history from `D:\SystemManagement` |
| `Launcher\Launcher.cs`, `Launcher\Build-Launcher.ps1` | Build `PC Control Center.exe`, a Windows-subsystem launcher with no console window. It starts powershell.exe with CreateNoWindow and reports a failed start with a dialog and a log. Build output, not committed |

## Results you can act on (1.12.0)

```
engine writes rows + stable ids to the task folder (Upgrades.json, SystemHealth.json, Leftovers.json ...)
Start-Task(..., showResult, resultActions)          resultActions: param($taskFolder) -> spec or $null
timer on success -> spec = & resultActions $folder -> Show-ResultViewer title text html verdict tone spec
                                                    -> Set-ActivityResult (Activity: "Actions for this result...")
spec = @{ Hint; Columns; Rows=@(@{Id; Values; Checked; Selectable; InAll}); Actions=@(@{Text; Kind; Needs; Run; Close}) }
   Kind  change (orange) | danger (red) | open (neutral)      Needs  selection | one | all | none
viewer: page (inert HTML) + DataGridView with a Pick checkbox column + buttons in the bottom bar
click change -> window closes -> Run(ids): confirmation (exact commands) -> ONE worker task -> engine re-validates
```

`ResultView.ps1` stays a pure text-to-HTML renderer; actions never read display text. Catalog scripts save rows with `Save-CatalogResult` (Run-Script passes `-ResultFolder`); `$script:resultActionBuilders` in the dashboard maps a catalog id to its builder. Open actions go through `Open-WindowsTool`, a fixed list.

## Navigation history

`$tabs.SelectedIndexChanged` pushes the previous page onto `$script:navHistory` (max 20, no repeats). `Go-Back` (header button, Alt+Left, the mouse back button through the `PCC.BackButtonFilter` message filter) opens the newest reachable entry; `Test-PageReachable` skips advanced pages in simple mode. Tasks remember `OriginTab`, and Activity's **Back to <page>** returns there.

## Simple and advanced mode

Pages are grouped in the sidebar by `Build-Nav`. Entries marked advanced (History, Developer, Dev tools, System, Activity) are hidden by `Set-AdvancedMode` unless `ShowAdvanced` is true in Settings.json. Page and tab names (`TabPage.Text`) stay the same in both modes, because Help topics, F1 and the smoke test use them. Only the sidebar entries are hidden.

## UI shell

Pages are `TabPage`s in a `TabControl` whose tab strip is hidden. The control is placed inside a host panel and offset by its `DisplayRectangle`, so its border is never visible. The sidebar buttons select pages, and `Update-Nav` sets the active item, icons and page title. Charts are double-buffered panels that redraw from `Tag.Data` (`Set-ChartData`). Data for Home comes from live drive identity, completed audits (the Folders.csv of the latest audit is cached), the project index, cleanup candidates and archive records. `Apply-AppTheme` re-themes everything at runtime, and the choice is stored as `Theme` in Settings.json.

## Task flow

```
UI button -> Start-Task(label, command, onSuccess)
          -> New-RunFolder Logs\Dashboard\Task-*      (Output.txt, Errors.txt)
          -> Start-WorkerProcess: powershell.exe -EncodedCommand <wrapper>
               wrapper: try { & { command } 6>&1 ; code=0 } catch { stderr } finally { WorkerExitCode.txt }
UI timer  -> Read-TaskLog / Read-TaskErrors (drops progress-only CLIXML, keeps everything else)
          -> on exit: Get-WorkerOutcome(exitCode, marker, cancelled) = Succeeded | Failed | Cancelled | Unverified
          -> onSuccess(taskFolder) only when Succeeded (e.g. read Preflight.json, show confirmation)
```

Engines that return objects must report progress with `Write-Host` (information stream, merged by `6>&1`), never `Write-Output`. Pipeline output would end up in the return value.

## External drive identity

`Configuration\Settings.json` → `ExternalDrive {Letter, Label, VolumeGuid, SerialNumber}`. `Get-VolumeIdentity` uses `GetVolumeNameForVolumeMountPoint` and `GetVolumeInformation` (about 30 ms, against about 1.3 s for `Get-Volume`). `Test-ExternalDrive` requires both GUID and serial to match once the drive is registered, and is cached for 5 s for UI refreshes. Destructive and archive paths always re-check uncached (`-NoCache`, `Assert-ArchiveVolume`). Until the drive is registered, the v1.2 label+size rule is used for read-only features, and archiving is refused.

## Project archive design

```
Preflight (read-only) -> Archive: Get-TreeListing -> Copy-TreeVerified to <ArchiveRoot>\.pcc-staging-<id>
                         (hash while copying, write-through + flush, re-read and re-hash every file,
                          count check) -> source unchanged? -> Files.tsv written -> rename to final name
                      -> record: Archives\<id>\Manifest.json + Files.tsv (mirror: <ArchiveRoot>\.pcc-manifests\<id>)
Remove local copy     -> re-hash archive vs manifest -> rename C: folder to .pcc-deleting-<id> (in-use check)
                         -> re-hash local files vs manifest (+ excluded folders unchanged since archiving)
                         -> on any mismatch rename back; else Remove-TreeNoFollow
Restore               -> archive vs manifest listing -> Copy-TreeVerified (hash must equal manifest) -> rename
```

`Files.tsv` holds one line per entry: `F<TAB>length<TAB>utcTicks<TAB>sha256<TAB>relpath` or `D<TAB><TAB><TAB><TAB>relpath`. Windows names cannot contain tabs. JSON is not used for the file list, because ConvertTo-Json is very slow on 100k+ objects in PS 5.1.

## Windows PowerShell 5.1 pitfalls (do not reintroduce)

1. `ConvertFrom-Json` may return an array as one object: enumerate with `foreach` (`Read-SnapshotRows`, `ConvertFrom-JsonArray`).
2. Redirected progress/information streams arrive as CLIXML on stderr: filter progress-only CLIXML and keep everything else (`Read-TaskErrors`).
3. `Process.ExitCode` is sometimes unavailable: use the explicit completion marker.
4. `@($obj.GenericListProperty)` and enumerating nested hashtable keys inside compiled functions can throw *"Argument types do not match"*: use `.ToArray()` and lists of records.
5. StrictMode 2 is active (set by Common.ps1): `$null.Prop` throws, so use `Get-ErrorText` for exceptions. `(Measure-Object -Sum).Sum` on empty input throws, so use `Get-Sum`.
6. Native stderr with `$ErrorActionPreference='Stop'` raises NativeCommandError: run git via `Invoke-NativeCapture`.
7. BOM-less scripts are read as ANSI: keep `.ps1` files ASCII-only, and read the handbook explicitly as UTF-8.
8. Parsing numbers from grid cells: use InvariantCulture. The user's culture uses a decimal comma.
9. Under StrictMode, `$hashtable.MissingKey` throws: read optional fields with `Opt`.
10. `Sort-Object X` on hashtables does nothing, and the sort is unstable, so the order gets scrambled: use `Sort-Object { $_.X }`.
11. `Control.DrawToBitmap` does not render RichTextBox content (relevant for screenshot tests).
12. A hidden worker console is 120 columns wide, and PowerShell hard-wraps longer lines when stdout is redirected to a file. `New-WorkerScript` widens the buffer to 512 columns. Keep `Out-File -Width 512` in the elevated path for the same reason.
13. The worker's `Output.txt` and `Errors.txt` are written in the console code page (OEM, for example 850), not ANSI. Read them with `Read-TaskLog` / `Read-TaskErrors` (they use the `OutputCodePage.txt` the worker records), never with `Get-Content`.
14. Windows PowerShell's `Format-Table` dashes are only as long as the header, and number columns are right-aligned, so a value can start left of its dashes. `Get-ResultColumnBounds` finds the real boundary in the blank gap between dash runs.
15. PowerShell resolves variables dynamically: an event handler (the task timer, a click) that runs while a modal window is open sees that window's function locals first. A parameter named `$status` in the results window once hid the status-bar label from the timer ("The property 'Text' cannot be found"). The timer and helpers use `$script:status`; do not give dialog functions parameters or locals named after script-level controls (a test checks `$status`).
