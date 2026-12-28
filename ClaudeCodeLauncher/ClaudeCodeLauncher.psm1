Set-StrictMode -Version Latest

$script:TailBytes = 256KB
$script:Project = 'https://github.com/Moarcoo/Claude-Code-Launcher'
# Without the Id filter the Gallery answers from its search index, which lags behind and includes similar names.
$script:Feed = "https://www.powershellgallery.com/api/v2/FindPackagesById()?id='ClaudeCodeLauncher'&`$filter=IsLatestVersion%20and%20Id%20eq%20'ClaudeCodeLauncher'"
$script:LauncherView = @{
    Tabs        = 'Recent', 'Session', 'Repo'
    Heading     = @{ Recent = 'Recent'; Session = 'Resume'; Repo = 'New session' }
    Empty       = @{ Recent = 'Nothing used yet.'; Session = 'No sessions yet.'; Repo = 'No folders yet. Pin one with: ccl add <folder>' }
    Placeholder = 'type a repo or title'
    Hint        = '←→ switch tab · ↑↓ move · type to search · Enter open · Esc quit'
}
$script:SetupView = @{
    Heading     = @{ Pinned = 'Pinned now'; Claude = 'Recent Claude Code folders'; Recent = 'Recently used folders' }
    Placeholder = 'type a folder name'
    Hint        = 'Space select · Enter pin selected · Esc skip · ↑↓ move · Tab next section · type to search'
}

function Get-ClaudeHome {
    if ($env:CLAUDE_CONFIG_DIR) { $env:CLAUDE_CONFIG_DIR } else { Join-Path $HOME '.claude' }
}

function Get-PinPath {
    Join-Path (Get-ClaudeHome) 'launcher-repos.json'
}

function Get-PinnedRepo {
    $path = Get-PinPath
    if (-not (Test-Path -LiteralPath $path)) { return }

    try {
        $config = Get-Content -LiteralPath $path -Raw | ConvertFrom-Json -AsHashtable
    }
    catch {
        throw "Cannot read $path, fix or delete it: $($_.Exception.Message)"
    }

    if ($config -and $config['repos']) { $config['repos'] }
}

function Save-PinnedRepo([string[]] $Repo) {
    $path = Get-PinPath
    New-Item -ItemType Directory -Force -Path (Split-Path $path) | Out-Null
    @{ repos = @($Repo) } | ConvertTo-Json | Set-Content -LiteralPath $path
}

function Add-PinnedRepo([string[]] $Path) {
    $found = foreach ($item in $Path) {
        $directories = @(Get-Item -Path $item -ErrorAction SilentlyContinue | Where-Object PSIsContainer)
        if (-not $directories) { Write-Warning "No folder matches '$item'." }
        $directories.FullName
    }

    Save-PinnedRepo (@(Get-PinnedRepo) + @($found) | Where-Object { $_ } | Sort-Object -Unique)
}

function Remove-PinnedRepo([string[]] $Path) {
    # Matched as text, so a pin whose folder is gone can still be removed.
    $patterns = foreach ($item in $Path) {
        $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($item)
    }
    $keep = foreach ($repo in @(Get-PinnedRepo)) {
        if (-not ($patterns | Where-Object { $repo -like $_ })) { $repo }
    }

    Save-PinnedRepo @($keep | Where-Object { $_ })
}

function Get-ClaudeStatus([switch] $SkipSignIn) {
    if (-not (Get-Command claude -ErrorAction SilentlyContinue)) { return 'Missing' }

    try {
        $global:LASTEXITCODE = 0
        claude --version *> $null
        if ($LASTEXITCODE) { return 'Broken' }
        if ($SkipSignIn) { return 'Ready' }

        claude auth status *> $null
        if ($LASTEXITCODE) { 'SignedOut' } else { 'Ready' }
    }
    catch {
        'Broken'
    }
}

function Get-ClaudeHelpText([string] $Status) {
    $install = $IsWindows ? 'winget install Anthropic.ClaudeCode' : 'follow the guide below'
    switch ($Status) {
        'Missing' {
            @"
Claude Code is not set up: the claude command was not found.

  1. Install it:  $install
  2. Open a new terminal, run claude and sign in.
  3. Run ccl again.

Already installed? Then its folder is missing from your PATH.
Guide: https://code.claude.com/docs/en/setup
"@
        }
        'Broken' {
            @"
Claude Code is not working: 'claude --version' fails.

  1. See what is wrong:  claude doctor
  2. Or reinstall it:    $install
  3. Run ccl again.

Guide: https://code.claude.com/docs/en/setup
"@
        }
        'SignedOut' { 'Claude Code is installed, but you are not signed in. Run claude and follow the steps in your browser.' }
    }
}

