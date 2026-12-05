# Plan: results you can act on (target 1.12.0)

Status: **implemented in 1.12.0** (5 December 2026), except the real-machine update of one program, which waits for the owner (see TESTING.md). Decisions taken, as recommended below: native grid (A); Unknown-version programs and self-updating launchers listed unticked and outside Update all; scheduled tasks get **Open Task Scheduler** only (no new rule); the Back button ships together with the result actions in 1.12.0.

## The problem

Results are now friendly pages (1.11.x), but they are dead ends. *Programs with updates (winget)* lists 4 programs that can be updated, and the only buttons are Show text output, Copy text and Close. The owner wants to act directly from the result: select rows and click **Update selected**, or **Update all**. The same applies to many other results (see the inventory below).

## Principles (do not break these)

1. **Act on structured data, never on parsed display text.** The engine that produces a result also writes a JSON file to the task folder (`__TASK_FOLDER__`), as `Check-System.ps1`, `Find-Leftovers.ps1`, `Wifi-Action.ps1` and others already do with `Save-Json`. Actions read rows and their stable ids from that JSON. `ResultView.ps1` stays a pure text-to-HTML renderer.
2. **Every change still follows SAFETY.md:** preview, explicit confirmation, the worker re-validates every id against **fresh** data (never trusts the old report), verification by reading the state back afterwards, and an honest outcome (Succeeded / Unchanged / Failed per item; never "done" because a tool exited 0).
3. **Ids, never typed text, reach a command line.** Validate with a pattern, as `Install-Tracked.ps1` does for `-Id`.
4. **The result page stays inert.** It is HTML-encoded, and the browser cancels all navigation (`New-ResultBrowser`). Action buttons are WinForms buttons in the viewer's bottom bar, not links or scripts in the page.
5. **Report-only features stay report-only.** SAFETY.md forbids deleting from Find leftovers, changing services, and similar actions. Such results only get harmless actions (Open folder, Open Settings, Copy). Changing a rule is the owner's decision; ask first.
6. **Simple wording** for an ordinary PC user. Handbook section *Results and automatic tidy-up* is updated in the same change.

## Design

### Result actions in the viewer

Extend `Show-ResultViewer` (Dashboard.ps1, about line 1960) and `Show-ActivityFriendly` with an optional **action spec**:

```
@{ Rows    = @( @{ Id='GitHub.cli'; Label='GitHub CLI 2.106.0 -> 2.106.1'; Checked=$true; Note='' }, ... )
   Actions = @( @{ Text='Update selected'; Kind='change'; Needs='selection'; Run={ param($ids) ... } },
                @{ Text='Update all';      Kind='change'; Needs='all';       Run={ param($ids) ... } } ) }
```

- **Selection UI (decision needed, recommendation first):**
  - **A (recommended):** a native `DataGridView` with a checkbox column, docked above the bar in the viewer when the spec has rows. It is simple, keyboard-friendly, testable in the smoke test and themed by `Apply-Theme`. The friendly page stays above it as the readable summary.
  - **B:** checkboxes inside the HTML page, read back via `WebBrowser.Document` (`GetElementById(...).GetAttribute('checked')`). It looks more integrated, but it is harder to test, and the embedded browser cannot be screenshotted by the smoke test.
- Button roles: `change` buttons are orange, as on the cards; `danger` is red; `open` is neutral. Buttons are disabled while a task runs (`Set-Busy`) and when nothing is selected.
- Clicking an action closes the viewer, shows the confirmation (exact commands, count), and starts **one worker task** (`Start-Task`) that handles the items one by one and prints a per-item summary. That summary is itself a friendly page.

### Pilot: Programs with updates (do this first, end to end)

