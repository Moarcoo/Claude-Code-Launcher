Set-StrictMode -Version Latest

$script:TailBytes = 256KB
# Where Claude Code puts the worktrees it creates itself.
$script:WorktreePattern = '^(?<repo>.+?)[\\/]\.claude[\\/]worktrees[\\/][^\\/]+'
$script:Project = 'https://github.com/Moarcoo/Claude-Code-Launcher'
# Without the Id filter the Gallery answers from its search index, which lags behind and includes similar names.
$script:Feed = "https://www.powershellgallery.com/api/v2/FindPackagesById()?id='ClaudeCodeLauncher'&`$filter=IsLatestVersion%20and%20Id%20eq%20'ClaudeCodeLauncher'"
$script:LauncherView = @{
    Tabs        = 'Recent', 'Session', 'Repo'
    Heading     = @{ Recent = 'Recent'; Session = 'Resume'; Repo = 'New session' }
    Empty       = @{ Recent = 'Nothing used yet.'; Session = 'No sessions yet.'; Repo = 'No folders yet. Pin one with: ccl add <folder>' }
    Placeholder = 'type a repo, branch or title'
    Hint        = '←→ switch tab · ↑↓ move · type to search · Enter open · Esc quit'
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
        return $entry
    }
}

function Find-Branch([string[]] $Line) {
    # The last one, because the branch can change during a session.
    for ($i = $Line.Count - 1; $i -ge 0; $i--) {
        if ($Line[$i] -notmatch '"gitBranch":"') { continue }
        try { $entry = $Line[$i] | ConvertFrom-Json -AsHashtable } catch { continue }
        if ($entry['gitBranch']) { return $entry['gitBranch'] }
    }
}

# The transcript format is internal to Claude Code and undocumented: anything unexpected skips the
# session instead of failing the launcher.
function Read-Session([IO.FileInfo] $File) {
    $stream = Open-Transcript $File.FullName
    try {
        $reader = [IO.StreamReader]::new($stream)
        $start = Read-SessionStart $reader
        if (-not $start) { return }
        $cwd = $start['cwd']

        $reader.DiscardBufferedData()
        [void] $stream.Seek([Math]::Max(0, $stream.Length - $script:TailBytes), 'Begin')
        $tail = $reader.ReadToEnd() -split "`n"
        $title = Find-Title $tail
        $branch = (Find-Branch $tail) ?? $start['gitBranch']
        # Claude Code writes HEAD when no branch was checked out.
        if ($branch -ceq 'HEAD') { $branch = '' }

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
        Kind   = 'Session'
        Id     = $File.BaseName
        Path   = $cwd
        Repo   = Get-RepoLabel $cwd
        Branch = ConvertTo-PlainText $branch
        Title  = ConvertTo-PlainText $title
        Time   = $File.LastWriteTime
    }
}

