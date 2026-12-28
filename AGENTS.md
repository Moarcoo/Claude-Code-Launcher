# AGENTS.md

`ccl` is a terminal launcher for Claude Code: pick a pinned repository or resume an earlier session. It is a plain
PowerShell 7.2+ module without dependencies. Usage and install steps are in [README.md](README.md).

## Layout

| Path | Role |
| --- | --- |
| `install.cmd` | Double-click entry: makes sure PowerShell 7 exists, then runs `install.ps1` |
| `install.ps1` | Prerequisites, user PATH, then `ccl -Setup` |
| `bin/ccl`, `bin/ccl.cmd` | Shims on the PATH for Git Bash/Unix and for cmd/PowerShell |
| `ccl.ps1` | Script entry: forwards parameters to the module and prints errors as plain text |
| `ClaudeLauncher/ClaudeLauncher.psm1` | All logic |
| `build.ps1` | Runs the tests and creates the zip to share in `dist/` |
| `tests/ClaudeLauncher.Tests.ps1` | Tests, without Pester |

## Test

```powershell
pwsh -NoProfile -File tests/ClaudeLauncher.Tests.ps1
```

Run this after every change. The tests use a temporary `CLAUDE_CONFIG_DIR`, so they leave real pins and sessions alone.
They do not cover `install.ps1` and `install.cmd`: those change the real user PATH, so do not run them just to test.

## Rules

- A new file that `ccl` or the installer needs goes in the file list in `build.ps1` too, or it is missing from the zip.
- A new `ccl` parameter goes in four places: `ccl.ps1`, `Start-ClaudeLauncher`, `Get-HelpText` and the README table.
- Only `Start-ClaudeLauncher` and its alias `ccl` are exported. Tests reach the other functions with `& $module { ... }`.
- `ccl` must never show a stack trace. Throw a message that tells the user what to do; `ccl.ps1` prints it and exits with 1.
- A `claude` command that is missing or broken is an expected state. Check it with `Get-ClaudeStatus` and explain it with
  `Get-ClaudeHelpText`. `-Setup`, `-Add`, `-Remove` and `-Help` must keep working without it.
- The transcripts in `~/.claude/projects` have an undocumented format. Skip what you cannot read, never fail on it, and
  open them with `Open-Transcript`, because a running session keeps its file open.
- Keep key handling (`Read-Choice`) and drawing (`Format-Screen`) free of `[Console]` calls, so they stay testable. Only
  `Show-Picker` touches the console.
- Every screen line must be narrower than the terminal; the size tests check this.
- Strict mode is on: check that a property exists before reading an optional one.
- `.cmd` files need CRLF line endings, `bin/ccl` needs LF.
- Suggested folders and shell history are private: read them locally, never log or send them.

---

generated with AI