1. **List (read-only):** add `Get-WingetUpgrades` (for example in `Engine\Winget.ps1`). It runs `winget upgrade --include-unknown --accept-source-agreements` and parses rows into `Id, Name, Version, Available, Source`, keyed by the Id column. The `winget-upgrades` catalog script writes `Upgrades.json` next to its output. The catalog entry itself stays read-only, and the catalog tests must keep passing.
   - Note the separate winget sections: "require explicit targeting" and pinned packages. They are listed but not part of **Update all**.
   - Rows with version **Unknown** (Battle.net on this PC) can only be upgraded with `--include-unknown`, and often update themselves. Recommendation: list them unchecked with a note. **Decision for the owner.**
2. **Upgrade (change):** add `-Action upgrade` to `Engine\Install-Tracked.ps1` (currently `ValidateSet('install','uninstall')`). Command: `winget upgrade --id <Id> --exact --source winget --accept-package-agreements --accept-source-agreements`. It keeps the before/after snapshots and the install record like installs do. It verifies by reading the installed version back (`winget list --id <Id> --exact`), giving Succeeded (new version), Unchanged or Failed. It reuses the plain-language exit-code table (1.10.1); add cases if needed (installer in use / app running, UAC refused, reboot required).
3. **Update selected / Update all:** the dashboard passes only ids. The worker re-reads the upgrade list and refuses ids that are no longer in it. It runs the ids **one at a time**, not `winget upgrade --all`, so each one is verified and one failure does not hide the others. It ends with a summary table: Program | Before | After | Result.
4. **Where else:** an **Update** button on the Apps page for the selected program can reuse the same path.
5. **Tests:** a fake winget (as in `Tests\Winget.Tests.ps1`) covering:
   - parsing the upgrade list, including the Unknown, pinned and explicit sections;
   - rejected ids, ids that disappeared, one item failing while others succeed, and Unchanged when the version did not move;
   - no `--all` anywhere;
   - the smoke test opens a viewer with a fake spec and checks the grid and buttons.
6. **Real-machine check:** update one harmless program (for example `astral-sh.uv` or `GitHub.cli`, both listed now) after the owner confirms. Then record it in TESTING.md.

### Then generalise: inventory of results that could get actions

| Result (where) | Possible actions | Kind | Notes |
|---|---|---|---|
| Programs with updates (Scripts) | Update selected, Update all | change | Pilot |
| Package details / Search (Apps) | Install, Install to folder | change | Engine exists (Install-Tracked) |
| Startup programs (Scripts) | Turn off / on selected | change | Reuse `StartupManager.ps1` (reversible); or **Open Startup page** |
| Optimization advisor (Scripts) | Run the fix a TIP names (power plan, clean up component store...) | catalog script | Each script keeps its own confirmation |
| Health check (System) | Open Windows Update, Open Defender, run disk scan, restart prompt | open / catalog script | Map each row to a fix id in `SystemHealth.ps1` |
| Check environment (Dev tools) | Copy fix text, Open environment variables | open | Report-only by SAFETY: no automatic PATH edits |
| Find leftovers (Apps) | Open folder, Copy path | open | Report-only by SAFETY: never delete |
| Automatic services that are stopped (Scripts) | Open Services | open | Service changes are forbidden by SAFETY |
| Non-Microsoft scheduled tasks (Scripts) | Open Task Scheduler; maybe Disable selected | open / change? | Disabling is a new rule: **ask the owner** |
| Drivers (Scripts) | Open Device Manager | open | |
| Listening ports (Scripts) | Open program folder | open | Never kill processes from here |
| Disk health, Crash history, Errors (Scripts) | Open Event Viewer / Reliability Monitor | open | |
| Cleanup preview, Dev caches preview, Junk preview | Clean the previewed items | change | Flows exist; move their confirm step into the result viewer |
| Duplicate scan | Move extras to Recycle Bin | change | Exists; same idea |
| Wi-Fi saved networks | Forget selected, Show password | change / open | Exist on the Wi-Fi page |
| Storage check report | Open folder, Clean up (rebuildable folders) | open / change | |

Order after the pilot: (1) cheap **open** actions across many results (big usability gain, no risk), (2) results whose change engine already exists (startup, installs, cleanup previews), (3) anything that needs a new rule, only after the owner agrees.

## Part 2: a Back button everywhere

