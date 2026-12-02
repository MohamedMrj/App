# PC management handbook

Personal reference • Windows 11 • PC Control Center 1.2.0 • 2 December 2026

Your setup is intended to make storage predictable, not to eliminate every Windows-managed file. Use this handbook whenever installing an application, creating a project, reclaiming space, or checking where files went. Keep it on C: so it is available without the external drive. The dashboard instructions describe the last version we built and inspected, not any subsequent changes Claude may make.

## 01 · Quick reference — what should I use?

| I want to… | Use this first |
|---|---|
| Install a desktop application | PC Control Center → Software → Package details → Install |
| Find the Winget ID | `winget search "application name"` |
| Uninstall a desktop application | Software → Package ID → Uninstall |
| Update one application | `winget upgrade --id Git.Git --exact --source winget` (example) |
| Install a Python library | In its project: `uv add requests` |
| Install a JavaScript library | In its project: `pnpm.cmd add axios` |
| Restore an existing project | Use its original lockfile and package manager |
| Install an independent Python command-line tool | `uv tool install ruff` (only when needed) |
| Install a VS Code extension | Extensions panel or `code --install-extension ms-python.python` |
| See where storage went | Overview → Run storage audit; Audit history → Compare folders |
| Remove unused project dependencies | Cleanup → Preview selected; verify before Delete selected |
| Investigate uninstalled application leftovers | BCUninstaller / WizTree; review manually |
| Save an inactive project | Copy to external drive; verify, then optionally remove local copy |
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

Launch the desktop shortcut **PC Control Center - Local**. The installed v1.2.0 application lives at `%LOCALAPPDATA%\SystemManagement\PC-Control-Center-v1.2.0`. Open the parent folder from Explorer with `%LOCALAPPDATA%\SystemManagement`. The dashboard uses native Windows Forms and PowerShell engines; there is no resident service or automatic cleanup.

### Overview

| Button | What it does |
|---|---|
| Refresh dashboard | Refreshes drive usage and reloads available reports/inventories; not a new disk scan |
| Run storage audit | Scans C: and the recognized Seagate D: if present; writes a new report |
| Open latest report | Opens the most recent completed HTML report in your browser |
| Development folder | Opens C:\Development |
| Management logs | Opens local operation logs |
| Import old D: history | Copies historical records from D: to C: without deleting originals |
| Create desktop shortcut | Creates or replaces a shortcut after approval |

Run an audit before and after a major installation or cleanup. Wait for the worker result in Activity. A completed scan can still have inaccessible folders or skipped links. D: offline is normal.

### Storage & reports

Select an **Audit snapshot**. The newest completed audit is listed first; the name contains its date/time and any saved label. Use **Run audit**, **Open HTML**, or **Open report folder**. The View menu provides Largest folders, Largest files, Cache locations, Folder changes, Application changes, Installed applications, Scan issues and Drive history. Use Filter to search paths and names.

Example: to find Python-related usage, choose Cache locations or Largest folders and filter `Python` or `Development`. For old installers, use Largest files and filter `.zip`, `.exe`, or `.msi`. A large file is not necessarily unnecessary.

### Audit history

Choose **From** and **To** completed snapshots. Click **Compare drives**, **Compare folders** or **Compare apps**. **Baseline to latest** chooses the oldest completed baseline and the newest; **Previous to latest** compares the last two. **All audit runs** shows completed and incomplete runs. Set the label for the To snapshot and click **Save label**; **Clear label** removes the custom name.

Label the final setup snapshot `Clean PC - Development Setup Complete`. Keep the initial baseline too. Drive deltas are net changes; parent/child folder totals overlap, and hard links may inflate logical sizes. A missing observation or offline drive is not evidence that files were deleted.

### Software

Enter a Winget package ID in **Package ID**. Click **Package details**, verify publisher and package, then **Install** or **Uninstall**. Optional install folder is a request to the installer, not a guarantee. Leave it blank normally; clear it before uninstalling. **Installed inventory** shows registered applications, **Winget list** displays Winget's list in Activity, and **Install history** opens before/after records.

