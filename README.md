# Claude launcher

`ccl` shows your pinned repositories and your recent Claude Code sessions from every project. Pick a repository to
start a new session there, or pick a session to resume it in the folder where it began.

## Install

Extract the zip to a permanent place on your machine and double-click `install.cmd`. It opens a terminal and:

1. offers to install PowerShell 7 and Claude Code if they are missing, and to sign you in to Claude Code;
2. adds the `bin` folder to your user PATH;
3. lets you choose which folders to pin, from your recent Claude Code folders and your recently used folders.

Open a new terminal afterwards: `ccl` then works in PowerShell, cmd and Git Bash. Keep the folder where it is, or run the
installer again after moving it.

From a PowerShell 7.2+ terminal you can also run `./install.ps1`, or `./install.ps1 -Repos D:\Repos\*` to pin folders
without being asked. On macOS and Linux, `./install.ps1` prints the PATH line to add to your shell profile.

To update, replace the folder. To uninstall, run `./install.ps1 -Uninstall`.

Recently used folders come from the Windows list of recent items and the `cd` commands in your PowerShell history. For
anything inside a git repository, the setup suggests the repository. Everything is read locally and nothing is sent anywhere.

## Use

| Command | What it does |
| --- | --- |
| `ccl` | Open the launcher |
| `ccl -Setup` | Choose pins from recently used folders |
| `ccl -Add <folder>` | Pin a folder; wildcards work |
| `ccl -Remove <folder>` | Unpin a folder; wildcards work |
| `ccl -Sessions 200` | List more than the default 50 sessions |
| `ccl -Help` | Show the commands and keys |

In the launcher, type to search repository names and session titles, move with the arrow keys, jump between
the two lists with Tab, open with Enter and leave with Esc.

Your pins are in `~/.claude/launcher-repos.json`.

## Limits

- Claude Code deletes transcripts after 30 days by default, and those sessions leave the list too.
- Automated sessions (`claude -p` and the Agent SDK) are left out.
- Session titles come from Claude Code's transcript files. Their format is undocumented, so an update to Claude Code can
  break the session list. The repository list does not depend on it.

## Test and build

```powershell
pwsh -NoProfile -File tests/ClaudeLauncher.Tests.ps1
pwsh -NoProfile -File build.ps1
```

The build runs the tests and creates `dist/ClaudeLauncher-<version>.zip`, which is all someone needs to install `ccl`.
The version comes from `ClaudeLauncher/ClaudeLauncher.psd1`.

---

generated with AI