**Problem:** running a tool (for example Scripts → *Programs with updates*) switches the app to the **Activity** page. When the run finishes, the only way out is **Back to Home** (or the sidebar). There is no way back to the page you came from (Scripts, scrolled to the same place). The owner wants a **Back** button throughout the app.

**Where it happens in the code:**
- `Start-Task` (Dashboard.ps1, about line 404): `if(-not $stay){$tabs.SelectedTab=$activityTab}`.
- `Start-ElevatedTask` (about line 2006): it always switches to Activity.
- The status bar's **Show details** button (about line 466) and the failure prompt (about line 2813) also switch to Activity.
- Activity's bar has **Back to Home** (about line 1141).

**Design:**
1. **Navigation history:** a small back stack of visited pages. Push the previous page in the `$tabs.Add_SelectedIndexChanged` handler (about line 550, next to `Update-Nav`); a guard flag stops the Back action itself from pushing. Cap the stack at about 20 entries, and drop repeats of the same page.
2. **A Back button in the page header**, next to the title. It is shared by every page, so it works "in all the app" without editing each page: `Tab-New` builds the headers, and `Update-Nav` sets the title. It shows *"← Back to Scripts"* (the name of the previous page), is hidden when the history is empty, and supports **Alt+Left** and the mouse's back button (`XButton1`), following Windows conventions.
3. **Activity:** replace **Back to Home** with **Back to <page the task was started from>**. Store the originating tab in `$script:task` (`OriginTab`) in `Start-Task` and `Start-ElevatedTask`; fall back to Home. Keep Home reachable from the sidebar.
4. **Results window:** its **Close** button already returns to the app. Optionally add a **Back to Scripts** button that closes the window and goes back to the origin page in one click.
5. **Keep state:** going back must not reset the page. Scroll position, filter text (Scripts filter, Apps filter) and the selected row stay as they were, because pages are `TabPage`s that are only hidden, not rebuilt. Check that no `SelectedIndexChanged` handler refreshes and clears them (Apps reloads when `$script:appsDirty`, Startup when `$script:startupDirty`; that is fine).
6. **Tests:**
   - Smoke test: go Scripts → Activity → Back and expect Scripts; go Home → Apps → Help → Back → Back and expect Home.
   - Back on the first page does nothing.
   - Hidden advanced pages: Back must never land on a page hidden by simple mode; skip those entries.
   - The Activity button label names the origin page.
7. Handbook: *Finding your way around* (section 03) mentions Back, Alt+Left and the mouse back button.

This part is independent of the result actions and smaller. It can ship first, as 1.11.2, if the owner wants it sooner.

## Definition of done for 1.12.0

- [ ] The action spec in the viewer and Activity, theme-aware, keyboard usable, disabled while busy.
- [ ] The winget pilot end to end (list JSON, upgrade action, per-item verification, summary page).
- [ ] At least the "open" actions for Health check, Startup programs, Find leftovers and Services.
- [ ] Tests (fake winget, spec rendering in the smoke test); the full suite and the smoke test pass.
- [ ] Docs: Handbook (*Results* section and the Scripts/Apps sections), SAFETY.md (new row: "Result actions re-validate ids against fresh data"), ARCHITECTURE.md (action spec, JSON per result), CHANGELOG, TESTING (real update of one program), version `1.12.0` in `Engine\Common.ps1` and README.
- [ ] Part 2: Back button in the header on every page (history, Alt+Left, mouse back button), Activity's **Back to <origin page>**, smoke-test coverage.
- [ ] Do not commit; the owner commits and pushes.

## Open decisions for the owner

1. Selection UI: native grid (A, recommended) or checkboxes in the page (B)?
2. Should **Update all** include programs whose version is "Unknown" and launchers that update themselves (Battle.net, Steam)? Recommendation: no, list them unchecked.
3. Scheduled tasks: allow **Disable selected** (a new rule), or only **Open Task Scheduler**?
4. Ship the Back button first, on its own (1.11.2), or together with the result actions in 1.12.0?