The current version tracks install/uninstall only, not upgrades or manually executed installers. It does not silently accept agreements. If a package requires interactive input and fails in the dashboard, use the normal terminal or official installer and audit before/after.

### Cleanup

First run a fresh audit. Click **Refresh candidates**, select one candidate, and use **Open selected folder** and **Preview selected**. Only use **Delete selected** after closing related applications, confirming lockfiles, and backing up any unique data. It permanently deletes the selected directory, bypassing the Recycle Bin. **Cleanup history** shows recorded actions.

The engine recognizes selected `node_modules`, `.venv` and Unity `Library` directories in approved project roots. It rejects missing dependency definitions, unsafe links, and certain nested paths. pnpm trees commonly contain junctions; refusal is intentional. Do not bypass these safeguards. Cache locations are review-only. It does not detect every leftover or safely clean arbitrary AppData.

### Development

**Verify paths** checks the eight configured variables. **Set offline-safe C: paths** backs up prior user values and restores known C: paths, without moving existing files. **Open configuration**, **Open caches**, **Open active SSD projects** open their local locations. **Open projects** points at the old external D: project root and is optional. **WSL status** runs inspection commands; it does not install a distro.

### Projects

**Refresh projects** lists direct children of the configured project roots on available drives. The Markers column shows recognized project files; AuditGiB is from the last scan, not live. Select a row and click **Open selected** or **Open in VS Code**. **New local folder** creates an empty named folder under C:\Development\ActiveProjects. It does not initialize a framework or Git.

**Restore locked dependencies** supports `uv.lock` + `pyproject.toml` via `uv sync --locked`, or `package-lock.json` + `package.json` via `npm ci` on C: only. npm ci replaces node_modules. The v1.2.0 button does NOT yet support pnpm lockfiles, so use the terminal workflow in section 06. Only restore trusted projects, because package/build scripts can execute code. Nested projects may not appear in the list.

### Dev tools

**Refresh tools** displays known executables found on PATH. **uv Python versions**, **uv tools**, **npm global packages**, **npm locations**, and **VS Code extensions** inspect their respective tools; results appear in Activity. Restart the dashboard after installing tools or updating PATH. A generic `python.exe` not found on PATH does not mean your verified `python3.12` or uv-managed Python is broken.

### System and Activity

System provides Windows shortcuts: **Installed apps**, **Storage settings**, **Windows Update**, **Startup apps**. **Preview optimization** and **Apply optimization** open an elevated console. Do not reapply optimization routinely; it was already performed. Review output and keep restore-point safeguards. **Optimization logs** opens `%LOCALAPPDATA%\WindowsOptimization`. **Portable apps folder** still points at D: in v1.2.0; use C:\Software\Portable yourself for offline utilities. **Original baseline inventory** opens imported records; **Dashboard files** opens the installed source folder.

Activity displays worker output; **Open task logs** opens the raw records, and **Back to overview** returns to the main screen. If a job fails, read its real error and check the recorded result. Never assume a missing exit code means success. The earlier XML/exit-code false failure was fixed and your offline test succeeded; other buttons are not all independently runtime-tested.

### Log locations and backup

| Under `%LOCALAPPDATA%\SystemManagement` | Contents |
|---|---|
| `Logs\Audits` | Dated audit folders, HTML, JSON/CSV snapshots, scan issues and completion metadata |
| `Logs\Installations` | Requests, before/after inventories, storage deltas and exit results |
| `Logs\Cleanup` | Cleanup requests and results |
| `Logs\Dashboard` | Worker output and configuration backup records |
| `Configuration`, `Inventory` | Storage configuration and original inventory |

Future versions: Claude is responsible for adding automatic archiving, duplicate hash detection, leftover detection, scheduled local audits and more advanced storage monitoring. Do not look for those as fully implemented buttons in 1.2.0. Keep this handbook with the version number and revise it after upgrades.

## 04 · Install, update or uninstall ordinary applications

### Preferred: tracked installation through the dashboard

Example: installing VLC (optional, not a required installation). Start by searching the official Winget source in a normal terminal:

```powershell
winget search "VLC" --source winget
winget show --id VideoLAN.VLC --exact --source winget
```