function Get-CurrentVersion {
    [version] (Import-PowerShellDataFile (Join-Path $PSScriptRoot 'ClaudeCodeLauncher.psd1')).ModuleVersion
}

function Get-InstallKind([string] $Folder = $PSScriptRoot) {
    if (Test-Path -LiteralPath (Join-Path $Folder 'PSGetModuleInfo.xml')) { 'Gallery' }
    elseif (Test-Path -LiteralPath (Join-Path $Folder '..' '.git')) { 'Git' }
    else { 'Zip' }
}

function Get-UpdateHint([string] $Kind) {
    switch ($Kind) {
        'Gallery' { 'Run: ccl update' }
        'Git' { "Run: git -C `"$(Split-Path $PSScriptRoot)`" pull" }
        'Zip' { "Get it from $script:Project" }
    }
}

function Find-LatestVersion([string] $Feed) {
    if ($Feed -match "Packages\(Id='ClaudeCodeLauncher',Version='(?<version>\d+(\.\d+)+)'\)") { [version] $Matches.version }
}

function Get-VersionCachePath {
    Join-Path (Get-ClaudeHome) 'launcher-latest-version.txt'
}

function Start-UpdateCheck {
    $cache = Get-Item -LiteralPath (Get-VersionCachePath) -ErrorAction SilentlyContinue
    if ($cache -and $cache.LastWriteTime -gt (Get-Date).AddDays(-1)) { return }

    $client = [Net.Http.HttpClient]::new()
    $client.Timeout = [timespan]::FromSeconds(10)
    $client.GetStringAsync($script:Feed)
}

function Get-UpdateNotice([Threading.Tasks.Task] $Check) {
    try {
        $path = Get-VersionCachePath
        $latest = (Get-Content -LiteralPath $path -ErrorAction SilentlyContinue) -as [version]
        if ($Check) {
            try { if ($Check.Wait(1500)) { $latest = (Find-LatestVersion $Check.Result) ?? $latest } }
            catch { Write-Verbose "Update check failed: $_" }
            # Also saved after a failure, so that being offline does not slow down every start.
            New-Item -ItemType Directory -Force -Path (Split-Path $path) | Out-Null
            Set-Content -LiteralPath $path -Value "$latest"
        }

        $current = Get-CurrentVersion
        if ($latest -gt $current) { "Update available: $current → $latest. $(Get-UpdateHint (Get-InstallKind))" }
    }
    catch {
        Write-Verbose "Update check failed: $_"
    }
}

function Update-Launcher([string] $Kind = (Get-InstallKind)) {
    if ($Kind -ne 'Gallery') {
        throw "ccl update only works when ccl was installed from the PowerShell Gallery. $(Get-UpdateHint $Kind)"
    }

    try { $latest = Find-LatestVersion (Invoke-WebRequest $script:Feed -TimeoutSec 15).Content }
    catch { throw "Could not check for a new version: $($_.Exception.Message)" }
    if (-not $latest) { throw 'Could not find ccl in the PowerShell Gallery.' }

    $current = Get-CurrentVersion
    if ($latest -le $current) {
        Write-Host "ccl $current is up to date."
        return
    }

    if (Get-Command Update-PSResource -ErrorAction SilentlyContinue) {
        Update-PSResource ClaudeCodeLauncher -Repository PSGallery -TrustRepository
    }
    else {
        Update-Module ClaudeCodeLauncher -Force
    }

    $installed = (Get-Module ClaudeCodeLauncher -ListAvailable | Measure-Object Version -Maximum).Maximum
    if ($installed -lt $latest) { throw "Updating to $latest failed, you still have $installed." }
    Write-Host "Updated ccl from $current to $latest."
}

function Edit-PathList([string] $List, [string] $Folder, [switch] $Remove) {
    $entries = @($List -split ';' | Where-Object { $_ })
    $others = @($entries | Where-Object { $_.TrimEnd('\') -ne $Folder })
    if ($Remove) { return $others -join ';' }
    if ($others.Count -lt $entries.Count) { return $List }
    ($entries + $Folder) -join ';'
}

function Edit-UserPath([string] $Folder, [switch] $Remove) {
    # [Environment]::SetEnvironmentVariable would replace variables such as %USERPROFILE% in PATH by their value.
    $key = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey('Environment', $true)
    try {
        $current = $key.GetValue('Path', '', 'DoNotExpandEnvironmentNames')
        $new = Edit-PathList $current $Folder -Remove:$Remove
        if ($new -ceq $current) { return }
        $key.SetValue('Path', $new, 'ExpandString')
    }
    finally {
        $key.Dispose()
    }

    # Writing any variable through .NET tells running programs, such as Explorer, to reload the environment.
    [Environment]::SetEnvironmentVariable('CLAUDE_LAUNCHER_REFRESH', '1', 'User')
    [Environment]::SetEnvironmentVariable('CLAUDE_LAUNCHER_REFRESH', $null, 'User')
    $env:Path = Edit-PathList $env:Path $Folder -Remove:$Remove
}

function Add-ToPath([string] $Folder) {
    if ($IsWindows) {
        Edit-UserPath $Folder
        Write-Host "The ccl command is on your user PATH: $Folder"
    }
    else {
        chmod +x (Join-Path $Folder 'ccl')
        Write-Host "Add this line to your shell profile: export PATH=`"`$PATH:$Folder`""
    }
}

# A Gallery module lives in a folder per version, so cmd and Git Bash need a fixed place to start it from.
function New-Shim([string] $Folder) {
    $bin = (New-Item -ItemType Directory -Force -Path (Join-Path $Folder 'bin')).FullName
    Set-Content -LiteralPath (Join-Path $Folder 'ccl.ps1') -Value @'
$ErrorActionPreference = 'Stop'
try {
    Import-Module ClaudeCodeLauncher
    Start-ClaudeCodeLauncher @args
}
catch {
    Write-Host $_.Exception.Message -ForegroundColor Yellow
    exit 1
}
'@
    Set-Content -LiteralPath (Join-Path $bin 'ccl.cmd') -Value '@pwsh -NoLogo -NoProfile -File "%~dp0..\ccl.ps1" %*'
    Set-Content -LiteralPath (Join-Path $bin 'ccl') -NoNewline -Value (
        "#!/bin/sh`nexec pwsh -NoLogo -NoProfile -File `"`$(dirname `"`$0`")/../ccl.ps1`" `"`$@`"`n")
    $bin
}

function Open-Transcript([string] $Path) {
    # A running session holds its transcript open for writing.
    [IO.File]::Open($Path, 'Open', 'Read', 'ReadWrite, Delete')
}

function Find-Title([string[]] $Line) {
    $titles = @{}
    foreach ($text in $Line) {
        if ($text -notmatch '"(customTitle|aiTitle|lastPrompt)":"') { continue }
        try { $entry = $text | ConvertFrom-Json -AsHashtable } catch { continue }

        switch ($entry['type']) {
            'custom-title' { $titles['custom'] = $entry['customTitle'] }
            'ai-title' { $titles['ai'] = $entry['aiTitle'] }
            'last-prompt' { $titles['prompt'] = $entry['lastPrompt'] }
        }
    }

    foreach ($kind in 'custom', 'ai', 'prompt') {
        if ($titles[$kind]) { return $titles[$kind] }
    }
}

function Read-SessionStart([IO.StreamReader] $Reader) {
    for ($i = 0; $i -lt 50; $i++) {
        $line = $Reader.ReadLine()
        if ($null -eq $line) { return }
        if ($line -notmatch '"cwd":"') { continue }

        try { $entry = $line | ConvertFrom-Json -AsHashtable } catch { continue }
        if (-not $entry['cwd']) { continue }
        if ($entry['entrypoint'] -like 'sdk*') { return }
        return $entry['cwd']
    }
}

# The transcript format is internal to Claude Code and undocumented: anything unexpected skips the
# session instead of failing the launcher.
function Read-Session([IO.FileInfo] $File) {
    $stream = Open-Transcript $File.FullName
    try {
        $reader = [IO.StreamReader]::new($stream)
        $cwd = Read-SessionStart $reader
        if (-not $cwd) { return }

        $reader.DiscardBufferedData()
        [void] $stream.Seek([Math]::Max(0, $stream.Length - $script:TailBytes), 'Begin')
        $title = Find-Title ($reader.ReadToEnd() -split "`n")

        if (-not $title) {
            $reader.DiscardBufferedData()
            [void] $stream.Seek(0, 'Begin')
            $all = $reader.ReadToEnd()
            # Opened and closed without a prompt: Claude Code has nothing to resume.
            if ($all -notmatch '"type":"user"') { return }
            $title = (Find-Title ($all -split "`n")) ?? '(untitled)'
        }
    }
    finally {
        $stream.Dispose()
    }

    [pscustomobject]@{
        Kind  = 'Session'
        Id    = $File.BaseName
        Path  = $cwd
        Repo  = Get-RepoLabel $cwd
        Title = ConvertTo-PlainText $title
        Time  = $File.LastWriteTime
    }
}

