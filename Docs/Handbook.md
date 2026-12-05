# PC management handbook

Personal reference • Windows 11 • PC Control Center 1.9.0 • 2 December 2026

Your setup is intended to make storage predictable, not to eliminate every Windows-managed file. Use this handbook whenever installing an application, creating a project, reclaiming space, or checking where files went. Keep it on C: so it is available without the external drive. This handbook ships with PC Control Center (`App\Docs\Handbook.md`) and is shown in its **Help** tab; it is updated together with the application, so the button guide always matches the installed version. Press **F1** on any dashboard tab to open the matching section.

## 01 · Quick reference — what should I use?

| I want to… | Use this first |
|---|---|
| Install a desktop application | PC Control Center → Software → Package details → Install |
| Find the Winget ID | `winget search "application name"` |
| Uninstall a desktop application | Apps → App name or ID → Uninstall |
| Update one application | `winget upgrade --id Git.Git --exact --source winget` (example) |
| Install a Python library | In its project: `uv add requests` |
| Install a JavaScript library | In its project: `pnpm.cmd add axios` |
| Restore an existing project | Use its original lockfile and package manager |
| Install an independent Python command-line tool | `uv tool install ruff` (only when needed) |
| Install a VS Code extension | Extensions panel or `code --install-extension ms-python.python` |
| See where storage went | Home → Check storage now; History → Compare folders |
| Remove unused project dependencies | Cleanup → Preview selected; verify before Delete selected |
| Investigate uninstalled application leftovers | BCUninstaller / WizTree; review manually |
| See which projects use storage | Projects → Scan projects (sizes, dependencies, Git state) |
| Save an inactive project | Projects → Archive to external drive... (verified); later Remove local copy... |
| Bring an archived project back | Projects → Show: Archives → Copy / restore to C:... |
| Check startup apps | System → Startup apps; use Autoruns for advanced inspection |

**Five rules:** Keep active work on C:. Use project-local dependencies. Use official installers. Audit before and after major changes. Never delete unknown system files just because they are large.

Commands below are for PowerShell 5.1 or 7 unless otherwise specified. Copy only the commands, not the prompt (`PS C:\…>`). Replace examples such as `MyProject` and `OWNER/REPOSITORY` with your own names. Use a normal user terminal; approve UAC only when an operation genuinely requires it. Do not run project commands from `C:\Windows\System32`.

## 02 · Your storage map

Your internal 1 TB Crucial NVMe SSD has about 930.52 GiB of usable space. Your 2 TB Seagate USB drive has about 1,863 GiB. Both reported Healthy during setup; that is not a full diagnostic. The first audit measured 59.03 GiB used on C: and 132.28 GiB on D:. Those are historical values, not today's free space. Use the dashboard for current measurements.

| Path | Purpose |
|---|---|
| `C:\Windows`, `C:\Program Files`, `C:\Program Files (x86)` | Windows and normal installed applications; managed by Windows/installers |
| `C:\Development\ActiveProjects` | Active source code and project-local environments |
| `C:\Development\SDKs\Python` | uv-managed Python interpreters |
| `C:\Development\Caches\uv` | Shared Python package/build cache |
| `C:\Development\Caches\pip` | pip cache if used |
| `C:\Development\Caches\npm` | npm cache and npm logs |
| `C:\Development\Caches\pnpm\v11` | Observed pnpm store; version subfolder may change |
| `C:\Development\Caches\nuget` | NuGet package directory when used |
| `C:\Development\Caches\gradle` | Gradle user home, including settings and caches |
| `C:\Development\Environments\uv-tools` | Standalone Python tool environments |
| `C:\Development\Environments\npm-global` | Global npm packages and launchers |
| `C:\Development\AIModels\HuggingFace` | Hugging Face model/cache home when used |
| `C:\Software\Portable` | Portable management utilities |
| `C:\Downloads\Temporary` | Brave download staging if configured |
| `C:\Downloads\Installers`, `Archives`, `Documents` | Organized downloads |
| `C:\Games` or default Steam library | Games; check Steam Settings → Storage for the actual location |
| `%LOCALAPPDATA%\SystemManagement` | Dashboard, configuration, reports and logs |
| `D:\Development\ArchivedProjects` | Optional inactive projects |
| `D:\Development\Datasets`, `Assets`, `AIModels` | Optional bulk data |
| `D:\Personal`, `D:\Backups` | Personal storage and backup copies |
| `D:\SystemManagement` | Old dashboard and historical data; retain until verified |

D: is optional. Do not place new active runtimes, caches, virtual machines, or the working dashboard there. Close applications using D: and wait for copies/audits to finish before safely ejecting. Never assume a different device assigned D: is your Seagate.

AppData, ProgramData, Windows Installer, DriverStore and other Windows-managed paths still exist. They are not a failure of this setup. Some applications store data wherever their vendors choose; inventory and monitor instead of redirecting every system directory.

### Confirm your live development configuration

```powershell
$names = @('UV_CACHE_DIR','UV_PYTHON_INSTALL_DIR','UV_TOOL_DIR',
    'PIP_CACHE_DIR','NPM_CONFIG_CACHE','NUGET_PACKAGES',
    'GRADLE_USER_HOME','HF_HOME')
$results = foreach ($name in $names) {
    $p = [Environment]::GetEnvironmentVariable($name,'User')
    [PSCustomObject]@{Name=$name; Configured=$p; Active=[Environment]::GetEnvironmentVariable($name); Exists=($p -and (Test-Path -LiteralPath $p))}
}
$results | Format-Table -AutoSize
```

All eight should resolve to C:\Development, with matching active and configured values. If not, use Development → Set offline-safe C: paths in the dashboard, then restart terminals, VS Code and the dashboard. This does not migrate files. Sign out/in if paths remain stale.

## 03 · PC Control Center: complete button guide

Launch it with the desktop shortcut **PC Control Center - Local**. Since 1.4.1 it opens the current version, through `PC Control Center.exe`, without a black terminal window. The application lives at `%LOCALAPPDATA%\SystemManagement\App` (a Git repository). **Settings → Create desktop shortcut** repairs or recreates the shortcut. If the dashboard ever fails to start, the launcher shows an error message instead of nothing. The previous version stays untouched at `%LOCALAPPDATA%\SystemManagement\PC-Control-Center-v1.2.0` as a fallback; start it with `Launch Dashboard.cmd` in that folder. Both versions share the same `Logs`, `Configuration` and `Inventory` folders. The dashboard uses native Windows Forms and PowerShell engines; there is no resident service or automatic cleanup.

### Finding your way around

The **sidebar** on the left opens each page. It shows the everyday pages by default, in three groups: **Overview** (Home), **Your PC** (Storage, Clean up, Projects, Apps, Packages), **Tools** (Scripts, Wi-Fi, Startup) and **Help and settings** (Help, Settings). The pages for power users (History, Developer, Dev tools, System and Activity) are hidden until you click **Show advanced pages** at the bottom of the sidebar (or tick the same option in Settings). The choice is remembered. Activity is always reachable from **Show details** in the status bar. Each page shows its title and a one-line explanation at the top, with **Refresh** and **Help (F1)** on the right. **Dark mode** / **Light mode** at the bottom of the sidebar switches the theme. Your choice is remembered.

The **status bar** at the bottom shows what is happening. While an operation runs, it shows a moving progress bar, the latest step (for example *Copied 500 of 2000 files*), **Show details** (opens Activity) and **Cancel**. When it finishes, it shows *Done* (green), *Failed* (red) or *Cancelled*. If something fails while you are on another page, a message asks whether to show the details: failures are never silent.

**Back.** When you move from one page to another, a **← Back to <page>** button appears next to the page title. It returns you to the page you came from, exactly as you left it (scroll position, filter text and the selected row stay). Press it again to go further back. **Alt+Left** and the back button on your mouse do the same. Back skips pages that are hidden because advanced pages are off. When a tool switches you to Activity, Activity offers **Back to <the page you started it from>**.

Buttons in the accent colour are the main action of a page. Red buttons delete something and always ask first.

**Icons and cards.** Every button has an icon that hints at what it does (refresh, search, folder, trash, password, speed, Wi-Fi). Pages with many tools (Scripts, Wi-Fi, Dev tools, System) show them as **cards**: an icon, a plain name, a one-line explanation and small chips. **Safe** means it only reads, **Changes** means it asks first, **Admin** means Windows asks for permission once, and **Opens Settings** or **Opens folder** means it just opens a Windows page or a folder. A card with a blue outline is the page's main action; hover a card (or Tab to it and press Enter) to run it. On pages that also show a list, the cards are compact (icon and name; hover for the explanation), and red means it deletes or removes something. Cards grey out while another task is running.

