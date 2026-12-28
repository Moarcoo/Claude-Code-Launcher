# AGENTS.md

Claude Code Launcher (`ccl`) is a terminal launcher for Claude Code: pick a folder or resume an earlier
session. It is a plain PowerShell 7.2+ module without dependencies. Usage and install steps are in [README.md](README.md).

## Layout

| Path | Role |
| --- | --- |
| `install.cmd` | Double-click entry: makes sure PowerShell 7 exists, then runs `install.ps1` |
| `install.ps1` | Install from a zip or clone: user PATH, then `ccl init` |
| `bin/ccl`, `bin/ccl.cmd` | Shims on the PATH for Git Bash/Unix and for cmd/PowerShell |
| `ccl.ps1` | Script entry: forwards parameters to the module and prints errors as plain text |
| `ClaudeCodeLauncher/` | The module with all logic. This folder is what goes to the PowerShell Gallery |
| `build.ps1` | Runs the tests and creates the zip to share in `dist/` |
| `.github/workflows/publish.yml` | Tests pull requests, and publishes to the PowerShell Gallery when started by hand |
| `tests/ClaudeCodeLauncher.Tests.ps1` | Tests, without Pester |

## Test

```powershell
pwsh -NoProfile -File tests/ClaudeCodeLauncher.Tests.ps1
```

Run this after every change. The tests use a temporary `CLAUDE_CONFIG_DIR`, so they leave real pins and sessions alone.
They do not cover `install.ps1` and `install.cmd`: those change the real user PATH, so do not run them just to test. The
same goes for `ccl init` in a Gallery install.

## Release

Colleagues install from the PowerShell Gallery, not from `main`. The owner of the package releases it:

1. Raise `ModuleVersion` in `ClaudeCodeLauncher/ClaudeCodeLauncher.psd1` and merge it to `main`.
2. Start the **Publish** workflow on `main`: in the Actions tab, or with `gh workflow run publish.yml`. It runs the tests
   and then publishes with the repository secret `PSGALLERY_API_KEY`.

A published version cannot be replaced, only hidden. Agents start the workflow only when the owner asks for that release, and
never ask for the API key.

## Rules

- Never install Claude Code or sign the user in. Only warn, and tell the user how to do it.
- Do not use, suggest or document piping a downloaded script into PowerShell. Microsoft Defender treats that as malware.
- A Gallery install contains only the `ClaudeCodeLauncher/` folder, so the module must not depend on files outside it.
- The update check may never delay the start by more than 1.5 seconds or make it fail.
- A new file that `ccl` or the installer needs goes in the file list in `build.ps1` too, or it is missing from the zip.
- `ccl` takes plain words, not dash parameters: `ccl add`, not `ccl -Add`. A new command goes in three places:
  `Start-ClaudeCodeLauncher`, `Get-HelpText` and the README table.
- Only `Start-ClaudeCodeLauncher` and its alias `ccl` are exported. Tests reach the other functions with `& $module { ... }`.
- `ccl` must never show a stack trace. Throw a message that tells the user what to do; `ccl.ps1` prints it and exits with 1.
- A `claude` command that is missing or broken is an expected state. Check it with `Get-ClaudeStatus` and explain it with
  `Get-ClaudeHelpText`. `init`, `add`, `remove` and `help` must keep working without it.
- The transcripts in `~/.claude/projects` have an undocumented format. Skip what you cannot read, never fail on it, and
  open them with `Open-Transcript`, because a running session keeps its file open.
- Read git's own files for branches and worktrees. Only the check for uncommitted changes runs `git`, in the background
  after the first draw, and the picker never waits for it. What cannot be read stays blank, and nothing on a network share
  is read.
- Keep key handling (`Read-Choice`) and drawing (`Format-Screen`) free of `[Console]` calls, so they stay testable. Only
  `Show-Picker` touches the console.
- Every screen line must be narrower than the terminal; the size tests check this.
- Strict mode is on: check that a property exists before reading an optional one.
- `.cmd` files need CRLF line endings, `bin/ccl` needs LF.
- Session titles and folder names are private: read them locally, never log or send them.