function Get-RepoLabel([string] $Path) {
    if ($Path -match $script:WorktreePattern) {
        return "$(($Matches.repo -split '[\\/]')[-1]) (worktree)"
    }

    ($Path.TrimEnd('\', '/') -split '[\\/]')[-1]
}

function ConvertTo-PlainText([string] $Text) {
    # Control characters in a prompt would otherwise reach the terminal as escape sequences.
    ($Text -replace '[\p{C}\s]+', ' ').Trim()
}

# An unreachable network share can block for many seconds, so nothing is read from one.
function Test-NetworkPath([string] $Path) {
    $Path -match '^[\\/]{2}'
}

# These read git's own files instead of running git, which would be too slow for a long list.
function Get-GitFolder([string] $Path) {
    if (Test-NetworkPath $Path) { return }

    $git = Join-Path $Path '.git'
    if (Test-Path -LiteralPath $git -PathType Container) { return $git }
    if (-not (Test-Path -LiteralPath $git -PathType Leaf)) { return }

    # In a worktree or submodule .git is a file that points to the real folder.
    if ((Get-Content -LiteralPath $git -TotalCount 1) -notmatch '^gitdir: (?<folder>.+)$') { return }
    $folder = [IO.Path]::GetFullPath($Matches.folder, $Path)
    if (-not (Test-NetworkPath $folder)) { $folder }
}

function Get-GitBranch([string] $Path) {
    try {
        # The folder can also be somewhere inside a repo.
        $git = $null
        for ($folder = $Path; $folder -and -not $git; $folder = [IO.Path]::GetDirectoryName($folder)) {
            $git = Get-GitFolder $folder
        }
        if (-not $git) { return '' }

        $head = Get-Content -LiteralPath (Join-Path $git 'HEAD') -TotalCount 1
        # Git writes .invalid when the branch is stored elsewhere, in the reftable format.
        if ($head -match '^ref: refs/heads/(?<branch>.+)$' -and $Matches.branch -ne '.invalid') {
            return ConvertTo-PlainText $Matches.branch
        }
        if ($head -match '^[0-9a-f]{40,64}$') { return $head.Substring(0, 7) }
    }
    catch { Write-Verbose "No branch for ${Path}: $_" }
    ''
}

function Get-GitWorktree([string] $Path) {
    try {
        $git = Get-GitFolder $Path
        $list = $git ? (Join-Path $git 'worktrees') : $null
        if (-not $list -or -not (Test-Path -LiteralPath $list)) { return }
        $entries = Get-ChildItem -LiteralPath $list -Directory
    }
    catch { Write-Verbose "No worktrees for ${Path}: $_"; return }

    foreach ($entry in $entries) {
        try {
            $link = Get-Content -LiteralPath (Join-Path $entry.FullName 'gitdir') -TotalCount 1
            $link = [IO.Path]::GetFullPath($link, $entry.FullName)
            # Git keeps the entry of a worktree whose folder was deleted by hand.
            if (-not (Test-NetworkPath $link) -and (Test-Path -LiteralPath $link)) { [IO.Path]::GetDirectoryName($link) }
        }
        catch { Write-Verbose "Skipped $($entry.FullName): $_" }
    }
}

# Only git itself can tell whether a folder has uncommitted changes, which takes seconds in a large repo. So this runs in
# the background, a few folders at a time, while the picker waits for a key.
function New-ChangeCheck([object[]] $Item) {
    $git = Get-Command git -CommandType Application -ErrorAction Ignore | Select-Object -First 1
    $check = @{
        Git = $git ? $git.Source : $null; Timeout = [timespan]::FromSeconds(10)
        Queue = [Collections.Generic.Queue[object]]::new(); Running = [Collections.Generic.List[object]]::new()
    }
    if ($git) {
        foreach ($folder in $Item) { if ($folder.Kind -eq 'Repo' -and $folder.Branch) { $check.Queue.Enqueue($folder) } }
    }
    $check
}

function Start-GitStatus([string] $Git, [string] $Path) {
    $start = [Diagnostics.ProcessStartInfo]::new($Git)
    # Without locks it cannot get in the way of a running session, and without fsmonitor it runs no command from the
    # repo's settings. Claude Code's own worktrees are inside the repo, but are not changes to it.
    $arguments = '-C', $Path, '--no-optional-locks', '-c', 'core.fsmonitor=false', 'status', '--porcelain', '--', ':/', ':(top,exclude).claude/worktrees'
    $arguments | ForEach-Object { $start.ArgumentList.Add($_) }
    $start.UseShellExecute = $false
    $start.CreateNoWindow = $true
    # All redirected, so git cannot write to the screen or take a key.
    $start.RedirectStandardInput = $start.RedirectStandardOutput = $start.RedirectStandardError = $true
    [Diagnostics.Process]::Start($start)
}

function Stop-Check([object] $Run) {
    try { if (-not $Run.Process.HasExited) { $Run.Process.Kill($true) } } catch { Write-Verbose "Could not stop git: $_" }
    $Run.Process.Dispose()
}

# Returns whether a folder turned out to have changes, so the screen must be drawn again.
function Update-ChangeCheck([hashtable] $Check) {
    $found = $false
    foreach ($run in @($Check.Running)) {
        if (-not $run.Line.IsCompleted -and $run.Watch.Elapsed -lt $Check.Timeout) { continue }

        # One line is enough: git only prints something when there are changes.
        if ($run.Line.Status -eq 'RanToCompletion' -and $run.Line.Result) { $run.Item.Changed = $found = $true }
        Stop-Check $run
        [void] $Check.Running.Remove($run)
    }

    while ($Check.Running.Count -lt 4 -and $Check.Queue.Count) {
        $item = $Check.Queue.Dequeue()
        try {
            $process = Start-GitStatus $Check.Git $item.Path
            $Check.Running.Add(@{
                Item = $item; Process = $process; Line = $process.StandardOutput.ReadLineAsync(); Watch = [Diagnostics.Stopwatch]::StartNew()
            })
        }
        catch { Write-Verbose "No changes for $($item.Path): $_" }
    }
    $found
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
            $start = $null
            try {
                $stream = Open-Transcript $file.FullName
                try { $start = Read-SessionStart ([IO.StreamReader]::new($stream)) } finally { $stream.Dispose() }
            }
            catch { Write-Verbose "Skipped $($file.FullName): $_" }

            if ($start) {
                $folder = $repo = $start['cwd']
                if ($folder -match $script:WorktreePattern) { $folder, $repo = $Matches[0], $Matches.repo }
                [pscustomobject]@{ Path = $repo; Folder = $folder; Time = $file.LastWriteTime }
                break
            }
        }
    }

    $folders | Sort-Object Time -Descending
}