Copy the exact ID returned and verify the publisher. Open PC Control Center → Software, enter `VideoLAN.VLC`, click Package details, then Install. Approve only the intended operation. Watch Activity and check Installed inventory afterward. For important software, run a before/after audit as well; the tracker records net storage changes, not all files an installer wrote.

### Terminal alternative

```powershell
winget install --id VideoLAN.VLC --exact --source winget
winget list --id VideoLAN.VLC --exact
```

Optional custom location: only use if the installer supports it; default application directories are usually better. A custom installation path does not control every cache or settings folder.

```powershell
winget install --id VideoLAN.VLC --exact --source winget --location "C:\Software\VLC"
```

Do not run both installation examples. Choose one. For manual tracked use, open the installed version's Engine folder and use the known local script (change version folder only if upgraded):

```powershell
cd "$env:LOCALAPPDATA\SystemManagement\PC-Control-Center-v1.2.0\Engine"
Set-ExecutionPolicy -Scope Process Bypass -Force
.\Install-Tracked.ps1 -Id VideoLAN.VLC
```

This previews. Add `-Apply` and type `install` only when ready. This execution-policy setting applies to the current terminal process; do not lower machine-wide security.

### Update selectively

```powershell
winget upgrade
winget upgrade --id VideoLAN.VLC --exact --source winget
```

The first command lists updates; the second updates the example application. Do not blindly upgrade every app, runtime or SDK if existing projects rely on older versions. Take audits around significant upgrades.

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

`npm ci` replaces existing node_modules and restores from a consistent lockfile. Do not run npm and pnpm installations interchangeably in the same project. For Yarn/Bun projects, follow the repository's existing instructions. Never remove lockfiles simply to solve an installation error. In v1.2.0, restore pnpm projects manually; the dashboard restore button does not support pnpm yet.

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

Automatic archive/restore is planned in Claude's dashboard work, not a feature to rely on in v1.2.0. For now, use a verified manual copy. Close editors, servers, Unity and other applications that might write to the project. Check Git status and push appropriate committed source. Back up local databases, secrets securely, untracked source, assets and other unique files separately.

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

Open Overview → Run storage audit. Compare baseline to latest. Check Largest folders, Largest files, Cache locations, and Compare folders. Investigate the biggest growth first. Use WizTree for detailed disk visualization, especially if the dashboard skips protected folders. Never grant broad ownership of Windows directories just to scan them.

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

Storage Sense should run weekly if you chose our recommended settings, with temporary system cleanup on, recycle bin cleanup after 30 days and Downloads cleanup set to Never. Review settings rather than trusting that they stayed unchanged. Scheduled audits are planned, not confirmed in v1.2.0; use the dashboard manually until Claude implements an opt-in Task Scheduler feature. Avoid endless audit retention; keep the baseline and meaningful snapshots, and review older reports before deleting them.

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

Copy these standing instructions into new project prompts or your agent's project rules. They apply to your personal PC, not your employer's systems:

```text
Use C:\Development\ActiveProjects for active projects.
D: is optional and may be disconnected at any time outside active operations.
Use uv for new Python projects, with a project-local .venv and uv.lock.
Use pnpm for new JavaScript/TypeScript projects, with pnpm-lock.yaml.
Preserve the existing package manager in existing repositories.
Use configured local C: caches and SDKs. Do not redirect AppData or Program Files.
Do not install global packages, SDKs, runtimes, system services or extensions without approval.
Explain each new tool's purpose, storage locations and removal procedure.
Keep dependency definitions, lockfiles and source under Git.
Never commit secrets, local databases containing sensitive data, or generated dependency folders.
Do not run destructive cleanup or move data without approval and verified backups.
Inspect and document actual paths rather than assuming an installer follows a requested path.
For PC Control Center: preserve existing history, offline operation, safety checks and the working version.
```

## 13 · Reference links and version notes

This handbook is based on your verified PowerShell outputs, the original storage report and the inspected PC Control Center v1.2.0 archive. Your successful offline test was reported in conversation. It is not a live system inventory and the guide has not executed commands on your PC. Installation options and later Claude features can change. Run the relevant tool's `--help` and inspect official documentation if commands differ.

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