function Get-RepoLabel([string] $Path) {
    if ($Path -match '^(?<repo>.+?)[\\/]\.claude[\\/]worktrees[\\/]') {
        return "$(($Matches.repo -split '[\\/]')[-1]) (worktree)"
    }

    ($Path.TrimEnd('\', '/') -split '[\\/]')[-1]
}

function ConvertTo-PlainText([string] $Text) {
    # Control characters in a prompt would otherwise reach the terminal as escape sequences.
    ($Text -replace '[\p{C}\s]+', ' ').Trim()
}

function Get-ClaudeSession([int] $First = 50) {
    $projects = Join-Path (Get-ClaudeHome) 'projects'
    if (-not (Test-Path -LiteralPath $projects)) { return }

    Get-ChildItem -LiteralPath $projects -Directory |
        ForEach-Object { Get-ChildItem -LiteralPath $_.FullName -Filter '*.jsonl' -File } |
        Sort-Object LastWriteTime -Descending |
        ForEach-Object {
            try { Read-Session $_ } catch { Write-Verbose "Skipped $($_.TargetObject): $_" }
        } |
        Select-Object -First $First
}

function Get-ClaudeFolder {
    $projects = Join-Path (Get-ClaudeHome) 'projects'
    if (-not (Test-Path -LiteralPath $projects)) { return }

    # All sessions in a project folder started in the same directory, so one readable session is enough.
    $folders = foreach ($project in Get-ChildItem -LiteralPath $projects -Directory) {
        $files = Get-ChildItem -LiteralPath $project.FullName -Filter '*.jsonl' -File | Sort-Object LastWriteTime -Descending
        foreach ($file in $files) {
            $cwd = $null
            try {
                $stream = Open-Transcript $file.FullName
                try { $cwd = Read-SessionStart ([IO.StreamReader]::new($stream)) } finally { $stream.Dispose() }
            }
            catch { Write-Verbose "Skipped $($file.FullName): $_" }

            if ($cwd) {
                [pscustomobject]@{ Path = $cwd -replace '[\\/]\.claude[\\/]worktrees[\\/].*$'; Time = $file.LastWriteTime }
                break
            }
        }
    }

    $folders | Sort-Object Time -Descending
}

function Find-GitRoot([string] $Path) {
    for ($folder = $Path; $folder; $folder = [IO.Path]::GetDirectoryName($folder)) {
        if (Test-Path -LiteralPath (Join-Path $folder '.git')) { return $folder }
    }
}

function Get-RecentShortcut([string] $Folder) {
    if (-not $IsWindows -or -not (Test-Path -LiteralPath $Folder)) { return }

    $shell = New-Object -ComObject WScript.Shell
    foreach ($link in Get-ChildItem -LiteralPath $Folder -Filter '*.lnk' -File | Sort-Object LastWriteTime -Descending) {
        try { $target = $shell.CreateShortcut($link.FullName).TargetPath } catch { continue }
        if ($target) { [pscustomobject]@{ Path = $target; Time = $link.LastWriteTime } }
    }
}

function Get-HistoryFolder([string] $File) {
    if (-not (Test-Path -LiteralPath $File)) { return }

    $lines = @(Get-Content -LiteralPath $File -Tail 5000)
    [array]::Reverse($lines)
    foreach ($line in $lines) {
        if ($line -notmatch '^\s*(?:cd|chdir|sl|pushd|Set-Location|Push-Location)\s+(?:-(?:Literal)?Path\s+)?(["'']?)(?<path>[^"'';|&]+)\1\s*$') { continue }

        $path = $Matches.path.Trim() -replace '^~(?=$|[\\/])', $HOME.Replace('$', '$$')
        # A relative path says nothing without the folder it was typed in.
        if ([IO.Path]::IsPathFullyQualified($path)) { [pscustomobject]@{ Path = $path; Time = $null } }
    }
}

function Get-RecentFolder {
    $history = $IsWindows ? (Join-Path $env:APPDATA 'Microsoft/Windows/PowerShell') : (Join-Path $HOME '.local/share/powershell')
    $sources = @(
        if ($IsWindows) { Get-RecentShortcut (Join-Path $env:APPDATA 'Microsoft/Windows/Recent') }
        Get-HistoryFolder (Join-Path $history 'PSReadLine/ConsoleHost_history.txt')
    )

    foreach ($source in $sources) {
        # An unreachable network share can block for many seconds.
        if ($source.Path -match '^[\\/]{2}' -or -not (Test-Path -LiteralPath $source.Path)) { continue }

        $folder = Find-GitRoot $source.Path
        if (-not $folder -and (Test-Path -LiteralPath $source.Path -PathType Container)) { $folder = $source.Path }
        if ($folder) { [pscustomobject]@{ Path = $folder; Time = $source.Time } }
    }
}

function Get-SetupItem([switch] $IncludeClaude, [int] $First = 20) {
    $pinned = @(Get-PinnedRepo | Where-Object { $_ })
    $sources = [ordered]@{
        Pinned = @($pinned | ForEach-Object { [pscustomobject]@{ Path = $_; Time = $null } })
        Claude = @(if ($IncludeClaude) { Get-ClaudeFolder })
        Recent = @(Get-RecentFolder)
    }

    $seen = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    [void] $seen.Add($HOME)
    $system = @(if ($IsWindows) { "$env:APPDATA\", "$env:windir\" })
    foreach ($kind in $sources.Keys) {
        $count = 0
        foreach ($source in $sources[$kind]) {
            $path = [IO.Path]::TrimEndingDirectorySeparator([IO.Path]::GetFullPath($source.Path))
            if ($kind -ne 'Pinned') {
                if ($count -ge $First) { break }
                if ($path -eq [IO.Path]::GetPathRoot($path) -or -not (Test-Path -LiteralPath $path)) { continue }
                if ($system | Where-Object { $path.StartsWith($_, [StringComparison]::OrdinalIgnoreCase) }) { continue }
            }
            if (-not $seen.Add($path)) { continue }

            $count++
            [pscustomobject]@{
                Kind    = $kind
                Path    = $path
                Repo    = Get-RepoLabel $path
                Title   = $path
                Time    = $source.Time
                Checked = $kind -eq 'Pinned' -or ($kind -eq 'Claude' -and -not $pinned)
            }
        }
    }
}

function Invoke-Setup {
    if ((Get-InstallKind) -eq 'Gallery') {
        $folder = $IsWindows ? "$env:LOCALAPPDATA\Programs\ClaudeCodeLauncher" : (Join-Path $HOME '.local/share/claude-code-launcher')
        Add-ToPath (New-Shim $folder)
    }

    $status = Get-ClaudeStatus
    if ($status -ne 'Ready') { Write-Host "$(Get-ClaudeHelpText $status)`n" -ForegroundColor Yellow }

    if ([Console]::IsInputRedirected -or [Console]::IsOutputRedirected) {
        Write-Host 'Choosing folders needs an interactive terminal. Run this in one: ccl init'
        return
    }

    $items = @(Get-SetupItem -IncludeClaude:($status -eq 'Ready'))
    if (-not $items) {
        Write-Host 'No recent folders found. Pin one with: ccl add <folder>'
        return
    }

    if ($status -ne 'Ready') { [void] (Read-Host 'Press Enter to choose folders to pin') }

    if (-not (Show-Picker $items $script:SetupView -Multiple)) {
        Write-Host 'Skipped choosing folders, your pins are unchanged. Choose them later with: ccl init'
        return
    }

    $chosen = @($items | Where-Object Checked)
    Save-PinnedRepo @($chosen.Path | Sort-Object -Unique)
    Write-Host "Pinned folders: $($chosen.Count). Change them with: ccl init"
}

# Every folder with a Claude Code session, plus the pins, which can be folders without one.
function Get-RepoItem {
    # The newest comes first, so the first time found for a folder is its last use.
    $lastUse = [ordered]@{}
    foreach ($folder in Get-ClaudeFolder) {
        $path = [IO.Path]::TrimEndingDirectorySeparator($folder.Path)
        if (-not $lastUse.Contains($path)) { $lastUse[$path] = $folder.Time }
    }

    # A folder that is gone cannot be opened. An unreachable network share can block for many seconds, so it is not checked.
    $paths = @($lastUse.Keys | Where-Object { $_ -match '^[\\/]{2}' -or (Test-Path -LiteralPath $_ -PathType Container) })
    foreach ($pin in @(Get-PinnedRepo)) {
        $path = [IO.Path]::TrimEndingDirectorySeparator($pin)
        if ($path -notin $paths) { $paths += $path }
    }

    $items = foreach ($path in $paths) {
        [pscustomobject]@{
            Kind = 'Repo'; Id = $null; Path = $path; Repo = Get-RepoLabel $path; Title = $path; Time = $lastUse[$path]
        }
    }
    # Stable, so pins that were never used stay in their own order, at the end.
    $items | Sort-Object Time -Descending -Stable
}

function Select-TabItem([object[]] $Item, [string] $Tab) {
    if (-not $Tab) { return $Item }
    if ($Tab -ne 'Recent') { return $Item | Where-Object Kind -eq $Tab }

    # A repo has the same time as its last session. The session goes first, so Enter resumes it.
    $Item | Where-Object Time | Sort-Object Time, { $_.Kind -eq 'Session' } -Descending -Stable
}

function Select-Item([object[]] $Item, [string] $Filter) {
    $words = @($Filter -split '\s+' | Where-Object { $_ })
    foreach ($candidate in $Item) {
        $text = "$($candidate.Repo) $($candidate.Title)"
        $misses = @($words | Where-Object { $text.IndexOf($_, [StringComparison]::OrdinalIgnoreCase) -lt 0 })
        if (-not $misses) { $candidate }
    }
}

function Format-Age([datetime] $Time) {
    $age = (Get-Date) - $Time
    if ($age.TotalMinutes -lt 1) { 'now' }
    elseif ($age.TotalHours -lt 1) { "$([int][Math]::Floor($age.TotalMinutes))m" }
    elseif ($age.TotalDays -lt 1) { "$([int][Math]::Floor($age.TotalHours))h" }
    else { "$([int][Math]::Floor($age.TotalDays))d" }
}

function Limit-Text([string] $Text, [int] $Width) {
    if ($Width -lt 1) { '' }
    elseif ($Text.Length -le $Width) { $Text }
    else { $Text.Substring(0, $Width - 1) + '…' }
}

function Format-Screen([object[]] $Item, [int] $Selected, [string] $Filter, [int] $Width, [int] $Height, [hashtable] $View = $script:LauncherView, [string] $Tab) {
    $esc = [char] 27
    $dim, $blue, $yellow, $bold, $inverse, $reset = "$esc[2m", "$esc[38;2;95;175;255m", "$esc[33m", "$esc[1m", "$esc[7m", "$esc[0m"
    $Width = [Math]::Max($Width - 1, 1)
    $tabs = @(if ($Height -gt 5) { $View['Tabs'] })
    $notice = $Height -gt ($tabs ? 6 : 5) ? $View['Notice'] : $null

    $labelWidth = [Math]::Min(42, [int]($Width / 3))
    $boxWidth = 0
    if ($Item) {
        if ($Item[0].PSObject.Properties['Checked']) { $boxWidth = 4 }
        $labelWidth = [Math]::Max([Math]::Min($labelWidth, $Width - 10 - $boxWidth), 1)
        $longest = ($Item | ForEach-Object { $_.Repo.Length } | Measure-Object -Maximum).Maximum
        $labelWidth = [Math]::Min($labelWidth, $longest)
    }

    $rows = [Collections.Generic.List[string]]::new()
    $selectedRow = 0
    $section = $null
    for ($i = 0; $i -lt $Item.Count; $i++) {
        $current = $Item[$i]
        if (-not $View['Tabs'] -and $current.Kind -ne $section) {
            if ($section) { $rows.Add('') }
            $section = $current.Kind
            $rows.Add("$dim$(Limit-Text $View.Heading[$section] $Width)$reset")
        }

        $age = $current.Time ? (Format-Age $current.Time) : ''
        $label = (Limit-Text $current.Repo $labelWidth).PadRight($labelWidth)
        if ($boxWidth) { $label = ($current.Checked ? '[x] ' : '[ ] ') + $label }
        $title = $Tab -eq 'Recent' -and $current.Kind -eq 'Repo' ? "New session in $($current.Title)" : $current.Title
        $title = Limit-Text $title ($Width - $boxWidth - $labelWidth - 10)
        if ($i -eq $Selected) {
            $selectedRow = $rows.Count
            $rows.Add("$blue$bold❯ $($age.PadLeft(4))  $label  $title$reset")
        }
        else {
            $rows.Add("  $dim$($age.PadLeft(4))$reset  $label  $dim$title$reset")
        }
    }
    if (-not $Item) {
        $message = $Tab -and -not $Filter ? $View.Empty[$Tab] : 'Nothing matches.'
        $rows.Add("$dim$(Limit-Text $message $Width)$reset")
    }

    $body = [Math]::Max($Height - 4 - ($notice ? 1 : 0) - ($tabs ? 1 : 0), 1)
    $top = [Math]::Max(0, [Math]::Min($selectedRow - [int][Math]::Floor($body / 2), $rows.Count - $body))

    $search = $Filter ? (Limit-Text $Filter ($Width - 8)) : ($dim + (Limit-Text $View.Placeholder ($Width - 8)))
    if ($notice) { $yellow + (Limit-Text $notice $Width) + $reset }
    "${bold}Search:$reset $search$reset"
    ''
    if ($tabs) {
        $tabWidth = [int][Math]::Floor($Width / $tabs.Count) - 2
        -join ($tabs | ForEach-Object {
            ($_ -eq $Tab ? "$blue$bold$inverse" : $dim) + " $(Limit-Text $View.Heading[$_] $tabWidth) $reset"
        })
    }
    $rows | Select-Object -Skip $top -First $body
    ''
    $dim + (Limit-Text $View.Hint $Width) + $reset
}

function Step-Selection([object[]] $Item, [int] $Selected, [ConsoleKey] $Key, [int] $Page) {
    $last = [Math]::Max($Item.Count - 1, 0)
    switch ($Key) {
        'UpArrow' { return $Selected -le 0 ? $last : $Selected - 1 }
        'DownArrow' { return $Selected -ge $last ? 0 : $Selected + 1 }
        'PageUp' { return [Math]::Max($Selected - $Page, 0) }
        'PageDown' { return [Math]::Min($Selected + $Page, $last) }
        'Home' { return 0 }
        'End' { return $last }
        'Tab' {
            for ($i = 0; $i -lt $Item.Count; $i++) {
                if ($Item[$i].Kind -ne $Item[$Selected].Kind) { return $i }
            }
        }
    }

    $Selected
}

function Read-Choice([object[]] $Item, [scriptblock] $ReadKey, [scriptblock] $Draw, [switch] $Multiple, [string[]] $Tabs) {
    $filter = ''
    $selected = 0
    # Starts on the first tab that has something to open.
    $tab = @($Tabs | Where-Object { Select-TabItem $Item $_ }) + @($Tabs) | Select-Object -First 1
    $visible = @(Select-TabItem $Item $tab)

    while ($true) {
        & $Draw $visible $selected $filter $tab
        $key = & $ReadKey

        if ($key.Key -eq 'Escape') {
            if (-not $filter) { return }
            $filter = ''
        }
        elseif ($key.Key -eq 'C' -and $key.Modifiers -eq 'Control') { return }
        elseif ($Multiple -and $key.Key -eq 'Spacebar') {
            if ($visible) { $visible[$selected].Checked = -not $visible[$selected].Checked }
            continue
        }
        elseif ($key.Key -eq 'Enter') {
            if ($Multiple) { return $true }
            if ($visible) { return $visible[$selected] }
            continue
        }
        elseif ($key.Key -eq 'Backspace') {
            if (-not $filter) { continue }
            $filter = $filter.Substring(0, $filter.Length - 1)
        }
        elseif ($Tabs -and $key.Key -in 'LeftArrow', 'RightArrow', 'Tab') {
            $step = $key.Key -eq 'LeftArrow' ? -1 : 1
            $tab = $Tabs[($Tabs.IndexOf($tab) + $step + $Tabs.Count) % $Tabs.Count]
        }
        elseif ($key.KeyChar -and -not [char]::IsControl($key.KeyChar)) {
            $filter += $key.KeyChar
        }
        else {
            $selected = Step-Selection $visible $selected $key.Key 10
            continue
        }

        $visible = @(Select-Item @(Select-TabItem $Item $tab) $filter)
        $selected = 0
    }
}

function Show-Picker([object[]] $Item, [hashtable] $View = $script:LauncherView, [switch] $Multiple) {
    $esc = [char] 27
    $draw = {
        param($visible, $selected, $filter, $tab)
        $lines = Format-Screen $visible $selected $filter ([Console]::WindowWidth) ([Console]::WindowHeight) $View $tab
        [Console]::Write("$esc[H" + (($lines | ForEach-Object { "$_$esc[K" }) -join "`r`n") + "$esc[J")
    }

    $encoding = [Console]::OutputEncoding
    $ctrlC = [Console]::TreatControlCAsInput
    try {
        [Console]::OutputEncoding = [Text.Encoding]::UTF8
        [Console]::TreatControlCAsInput = $true
        [Console]::Write("$esc[?1049h$esc[?25l")
        Read-Choice $Item { [Console]::ReadKey($true) } $draw -Multiple:$Multiple -Tabs $View['Tabs']
    }
    finally {
        [Console]::Write("$esc[?25h$esc[?1049l")
        [Console]::TreatControlCAsInput = $ctrlC
        [Console]::OutputEncoding = $encoding
    }
}

function Invoke-Choice([object] $Choice) {
    if (-not (Test-Path -LiteralPath $Choice.Path)) {
        throw "Folder no longer exists: $($Choice.Path)"
    }

    Push-Location -LiteralPath $Choice.Path
    try {
        if ($Choice.Kind -eq 'Session') { claude --resume $Choice.Id } else { claude }
    }
    finally {
        Pop-Location
    }
}

function Get-HelpText {
    @"
Pick a folder or a previous session, then start Claude Code there.

  ccl                    Open the launcher
  ccl init               Set up ccl and choose folders to pin
  ccl add <folder>       Always show a folder, also without a session; wildcards work
  ccl remove <folder>    Unpin a folder; wildcards work
  ccl sessions <count>   Open the launcher with more or fewer than 50 recent sessions
  ccl update             Update to the latest version
  ccl help               Show this help

In the launcher:
  type                   Search folder names and session titles
  Left, Right            Switch between Recent, Resume and New session
  Up, Down               Move
  Enter                  Open
  Esc                    Clear the search, then quit

Pins are saved in $(Get-PinPath)
"@
}

function Open-Launcher([int] $Sessions = 50) {
    # Claude Code asks for a sign-in itself when it starts.
    $status = Get-ClaudeStatus -SkipSignIn
    if ($status -ne 'Ready') { throw (Get-ClaudeHelpText $status) }

    $check = Start-UpdateCheck
    $items = @(Get-RepoItem) + @(Get-ClaudeSession $Sessions)
    if (-not $items) {
        Write-Host 'No sessions yet. Run claude in a folder first, or pin one with: ccl add <folder>'
        return
    }

    $choice = Show-Picker $items ($script:LauncherView + @{ Notice = Get-UpdateNotice $check })
    if ($choice) { Invoke-Choice $choice }
}

function Start-ClaudeCodeLauncher {
    <#
    .SYNOPSIS
    Pick a folder or a previous session, then start Claude Code there.
    .EXAMPLE
    ccl
    .EXAMPLE
    ccl init
    .EXAMPLE
    ccl add D:\Repos\*
    .EXAMPLE
    ccl remove D:\Repos\MyRepo
    #>
    [CmdletBinding()]
    param(
        # init, add, remove, sessions, update or help. Opens the launcher when left out.
        [Parameter(Position = 0)]
        [string] $Command,

        # The folders for add and remove, or the number for sessions.
        [Parameter(Position = 1, ValueFromRemainingArguments)]
        [string[]] $Argument = @()
    )

    $ErrorActionPreference = 'Stop'

    # PowerShell does not see a word that starts with a dash, such as --help, as the command.
    if (-not $Command -and $Argument) { $Command = $Argument[0] }

    try {
        switch ($Command) {
            '' { Open-Launcher }
            'init' { Invoke-Setup }
            'add' {
                if (-not $Argument) { throw 'Which folder? Use: ccl add <folder>' }
                Add-PinnedRepo $Argument
                Get-PinnedRepo
            }
            'remove' {
                if (-not $Argument) { throw 'Which folder? Use: ccl remove <folder>' }
                Remove-PinnedRepo $Argument
                Get-PinnedRepo
            }
            'sessions' {
                $count = "$Argument" -as [int]
                if ($count -lt 1 -or $count -gt 1000) { throw 'How many sessions? Use a number from 1 to 1000: ccl sessions 200' }
                Open-Launcher $count
            }
            'update' { Update-Launcher }
            { $_ -in 'help', '-h', '-help', '--help' } { Get-HelpText }
            default { throw "Unknown command '$Command'. See: ccl help" }
        }
    }
    catch {
        # Shows the message without the location in this file.
        $PSCmdlet.ThrowTerminatingError($_)
    }
}

Set-Alias -Name ccl -Value Start-ClaudeCodeLauncher
Export-ModuleMember -Function Start-ClaudeCodeLauncher -Alias ccl