function Invoke-Setup {
    if ((Get-InstallKind) -eq 'Gallery') {
        $folder = $IsWindows ? "$env:LOCALAPPDATA\Programs\ClaudeCodeLauncher" : (Join-Path $HOME '.local/share/claude-code-launcher')
        Add-ToPath (New-Shim $folder)
    }

    $status = Get-ClaudeStatus
    if ($status -ne 'Ready') { Write-Host "$(Get-ClaudeHelpText $status)`n" -ForegroundColor Yellow }
    Write-Host 'Open a new terminal to use ccl.'
}

# Every folder with a Claude Code session, plus the pins, which can be folders without one. The worktrees of a repo come
# right after it.
function Get-RepoItem {
    # The newest comes first, so the first time found for a folder is its last use.
    $lastUse = [ordered]@{}
    foreach ($folder in Get-ClaudeFolder) {
        foreach ($path in $folder.Path, $folder.Folder) {
            $path = [IO.Path]::TrimEndingDirectorySeparator($path)
            if (-not $lastUse.Contains($path)) { $lastUse[$path] = $folder.Time }
        }
    }

    # A folder that is gone cannot be opened.
    $paths = @($lastUse.Keys | Where-Object {
        $_ -notmatch $script:WorktreePattern -and ((Test-NetworkPath $_) -or (Test-Path -LiteralPath $_ -PathType Container))
    })
    foreach ($pin in @(Get-PinnedRepo)) {
        $path = [IO.Path]::TrimEndingDirectorySeparator($pin)
        if ($path -notin $paths) { $paths += $path }
    }

    $worktrees = @{}
    foreach ($path in $paths) { $worktrees[$path] = @(Get-GitWorktree $path) }
    $nested = @($worktrees.Values | ForEach-Object { $_ })

    $groups = foreach ($path in $paths | Where-Object { $_ -notin $nested }) {
        $items = @(New-RepoItem $path $lastUse[$path]) + @(
            $worktrees[$path] | ForEach-Object { New-RepoItem $_ $lastUse[$_] -Worktree } | Sort-Object Time -Descending -Stable
        )
        [pscustomobject]@{ Items = $items; Time = ($items.Time | Sort-Object -Descending | Select-Object -First 1) }
    }
    # Stable, so pins that were never used stay in their own order, at the end.
    $groups | Sort-Object Time -Descending -Stable | ForEach-Object { $_.Items }
}

function New-RepoItem([string] $Path, [object] $Time, [switch] $Worktree) {
    [pscustomobject]@{
        Kind = 'Repo'; Id = $null; Path = $Path; Repo = Get-RepoLabel $Path; Branch = Get-GitBranch $Path; Title = $Path
        Time = $Time; Worktree = [bool] $Worktree; Changed = $false
    }
}

function Select-TabItem([object[]] $Item, [string] $Tab) {
    if (-not $Tab) { return $Item }
    if ($Tab -ne 'Recent') { return $Item | Where-Object Kind -eq $Tab }

    # A repo has the same time as its last session. The session goes first, so Enter resumes it.
    # Using one of Claude Code's own worktrees counts as using its repo, so only the repo is listed.
    $used = $Item | Where-Object { $_.Time -and ($_.Kind -eq 'Session' -or $_.Path -notmatch $script:WorktreePattern) }
    $used | Sort-Object Time, { $_.Kind -eq 'Session' } -Descending -Stable
}

