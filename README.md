# Claude Code Launcher

`ccl` shows every folder where you used Claude Code and your recent sessions in them. Pick a folder to start a new
session there, or pick a session to resume it in the folder where it began.

It is published in the [PowerShell Gallery](https://www.powershellgallery.com/packages/ClaudeCodeLauncher).

## Install

You need [Claude Code](https://code.claude.com/docs/en/setup) and [PowerShell 7.4 or later](https://aka.ms/powershell).
On Windows, `winget install Microsoft.PowerShell` installs PowerShell 7. `ccl` uses it in the background, so you can keep
using your own terminal.

Run this in any terminal, such as cmd, Git Bash or PowerShell:

```
pwsh -NoProfile -Command "Install-PSResource ClaudeCodeLauncher -Repository PSGallery -TrustRepository; ccl init"
```

`ccl init` checks whether Claude Code works, puts `ccl` on your user PATH, and lets you pin folders. Pinning is
optional: skip it with Esc, because folders where you used Claude Code are in the list anyway. Open a new terminal
afterwards: `ccl` then works in cmd, Git Bash, Windows PowerShell and PowerShell 7. On macOS and Linux it prints the
PATH line to add to your shell profile.

The suggestions are your recent Claude Code folders and your recently used folders. The latter come from the Windows list of
recent items and the `cd` commands in your PowerShell history. For anything inside a git repository, the setup suggests
the repository. These are read locally and not sent anywhere.

On PowerShell 7.2 or 7.3, run `Install-Module ClaudeCodeLauncher` in PowerShell 7 instead, and then `ccl init`.

### Update

`ccl` shows a warning at the top when there is a newer version. Run `ccl update` to install it. To find out, `ccl` asks the
PowerShell Gallery for the latest version once a day.

### Uninstall

In PowerShell 7, run `Uninstall-PSResource ClaudeCodeLauncher`. Then delete `%LOCALAPPDATA%\Programs\ClaudeCodeLauncher`.

### From a zip or a clone

```powershell
git clone https://github.com/Moarcoo/Claude-Code-Launcher.git
```

Or use **Code > Download ZIP** on GitHub and extract it. Put the folder in a permanent place and double-click
`install.cmd`, or run `./install.ps1`. Add `-Repos D:\Repos\*` to pin folders without being asked. Run it again after
moving the folder, and use `./install.ps1 -Uninstall` to uninstall.

## Use

| Command | What it does |
| --- | --- |
| `ccl` | Open the launcher |
| `ccl init` | Set up `ccl` and choose folders to pin |
| `ccl add <folder>` | Pin a folder, so it is always listed, also without a session; wildcards work |
| `ccl remove <folder>` | Unpin a folder; it stays listed while it has sessions; wildcards work |
| `ccl sessions 200` | Open the launcher with 200 recent sessions instead of 50 |
| `ccl update` | Update to the latest version |
| `ccl help` | Show the commands and keys |

The launcher has three tabs, each with the last used at the top:

- **Recent**: your sessions and folders together
- **Resume**: your sessions
- **New session**: every folder with a session, plus your pins; pins without a session are at the end

Switch between them with the left and right arrow keys. Type to search the open tab, move with the up and down arrow keys,
open with Enter and leave with Esc.

Your pins are in `~/.claude/launcher-repos.json`.

## Limits

- Claude Code deletes transcripts after 30 days by default, and those sessions leave the list too. So do
  folders without any session left, unless you pinned them.
- Automated sessions (`claude -p` and the Agent SDK) are left out.
- Session titles come from Claude Code's transcript files. Their format is undocumented, so an update to Claude Code can
  break the lists. Pinned folders then still work.

## Test and build

```powershell
pwsh -NoProfile -File tests/ClaudeCodeLauncher.Tests.ps1
pwsh -NoProfile -File build.ps1
```

The build runs the tests and creates `dist/ClaudeCodeLauncher-<version>.zip`, for sharing `ccl` without the PowerShell Gallery.

## License

[MIT](LICENSE)