### Home

Home is your dashboard. Nothing on it changes your PC.

| Part | What it shows |
|---|---|
| Status banner (top) | One plain sentence about your PC (*Your PC is in good shape*, *A few things are worth a look*, *Something needs your attention*) and one button for the best next step |
| Free space on C: | Free space now. Green = healthy, amber = under 20% or 60 GB free, red = under 10% or 25 GB free |
| External drive | Whether the registered Seagate is connected, and its free space. *Not set up* means: register it in Settings |
| Projects | Number of projects from the last project scan, total size, and how many have uncommitted or unpushed Git work |
| Last storage check | How long ago the last storage check ran, and how much C: grew or shrank since the one before |
| Drives | Ring charts of used space on C: and D: (grey "Offline" when D: is disconnected: offline never means empty) |
| Used space over time | Used GB on each drive, one point per storage check |
| What uses space on C: | The largest top-level folders from the latest storage check. Sizes are file sizes; Windows hard links can make system folders look larger than the disk space they use |
| Needs your attention | Low space, an old or missing storage check, an unregistered drive, unsaved Git work, inactive projects, rebuildable dependencies, unfinished archives. Each has a button that takes you to the right page |
| What would you like to do? | **Check storage now** (quick C: check, about a minute), **Clean up junk files** (finds temporary files and the Recycle Bin, then asks), **See what uses space**, **Manage projects**, **Install or remove apps** |

Run a storage check before and after a major installation or cleanup. A completed check can still list unreadable folders (normal for protected system folders). D: offline is normal.

**Setup window** (first start, or Settings, **Run setup again**): choose your development folder, an optional external drive letter (it is only used after you register that exact device), light or dark, whether to show advanced pages, and whether to run a first storage check and the automatic weekly check. Nothing is installed.

**Automatic storage check** (Settings page) runs a quick read-only check of C: daily or weekly through Windows Task Scheduler. **Set up...** asks for the frequency, day, time and how thorough: Quick (C: only) or Full (all connected drives, slower). It runs only while you are signed in, keeps your newest checks (the same rules as **Tidy old storage checks**) and shows a notification only if a drive has under 15% or 30 GB free. Home lists the result under **Needs your attention**. **Run check now** tests it, and **Turn off** removes the scheduled task.

### Settings

| Button | What it does |
|---|---|
| Register connected drive | Records the connected D: volume's identity (volume GUID + serial number). Afterwards any other device that receives D: is treated as offline. Required before archiving. If Home says the Seagate is connected under another letter, assign D: in Disk Management: the application never trusts a different letter |
| Open archive folder | Opens D:\Development\ArchivedProjects |
| Show advanced pages | Shows or hides History, Developer, Dev tools, System and Activity in the sidebar |
| Light / Dark | Chooses the theme |
| Create desktop shortcut | Creates or replaces a shortcut after approval |
| Import old D: history | Copies historical records from D:\SystemManagement to C: without deleting originals |
| Run self-test | Runs the application's automated tests (temporary folders only; never touches your data or D:). The result appears in Activity |
| Tidy old storage checks | Every storage check is about 8 MB. This keeps your 10 newest checks, the very first one (the baseline) and any you gave a name, and removes the rest after you confirm. Unfinished checks older than a day are removed too. Only stored scan results are deleted; no file on your PC is touched |
| Copy AI instructions | Copies the standing rules for AI coding assistants (handbook section 12) to the clipboard, with your development folder filled in |
| Open logs / Open configuration | Opens those local folders |

### Storage & reports

(Sidebar: **Storage**.) **Check storage now** scans C: only (about a minute). **Full check (all drives)** also scans the external drive when it is connected, which is slow on a USB HDD. **Results from** chooses which storage check you are looking at: the newest is listed first, with its date/time and any name you gave it. **Open report** opens the saved HTML report.

**Browse folders** (the default view) works like a folder explorer sorted by size. It starts at C: and lists the biggest folders first, each with its size and a bar showing its share of the folder you are in. **Double-click a folder** to look inside, and click **Up** to go back. **Open in Explorer** opens the selected folder in Windows. The line *(files directly in this folder)* is the space used by files that sit in that folder itself rather than in a subfolder. The numbers come from the chosen storage check, not from the live disk, so they can be a little out of date until you check again.

The **Show** menu also provides Largest folders, Largest files, Cache locations, Folder changes, Application changes, Installed applications, Scan issues and Drive history. Use Filter to search folder names or paths.

Example: to find Python-related usage, choose Cache locations or Largest folders and filter `Python` or `Development`. For old installers, use Largest files and filter `.zip`, `.exe`, or `.msi`. A large file is not necessarily unnecessary.

### Audit history

(Sidebar: **History**, an advanced page.) Choose an **Earlier check** and a **Later check**. Click **Compare drives**, **Compare folders** or **Compare apps**. **First vs latest** chooses the oldest finished check and the newest; **Last two checks** compares the two most recent. **List all checks** shows finished and unfinished checks. Type a name for the later check and click **Save name**; **Clear name** removes it.

Label the final setup snapshot `Clean PC - Development Setup Complete`. Keep the initial baseline too. Drive deltas are net changes; parent/child folder totals overlap, and hard links may inflate logical sizes. A missing observation or offline drive is not evidence that files were deleted.

### Software

(Sidebar: **Apps**.) Type part of an app's name in **App name or ID** and click **Search** to see matching Winget packages and their IDs in Activity. Put the exact ID (for example `Git.Git`) in the box, click **Details**, verify publisher and package, then **Install** or **Uninstall**. **Update app** updates the app whose ID is in the box to its newest version (it asks first, and says so if there is no update). The install folder is a request to the installer, not a guarantee. Leave it blank normally; clear it before uninstalling. **Install history** opens the before/after records.

**Apps that insist on an install folder.** A few packages (Battle.net is one) will not install without a folder, and winget answers with code 0x8A15005F. The app handles this: if you left *Install folder (optional)* empty and the package asks for one, it creates `C:\Software\Apps\<package id>` and retries once (the confirmation window tells you this first). To choose your own place, type or Browse to a folder before clicking Install; then nothing is retried. If an install fails for any other reason, the Activity page now says in plain words what happened and what to do, with the winget code in hex at the end.

**Installed on this PC** lists your programs (and Microsoft Store apps). Windows built-in apps and system packages are hidden to keep the list readable; tick **Include Windows built-in apps** to see them. **Filter** searches by name. The list is read when you open the page and after each operation.

**Find leftovers** (Apps page) is a report. It lists folders in Program Files, AppData and ProgramData that no installed program accounts for, with the reason: *High* means an earlier inventory listed a program with that name that is no longer installed; *Medium* means nothing matches, the folder is 5 MB or more and nothing in it changed for 180+ days. The tool never deletes anything. Look inside a folder before you remove it yourself: it may hold saved games, settings or licences. Windows and hardware-vendor folders are never listed.

The app tracks installs, uninstalls and updates (each one has a before/after record under **Install history**), not manually executed installers. Installs do not silently accept agreements; an update you confirmed accepts the package agreements of the programs you chose, and the confirmation window shows that exact command. If a package requires interactive input and fails in the dashboard, use the normal terminal or official installer and audit before/after.

### Cleanup
**Find duplicate files** first asks which folders to search (your Downloads, Documents, Pictures, Videos, Music and Desktop are ticked; **Add folder...** adds more) and ignores files smaller than 1, 10 or 100 MB. Searching changes nothing. The result lists the biggest groups and the space you could free. Then you choose which copy stays in every group: the oldest, the newest, the one with the shortest path, or the one inside a folder you pick (the oldest if a group has none there). If you confirm, the extra copies go to the **Recycle Bin** (you can restore them). Each file is compared again just before it is moved; anything that changed is left alone. System folders are never scanned.

(Sidebar: **Clean up**.) The page has two parts.

**Everyday junk.** Click **Find junk files**. A read-only scan measures the temporary files in your own Temp folder that are older than 2 days, and the Recycle Bin. A window shows both sizes and what will happen, and nothing is deleted until you click **Clean up**. Files that a program is still using are skipped, never forced. Your documents, pictures, downloads and desktop are never touched. Temporary files do not go to the Recycle Bin. The Recycle Bin is emptied only if you tick *Also empty the Recycle Bin*, which cannot be undone. A record of each clean-up is kept in `Logs\Cleanup`. Only the current user's Temp folder is ever cleaned; Windows' own system temp folder is not touched.

