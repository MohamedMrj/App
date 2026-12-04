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
