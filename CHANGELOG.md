# Changelog

## 1.12.0 - 5 December 2026 (results you can act on, Back button)

- **Update programs straight from the result.** *Scripts → Programs with updates* now shows a tick list under the page: tick programs and click **Update selected**, or click **Update all**. Ordinary updates are ticked for you. Programs whose installed version winget cannot read (Battle.net on this PC) and launchers that update themselves are listed unticked with a note, and Update all skips them. Pinned programs are listed but cannot be ticked. The confirmation shows each program, its versions and the exact winget command. The app then reads the update list again (a program that no longer has an update is skipped and nothing runs for it), updates the programs one at a time and reads each installed version back. The summary page shows Program, Before, After and Result (Succeeded, Unchanged, Restart needed, Unverified, Failed with the reason in plain words, or Refused). Every update has an install record, like installs. **Update app** on the Apps page does the same for the ID in the box.
- **More results have buttons.** Health check: **Open Windows Update**, **Open Windows Security**, **Scan disk C:...** and **Open Startup page**, shown only when a line needs a look. Find leftovers (still report-only): **Open folder** and **Copy path** for the selected folder. Startup programs: **Open Startup page**, **Windows startup settings**. Stopped services, scheduled tasks and drivers: **Open Services**, **Open Task Scheduler**, **Open Device Manager**. Disk health, crash history and recent errors: **Open Reliability Monitor**, **Open Event Viewer**. Orange buttons change something and always ask first; grey buttons only open a Windows tool from a fixed list. **Actions for this result...** on the Activity page reopens the buttons after you closed the window.
- **A Back button on every page.** Moving between pages shows **← Back to <page>** next to the page title. It returns to the page as you left it (scroll position, filters and selection stay). **Alt+Left** and the mouse back button do the same, and Back never lands on a page hidden by simple mode. Activity's **Back to Home** became **Back to <the page you started the task from>**.
- **Fixed: "The property 'Text' cannot be found on this object."** Opening a report (for example Storage → Open report) while a task was running made the status-bar update fail with this error. PowerShell resolved the name `$status` inside the open results window, where it was a text parameter, instead of the status bar. The result functions no longer use that name, and every status-bar update now names the script-level label explicitly.
- **winget details.** A language-independent parser for winget's tables (columns come from the header row, so Swedish headers work too), ids with `+` (for example `Microsoft.VCRedist.2015+.x86`) are accepted, and new plain-language messages for update cases: program running, file in use, another installation running, restart needed, cancelled (UAC refused), pinned, version unknown, no applicable update, blocked by policy.
- **Tests: 392 in total (33 new).** `Tests\ResultActions.Tests.ps1`: the upgrade-list parser (Unknown, explicit and pinned sections, spinners, truncated ids, Swedish headers), the outcome rules, `Update-Programs.ps1` end to end against a fake winget with state (success, a failure that does not hide the others, Unchanged, Unknown with `--include-unknown`, pinned/vanished/invalid ids refused without running, the list read first, one id at a time, no update-everything switch, install records), the health-check fix map and source rules (including the `$status` regression). The smoke test opens a results window with a fake spec and checks the grid, tick counter, button states (also while a task runs) and that closing runs nothing, and walks the Back scenarios (Scripts → Activity → Back, Apps → Help → Back → Back, empty history, hidden advanced page skipped, Activity's origin label).
## 1.11.1 - 5 December 2026 (result pages show the whole result)

- **Fixed: the second half of a result page was plain text.** *Full system information* showed a table for the first 15 lines and then one long block of text. systeminfo puts details on indented lines under a label (`Processor(s)` then `[01]: AMD64 ...`; each network card with its connection name, DHCP and IP addresses), and the page builder did not recognise those lines. From the first one on, it treated everything as a paragraph. Indented lines now belong to the label above them: lists (processors, hotfixes) and small tables (each network card, the virtualization-based security details) inside the same card. Labels that contain a colon (`Virtual Memory: Max Size`) stay whole, labels with Swedish letters and `Name . . . :` dot leaders work, and a paragraph now stops where a table, label list or status list begins, so one odd line can no longer turn the rest of a page into text.
- **Fixed: wide tables were cut into pieces.** Background tasks run in a hidden console that is 120 characters wide, and Windows PowerShell broke every longer line in two when it saved the output. *Non-Microsoft scheduled tasks*, *Startup programs*, *Programs with updates (winget)* and other wide lists could therefore not become tables. Background tasks now use a 512-character console, and administrator tasks save at 512 characters instead of 200, so lines arrive whole. Ordinary lists stay as compact as before.
- **Fixed: wrong numbers in tables with right-aligned columns.** Number columns that are wider than their heading were split in the wrong place, so *Memory and page file status* and *Top processes* showed values like `702  19` and `04` instead of `702` and `1904`.
- **Fixed: odd characters in results.** Output was saved in the console's code page (850 on this PC) but read back as ANSI (1252), so the thousands separator in `31 862 MB` appeared as `31ÿ862 MB`, and Swedish letters (å, ä, ö) in tool output would have been garbled in the same way. The worker now records its code page and the app decodes the output and error text with it. Older task logs fall back to the system's OEM code page.
- **Fixed: long results lost their beginning.** The result page was built from the last 220 lines only, so a long result lost its first lines, including table headings. When a run finishes, the whole output is used now; the live view while it runs still shows the latest 220 lines.
- **Nicer pages:** `[OK]`, `[TIP]`, `[Warning]` and `[Attention]` lines (Optimization advisor, Health check, Check environment, Find leftovers) are shown as a list with coloured chips. A script's own `== Name ==` header no longer repeats the page title, the command is shown as a small grey line, and winget's closing sentence (`4 upgrades available.`) is no longer read as a table row.
- **Tests: 359 in total (13 new).** Result pages: an anonymised real systeminfo run (one card, nesting, labels with a colon), paragraph boundaries, right-aligned columns from real `Format-Table` output, status chips, the winget summary, Swedish labels and dot leaders, and HTML encoding of nested values. Worker: a 300-character line arrives whole, non-ASCII text survives the round trip, `-Tail 0` returns every line, older task folders and UTF-8 files decode correctly, and the dashboard reads the whole output at the end.

## 1.11.0 - 5 December 2026 (friendly results everywhere, automatic tidy-up)

- **Results are shown as a friendly page, not as terminal text.** Searching for an app, package details, installs, health checks, Wi-Fi results, script output and every other result now appear as a clean page: a coloured verdict at the top, tables with a header row, cards for "label: value" facts, lists for warnings (orange) and blockers (red), and chips for OK, Warning and Failed. It follows the light and dark theme. This applies to the results window, to the Activity page when a run finishes (the live log still scrolls as text while something runs), and to the confirmation windows that used to show a block of monospaced text. **Show text output** (and on the page itself **Show raw text output**) brings the original text back, and **Copy text** copies it. Windows' own HTML reports (for example the Wi-Fi history report) are still shown as they are. Everything a tool prints is HTML-encoded, so output can never run as a web page or script; links never navigate away from the result.
- **Old logs and reports are removed automatically.** At start and after every finished task the app keeps only the newest 10 of each kind: task logs, development-path runs, install records, junk and clean-up runs, path backups, and each script's reports; the script run history keeps the 10 newest runs of each script. Storage checks follow the same rule, plus the two protections that already existed: your very first check (the baseline for comparisons) and any check you gave a name. The scheduled storage check does the same. It only touches known log folders and recognised names, orders by the time in the name, never follows links, and never touches settings, caches, the project index, archives or anything outside `Logs`. The first run on this PC removed about 70 old task logs.
- **Tests: 346 in total.** New: `Tests\Retention.Tests.ps1` (retention on a fake folder: per-kind counts, name-based ordering, links, state files, history trimming, storage-check protections) and the result-page converter (tables from winget and Format-Table output, facts, bullets, banners, markup safety, empty and huge input). The smoke test renders a page in the real embedded browser and reads it back.

## 1.10.1 - 5 December 2026 (installs that need a folder, readable winget errors, edge-case tests)

- **Battle.net and similar apps now install.** Some winget packages refuse to install without an install folder (winget code 0x8A15005F, shown as -1978335137). The app used to fail with that raw number. winget stops before changing anything in this case, so the tracked install now retries once with a folder it creates for you: `C:\Software\Apps\<package id>` (next to the existing `Software\Portable` folder). The confirmation window says so up front. If you type your own folder in *Install folder (optional)* it is used as given and nothing is retried. Uninstalls never pick a folder.
- **Plain-language winget errors.** A failed install now says what happened and what to do (needs administrator, download failed, no installer for this PC, checksum mismatch, package not found, more than one match, already installed, install folder required) with the code in hex. Search and Package details use the same wording. An unknown code is still explained with its hex form.
- **Readable error text.** Warnings from a task were shown as raw `#< CLIXML <Objs ...>` markup in the Activity page. They are now plain text (`Warning: ...`, `Error: ...`).
- **Tests: 326 in total (55 new).** `Tests\Winget.Tests.ps1`: exit-code table (signed, unsigned, text, null, garbage), folder-name safety (reserved names, traversal, length), CLIXML decoding, and Install-Tracked end to end against a fake winget (the Battle.net case, retry only once, no retry for other errors or when you chose a folder, no folder for uninstalls, rejected package ids and winget paths). `Tests\Edge.Tests.ps1`: empty, null, hostile and extreme input across paths and files, settings files that are corrupt, command quoting, Wi-Fi parsers and maths (clamping, thresholds, subnet sweep limits), the speed test with an unreachable server, odd script ids, startup command lines, and a check that every script parses and that no script without a BOM contains non-ASCII text. While writing them, a key-type mistake in the new code (hex keys read back as signed numbers) was caught and fixed before release.
## 1.10.0 - 4 December 2026 (icons on every page)

- **Every button in the app now has an icon.** All standard buttons (Wi-Fi, Startup, Storage, Software, Packages, Cleanup, Projects, Dev tools, System, Settings and more) get a symbol chosen from what they do: refresh, search, folder, trash, password, speed, Wi-Fi and so on. Main actions keep the accent color, delete buttons are red, and the icons follow the light and dark themes. Together with the Scripts cards and the Home tiles, a first-time user can recognise what a button does before reading it.
- **Card layout on Wi-Fi, Developer tools and System.** Their tools are now cards like on the Scripts page: icon, plain name, one-line explanation and chips (Safe, Changes, Admin, Opens Settings, Opens folder). The Wi-Fi fixes reuse the Scripts cards. Smaller utility buttons (Show password, Forget network, Start live signal, Signal history) stay as icon buttons. The Handbook explains the icons and chips.
- **Cards on the remaining pages.** Storage, Audit history, Apps, Packages, Clean up, Developer setup, Projects, Startup and Settings now show their actions as cards too. Because those pages also hold lists, the cards there are compact: icon and name on one line, with the explanation as a tooltip. Delete and uninstall cards use red, actions that change something use orange. Small buttons next to input boxes (Browse, Save name, Up) stay as icon buttons.
- **Taskbar icon fixed.** The running window now has the app's own icon (and its own taskbar identity) instead of the generic PowerShell icon.
- Small fixes found along the way: the Light/Dark buttons, *Register connected drive* and *Open archive folder* got fitting icons instead of generic ones.

## 1.9.1 - 4 December 2026 (friendlier Scripts page)

- **Scripts page redesigned as cards.** Each tool is now a card with an icon, its plain name, a one-line explanation and colored chips: **Safe** (only reads), **Changes** (asks first) and **Admin** (Windows asks for permission once). Groups have an icon, a heading and a sentence saying when to use them (for example: scan first, repair only if the scan finds a problem). A legend and a *New here?* tip point beginners to the three read-only starting tools. Cards highlight on hover and show **Run >**, work with the keyboard (Tab, Enter or Space), grey out while something else runs, follow the light and dark themes, and the filter hides cards and their group headings. The cryptic [A!] codes are gone.

## 1.9.0 - 4 December 2026 (Startup manager, speed test, live signal fix)

- **Live signal fixed.** Clicking **Start live signal** appeared to do nothing when Windows hid Wi-Fi details: the graph stopped silently and only the status bar changed. Windows hides the network name, BSSID and security from `netsh` while Location is off for desktop apps, but still gives the link state, channel and signal strength (RSSI) through the Wi-Fi API. The graph and **Current connection** now read those directly (`Get-WifiBasicInfo`), so they work with Location on or off; the live title shows the signal in dBm. If something does fail, a message window says what. On this PC the machine-level Location switch was on but the per-user "Let apps access your location" value was Deny; it was set to Allow at your request. `netsh wlan` still answered "location permission" afterwards, which is why the direct API is used.
- **Startup page** (sidebar, Tools): every program that starts with Windows (Run keys for you and for all users, 32-bit Run key, both Startup folders) with status, publisher and command. **Turn off selected** and **Turn on selected** set the same StartupApproved flag that Task Manager uses: reversible, nothing is deleted, the entry or shortcut stays. A confirmation shows what it runs. All-users entries need administrator rights (one UAC prompt, result in the results window). The worker accepts only an entry that exists exactly as listed; the result is verified by reading the flag back.
- **Speed test** (Wi-Fi page, optional): download (about 25 MB), upload (about 8 MB) and latency against Cloudflare's public speed-test service, with the link speed of your Wi-Fi for comparison. It asks first and says what is sent and that Cloudflare sees your IP address. Each phase fails on its own, so a partial result is still shown. Tested against a local server; also run once for real on this PC (download 414 Mbps, upload 373 Mbps, latency 49 ms).
- 13 new tests (271 in total). The startup tests use fake registry keys under a throw-away HKCU key, never the real startup entries.

## 1.8.1 - 4 December 2026 (results in the app, bug fixes)

- **Results appear in the app when a run finishes.** A new results window (full output, **Copy text**, and the HTML report rendered inside the app for reports) opens at the end of every Scripts-page script, tool list (WSL status, uv, npm, VS Code extensions), winget search and details, install and uninstall, Restore dependencies, Verify archive, Cleanup preview, Self-test and Import history. The storage check's report (**Open report**, and automatically after a storage check) and the Wi-Fi signal history open in the same window instead of the browser or Notepad.
- **Administrator scripts no longer open a terminal.** Scripts marked A and Preview/Apply optimization run in a hidden elevated PowerShell (still one UAC prompt). Their output streams into Activity while they run and the result opens in the results window; a result marker tells Succeeded, Failed or Unverified (closed early). A cancelled UAC prompt is reported and nothing runs.
- **Fixed:** the uninstall warning showed an error message ("The property 'Count' cannot be found") instead of "this ID could not be matched to an installed program": an `if` that returns an empty list yields `$null`, and `.Count` throws under StrictMode.
- **Fixed (found by running every tool on the real PC):** Battery report, Energy report and Export installed programs crashed (their code used a helper variable that was not in scope when the script ran). Connection quality threw away its whole 30-second result when Windows blocked Wi-Fi details (Location off); it now keeps the ping and DNS results and only skips the history line. 3 regression tests (258 in total), one of which starts every read-only, no-admin script.
- The script runner no longer saves a separate transcript; the task folder under Logs\Dashboard keeps the output.

## 1.8.0 - 4 December 2026 (live signal, Optimize)

- **Live signal graph** (Wi-Fi page): **Start live signal** draws your Wi-Fi signal strength every 2 seconds on a fixed 0-100% axis, with the last 90 samples (3 minutes), the current band, channel and speed, and the average, lowest and number of drops in the window. It samples only while the Wi-Fi page is open (leaving the page pauses it; nothing runs in the background) and stops with an explanation if Windows blocks Wi-Fi details (Location services off). The line chart now accepts a fixed axis and a time format.
- **Optimize group** (Scripts page, 8 new scripts, 40 in total): **Optimization advisor** (read-only: power plan, free space, uptime, pending restart, SSD TRIM, startup load, memory, hibernation file, page file; says which button fixes each tip), Power plan: Balanced / High performance, Analyze drive C:, Re-TRIM SSD, Clear Delivery Optimization cache, Remove old crash dumps (only MEMORY.DMP and C:\Windows\Minidump\*.dmp; sizes printed) and Memory and page file status. Still no registry edits, no service changes and nothing that touches Defender, the firewall or Windows Update settings. 4 new tests (255 in total).

## 1.7.0 - 4 December 2026 (Scripts and Wi-Fi)

- **Scripts page** (sidebar, Tools): 32 one-click tools from a fixed catalog (`Engine\Scripts.ps1`), grouped as Repair Windows (SFC, DISM scan/repair/analyze/cleanup, online disk scan, restore point), Everyday fixes (flush DNS, restart Explorer, rebuild icon cache, reset Store cache, Defender definitions + quick scan), Health reports (disk health and wear, battery, energy, crash history, errors of the last 7 days, activation), Inventory and analysis (system info, top processes, startup programs, non-Microsoft tasks, stopped services, drivers, listening ports, hosts/proxy, winget upgrades list, programs CSV) and Network fixes. Each button is marked `!` (changes something, confirmation with the exact command first) and/or `A` (needs administrator rights: one UAC prompt, separate console, output also saved in `Logs\Scripts`). Hover shows the description, the command and the last run. A filter box hides non-matching buttons. The dashboard passes only a catalog id to `Run-Script.ps1`; no typed text reaches a command line. A test fails if the catalog contains anything that touches Defender settings, the firewall, Windows Update, services or the registry.
- **Wi-Fi page** (sidebar, Tools): *Current connection* (signal, band, channel, speeds, security and a one-sentence verdict), *Nearby networks* with channel crowding and the quietest channel per band, *Connection quality* (30 pings to the router and 1.1.1.1: delay, jitter, loss; DNS timing; verdict says whether the problem is Wi-Fi or beyond; each run is logged to `Logs\Network\WifiHistory.csv`), *Saved networks* with a security audit (open + auto-connect, WEP, TKIP, old WPA), *Devices on my network* (ping sweep of the own subnet only, at most 254 addresses, no port scanning), **Show password...** and **Forget network...** for a selected saved network (confirmed; the password is shown only in a window and never logged), and the network fixes. Parsers accept English and Swedish `netsh` labels and fall back to value shapes. Windows 11 blocks `netsh wlan` until Location services are on: the page says so and has a **Location settings** button.
- Handbook sections *Scripts* and *Wi-Fi and network*; F1 works on both pages. 28 new tests (251 in total).
- **Not done:** a live signal graph (the quality test and history file cover trends for now) and a Wi-Fi speed test (the app stays offline-first).
- Version number in code corrected to 1.7.0 (it still said 1.6.0 after the 1.6.1 changes).

## 1.6.1 - 4 December 2026 (environment check, fixes)

- **Check environment** (Dev tools, read-only): finds tools that are installed but invisible, second copies and drift. Python installed by uv but not on PATH (the cause of an AI assistant saying Python was missing, and a second global Python being installed), a global Python next to the uv one, the Windows Store python shortcut, duplicate and missing user PATH entries, node/git/uv found in several places, and the folder variables (UV_CACHE_DIR and others) differing from the plan. Each finding says what to do. It installs and changes nothing. New Engine\EnvCheck.ps1 and Engine\Check-Environment.ps1; 9 new tests.
- **What projects depend on** (Projects and Dev tools, read-only): for every project it lists what it needs and what provides it: the Python interpreter of its .venv (uv-managed, global, or Broken when that Python no longer exists), Node.js and the package manager, uv, .NET SDK, Java, Rust, Go, CMake, Docker, Unity editor version, Git, and a Python interpreter pinned in VS Code settings. Status is OK, Note (works, but depends on a global install), Broken or Missing. **Who uses what** shows it the other way round: each dependency with the projects that use it. Includes projects on the registered external drive when it is connected and verified (labelled [External] or [Archived]); offline, only this PC is listed and the log says so. Reads project files only and runs no tool. New Engine\Dependencies.ps1 and Engine\List-Dependencies.ps1; 9 new tests.
- **Check before you change.** Apps page: a **Used by** column and, for the selected program, the list of projects that use it (matched by install folder, or by version for python.org installs, or by whole-word name). **Uninstall** now puts a WARNING with the affected projects into its confirmation (it refreshes a day-old scan of this PC first). The ID is matched to installed programs by product name; when it cannot be matched the dialog says the check was not done.
- **Results are remembered.** The environment check and dependency map are saved in Logs\Checks and reloaded after a restart. Home shows broken or missing dependencies, projects on a global Python, environment warnings and a stale scan. The automatic storage check refreshes both (external drive only for full checks).
- **Copy environment brief for AI** (Settings and Dev tools): copies facts read from this PC at that moment (where uv-managed Python really is, that plain python is off PATH on purpose, the global Python to leave alone, tool paths, folder variables, what each project uses) followed by the standing rules. 15 new tests (211 in total).
- **Delete project** (Projects page, toolbar): removes a whole project from this PC with its own .venv, node_modules and Git history. Preview first: sizes, whether a backup exists, Git work that exists only here, credential-like files, and the shared tools that stay (global Python, Node, uv) with who else uses them. Then a typed project name. Goes to the **Recycle Bin** by default; tick the box for permanent deletion. Refused while a program uses the folder; the Recycle Bin is refused when links are inside (permanent removes links without touching targets). Git work needs a separate acknowledgement. Only direct project folders under C: roots; every delete is logged in Logs\Projects\Deleted.log. New Engine\ProjectDelete.ps1; 10 new tests (221 in total).
- **Uninstall the selected program.** On the Apps page, select a program in the Installed list and click Uninstall; no winget ID needed. (Typing an ID still works: the last thing you touched, the list or the ID box, is what Uninstall uses.) The confirmation names the program and warns which projects use it. It runs winget uninstall --name <exact name> --exact through Install-Tracked.ps1 (new -Name option, uninstall only, validated characters), tracked like other installs. Store apps are refused (use Windows Settings), and a single component of a Python installation is refused with a hint to select the main entry. 3 new tests (223 in total).
- **Dev tools list** now says python.exe is installed by uv (not on PATH on purpose) instead of Not found.
- **AI instructions** (Handbook section 12, Docs\AI-Instructions.md): Python is managed by uv and is not on PATH; use uv run or uv python find, never install it.
- **Fixed:** Install and Uninstall on the Apps page failed with The variable id? cannot be retrieved (a ? right after a variable name in the confirmation text). A test now blocks this pattern.

## 1.6.0 - 3 December 2026 (portable, dev caches, duplicates, health check)

- **Measure dev storage** (Dev tools): read-only sizes of all development caches, SDKs, environments, VS Code extensions and model folders, including default locations outside C:Development. Links are not followed, missing folders are reported as not present, very large or unreadable folders are marked partial. New `EngineDevStorage.ps1`, `EngineDev-Storage.ps1`; 5 new tests (100 total).
- **Clean dev caches** (Dev tools): preview then clean uv, npm, pnpm, pip and NuGet caches through each tool's own official command (allowlist, confirmation, before/after sizes). 6 new tests.
- **System health check** (System page, read-only, no administrator rights): disk health, Defender and firewall, virus-definition age, last Windows update, pending restart, time since restart and startup programs. Anything it cannot read is reported as Unavailable, never as OK. 2 new tests.
- **Find duplicate files** (Clean up page): finds identical files of 1 MB or more in Downloads, Documents, Pictures, Videos, Music and Desktop (size, then first 64 KB, then full SHA-256; hard links and links ignored; system and program folders refused). After you review the biggest groups it moves extra copies to the **Recycle Bin**, always keeping the oldest copy, re-verifying every file first. 6 new tests (117 total).
- **Portable by default:** new `DevRoot` setting (default `<system drive>\Development`) drives project roots, environment-variable paths, audit cache locations, cleanup roots and the dev reports. The built-in Seagate label is gone: an unregistered external drive is never assumed to be yours. 3 new tests (109 total).
- **Sharing:** `New-SharePackage.ps1` builds a zip of code and docs only (no logs, archives, settings, history, `.git` or launcher exe). The recipient unzips it into `%LOCALAPPDATA%\SystemManagement\App`, runs `Launch Dashboard.cmd` (or builds the exe, see README) and registers their own external drive in Settings if they have one.
- **Automatic storage check** (Settings): a daily or weekly quick check of C: through Windows Task Scheduler (no service, no admin rights, runs only while you are signed in). It keeps the newest checks with the normal retention rules, warns when a drive has under 15% or 30 GB free (settings `AlertFreePercent`, `AlertFreeGB`), shows a notification only when something needs attention, and adds the result to Home. **Turn off** removes the task. 5 new tests (122 total), including a real task registered and removed in a test folder.
- **First-run setup** for new installs: a short window asks for the development folder, an optional external drive letter, theme, advanced pages, a first storage check and (unticked by default) the automatic weekly check. Skipping is remembered. Existing installs are never asked. **Settings, Run setup again** reopens it. Test hooks: `Smoke-Dashboard.ps1 -FreshInstall`.
- **Duplicate finder choices:** pick the folders to search (add your own; system folders are refused) and the smallest file size (1, 10 or 100 MB), then choose which copy stays: oldest, newest, shortest path, or the copy inside a folder you pick. Content is still re-verified before every move. 6 new tests (134 total). Test hook: `PCC_SMOKE_DIALOG_DIR` captures dialogs in the smoke test.
- **Find leftovers** (Apps page, report only): lists top-level folders in Program Files, AppData and ProgramData that no installed program accounts for, each with its evidence. **High** = an earlier inventory listed a program with that name that is gone now. **Medium** = no match, 5 MB or more, untouched for 180+ days. Windows, driver and hardware-vendor folders are never listed. The engine contains no delete code (a test checks this). 7 new tests (141 total).
- **Update and Uninstall on the Packages page.** Preview first (what, exact command, folder, warnings), then confirmation (uninstall: type the package name). The tool that owns the package does the work (uv, pipx, pnpm or npm); the app never deletes package files itself. The result is verified by re-reading the folder: Succeeded, Unchanged or Failed, never "done" just because the tool exited 0. Safeguards: only direct dependencies of a Node project; stops when package.json or the lockfile has uncommitted Git changes; for uv/pipx tools only the tool itself; no VS Code, cache, interpreter, pip --user or conda actions. New `Engine\PackageActions.ps1`, `Engine\Package-Action.ps1` (the worker rebuilds and re-validates the command itself); the inventory (`Packages.ps1`) is still read-only and still tested for it. 11 new tests with fake tools (177 in total).
- **Packages page, more:** **Who uses it** (every project or tool with the selected package and its version); **Status** and a *Several versions only* view flag packages installed at several versions and which copy is older, using only versions found on this PC (no network); Python packages are now also read from pipx, `pip --user` and conda environments; **Measure size** (on demand, links not followed, partial sizes marked `>=`); and an optional **Check online** button for one package (confirmation first, sends only the name to pypi.org or registry.npmjs.org). The online code is in its own file; a test checks that `Packages.ps1` has no network, delete or package-tool commands. 10 new tests (166 in total).
- **Packages page** (sidebar, Your PC): one searchable list of everything installed for coding on this PC: Python packages in each project's `.venv`, Node packages in each `node_modules` (and global npm), uv tools and Python versions, VS Code extensions and NuGet packages. Read-only: it reads the folders the tools leave behind and never runs pip, npm or uv, so it is fast and cannot change anything (a test checks the source for this). Filter by name or project, by ecosystem and by place; Open folder; Copy list. Finds grouped projects one folder below a project. 6 new tests.
- **Fixed:** the app's new JSON result lists could appear as a single row in Windows PowerShell 5.1 (found while building Packages). All of them now read through `ConvertFrom-JsonArray`; 2 new tests (156 in total).
- **AI instructions:** Handbook section 12 is rewritten as a complete standing-instructions block for AI coding agents (places, tools, no global installs, programs through winget and the Apps page, README, safety) with a table of why each rule matters. The same text is in `Docs\AI-Instructions.md`, and **Settings, Copy AI instructions** copies it to the clipboard with your development folder filled in. 3 new tests (148 total); one checks the file and the handbook never drift apart.
- **Full automatic checks:** the schedule dialog now offers Quick (C: only) or Full (all connected drives). The settings card shows which one is on. 1 new test (145 total).
- **Dev storage report is now a table** on the Dev tools page (largest first) and also covers WSL distributions, Docker Desktop data and Unity editors when present. 3 new tests (144 total).
- **Fixed (found by a fresh-install test): a new install on a PC without the data folders showed "Local management workspace unavailable" and blocked start-up.** The app now creates its empty data folders. 6 new tests (128 total).

## 1.5.0 - 3 December 2026 (simpler and more powerful)

### Simpler
- **Everyday pages only, by default.** The sidebar now has three groups: Overview (Home), Your PC (Storage, Clean up, Projects, Apps) and Help and settings. History, Developer, Dev tools, System and Activity are advanced pages, hidden until **Show advanced pages** is switched on (sidebar footer or Settings). The choice is remembered.
- **Status banner on Home** with one plain sentence (*Your PC is in good shape* / *A few things are worth a look* / *Something needs your attention*) and a single button for the best next step.
- **Plain wording** throughout: storage checks instead of audits and snapshots, *Last two checks*, *Earlier check* / *Later check*, *Search* and *Details* for apps, messages that say what to do next.
- **Free-space warnings fit the disk:** amber under 20% or 60 GB free, red under 10% or 25 GB free (was a fixed 150 / 50 GB).
- **Apps** page lists your programs, hides Windows built-in packages (GUID-named system entries), has a name filter, and a new **Search** button that finds winget package IDs by name.
- **Projects** buttons are grouped under *Selected project* and *External drive*.

### More powerful
- **Browse folders** (Storage page): a size-sorted folder explorer built from the latest storage check. Double-click to drill down, **Up** to go back, a bar for each folder's share of its parent, **Open in Explorer**. Replaces the flat list where every nested folder appeared separately.
- **Clean up junk files:** finds the current user's temporary files older than 2 days and the Recycle Bin, shows both sizes in a confirmation window, then cleans. Files in use are skipped, links are never followed, the Recycle Bin is emptied only if ticked. Available from Home and the Clean up page.
- **Tidy old storage checks** (Settings): keeps the 10 newest checks, the first one and named ones; removes the rest after confirmation (each check is about 8 MB). Closes the "audit retention" item of the roadmap.
- The folder data of a storage check (60,000+ rows) is parsed once, in about 0.2 s, by a small compiled helper, and shared by Home and Storage. (A first pure-PowerShell version took 2-4 s and was replaced after measuring.)

### Fixed
- Closing the app was blocked while the elevated Windows-optimization console was open, even though the app cannot cancel it. It now only blocks for tasks it can cancel.
- The app list was re-read from the registry and the Store on every refresh (including after every task). It is now read when the Apps page is opened.
- Toolbar labels, text boxes and drop-downs were misaligned against the buttons.
- A full check that silently covered only C: when the external drive was offline is now described as *Full check (all drives)*, and the drives it covered are shown in the check's name.

### Visual
- Sidebar section headings, a status banner with state icon, folder share bars, tidier toolbars, friendlier empty states. Both themes.

### Tests
- 95 automated tests (was 75): folder index, storage-check retention (including baseline and link safety), junk clean-up (age limit, read-only files, locked files, junction safety, allowed folder), grid sorting by hidden numeric value. The UI smoke test now also checks folder browsing, the banner, simple/advanced mode and the Apps filter.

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
