# Safety

These rules are mandatory. Each one names the mechanism that enforces it.

| Rule | Enforcement |
|---|---|
| Read-only by default | Audit, Scan projects, Preflight, Verify archive and all inspection buttons only read. Their only writes go to their own report/cache files |
| Preview before change | Archive runs a separate preflight, which the user must review before confirming. Cleanup has Preview, and junk clean-up shows its sizes in a confirmation window first. Winget shows the proposed command |
| Explicit confirmation | Every change asks first. Remove local copy additionally requires typing the exact project name |
| Never delete because something is large | Cleanup accepts only marker-verified dependency folders that have lockfiles. Archive removal deletes only content proven identical to a verified archive |
| Junk clean-up is narrow | `Clean-Junk.ps1` accepts only the current user's `Temp` folder (`Test-TempRootAllowed`: leaf named Temp, strictly inside LOCALAPPDATA or the user profile, not a link). It removes only files older than the age limit (default 2 days) by both write and creation time, never follows or removes links, skips files in use instead of forcing them, and empties the Recycle Bin only when explicitly ticked |
| Dev caches use official commands only | `DevCaches.ps1` has a fixed allowlist (uv, npm, pnpm, pip, NuGet). Ids outside it are refused, no user text reaches a command line, the app deletes nothing itself, and the outcome is Failed on any non-zero exit code or timeout. Size before and after is measured, so freed space is reported, not assumed |
| Duplicate removal is recoverable and re-verified | `Duplicates.ps1` never scans system/program folders or whole drives (`Test-DuplicateRootAllowed`), ignores links and hard links, keeps the oldest copy of every group, re-hashes the kept copy and each extra immediately before sending it to the Recycle Bin (never permanent deletion), and leaves any file that changed, vanished or is a link alone |
| Scheduled check is narrow | `Scheduled.ps1` registers one task (`\PCControlCenter\Storage check`) that runs as the current user, limited rights, only while signed in, and only starts `Run-Scheduled.ps1` (quick read-only check, standard retention, free-space look). `Unregister-StorageSchedule` refuses any task outside the `\PCControlCenter` folder. The task is removable from Settings or Task Scheduler |
| Leftover detector cannot delete | `Leftovers.ps1` is report-only: it contains no delete code (a unit test fails if `Remove-Item`, `.Delete(` or similar appear), skips links, protects Windows and hardware-vendor folders, and labels every result with its evidence. Removal, if the owner decides on it, is manual |
| Tidying old storage checks keeps the baseline | `Remove-AuditRuns` removes only folders named `Audit-<date>-<id>` directly inside `Logs\Audits`, never links. The newest 10 finished checks, the oldest finished check and named checks are always kept. Only stored scan results are deleted |
| Never follow links during deletion | `Remove-TreeNoFollow` deletes junctions and symlinks as entries, never their targets. It re-reads attributes before descending, in case a folder was swapped for a link. Cleanup refuses trees with links |
| Canonical paths and approved roots | `Test-PathUnder` (GetFullPath, prefix plus separator), `Assert-ProjectFolder` (direct child of a configured root, not `.pcc-*`), `Assert-NoReparseAncestors` |
| Re-check identity right before deletion | Removal renames the folder first: Windows refuses if anything uses it. It then re-hashes every file against the manifest. On any mismatch it renames the folder back and deletes nothing |
| External drive identity | Archive and restore require the registered volume (GUID + serial + NTFS), checked uncached at each step. A different device that receives D: counts as offline |
| Offline is not deleted | Offline drives are omitted from snapshots (never shown as zero). Projects and archives stay listed from local records |
| Never silently report success | Explicit worker completion marker. Outcomes are Succeeded, Failed, Cancelled or Unverified; a missing exit code is never success. Partial removal is reported with the leftover path |
| Preserve source, uncommitted work, credentials, Git history | Archives copy everything, including `.git`, `.env` and stashes. Preflight warns about uncommitted or unpushed work, missing remotes and credential files. Dependency folders are excluded only when a lockfile exists, and only with consent |
| No overwrite | Copies use `FileMode.CreateNew`. Staging folders are renamed into place only if the target does not exist |
| Package changes | Update/Uninstall on the Packages page: preview and confirmation first, run only through the owning tool (uv, pipx, pnpm, npm) with a command built from a validated name, never deleting files itself, refused when package.json or the lockfile has uncommitted Git changes, and verified afterwards by re-reading the folder |
| Package scripts | Restore dependencies asks first and warns that package scripts execute code. It uses only the project's own lockfile and package manager, on C: only |
| Environment check is report-only | `EnvCheck.ps1` only reads PATH, user variables and Python folders. It never installs, removes or edits anything (a unit test fails if write or process-start commands appear). Fixes are described in words for you to do |
| Dependency map is report-only | `Dependencies.ps1` only reads project files and checks whether paths exist. It runs no tool, writes nothing and deletes nothing (a unit test checks the source) |
| Check-before-change warnings and the AI brief are report-only | The uninstall warning, Used by column, Home items and the AI brief only read stored results and project files, and write one cache file under Logs\Checks. They never block, install, remove or edit anything; the confirmation still decides |
| Delete project is previewed, named and recoverable | `ProjectDelete.ps1`: only a direct project folder under an approved C: root (`Assert-ProjectFolder`); preview first; the exact project name must be typed; the Recycle Bin is the default; the in-use check renames the folder first (Windows refuses if anything uses it); permanent deletion uses `Remove-TreeNoFollow` (links removed as links, never followed); Git work that exists only on this PC needs a separate acknowledgement; nothing outside the folder is touched, shared tools are listed and kept; each delete is logged (a test fails if the engine uses Remove-Item or recursive deletes of its own) |
| Scripts are a fixed catalog | `Scripts.ps1` is the only source of commands for the Scripts page. The UI passes an exact id (`Get-ScriptById` is case-sensitive); unknown ids are refused; administrator scripts refuse to run unelevated and ask for UAC only for that one script. Every `Changes` or `A` script shows its description and exact command and needs confirmation. A test fails if the catalog contains Defender-setting, firewall, Windows Update, service, registry-write or `Invoke-Expression` code |
| Wi-Fi analysis is read-only | `Wifi.ps1` and `Wifi-Action.ps1` only read `netsh` output, ping and look up DNS. The sweep is limited to the PC's own subnet (at most a /24, never loopback or link-local) and never scans ports (a test checks the source). Saved passwords are read only after a confirmation, shown in a window and never logged; forgetting a network needs the network name typed and accepts only names that exist as saved profiles |
| Git is read-only | `GIT_OPTIONAL_LOCKS=0` (no index refresh writes), `core.fsmonitor=false` (repository config cannot launch a helper), ownership protection left on |
| No security weakening | Never touches Defender, firewall or updates. The execution-policy bypass applies to the dashboard's own processes only |
| Administrator rights only when needed | Only Optimize-Windows (separate elevated console) and winget installers' own UAC prompts |

## Known limitations

- Archives do not copy NTFS ACLs, alternate data streams or folder timestamps. EFS-encrypted files are stored decrypted on D:. D: itself is not encrypted.
- Verification after copying may be served from the Windows file cache. Writes are write-through and flushed, but for the strongest guarantee, safely eject and reconnect the drive before **Remove local copy**.
- Windows long paths are disabled on this PC, so paths of 248+ characters block archiving. Preflight reports this up front.
- Names ending in a dot or space cannot be handled with normal Windows paths. They block archiving (rename them first).
- Removal of the local copy is permanent; the verified archive is the backup. Keep a second, independent copy of irreplaceable data.
- Cancelling during the delete phase of **Remove local copy** leaves a partly deleted `.pcc-deleting-*` folder. The archive is unaffected.
- Project sizes are logical bytes. pnpm hard links can be counted more than once.