**Project folders that can be rebuilt.** The top of this part shows how much space the rebuildable dependency folders take (**You could free up to**), and a chart of the largest ones. First run a fresh storage check. Click **Refresh list**, select one folder, and use **Open selected folder** and **Preview selected**. Only use **Delete selected** after closing related applications, confirming lockfiles, and backing up any unique data. It permanently deletes the selected directory, bypassing the Recycle Bin. **History** shows recorded actions.

The engine recognizes selected `node_modules`, `.venv` and Unity `Library` directories in approved project roots. It rejects missing dependency definitions, unsafe links, and certain nested paths. pnpm trees commonly contain junctions; refusal is intentional. Do not bypass these safeguards. Cache locations are review-only. It does not detect every leftover or safely clean arbitrary AppData.

### Packages

(Sidebar: **Packages**.) One list of the libraries and tools installed for coding on this PC, whoever installed them (you, a script or an AI assistant). Looking is read-only: the scan only reads the folders the tools leave behind, runs no package tool, and works even if a tool is missing. Changing a package is a separate, deliberate step (**Update** and **Uninstall**, below).

| Where it looks | What you see |
|---|---|
| Each project under your projects folder (and one folder below it) | Python packages in `.venv`, Node packages in `node_modules` (the project's own dependencies; for pnpm, the top level) |
| uv tools | Python tools installed with `uv tool`, each in its own environment |
| uv Python versions | The interpreters uv downloaded |
| Global npm packages | Both the configured folder and npm's default |
| VS Code extensions | Every installed extension and version |
| NuGet | Downloaded .NET packages, with versions |
| pipx | Python apps installed with pipx (`.local\pipx\venvs`, `PIPX_HOME`), one environment each |
| pip --user | Packages installed with `pip install --user` (`%APPDATA%\Python\Python3xx\site-packages`) |
| conda and similar | Miniconda, Anaconda, Miniforge and Mambaforge, base and named environments. Only packages that have a pip-style record are listed |

**Scan packages** reads everything (about a second) and remembers the result. **Filter** searches package and project names. **Type** and the second drop-down narrow the list by ecosystem and by place: *Project*, *Global*, *Tool* (uv or pipx), *User* (pip --user), *Environment* (conda), *Editor*, *Cache* or *Interpreter*. The third drop-down switches to **Several versions only**. **Open folder** opens the selected package's location, and **Copy list** puts the shown rows on the clipboard to paste into a chat or a spreadsheet.

**Who uses it** lists every project or tool that has the selected package, with its version. **Status** flags a package that is installed at several versions: *Older: newest on this PC is 2.32.0* or *Newest of 3 versions*. This compares only versions already found on this PC, so it works offline and never asks the internet; caches and interpreters are not compared because they keep several versions on purpose. **Check online (optional)** is the only button that uses the network: after you confirm, it sends just the package name to pypi.org or registry.npmjs.org (Python and Node only) and tells you the newest published version. It never installs or updates anything.

**Measure size** measures the selected package in every place it is installed, on demand, so the scan stays fast. Links are not followed. A size starting with *>=* is a lower bound (the folder was very large, or a Python package's library files could not be located). *Link* means a pnpm link into the shared store, whose files are stored once for all projects.

**Update** and **Uninstall** change the selected package through the tool that owns it. You always get a preview first: what will happen, the exact command, the folder it runs in and warnings. Uninstall also asks you to type the package name. The app never deletes package files itself; the tool does, and afterwards the app re-reads the folder and tells you what really happened: *Succeeded*, *Unchanged* (already newest) or *Failed* (a tool that says "done" while the package is still there counts as failed). The list is then refreshed.

| Package | What runs |
|---|---|
| Python in a project `.venv` | `uv pip install --upgrade` / `uv pip uninstall` for that environment only. The project's own dependency list is not edited, so edit it too if the change should last |
| uv tool or pipx app | `uv tool upgrade` / `uv tool uninstall`, or `pipx upgrade` / `pipx uninstall`, for the whole tool (select the row named like the tool) |
| Node in a project | `pnpm update` / `pnpm remove` (pnpm-lock.yaml) or `npm update` / `npm uninstall` (package-lock.json), only for packages listed in package.json. This edits package.json and the lockfile, so it stops if those have uncommitted changes in Git |
| Global npm | `npm update -g` / `npm uninstall -g` (npm and corepack themselves are excluded) |

Not offered: VS Code extensions (use VS Code), caches (use Clean dev caches), Python versions, pip --user, conda and system Python (the right Python cannot be determined safely), and packages that only exist because another package needs them. Update uses the internet through the tool, so it only happens after you confirm.

A *Cache* entry is a downloaded copy kept by a package manager. It is not necessarily used by any project. To free that space use **Dev tools, Clean dev caches**. To remove a project's packages, use **Clean up** (rebuildable folders) or delete the project's `.venv` or `node_modules` yourself: the lockfile rebuilds them.

### Scripts

(Sidebar: **Tools, Scripts**.) Ready-made tools as buttons, in groups. Every card runs one fixed command from a built-in list; the app never builds a command from text you type. Hover a card to see what it does, the exact command and when it last ran. **Filter** hides cards that do not match. Click a card to run it (a confirmation appears first for anything marked Changes or Admin).

| Chip on the card | Meaning |
|---|---|
| **Safe** (green) | Only reads information. Reports open in the results window |
| **Changes** (amber) | Changes something on your PC. A confirmation shows the description and the exact command first |
| **Admin** (blue) | Needs administrator rights. After you confirm, Windows asks for permission (one UAC prompt) and the script runs hidden. Its output streams into **Activity** and the finished result opens in a results window; nothing appears in a terminal |

Every script runs in the background like any other task: the output appears in Activity while it runs, and **when it finishes a results window shows the full output** (with **Copy text**). Scripts that make an HTML report (battery, energy, Wi-Fi history) show the report itself inside that window; **Show text output** switches to the text. The status bar shows the result. The groups:

| Group | Buttons |
|---|---|
| Repair Windows (`A`) | Check system files (SFC), Scan Windows image (DISM), Repair Windows image (DISM), Scan disk C: (online), Analyze component store size, Clean up component store, Create restore point |
| Optimize | Optimization advisor (read-only: lists what is worth doing and which button does it), Power plan: Balanced, Power plan: High performance, Analyze drive C:, Re-TRIM SSD (A), Clear Delivery Optimization cache (A), Remove old crash dumps (A, only MEMORY.DMP and Minidump\*.dmp), Memory and page file status |
| Everyday fixes | Flush DNS cache, Restart Explorer, Rebuild icon and thumbnail cache, Reset Microsoft Store cache, Update virus definitions + quick scan |
| Health reports | Disk health and wear, Battery report, Energy and sleep diagnostics (`A`), Crash and blue-screen history, Errors from the last 7 days, Windows activation status |
| Inventory and analysis | Full system information, Top processes, Startup programs, Non-Microsoft scheduled tasks, Automatic services that are stopped, Drivers, Listening ports and their programs, Hosts file and proxy check, Programs with updates (winget; tick programs in the result to update them), Export installed programs to CSV |
| Network fixes | Renew IP address, Restart Wi-Fi adapter, Reset network stack, Wi-Fi history report (also on the Wi-Fi page), plus Flush DNS from Everyday fixes |

What the list deliberately does not contain: anything that turns off Defender or the firewall, edits the registry, clears the Windows Update folder or stops services. A test fails if such commands appear in the catalog. Run **Create restore point** before the repair buttons marked `!` if you want a safety net. SFC and DISM can take 5 to 20 minutes; the console stays open until they finish.

### Wi-Fi and network

(Sidebar: **Tools, Wi-Fi**.) The buttons in the first row only read; none of them changes a setting.

| Button | What you get |
|---|---|
| Current connection | Network, band, channel, signal, speeds, security, and one plain sentence such as *Fair signal (45%) ... channel 6 is crowded; channel 11 is quieter* |
| Nearby networks | Every access point in range with signal, band, channel and security, plus the quietest channel per band. 2.4 GHz channels overlap, so neighbours on channels next to yours count too |
| Connection quality | 30 pings to your router and to 1.1.1.1 (delay, jitter, loss) and three DNS lookups. If the router is fine but the internet is not, the verdict says the problem is beyond your Wi-Fi. Each test adds one line to the signal history file |
| Saved networks | Every saved network with its security. Open networks that connect automatically, WEP and TKIP are flagged. Passwords are not read |
| Devices on my network | A ping sweep of your own subnet (never larger than 254 addresses), with MAC address, name and which one is the router. There is no port scanning, and nothing outside your subnet is touched |
| Start live signal | A graph of your signal strength, updated every 2 seconds, with band, channel, speed and the average, lowest and number of drops over the last 3 minutes. Walk around with a laptop to find weak spots. It samples only while this page is open; click **Stop live signal** to end it |
| Speed test... | Download (about 25 MB), upload (about 8 MB) and latency against Cloudflare's public speed-test service. It asks first: Cloudflare sees your IP address and it uses data on a metered connection. Shows your Wi-Fi link speed beside the result, because the internet speed is also limited by your provider plan |
| Location settings | Opens the Windows page you need (see below) |

**Selected saved network:** after *Saved networks*, select a row and use **Show password...** (asks first; the password appears only in a window and is never logged) or **Forget network...** (type the network name to confirm). **Fixes** (Flush DNS, Renew IP, Restart Wi-Fi adapter, Reset network stack, Wi-Fi history report) are the same confirmed scripts as on the Scripts page; some need administrator rights. **Signal history file** opens the CSV of past quality tests.

Windows 11 hides the network name, access point and security from `netsh` until **Location services** (and *Let apps access your location* and *Let desktop apps access your location*) are on. While they are off, **Current connection** and **Start live signal** still work from the Wi-Fi API with the basics (signal strength in % and dBm, band, channel, link speed); the page says which details are hidden. Nearby networks and the Saved networks audit need Location. A PC without a Wi-Fi adapter reports that no adapter was found. Windows translates the output of its Wi-Fi commands; the app understands English and Swedish labels and otherwise recognises values by their shape.

### Startup programs

(Sidebar: **Tools, Startup**.) Every program that starts with Windows: your sign-in entries, all-users entries (registry and the Startup folders) and 32-bit entries, with status, publisher and the command. **Turn off selected** and **Turn on selected** work like the Startup tab of Task Manager: they set a flag that tells Windows to skip the entry at sign-in. Nothing is deleted, so **Turn on** always undoes it. A confirmation shows what the entry runs. Entries marked *Needs admin* apply to all users: Windows asks for administrator permission and the result appears in a results window. The list is read when you open the page; **Refresh list** reads it again. Programs that start in other ways (services, scheduled tasks) are not listed here: see Scripts, *Non-Microsoft scheduled tasks* and *Automatic services that are stopped*.

### Development

**Projects, Delete project...** removes a whole project (folder, .venv, node_modules, Git history) from this PC. It shows a preview first, including shared tools that stay and Git work that exists only here, then asks you to type the project name. Default is the Recycle Bin (restorable); tick the box for permanent deletion. It refuses while VS Code, a terminal or a server uses the folder. To delete a project that is already archived, use Remove local copy instead (it verifies the archive first).

**Apps, Uninstall:** select a program in the Installed list and click **Uninstall**, or type a winget ID. The confirmation names the program and lists the projects that use it.

**Apps, Used by and Uninstall warning:** the Apps list has a Used by column, and selecting a program shows which projects use it. Uninstall lists the affected projects in its confirmation. The results are remembered between sessions and shown on Home. **Settings or Dev tools, Copy environment brief for AI** copies the real paths and what each project uses, plus your rules, for an AI assistant.

**Projects, What projects depend on** (read-only) shows, for each project, what it needs and what provides it: the Python its .venv was built from (uv-managed, global, or Broken if that Python is gone), Node.js and its package manager, uv, .NET, Java, Rust, Go, Docker, Unity editor, Git. **Who uses what** (Dev tools) reverses it: every dependency with the projects that use it. Use it before uninstalling or upgrading a program. It reads project files only and never runs a tool.

**Dev tools, Check environment** (read-only) looks for tools that are installed but cannot be found (for example Python installed by uv, which is deliberately not on PATH), second copies of Python, the Windows Store python shortcut, duplicate or dead PATH entries and folder variables that no longer match the plan. Each row says what to do. It never changes anything.

**Dev tools → Measure dev storage** (read-only) measures the size of every known development location: active projects, uv/pip/npm/pnpm/NuGet/Gradle caches, uv Python versions, uv tools, global npm packages, VS Code extensions and Hugging Face models, plus the default Windows locations those tools use when not redirected. It also includes WSL distributions, Docker Desktop data and Unity editors when they exist. The result appears as a table, largest first (Refresh tools brings back the tool list). Links are never followed. Missing folders say *Not present* (not zero). Use it to spot data that ended up outside C:Development. It never deletes anything.
**Dev tools, Clean dev caches** previews, then cleans, the package caches of uv, npm, pnpm, pip and NuGet using each tool's own official command (`uv cache clean`, `npm cache clean --force`, `pnpm store prune`, `pip cache purge`, `dotnet nuget locals all --clear`). Only tools that are installed and caches of at least 1 MB are offered. The preview shows each cache, its size and the exact command. After you confirm, the tool does the work; the app never deletes cache files itself and never touches projects. Caches are rebuilt on demand, at the cost of a re-download.


**Verify paths** checks the eight configured variables. **Set offline-safe C: paths** backs up prior user values and restores known C: paths, without moving existing files. **Open configuration**, **Open caches**, **Open active SSD projects** open their local locations. **Open projects** points at the old external D: project root and is optional. **WSL status** runs inspection commands; it does not install a distro.

### Projects

(Sidebar: **Projects**.) The top of the page shows the total project size, rebuildable dependencies and a chart of where each project's space goes (source, dependencies, Git history). The Project Manager lists every direct child folder of `C:\Development\ActiveProjects` (Location **Active (C:)**), and, when the registered drive is connected, of `D:\Development\Projects` (**External**) and `D:\Development\ArchivedProjects` (**Archived (external)**). When D: is offline, external projects stay listed from the last scan, greyed and marked *Drive offline (last scan)*. An offline drive never makes a project look deleted.

| Button | What it does |
|---|---|
| Scan projects | Read-only. Measures each project and records type (Python, Node.js with npm/pnpm/yarn, .NET, Java, Unity with editor version, Rust, Go, CMake), Git branch and state (changed, untracked, unpushed, stashes, no upstream), and size split into source, dependencies/generated folders and Git history. Results are cached in `Logs\Projects\ProjectIndex.json` |
| Open folder / Open in VS Code | Opens the selected project |
| Details | Shows the full breakdown: each dependency folder and its size, credential/database-like files, links, long paths, last activity |
| New local folder | Creates an empty named folder under C:\Development\ActiveProjects (no framework, no Git) |
| Restore dependencies | Runs the project's own locked restore: `uv sync --locked` (uv.lock), `pnpm install --frozen-lockfile` (pnpm-lock.yaml) or `npm ci` (package-lock.json). C: projects only. Package scripts can execute code: trusted projects only |
| Archive to external drive... | Two steps. First a read-only **preflight** shows what will be copied and every warning (uncommitted work, unpushed commits, no remote, credential files, excluded dependencies). Then, after you confirm, every file is copied to a staging folder on D: while computing SHA-256, re-read and verified, and the folder is renamed into `D:\Development\ArchivedProjects`. **The project on C: is not modified** |
| Remove local copy... | Only for a *Verified* archive. You must type the project name. Re-verifies the whole archive, renames the C: folder (this fails if any program is using it), re-hashes every local file against the archive, then deletes the local copy permanently. Any difference: the folder is renamed back and nothing is deleted |
| Copy / restore to C:... | From **Show: Archives**: restores an archive to C:\Development\ActiveProjects, verified against its manifest. From **Show: Projects** with an External project selected: copies it to C: with SHA-256 verification. Existing folders are never overwritten, and the D: copy is always kept |
| Verify archive | Read-only full SHA-256 check of an archive against its manifest |

**Show: Archives** lists every archive record. Records are kept on C: (`%LOCALAPPDATA%\SystemManagement\Archives`), with a copy beside the archive in `D:\Development\ArchivedProjects\.pcc-manifests`, so archives are visible even when D: is disconnected. Status *Interrupted* means an archive did not finish: it is not usable, and its `.pcc-staging-…` folder on D: can be inspected and deleted manually.

Archiving can optionally **leave out regeneratable dependency folders** (node_modules, .venv, Unity Library), but only when the project has a lockfile. pnpm projects normally need this, because their node_modules contain links, which are never archived. These folders are not in the archive; after restoring, use **Restore dependencies**.

Before **Remove local copy**, close VS Code, terminals, dev servers and Unity for that project. For the strongest guarantee, safely eject and reconnect the Seagate after archiving, so verification reads the archive from the disk rather than the Windows cache. Not copied: NTFS permissions, alternate data streams, folder timestamps. EFS-encrypted files would be stored decrypted on D:.

### Dev tools

**Refresh tools** displays known executables found on PATH. **uv Python versions**, **uv tools**, **npm global packages**, **npm locations**, and **VS Code extensions** inspect their respective tools; results appear in Activity. Restart the dashboard after installing tools or updating PATH. A generic `python.exe` not found on PATH does not mean your verified `python3.12` or uv-managed Python is broken.

### Results and automatic tidy-up

Every result (a search, package details, a health check, a Wi-Fi test, a script run, an install) opens as a **friendly page**: a coloured verdict on top, tables, cards with the facts, orange warnings, red blockers and OK / Warning / Failed chips. Details that a tool prints on indented lines under a fact stay with that fact: in *Full system information*, for example, the processors and hotfixes appear as a list and each network card with its connection name and IP addresses, all inside the same card. The same page appears on **Activity** when a run finishes; while it runs you see the live text log (the latest 220 lines). The page always uses the whole output. **Show text output** (or **Show raw text output** on the page) gives the plain text back, and **Copy text** copies it.

**Acting on a result.** Some results let you act on them straight away, with buttons at the bottom of the results window:

| Result | What you can do |
|---|---|
| Programs with updates (Scripts) | Tick programs in the list, then **Update selected**, or **Update all**. **Open Apps page** |
| Health check (System) | Buttons for what needs a look: **Open Windows Update**, **Open Windows Security**, **Scan disk C:...** (asks first), **Open Startup page** |
| Find leftovers (Apps) | Select a folder, then **Open folder** or **Copy path**. Nothing is ever deleted from here |
| Startup programs (Scripts) | **Open Startup page** (turn programs off or on there), **Windows startup settings** |
| Automatic services that are stopped, Non-Microsoft scheduled tasks, Drivers | **Open Services**, **Open Task Scheduler**, **Open Device Manager**: they only open the Windows tool |
| Disk health, Crash history, Errors from the last 7 days | **Open Reliability Monitor**, **Open Event Viewer** |

Orange buttons change something. They close the window, show exactly what will run and ask you first. Grey buttons only open something. A list with tick boxes works with the mouse or the keyboard (arrow keys and Space). The counter shows how many rows are ticked, and a button that needs a selection stays grey until you tick something. Change buttons are also grey while another task runs. After you close the window, **Actions for this result...** on the Activity page opens it again.

**Updating programs.** *Programs with updates* ticks the ordinary updates for you. Some rows are not ticked and are skipped by **Update all**, with a note that says why: programs whose installed version winget cannot read (*Unknown*, for example Battle.net) and launchers that update themselves (Steam, Battle.net, Epic and similar), which normally update when you open them; programs that winget wants chosen on their own; and pinned programs, which you chose to keep at their version (these cannot be ticked at all). When you click Update, the app:

1. reads the update list again and skips any program that no longer has an update (nothing runs for it);
2. updates the programs **one at a time** with `winget upgrade --id <ID> --exact --source winget --accept-package-agreements --accept-source-agreements` (never "update everything" in one go), so one failure cannot hide the others;
3. reads each program's installed version back and shows a summary: Program, Before, After and Result. *Succeeded* means the new version is installed. *Unchanged* means winget finished but the version did not move. *Restart needed* means Windows must restart to finish. *Unverified* means the version cannot be read. *Failed* comes with the reason in plain words (for example "the program is running: close it and try again"). *Refused* means nothing was run.

An installer may open its own window or a Windows permission prompt (UAC). Close the program you are updating first if you can. Every update is recorded under **Install history**, like installs.

The app removes old logs and reports by itself, when it starts and after every task. It keeps the **newest 10 of each kind** (task logs, install records, clean-up runs, path backups, each script's reports and run history, storage checks). Storage checks also keep your very first check (the baseline for comparisons) and any you gave a name. Settings, caches, the project index and archives are never touched.

### System and Activity
**Health check** (System page) is read-only and needs no administrator rights. It reports disk health, Microsoft Defender and firewall state, how old the virus definitions are, when Windows last updated, whether a restart is pending, time since restart and the programs that start with Windows. Each line is OK, Warning or Attention; anything the app cannot read says Unavailable (never OK).

System provides Windows shortcuts: **Installed apps**, **Storage settings**, **Windows Update**, **Startup apps**. **Preview optimization** and **Apply optimization** run with administrator rights (one Windows prompt) and show their result in a results window. Do not reapply optimization routinely; it was already performed. Review output and keep restore-point safeguards. **Optimization logs** opens `%LOCALAPPDATA%\WindowsOptimization`. **Portable apps folder** opens C:\Software\Portable (it pointed at D: in v1.2.0). **Original baseline inventory** opens imported records; **Dashboard files** opens the installed source folder.

Activity displays worker output; **Open task logs** opens the raw records, and **Back to <page>** returns to the page you started the task from (Home if you started it from Activity). **Actions for this result...** reopens the buttons of the last result, when it has any. **Cancel operation** stops the running task and every program it started, after confirmation; the result is reported as *CANCELLED*, never as success. A cancelled audit stays *Incomplete* and is never used as a baseline. Cancelling an archive leaves C: untouched. If a job fails, read its real error and check the recorded result. Never assume a missing exit code means success. Automated tests cover the worker's success/failure/cancel handling (see TESTING.md); other buttons are not all independently runtime-tested.

### Help

The **Help** tab shows this handbook. Search filters sections that contain every word typed, and highlights them. **Commands in this section** lists each command block; **Copy command** copies it to the clipboard. Nothing is ever run automatically: read a command and replace example names before pasting it into a terminal. **F1** on any tab opens the matching section.

### Log locations and backup

| Under `%LOCALAPPDATA%\SystemManagement` | Contents |
|---|---|
| `Logs\Audits` | Dated audit folders, HTML, JSON/CSV snapshots, scan issues and completion metadata |
| `Logs\Installations` | Requests, before/after inventories, storage deltas and exit results |
| `Logs\Cleanup` | Cleanup requests and results |
| `Logs\Dashboard` | Worker output and configuration backup records |
| `Logs\Projects` | Project scan cache (ProjectIndex.json) |
| `Archives` | One record per project archive: Manifest.json and Files.tsv (every file's size, time and SHA-256). Keep these: they are what makes verification and restore possible |
| `Configuration`, `Inventory` | Storage configuration (including Settings.json with the registered drive) and original inventory |
| `App` | The application itself (Git repository). `PC-Control-Center-v1.2.0` is the untouched previous version |

Not yet implemented (see `App\ROADMAP.md`): full development package manager and full scheduled scans. Dev storage, cache clean-up, duplicate finder, health check, automatic quick checks and the report-only leftover finder exist since 1.6.0.

## 04 · Install, update or uninstall ordinary applications

### Preferred: tracked installation through the dashboard

Example: installing VLC (optional, not a required installation). Start by searching the official Winget source in a normal terminal:

```powershell
winget search "VLC" --source winget
winget show --id VideoLAN.VLC --exact --source winget
```

Copy the exact ID returned and verify the publisher. Open PC Control Center → Apps, enter `VideoLAN.VLC`, click Details, then Install. Approve only the intended operation. Watch the status bar (Show details opens Activity) and check the Installed on this PC list afterward. For important software, run a before/after audit as well; the tracker records net storage changes, not all files an installer wrote.

### Terminal alternative

```powershell
winget install --id VideoLAN.VLC --exact --source winget
winget list --id VideoLAN.VLC --exact
```

Optional custom location: only use if the installer supports it; default application directories are usually better. A custom installation path does not control every cache or settings folder.

```powershell
winget install --id VideoLAN.VLC --exact --source winget --location "C:\Software\VLC"
```

Do not run both installation examples. Choose one. For manual tracked use, open the installed version's Engine folder and use the known local script:

```powershell
cd "$env:LOCALAPPDATA\SystemManagement\App\Engine"
Set-ExecutionPolicy -Scope Process Bypass -Force
.\Install-Tracked.ps1 -Id VideoLAN.VLC
```

This previews. Add `-Apply` and type `install` only when ready. This execution-policy setting applies to the current terminal process; do not lower machine-wide security.

### Update selectively

```powershell
winget upgrade
winget upgrade --id VideoLAN.VLC --exact --source winget
```

The first command lists updates; the second updates the example application. In PC Control Center, run **Scripts → Programs with updates**, tick the programs and click **Update selected**: it does the same per program, with a confirmation, a record and a version check afterwards. Do not blindly upgrade every app, runtime or SDK if existing projects rely on older versions. Take audits around significant upgrades.

### Uninstall

In Software, enter the ID, clear Optional install folder, and click Uninstall. Alternatively use Settings → Apps → Installed apps, or:

```powershell
winget uninstall --id VideoLAN.VLC --exact --source winget
```

Run a new audit; inspect leftover folders rather than deleting them automatically. BCUninstaller can suggest leftovers, but settings, licenses, saved games, data and shared components may remain intentionally. Back them up before removal. If an app is installed per-user and uninstall fails in an elevated terminal, try a normal terminal (this happened with OneDrive).

### Common package IDs

| Application | ID (verify with search before use) |
|---|---|
| Git | Git.Git |
| Visual Studio Code | Microsoft.VisualStudioCode |
| uv | astral-sh.uv |
| Node.js LTS | OpenJS.NodeJS.LTS |
| GitHub CLI | GitHub.cli |
| PowerShell 7 | Microsoft.PowerShell |
| 7-Zip | 7zip.7zip |
| Steam | Valve.Steam |
| Unity Hub (not initially installed) | Unity.UnityHub |
| Docker Desktop (not initially installed) | Docker.DockerDesktop |

Brave and hardware drivers are already configured. Never install a second copy just to follow this guide. Keep GPU/chipset drivers current using their official vendor sources.

### Portable applications and manual installers

Download from the official publisher. For portable ZIPs, extract to `C:\Software\Portable\ApplicationName`, then launch its executable. Portable does not guarantee no AppData or registry writes. To remove, close it, preserve its settings/data and delete the extracted folder if appropriate. For an MSI/EXE installer not in Winget, take a dashboard audit first, review the installation options, then audit afterward. Keep required installer files in C:\Downloads\Installers or on D: when connected; delete downloads only after verifying they are no longer needed.

## 05 · Python: interpreters, libraries and tools

Verified setup: Python 3.12.16 managed by uv, uv 0.13.12 at setup. Do not install Anaconda or another Python distribution without a concrete need.

### Create a new project

```powershell
cd C:\Development\ActiveProjects
uv init --python 3.12 MyPythonProject
cd MyPythonProject
uv add requests
uv run python -c "import sys, requests; print(sys.executable); print(requests.__file__)"
code .
```

`uv add` records the dependency in pyproject.toml, resolves uv.lock, and creates/syncs the project environment. The interpreter used for execution and installed library should be in `.venv`. Keep pyproject.toml, uv.lock and source code under Git; ignore .venv and build caches.

### Everyday commands (inside the project)

```powershell
uv add pandas
uv add --dev pytest
uv remove pandas
uv run python main.py
uv run pytest
uv tree
uv sync --locked
```

Run `uv add` only for needed libraries. `uv run` may sync the environment automatically. `uv sync --locked` refuses an out-of-date lockfile; resolve intentional dependency changes before syncing. For an existing non-uv Python project, follow its documented manager instead of blindly converting it.

### Existing requirements.txt project (not uv-managed)

```powershell
uv venv --python 3.12
uv pip install -r requirements.txt
.\.venv\Scripts\python.exe main.py
```

Run this only inside a trusted project with the relevant requirements file. Prefer lockfiles or pinned versions for reproducibility. Never run global pip install for project libraries.

### Manage Python versions and standalone tools

```powershell
uv python list --only-installed
uv python dir
uv python find 3.12
uv cache dir
uv tool dir
uv tool list
```

If a project needs another version, check its requirements, then install it deliberately (example: `uv python install 3.13`). Remove a version only after checking no projects/tools depend on it. `uv python uninstall 3.13` is an example of removal, not a recommended action now.

For a standalone command-line tool, `uv tool install ruff` creates its own environment; `uv tool uninstall ruff` removes it. `uvx ruff --version` runs a tool without a permanent tool installation, but may download and cache packages. For project-specific Ruff or pytest use `uv add --dev` instead. `uv python update-shell` and `uv tool update-shell` can register launchers on PATH if needed; reopen your terminal.

### Reclaim Python storage

Close VS Code/debuggers and Python processes for the project. Verify that source, lockfile, Python version and unique data are backed up. Preview the project's .venv in the dashboard and delete only that environment if appropriate; then `uv sync --locked` recreates it. Cache pruning is separate:

```powershell
uv cache dir
uv cache prune
```

Pruning may remove reusable cached data and require downloads again. Avoid clearing the whole cache routinely, particularly for symlink-based environments. Do not delete the SDK directory by hand. Review the audit before and after.

## 06 · JavaScript and TypeScript: Node.js, npm and pnpm

Verified setup: Node.js v26.14.0, npm 11.21.3, pnpm 12.25.1 at setup. The pnpm store and active projects share C:, and the test confirmed hard links. Check `engines`, `packageManager`, `.nvmrc` or the project README for required versions before working on older projects. Do not assume the installed version fits every repo.

### New project

```powershell
cd C:\Development\ActiveProjects
New-Item -ItemType Directory -Path MyJSProject
cd MyJSProject
pnpm.cmd init
pnpm.cmd add axios
pnpm.cmd list
code .
```

For a new React/Vite project, if you actually need that framework:

```powershell
cd C:\Development\ActiveProjects
pnpm.cmd create vite MyReactApp --template react-ts
cd MyReactApp
pnpm.cmd install
pnpm.cmd run dev
```

Review the generator and packages before running; they may download and execute code. Keep package.json and pnpm-lock.yaml; ignore node_modules and generated builds. Use the appropriate scripts in package.json rather than assuming every project has a dev script.

### Project commands

```powershell
pnpm.cmd add axios
pnpm.cmd add -D typescript
pnpm.cmd remove axios
pnpm.cmd install --frozen-lockfile
pnpm.cmd list
pnpm.cmd run
```

For an existing npm repository with package-lock.json, use its existing manager:

```powershell
npm.cmd ci
npm.cmd install axios
npm.cmd uninstall axios
npm.cmd run
```

`npm ci` replaces existing node_modules and restores from a consistent lockfile. Do not run npm and pnpm installations interchangeably in the same project. For Yarn/Bun projects, follow the repository's existing instructions. Never remove lockfiles simply to solve an installation error. From v1.3.0, Projects → Restore dependencies runs `pnpm install --frozen-lockfile` for projects with pnpm-lock.yaml.

### Verify and manage global packages

```powershell
node --version
npm.cmd --version
npm.cmd config get prefix
npm.cmd config get cache
npm.cmd root -g
npm.cmd list -g --depth=0
pnpm.cmd --version
pnpm.cmd store path
```

Expected npm prefix: C:\Development\Environments\npm-global. The only intentional global npm package initially installed was pnpm. Frameworks and project libraries belong in the project. Use a global install only for a trusted, deliberately shared CLI. The `.cmd` suffix avoids PowerShell selecting a blocked `.ps1` launcher. Do not globally allow every package lifecycle script to fix a warning.

### Cleanup JavaScript storage

Close all processes using the project. Verify its lockfile and source, then remove only regeneratable node_modules. Use the dashboard preview when supported; if it rejects a pnpm junction-containing tree, leave it alone or use File Explorer on the specific project folder after verifying its links and contents. Restore with the project's manager. Do not remove the shared store for every project deletion.

```powershell
pnpm.cmd store path
pnpm.cmd store prune
npm.cmd cache verify
```

Store pruning removes unreferenced package data and can cause future redownloads. Hard-linked package files may remain allocated until their last reference is removed; logical folder size does not equal reclaimable disk space. Avoid routine `npm cache clean --force`.

## 07 · VS Code, Git and GitHub

### VS Code

Open projects through Projects → Open in VS Code, or use `code .` from the project directory. Keep extensions in `%USERPROFILE%\.vscode\extensions` and settings in `%APPDATA%\Code\User`. These are known, monitored locations, not uncontrolled leftovers. No extensions were listed during your initial verification.

```powershell
code --list-extensions --show-versions
code --install-extension ms-python.python
code --uninstall-extension ms-python.python
```

Install the example extension only if needed. For Python, open Ctrl+Shift+P → Python: Select Interpreter and select the project's `.venv\Scripts\python.exe`. Install individual extensions from verified publishers. Do not install entire extension packs unnecessarily. Extensions may have their own caches, runtimes and settings.

### Git and GitHub

Git and GitHub CLI authentication have already been verified. GitHub stores your token in the system keyring. Do not share tokens or credentials. Your configured commit email may be visible in commits; a GitHub private noreply email is optional.

```powershell
git --version
git config --global user.name
git config --global user.email
gh auth status
```

For a new project that is not already a repository, create an appropriate `.gitignore` first. Exclude `.venv/`, `node_modules/`, `__pycache__/`, `.env` and other secret or generated files as applicable. Preserve source, dependency manifests, lockfiles, and safe example configurations. Review staged files carefully; `.gitignore` does not remove previously tracked secrets.

```powershell
git init -b main
git status
git add .
git diff --cached --stat
git commit -m "Initial commit"
```

Only commit after reviewing what is staged. To publish a new private repository (this creates a GitHub repository and uploads committed files; check there are no secrets):

```powershell
gh repo create MyProject --private --source=. --remote=origin --push
```

For an existing repository, clone it into the active project directory:

```powershell
cd C:\Development\ActiveProjects
gh repo clone OWNER/REPOSITORY
```

Then use its documented dependency restore command. Daily Git work: `git status`, `git diff`, `git add <file>`, `git commit -m "Describe change"`, `git push`. Never use `git reset --hard` or `git clean -fdx` as storage cleanup. Review remote identity before pushing. If login fails, `gh auth login --hostname github.com --git-protocol https --web` followed by `gh auth setup-git` is the established HTTPS setup.

## 08 · Other development ecosystems — only when needed

### Unity

Install Unity Hub through Software with ID `Unity.UnityHub` after verifying it. Install only the editor version and build modules required by the project. Set an appropriate local editor location through Unity Hub's settings if supported. Keep active Unity projects on C:, especially Kingdoms of Chaos. Preserve Assets (including .meta files), Packages, ProjectSettings, Git history and unique assets. With Unity closed, Library can normally be regenerated; use the dashboard preview and verify backups. Temp, Logs and obj are generated in ordinary projects, but inspect before removal. Uninstall unused editor versions through Hub, not by deleting random Program Files folders.

### WSL and Docker

WSL 3.0.5 is installed; virtualization errors disappeared after preparation. No Linux distro was initially installed, and Docker Desktop was intentionally not installed. Use these inspection commands before adding either:

```powershell
wsl --status
wsl --version
wsl --list --verbose
```

If needed, choose a supported distribution and confirm the current CLI options with `wsl --help`. Example for an explicitly selected local location (run only when needed):

```powershell
wsl --list --online
wsl --install -d Ubuntu-24.04 --location "C:\Development\WSL\Ubuntu"
```

Create the parent folder if needed. Keep active Linux virtual disks on C:. Use the Linux filesystem for Linux-intensive projects rather than constantly accessing Windows paths through /mnt/c. Back up Linux distributions with `wsl --export` before destructive changes; `wsl --unregister` permanently deletes the distro and is not ordinary cache cleanup.

For Docker, install `Docker.DockerDesktop` through the dashboard if a project needs it. In Docker Desktop settings, inspect the disk image location; use a supported local C: location (for example C:\Development\Containers) if configurable. Do not manually move a running virtual disk. Docker uses disk space even when containers stop. Inspect before cleaning:

```powershell
docker system df -v
docker ps -a
docker image ls
docker volume ls
```

Use targeted removal of known unused containers/images or `docker builder prune` after reviewing the prompt. Never blindly run `docker system prune -a --volumes`; volumes can hold real databases. Removing containers/images does not necessarily immediately shrink the underlying virtual disk. Use official Docker/WSL procedures for backup and disk management.

### .NET, Java, Gradle and AI

Install SDKs only when required. For .NET, `dotnet --list-sdks`, `dotnet --list-runtimes`, and `dotnet nuget locals all --list` inspect versions and storage if installed. Your NUGET_PACKAGES variable controls the package directory, not every NuGet cache. Use project manifests and lockfiles when supported. Gradle uses your configured GRADLE_USER_HOME, which also includes settings and potentially credentials; do not delete the whole directory. Maven and additional tools are not currently centralized by this setup. Configure each only when needed.

Hugging Face model/cache data uses your configured HF_HOME when the tool honors it. Models can be very large. Inspect what is downloaded and move inactive model archives to D: only after closing tools and verifying copies. Other AI tools may use different directories; do not assume HF_HOME controls all AI downloads.

## 09 · Archive, restore and back up projects

**Preferred from v1.3.0: the Project Manager** (section 03 → Projects). One-time setup: connect the Seagate and click Settings → **Register connected drive**. Then:

1. Projects → **Scan projects**; select the project (Location *Active (C:)*).
2. **Archive to external drive...** → read the preflight (uncommitted work, unpushed commits, credential files) → confirm. Wait for *SUCCEEDED*: the archive is copied and SHA-256-verified, and C: is unchanged.
3. Optional: safely eject and reconnect the Seagate.
4. Show: **Archives** → select it → **Remove local copy...** → type the project name. The local copy is deleted only after the archive and the local files are re-verified.
5. To bring it back: Show: Archives → **Copy / restore to C:...**, then **Restore dependencies**.

Still close editors, servers, Unity and other applications that might write to the project. Push committed work to its remote. The archive copies `.env` and other credential files as they are, and D: is not encrypted. Keep a second independent copy of irreplaceable files.

The manual procedure below remains valid for anything the application refuses (for example, projects containing links outside dependency folders):

1. Connect the Seagate, verify the label and drive, and create a new destination folder under `D:\Development\ArchivedProjects`.
2. Copy (do not cut) the project from C: to a unique archive destination. For a full Windows copy, use the example below. It excludes junctions; projects that rely on links need extra review. Do not copy actively changing files. Do not use /MIR, /MOVE or /PURGE.
3. Compare counts and sizes, verify important files or hashes, inspect the copy, and test that source/lockfiles/unique data are intact. A successful copy exit status alone is not proof of a complete backup. Preserve a second independent copy of irreplaceable files.
4. Only after verification and your explicit decision, remove the old C: project through Explorer. You may first remove regeneratable dependency folders using the normal cleanup workflow to save space; do not omit unknown directories just because they are large.
5. Restore by copying from D: to a new C: project folder, verify it, and recreate dependencies with the original manager. Keep D: copy until restoration has been verified.

```powershell
# Example paths: replace MyProject with your real project name.
$src = 'C:\Development\ActiveProjects\MyProject'
$dst = 'D:\Development\ArchivedProjects\MyProject-2026-12-02'
if (-not (Test-Path -LiteralPath $src -PathType Container)) { throw 'Source missing' }
$v = Get-Volume -DriveLetter D -ErrorAction Stop
if ($v.FileSystemLabel -ne 'Seagate') { throw 'Check external drive identity' }
if (Test-Path -LiteralPath $dst) { throw 'Choose a new archive destination' }
robocopy $src $dst /E /XJ /SL /R:2 /W:2
if ($LASTEXITCODE -ge 8) { throw 'Copy reported failures; keep source intact' }
```

This copies files, not a complete guarantee of metadata, junction contents or backup integrity. /SL copies symbolic links as links, so review their targets and portability. The volume label check is not a unique identity check; visually verify the Seagate before running. Never delete the source automatically based on this code. For individual important files, `Get-FileHash -Algorithm SHA256 -LiteralPath 'C:\path\file'` and the corresponding D: copy should match.

GitHub is a backup of pushed commits, not all files. Use versioned external backups and a separate independent backup for personal photos or other data that lives exclusively on D:. Disconnect the external drive safely when finished. Do not store plaintext password CSVs; use a password manager or encrypted backup for credentials.

## 10 · Storage cleanup and maintenance

### When C: starts filling up

Open Home → **Check storage now**. Look at **Used space over time** and **What uses space on C:**, then History → compare baseline to latest. Check Largest folders, Largest files, Cache locations, and Compare folders. Investigate the biggest growth first. Use WizTree for detailed disk visualization, especially if the dashboard skips protected folders. Never grant broad ownership of Windows directories just to scan them.

| Free SSD space | Suggested action (planning thresholds, not hard limits) |
|---|---|
| Above 250 GiB | Normal use |
| 150–250 GiB | Review new growth and unused games |
| 50–150 GiB | Prioritize project archive and supported cleanup |
| Below 50 GiB | Reclaim space before large installs/updates |

### Safe places to review

| Category | Method |
|---|---|
| Old installers and downloads | File Explorer; check whether needed first |
| Unused games | Steam → Settings → Storage or Library → Manage → Uninstall |
| Project dependencies | Dashboard preview or project manager's documented cleanup |
| Python cache | `uv cache prune` when useful |
| pnpm shared store | `pnpm.cmd store prune` when useful |
| npm cache | `npm.cmd cache verify` |
| Windows temporary files | Settings → System → Storage → Temporary files; review selections |
| App leftovers | Inspect with BCUninstaller, WizTree or Process Monitor; preserve user data |
| Docker | Inspect with docker system df; targeted cleanup only |

Never manually delete WinSxS, DriverStore, WindowsApps, Windows Installer, whole AppData, ProgramData, pagefile.sys, shared runtimes, or Windows security components. Windows disk cleanup may offer supported cleanup of obsolete updates or drivers; do not remove driver packages blindly. Hibernation is optional: `powercfg /hibernate off` in an elevated terminal disables hibernation and Fast Startup; `powercfg /hibernate on` reverses it. Your initial audit measured 12.446 GiB in hiberfil.sys, but current savings may differ. Leave the system-managed pagefile alone.

### Routine schedule

| When | Action |
|---|---|
| Before a major installation | Audit and label snapshot; inspect publisher and expected requirements |
| After installation or cleanup | Audit; compare; verify application/project still works |
| Weekly | Review free space, folder growth, downloads, startup apps |
| Monthly | Review unused projects, games, SDK versions, extensions and caches; back up history |
| Before disconnecting D: | Finish jobs/copies and safely eject |
| Before a dashboard upgrade | Back up installed version, configuration, labels and reports |

Storage Sense should run weekly if you chose our recommended settings, with temporary system cleanup on, recycle bin cleanup after 30 days and Downloads cleanup set to Never. Review settings rather than trusting that they stayed unchanged. Scheduled checks exist since 1.6.0 (Settings, Automatic storage check); you can also run a check manually from Home. Avoid endless audit retention; keep the baseline and meaningful snapshots, and review older reports before deleting them.

## 11 · Portable tools and troubleshooting

| Utility | What it is useful for | Official download |
|---|---|---|
| WizTree | Locate storage-heavy folders | [diskanalyzer.com](https://diskanalyzer.com/download) |
| BCUninstaller | Review application uninstalls and potential leftovers | [bcuninstaller.com](https://www.bcuninstaller.com/) |
| Autoruns | Inspect startup entries | [Microsoft Sysinternals](https://learn.microsoft.com/en-us/sysinternals/downloads/autoruns) |
| Process Monitor | Observe application file and registry activity | [Microsoft Sysinternals](https://learn.microsoft.com/en-us/sysinternals/downloads/procmon) |

Use portable distributions in C:\Software\Portable where available. In Autoruns, inspect entries and their publishers; don't disable unknown system/driver/security entries. In Process Monitor, filter by the specific process, capture only what is needed and stop capture promptly; logs can grow large and contain sensitive paths. Do not infer ownership of every file solely from a filename or observed write.

| Symptom | What to do |
|---|---|
| Command not recognized | Reopen terminal; check `Get-Command uv` (substitute tool) and PATH. Do not reinstall blindly. |
| PowerShell blocks npm.ps1/pnpm.ps1 | Use npm.cmd/pnpm.cmd. Keep global execution policy intact. |
| Command ends in joined text like Forcecd | Paste one complete command at a time; don't include prompt characters. |
| EmptyPipeElement | Assign foreach output to a variable before piping, as in section 02. |
| D: offline | Expected; active tools and dashboard run on C:. Reconnect only for external work. |
| npm global ENOENT | Verify prefix and directory; expected prefix is now C:\Development\Environments\npm-global. |
| WSL warning about WSL1 | WSL2 is intended. If WSL2 itself fails, inspect virtualization and VirtualMachinePlatform; use admin only for feature changes. |
| Audit has scan issues | Review Storage & reports → Scan issues. Skips are not automatically failures. |
| Audit shows raw CLIXML or blank exit code | Review Activity and raw logs; use the corrected dashboard version. Check completion metadata and genuine errors. |
| Dashboard install fails | Check exact ID, publisher, source, agreement prompts and exit status; run normal interactive Winget if appropriate. |
| Restore point creation blocked | Verify an existing suitable recent restore point before considering any explicit override; never turn off protection routinely. |
| Edge Update / WebView2 remain | Keep these shared runtime/update components even when using Brave. |
| Disk space differs from folder totals | Logical sizes overlap and hard links may duplicate counts; use Get-Volume for actual used/free space. |

Useful read-only checks:

```powershell
Get-Volume | Where-Object DriveLetter | Select-Object DriveLetter,FileSystemLabel,@{Name='FreeGiB';Expression={[math]::Round($_.SizeRemaining/1GB,2)}}
Get-PhysicalDisk | Format-Table FriendlyName,MediaType,BusType,HealthStatus,Size
Get-Command uv,node,npm.cmd,pnpm.cmd,git,gh,code -ErrorAction SilentlyContinue
```

## 12 · Instructions for Claude or any coding agent

Copy these standing instructions into new project prompts, your agent's project rules or its global instructions. They apply to your personal PC, not your employer's systems. In PC Control Center, **Settings, Copy AI instructions** puts this text on the clipboard with `<DevRoot>` already replaced by your development folder.

```text
Follow my PC rules for everything you create or install.

PLACES
- New projects go in <DevRoot>\ActiveProjects\<project-name>. One folder per project.
  Never put a project on the Desktop, in Documents or in a random folder.
- Never depend on my external drive (D:) being connected.

TOOLS
- Python: use uv, with a project-local .venv and a committed uv.lock.
- Python is managed by uv and is deliberately NOT on PATH, so bare python, python3 or py will fail.
  Never conclude Python is missing and never install it. Run uv run <cmd>, uv sync, or find it with
  uv python find. Check uv python list --only-installed (installs live in <DevRoot>\SDKs\Python).
  Only if that list is empty, stop and ask me before running uv python install.
- JavaScript/TypeScript: use pnpm for new projects. Existing repos keep their own package manager.
- Use my existing caches (<DevRoot>\Caches\...). Do not create new cache folders.
- Do NOT install anything globally. No global pip/npm packages, no new SDKs, runtimes,
  services, extensions or system tools, and no changes to PATH or environment variables.
  If you think something global is needed, stop, explain why, and ask me first.
- Do not redirect AppData or Program Files.

PROGRAMS (apps, not libraries)
- Do not run installers yourself. Give me the winget package ID and say why it is needed.
  I install it from PC Control Center (Apps page), so the install is recorded.

BEFORE YOU FINISH
- Commit dependency files and lockfiles (pyproject.toml/uv.lock, package.json/pnpm-lock.yaml).
- Never commit secrets, local databases with sensitive data, or generated dependency folders.
- Add a README with: what it is, how to install and run it, where files and data are stored,
  and how to delete or recreate the environment.
- Tell me the exact folders you created and anything that will grow large
  (models, datasets, caches, node_modules, .venv).
- Inspect and report the real paths an installer used; do not assume it followed a requested path.

SAFETY
- Never delete, overwrite or move my data without asking. Show the plan first.
- Do not run destructive cleanup without my approval and a verified backup.
- For PC Control Center itself: keep history, offline operation, safety checks and the working version.
```

**Why each part matters to PC Control Center**

| Rule | What it makes possible |
|---|---|
| Projects under `<DevRoot>\ActiveProjects` | The Projects page only finds folders there. It then shows size, Git state and inactivity, and can archive, verify and restore them |
| uv, pnpm and committed lockfiles | **Restore dependencies** needs `uv.lock` or `pnpm-lock.yaml`. Clean up removes `.venv` and `node_modules` only when a lockfile proves they can be rebuilt |
| Nothing global, no PATH changes | Global installs spread files into places no project owns, and change your PC outside anything the app manages |
| Programs through winget and the Apps page | **Apps, Install** records a before and after snapshot, so you can see exactly what each install added or left behind |
| README with large items and folders | Feeds **Measure dev storage** and the cache clean-up previews, and tells you how to remove it all later |

**A habit that pairs with it:** run a storage check before a big AI session and another after it. **Compare the last two checks** then shows exactly what the session added.
## 13 · Reference links and version notes

This handbook is based on your verified PowerShell outputs, the original storage report and the inspected PC Control Center v1.2.0 archive; section 03 and 09 were updated for v1.3.0 together with the application. Your successful offline test was reported in conversation. It is not a live system inventory and the guide has not executed commands on your PC. Installation options and later Claude features can change. Run the relevant tool's `--help` and inspect official documentation if commands differ.

- [Microsoft WinGet documentation](https://learn.microsoft.com/en-us/windows/package-manager/winget/)
- [uv project guide](https://docs.astral.sh/uv/guides/projects/) and [locking/syncing](https://docs.astral.sh/uv/concepts/projects/sync/)
- [uv tools](https://docs.astral.sh/uv/guides/tools/) and [cache](https://docs.astral.sh/uv/concepts/cache/)
- [pnpm documentation](https://pnpm.io/) and [store command](https://pnpm.io/cli/store)
- [npm ci](https://docs.npmjs.com/cli/npm-ci/)
- [VS Code command line](https://code.visualstudio.com/docs/configure/command-line)
- [GitHub CLI manual](https://cli.github.com/manual/)
- [WSL commands](https://learn.microsoft.com/en-us/windows/wsl/basic-commands)
- [Docker disk usage](https://docs.docker.com/reference/cli/docker/system/df/)

**End state:** You do not need to install every tool described here. Install only what a real project or task requires. The dashboard should help you identify changes, not encourage endless cleanup.