function Select-Item([object[]] $Item, [string] $Filter) {
    $words = @($Filter -split '\s+' | Where-Object { $_ })
    foreach ($candidate in $Item) {
        $text = "$($candidate.Repo) $($candidate.Branch) $($candidate.Title)"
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
    $dim, $blue, $cyan, $yellow, $bold, $inverse, $reset = "$esc[2m", "$esc[38;2;95;175;255m", "$esc[36m", "$esc[33m", "$esc[1m", "$esc[7m", "$esc[0m"
    $Width = [Math]::Max($Width - 1, 1)
    $tabs = @(if ($Height -gt 5) { $View['Tabs'] })
    $notice = $Height -gt ($tabs ? 6 : 5) ? $View['Notice'] : $null

    # A search can hide the repo above a worktree, so only the full list draws the branch line.
    $labels = @($Item | ForEach-Object { ($Tab -eq 'Repo' -and -not $Filter -and $_.Worktree ? '└ ' : '') + $_.Repo })
    $labelWidth = [Math]::Min(42, [int]($Width / 3))
    $branchWidth = 0
    if ($Item) {
        $labelWidth = [Math]::Max([Math]::Min($labelWidth, $Width - 10), 1)
        $longest = ($labels | Measure-Object Length -Maximum).Maximum
        $labelWidth = [Math]::Min($labelWidth, $longest)

        # The title needs the space more, so a narrow terminal has no branches.
        # Folders keep room for the *, so the columns stay in place when it appears.
        $longest = ($Item | ForEach-Object { $_.Branch.Length + ($_.Kind -eq 'Repo' -and $_.Branch ? 2 : 0) } | Measure-Object -Maximum).Maximum
        $space = [Math]::Min(24, [int][Math]::Floor(($Width - $labelWidth - 10) / 3))
        if ($space -ge 10) { $branchWidth = [Math]::Min($space, $longest) }
    }

    $rows = [Collections.Generic.List[string]]::new()
    $selectedRow = 0
    for ($i = 0; $i -lt $Item.Count; $i++) {
        $current = $Item[$i]
        $age = $current.Time ? (Format-Age $current.Time) : ''
        $label = (Limit-Text $labels[$i] $labelWidth).PadRight($labelWidth)
        $mark = $branchWidth -and $current.Kind -eq 'Repo' -and $current.Changed ? ' *' : ''
        $branch = Limit-Text $current.Branch ($branchWidth - $mark.Length)
        $gap = $branchWidth ? ' ' * ($branchWidth - $branch.Length - $mark.Length + 2) : ''
        $title = $Tab -eq 'Recent' -and $current.Kind -eq 'Repo' ? "New session in $($current.Title)" : $current.Title
        $title = Limit-Text $title ($Width - $labelWidth - 10 - ($branch + $mark + $gap).Length)
        if ($i -eq $Selected) {
            $selectedRow = $rows.Count
            $rows.Add("$blue$bold❯ $($age.PadLeft(4))  $label  $branch$mark$gap$title$reset")
        }
        else {
            $rows.Add("  $dim$($age.PadLeft(4))$reset  $label  $cyan$branch$yellow$mark$reset$gap$dim$title$reset")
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
    }

    $Selected
}

function Read-Choice([object[]] $Item, [scriptblock] $ReadKey, [scriptblock] $Draw, [string[]] $Tabs) {
    $filter = ''
    $selected = 0
    # Starts on the first tab that has something to open.
    $tab = @($Tabs | Where-Object { Select-TabItem $Item $_ }) + @($Tabs) | Select-Object -First 1
    $visible = @(Select-TabItem $Item $tab)

    while ($true) {
        & $Draw $visible $selected $filter $tab
        $key = & $ReadKey
        # No key: something in the list changed.
        if ($null -eq $key) { continue }

        if ($key.Key -eq 'Escape') {
            if (-not $filter) { return }
            $filter = ''
        }
        elseif ($key.Key -eq 'C' -and $key.Modifiers -eq 'Control') { return }
        elseif ($key.Key -eq 'Enter') {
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

function Show-Picker([object[]] $Item, [hashtable] $View = $script:LauncherView) {
    $esc = [char] 27
    $draw = {
        param($visible, $selected, $filter, $tab)
        $lines = Format-Screen $visible $selected $filter ([Console]::WindowWidth) ([Console]::WindowHeight) $View $tab
        [Console]::Write("$esc[H" + (($lines | ForEach-Object { "$_$esc[K" }) -join "`r`n") + "$esc[J")
    }

    $check = New-ChangeCheck $Item
    $readKey = {
        while (-not [Console]::KeyAvailable) {
            if (Update-ChangeCheck $check) { return }
            if (-not $check.Running.Count) { break }
            Start-Sleep -Milliseconds 30
        }
        [Console]::ReadKey($true)
    }

    $encoding = [Console]::OutputEncoding
    $ctrlC = [Console]::TreatControlCAsInput
    try {
        [Console]::OutputEncoding = [Text.Encoding]::UTF8
        [Console]::TreatControlCAsInput = $true
        [Console]::Write("$esc[?1049h$esc[?25l")
        Read-Choice $Item $readKey $draw -Tabs $View['Tabs']
    }
    finally {
        $check.Running | ForEach-Object { Stop-Check $_ }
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
  ccl init               Put ccl on your PATH and check Claude Code
  ccl add <folder>       Always show a folder, also without a session; wildcards work
  ccl remove <folder>    Unpin a folder; wildcards work
  ccl sessions <count>   Open the launcher with more or fewer than 50 recent sessions
  ccl update             Update to the latest version
  ccl help               Show this help

In the launcher:
  type                   Search folder names, branches and session titles
  Left, Right            Switch between Recent, Resume and New session
  Up, Down               Move
  Enter                  Open
  Esc                    Clear the search, then quit

A * after a branch means that the folder has uncommitted changes.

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
