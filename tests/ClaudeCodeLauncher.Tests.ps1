#Requires -Version 7.2
$ErrorActionPreference = 'Stop'
$root = Join-Path ([IO.Path]::GetTempPath()) "claude-launcher-$([guid]::NewGuid())"
$previousHome = $env:CLAUDE_CONFIG_DIR
$env:CLAUDE_CONFIG_DIR = Join-Path $root 'home'
$module = Import-Module (Join-Path $PSScriptRoot '../ClaudeCodeLauncher/ClaudeCodeLauncher.psd1') -Force -PassThru
$script:failed = 0

function Assert-Equal($Name, $Expected, $Actual) {
    if (($Expected -join '|') -ceq ($Actual -join '|')) { Write-Host "ok    $Name"; return }
    Write-Host "FAIL  $Name`n      expected: $($Expected -join '|')`n      actual:   $($Actual -join '|')"
    $script:failed++
}

function New-Transcript($Id, $AgeMinutes, [object[]] $Entry) {
    $path = Join-Path $root 'home/projects/p' "$Id.jsonl"
    New-Item -ItemType Directory -Force -Path (Split-Path $path) | Out-Null
    $Entry | ForEach-Object { $_ | ConvertTo-Json -Compress } | Set-Content -LiteralPath $path
    (Get-Item -LiteralPath $path).LastWriteTime = (Get-Date).AddMinutes(-$AgeMinutes)
}

function New-Key($Key, $Char = 0, [switch] $Control) {
    [ConsoleKeyInfo]::new([char] $Char, $Key, $false, $false, $Control)
}

function Invoke-Picker($Item, [object[]] $Keys, [string[]] $Tabs) {
    $queue = [Collections.Queue]::new($Keys)
    & $module { param($i, $k, $t) Read-Choice $i { $k.Dequeue() }.GetNewClosure() {} -Tabs $t } $Item $queue $Tabs
}

function Get-Status($VersionExit, $AuthExit, [switch] $SkipSignIn) {
    & $module {
        param($version, $auth, $skip)
        function claude { $global:LASTEXITCODE = $args[0] -eq '--version' ? $version : $auth }
        Get-ClaudeStatus -SkipSignIn:$skip
    } $VersionExit $AuthExit $SkipSignIn
}

try {
    $repoA, $repoB = 'Alpha', 'Beta' | ForEach-Object { (New-Item -ItemType Directory -Force (Join-Path $root "repos/$_")).FullName }
    $start = @{ type = 'user'; cwd = $repoA; entrypoint = 'cli' }

    New-Transcript 'ai' 5 $start, @{ type = 'ai-title'; aiTitle = 'Old' }, @{ type = 'ai-title'; aiTitle = 'Newest title' }
    New-Transcript 'custom' 10 $start, @{ type = 'custom-title'; customTitle = 'Renamed' }, @{ type = 'ai-title'; aiTitle = 'Generated' }
    New-Transcript 'prompt' 15 $start, @{ type = 'last-prompt'; lastPrompt = "two`nlines $([char]27)[31mred" }
    New-Transcript 'early' 20 $start, @{ type = 'ai-title'; aiTitle = 'Before the tail' }, @{ type = 'user'; text = 'x' * 300KB }
    New-Transcript 'quoted' 25 $start, @{ type = 'user'; text = '{"type":"ai-title","aiTitle":"Fake"}' }
    New-Transcript 'sdk' 1 @{ type = 'user'; cwd = $repoA; entrypoint = 'sdk-cli' }, @{ type = 'ai-title'; aiTitle = 'Automated' }
    New-Transcript 'empty' 1 @{ type = 'attachment'; cwd = $repoA; entrypoint = 'cli' }
    Set-Content (Join-Path $root 'home/projects/p/broken.jsonl') '{"cwd":"nope'

    $sessions = & $module { Get-ClaudeSession }
    Assert-Equal 'newest first, without automated, empty and broken' 'ai', 'custom', 'prompt', 'early', 'quoted' $sessions.Id
    Assert-Equal 'titles' 'Newest title', 'Renamed', 'two lines [31mred', 'Before the tail', '(untitled)' $sessions.Title
    Assert-Equal 'session limit' 'ai', 'custom' (& $module { Get-ClaudeSession 2 }).Id

    $open = [IO.File]::Open((Join-Path $root 'home/projects/p/ai.jsonl'), 'Open', 'Write', 'ReadWrite')
    try { Assert-Equal 'reads a session in use' 'ai' (& $module { Get-ClaudeSession 1 }).Id } finally { $open.Dispose() }

    Assert-Equal 'worktree label' 'Repo (worktree)' (& $module { Get-RepoLabel 'D:\x\Repo\.claude\worktrees\name' })

    Assert-Equal 'lists folders with sessions without a pin' $repoA (& $module { Get-RepoItem }).Path
    Assert-Equal 'pin by wildcard' $repoA, $repoB (ccl add (Join-Path $root 'repos/*'))
    Assert-Equal 'pin twice' $repoA, $repoB (ccl add $repoA)
    Assert-Equal 'unpin' $repoB (ccl remove $repoA)
    Assert-Equal 'unpin the last' 0 @(ccl remove $repoB).Count
    Assert-Equal 'pin again' $repoA, $repoB (ccl add $repoA, $repoB)

    Assert-Equal 'help' $true ((ccl help) -match 'ccl add')

    $project = Join-Path $root 'home/projects/p'
    $getRepos = { Get-RepoItem | ForEach-Object { "$($_.Repo) $([bool] $_.Time)" } }
    Assert-Equal 'unused repos go last' 'Alpha True', 'Beta False' (& $module $getRepos)
    New-Item -ItemType Directory (Join-Path $root 'home/projects/worktree') | Out-Null
    New-Transcript 'moved' 7 @{ type = 'user'; cwd = "$repoB/.claude/worktrees/x"; entrypoint = 'cli' }
    Move-Item (Join-Path $project 'moved.jsonl') (Join-Path $root 'home/projects/worktree')
    Assert-Equal 'a worktree counts as use of its repo' 'Alpha True', 'Beta True' (& $module $getRepos)
    (Get-Item (Join-Path $root 'home/projects/worktree/moved.jsonl')).LastWriteTime = Get-Date
    Assert-Equal 'repos sorted by last use' 'Beta True', 'Alpha True' (& $module $getRepos)
    ccl remove (Join-Path $root 'repos/*') | Out-Null
    Assert-Equal 'folders without pins, a worktree as its repo' 'Beta True', 'Alpha True' (& $module $getRepos)
    New-Transcript 'gone' 1 @{ type = 'user'; cwd = "$repoB-gone"; entrypoint = 'cli' }
    Move-Item (Join-Path $project 'gone.jsonl') (Join-Path $root 'home/projects/worktree/moved.jsonl') -Force
    Assert-Equal 'leaves out a folder that is gone' 'Alpha True' (& $module $getRepos)
    ccl add $repoA, $repoB | Out-Null
    Remove-Item (Join-Path $root 'home/projects/worktree') -Recurse

    # Alpha gets the time of its last session with a prompt, Beta was never used.
    $items = @(& $module { Get-RepoItem }) + @($sessions)
    $items[0].Time = $sessions[0].Time
    Assert-Equal 'enter opens the first' $repoA (Invoke-Picker $items (New-Key Enter)).Path
    Assert-Equal 'down, down, up' $repoB (Invoke-Picker $items (New-Key DownArrow), (New-Key DownArrow), (New-Key UpArrow), (New-Key Enter)).Path
    Assert-Equal 'up wraps to the end' 'quoted' (Invoke-Picker $items (New-Key UpArrow), (New-Key Enter)).Id
    Assert-Equal 'filter' 'custom' (Invoke-Picker $items (New-Key R 'r'), (New-Key E 'e'), (New-Key N 'n'), (New-Key Enter)).Id
    Assert-Equal 'enter without a match waits' $repoA (Invoke-Picker $items (New-Key Z '~'), (New-Key Enter), (New-Key UpArrow), (New-Key Backspace), (New-Key Enter)).Path
    Assert-Equal 'escape clears, then quits' 0 @(Invoke-Picker $items (New-Key A 'a'), (New-Key Escape), (New-Key Escape)).Count
    Assert-Equal 'ctrl+c quits' 0 @(Invoke-Picker $items (New-Key C 3 -Control)).Count

    $all = & $module { $script:LauncherView.Tabs }
    $recent = @(& $module { param($i) Select-TabItem $i Recent } $items)
    Assert-Equal 'recent mixes sessions and used repos by time' "Session $repoA", "Repo $repoA", "Session $repoA" ($recent[0..2] | ForEach-Object { "$($_.Kind) $($_.Path)" })
    Assert-Equal 'recent leaves out unused repos' 6 $recent.Count
    Assert-Equal 'starts on the recent tab' 'Repo' (Invoke-Picker $items (New-Key DownArrow), (New-Key Enter) -Tabs $all).Kind
    Assert-Equal 'resume comes after recent' 'custom' (Invoke-Picker $items (New-Key RightArrow), (New-Key DownArrow), (New-Key Enter) -Tabs $all).Id
    Assert-Equal 'starts on new with only unused repos' $repoB (Invoke-Picker $items[1] (New-Key Enter) -Tabs $all).Path
    Assert-Equal 'recent marks a new session' $true ((& $module { param($i) (Format-Screen $i 0 '' 120 20 -Tab Recent) -join "`n" } $recent) -match 'New session in ')

    $tabs = 'Session', 'Repo'
    Assert-Equal 'starts on the resume tab' 'ai' (Invoke-Picker $items (New-Key Enter) -Tabs $tabs).Id
    foreach ($key in 'RightArrow', 'LeftArrow', 'Tab') {
        Assert-Equal "$key switches to new" $repoA (Invoke-Picker $items (New-Key $key), (New-Key Enter) -Tabs $tabs).Path
        Assert-Equal "$key twice returns to resume" 'ai' (Invoke-Picker $items (New-Key $key), (New-Key $key), (New-Key Enter) -Tabs $tabs).Id
    }
    Assert-Equal 'moving stays in the tab' $repoB (Invoke-Picker $items (New-Key RightArrow), (New-Key UpArrow), (New-Key Enter) -Tabs $tabs).Path
    Assert-Equal 'switching keeps the search' $repoB (Invoke-Picker $items (New-Key B 'b'), (New-Key E 'e'), (New-Key T 't'), (New-Key RightArrow), (New-Key Enter) -Tabs $tabs).Path
    Assert-Equal 'starts on new without sessions' $repoA (Invoke-Picker $items[0..1] (New-Key Enter) -Tabs $tabs).Path
    Assert-Equal 'enter in an empty tab waits' $repoA (Invoke-Picker $items[0..1] (New-Key LeftArrow), (New-Key Enter), (New-Key LeftArrow), (New-Key Enter) -Tabs $tabs).Path

    $screen = { param($i, $f, $t) (Format-Screen $i 0 $f 80 20 -Tab $t) -join "`n" }
    Assert-Equal 'highlights the open tab' $true ((& $module $screen $sessions '' Session) -match '\x1b\[7m Resume ' -and (& $module $screen $items[0..1] '' Repo) -match '\x1b\[7m New session ')
    Assert-Equal 'empty tab explains itself' $true ((& $module $screen @() '' Repo) -match 'ccl add')
    Assert-Equal 'search without a match' $true ((& $module $screen @() 'x' Repo) -match 'Nothing matches')

    foreach ($size in @(120, 30), @(40, 8), @(40, 6), @(20, 6), @(20, 5)) {
        $lines = @(& $module { param($i, $w, $h) Format-Screen $i 4 '' $w $h -Tab Session } $sessions $size[0] $size[1])
        $plain = $lines -replace '\x1b\[[0-9;]*m'
        Assert-Equal "fits $($size -join 'x')" $true ($lines.Count -le $size[1] -and -not ($plain | Where-Object Length -ge $size[0]))
        Assert-Equal "selection in view $($size -join 'x')" 1 @($plain -match '^❯').Count
    }

    $calls = & $module {
        param($repo, $session)
        function claude { "$(Split-Path $PWD -Leaf) $args".Trim() }
        Invoke-Choice $repo
        Invoke-Choice $session
    } $items[1] $sessions[0]
    Assert-Equal 'starts claude in the folder' 'Beta', 'Alpha --resume ai' $calls

    # Written by hand, so the tests do not need git.
    $gitRoot = Join-Path $root 'git'
    $site, $plain, $hotfix, $own = 'Site', 'Plain', 'site-hotfix', 'Site/.claude/worktrees/menu' | ForEach-Object {
        (New-Item -ItemType Directory -Force (Join-Path $gitRoot $_ 'src')).Parent.FullName
    }
    foreach ($name in 'hotfix', 'menu', 'deleted') { New-Item -ItemType Directory -Force (Join-Path $site '.git/worktrees' $name) | Out-Null }
    Set-Content (Join-Path $site '.git/HEAD') 'ref: refs/heads/main'
    Set-Content (Join-Path $site '.git/worktrees/hotfix/HEAD') 'ref: refs/heads/feature/login'
    Set-Content (Join-Path $site '.git/worktrees/hotfix/gitdir') (Join-Path $hotfix '.git')
    Set-Content (Join-Path $hotfix '.git') "gitdir: $(Join-Path $site '.git/worktrees/hotfix')"
    # Git can also store relative paths.
    Set-Content (Join-Path $site '.git/worktrees/menu/HEAD') ('a1b2c3d' + '0' * 33)
    Set-Content (Join-Path $site '.git/worktrees/menu/gitdir') '../../../.claude/worktrees/menu/.git'
    Set-Content (Join-Path $own '.git') 'gitdir: ../../../.git/worktrees/menu'
    Set-Content (Join-Path $site '.git/worktrees/deleted/gitdir') (Join-Path $gitRoot 'deleted/.git')

    $branch = { param($p) Get-GitBranch $p }
    Assert-Equal 'branch' 'main' (& $module $branch $site)
    Assert-Equal 'branch in a subfolder' 'main' (& $module $branch (Join-Path $site 'src'))
    Assert-Equal 'branch of a worktree' 'feature/login' (& $module $branch $hotfix)
    Assert-Equal 'commit without a branch' 'a1b2c3d' (& $module $branch $own)
    Assert-Equal 'no branch outside a repo' '' (& $module $branch $plain)
    Set-Content (Join-Path $plain '.git') 'broken'
    Assert-Equal 'no branch for a broken repo' '' (& $module $branch $plain)
    Remove-Item -Force (Join-Path $plain '.git')
    New-Item -ItemType Directory (Join-Path $plain '.git') | Out-Null
    Assert-Equal 'no branch without a HEAD' '' (& $module $branch $plain)
    Set-Content (Join-Path $plain '.git/HEAD') 'ref: refs/heads/.invalid'
    Assert-Equal 'no branch in the reftable format' '' (& $module $branch $plain)

    $previousConfig = $env:CLAUDE_CONFIG_DIR
    try {
        $env:CLAUDE_CONFIG_DIR = Join-Path $root 'git-home'
        ccl add $plain, $site | Out-Null
        $getRows = { Get-RepoItem | ForEach-Object { "$(Split-Path $_.Path -Leaf) $($_.Worktree)" } }
        $rows = & $module $getRows
        Assert-Equal 'worktrees come after their repo' 'Plain False', 'Site False' $rows[0..1]
        Assert-Equal 'lists existing worktrees only' 'menu True', 'site-hotfix True' ($rows | Select-Object -Skip 2 | Sort-Object)

        foreach ($use in @('hotfix', $hotfix, 9), @('menu', $own, 3)) {
            $folder = New-Item -ItemType Directory -Force (Join-Path $env:CLAUDE_CONFIG_DIR 'projects' $use[0])
            New-Transcript $use[0] $use[2] @{ type = 'user'; cwd = $use[1]; entrypoint = 'cli'; gitBranch = "b-$($use[0])" }
            Move-Item (Join-Path $project "$($use[0]).jsonl") $folder
        }
        Assert-Equal 'a used worktree is listed once, by last use' 'Site False', 'menu True', 'site-hotfix True', 'Plain False' (& $module $getRows)

        $gitItems = @(& $module { @(Get-RepoItem) + @(Get-ClaudeSession) })
        $recentRows = & $module { param($i) Select-TabItem $i Recent } $gitItems | ForEach-Object { "$($_.Kind) $(Split-Path $_.Path -Leaf)" }
        Assert-Equal 'recent lists the repo for its own worktree' 'Session menu', 'Repo Site', 'Session site-hotfix', 'Repo site-hotfix' $recentRows

        $typeLogin = 'login'.ToCharArray() | ForEach-Object { New-Key A $_ }
        Assert-Equal 'search a folder by branch' $hotfix (Invoke-Picker $gitItems ($typeLogin + (New-Key Enter))).Path
        $typeMenu = 'b-menu'.ToCharArray() | ForEach-Object { New-Key A $_ }
        Assert-Equal 'search a session by branch' 'menu' (Invoke-Picker $gitItems ($typeMenu + (New-Key Enter))).Id

        $draw = { param($i, $w, $f) (Format-Screen (Select-TabItem $i Repo) 0 $f $w 20 -Tab Repo) -replace '\x1b\[[0-9;]*m' -join "`n" }
        Assert-Equal 'draws worktrees below the repo' $true ((& $module $draw $gitItems 120 '') -match '  Site .* main .*\n.*└ Site \(worktree\) +a1b2c3d .*\n.*└ site-hotfix +feature/login ')
        Assert-Equal 'no branch line in a search' $false ((& $module $draw $gitItems 120 'site') -match '└')
        Assert-Equal 'no branches in a narrow terminal' $false ((& $module $draw $gitItems 40 '') -match 'main|feature')
        $before = (& $module $draw $gitItems 120 '') -split "`n" | Where-Object { $_ -match 'main' }
        $gitItems | Where-Object Path -in $site, $hotfix | Where-Object Kind -eq 'Repo' | ForEach-Object { $_.Changed = $true }
        $after = (& $module $draw $gitItems 120 '') -split "`n" | Where-Object { $_ -match 'main' }
        Assert-Equal 'marks uncommitted changes without moving the columns' ($before -replace 'main  ', 'main *') $after
        $long = $gitItems | Where-Object Path -eq $hotfix | Where-Object Kind -eq 'Repo' | Select-Object *
        $long.Branch = 'x' * 60
        Assert-Equal 'a long branch keeps its mark' $true ((& $module $draw $long 120 '') -match 'x… \*  ')
        foreach ($width in 120, 80, 60, 40, 20) {
            Assert-Equal "branches fit $width" 0 @((& $module $draw $gitItems $width '') -split "`n" | Where-Object Length -ge $width).Count
        }
    }
    finally {
        $env:CLAUDE_CONFIG_DIR = $previousConfig
    }

    $waitForCheck = {
        param($check)
        $watch = [Diagnostics.Stopwatch]::StartNew()
        do { Update-ChangeCheck $check; Start-Sleep -Milliseconds 20 } while ($check.Running.Count -and $watch.Elapsed.TotalSeconds -lt 60)
    }
    $folderItem = { param($p) New-RepoItem $p $null }
    if (Get-Command git -CommandType Application -ErrorAction Ignore) {
        $changed = foreach ($name in 'clean', 'untracked', 'staged', 'one', 'two', 'three') {
            $folder = (New-Item -ItemType Directory -Force (Join-Path $root 'changes' $name)).FullName
            git init -q $folder
            if ($name -eq 'clean') {
                New-Item -ItemType Directory (Join-Path $folder '.claude/worktrees/x') | Out-Null
                Set-Content (Join-Path $folder '.claude/worktrees/x/file') 'x'
            }
            if ($name -in 'untracked', 'staged') { Set-Content (Join-Path $folder 'file') 'x' }
            if ($name -eq 'staged') { git -C $folder -c core.autocrlf=false add file }
            & $module $folderItem $folder
        }
        $changed += $brokenRepo = & $module $folderItem $site
        $check = & $module { param($i) New-ChangeCheck $i } $changed
        $results = & $module $waitForCheck $check
        Assert-Equal 'finds uncommitted changes' 'untracked', 'staged' ($changed | Where-Object Changed | ForEach-Object { Split-Path $_.Path -Leaf })
        Assert-Equal 'asks for a redraw' $true ($results -contains $true)
        Assert-Equal 'checks every folder' 0 ($check.Queue.Count + $check.Running.Count)
        Assert-Equal 'no mark when git fails' $false $brokenRepo.Changed
    }
    else { Write-Host 'skip  uncommitted changes, because git is not installed' }

    $path = $env:PATH
    try {
        $env:PATH = $root
        Assert-Equal 'no check without git' 0 (& $module { param($i) New-ChangeCheck $i } (& $module $folderItem $site)).Queue.Count
    }
    finally { $env:PATH = $path }

    $slow = Start-Process (Get-Process -Id $PID).Path '-NoProfile', '-Command', 'Start-Sleep 60' -PassThru
    $slowId = $slow.Id
    $check = & $module { New-ChangeCheck @() }
    $check.Timeout = [timespan]::Zero
    $check.Running.Add(@{
        Item = & $module $folderItem $site; Process = $slow; Watch = [Diagnostics.Stopwatch]::StartNew()
        Line = [Threading.Tasks.TaskCompletionSource[string]]::new().Task
    })
    Assert-Equal 'gives up on a slow check' 'False 0' "$(& $module { param($c) Update-ChangeCheck $c } $check) $($check.Running.Count)"
    Wait-Process -Id $slowId -Timeout 10 -ErrorAction Ignore
    Assert-Equal 'stops a slow check' $null (Get-Process -Id $slowId -ErrorAction Ignore)
    Assert-Equal 'a redraw keeps the selection and the search' 'custom' (Invoke-Picker $items (New-Key E 'e'), (New-Key W 'w'), $null, (New-Key Backspace), (New-Key DownArrow), $null, (New-Key Enter) -Tabs 'Session').Id

    New-Transcript 'branch' 0 @{ type = 'user'; cwd = $repoA; entrypoint = 'cli'; gitBranch = 'first' }, @{ type = 'user'; gitBranch = 'last' }, @{ type = 'user'; text = '{"gitBranch":"fake"}' }
    New-Transcript 'detached' 1 @{ type = 'user'; cwd = $repoA; entrypoint = 'cli'; gitBranch = 'HEAD' }
    New-Transcript 'large' 2 @{ type = 'user'; cwd = $repoA; entrypoint = 'cli'; gitBranch = 'start' }, @{ type = 'user'; text = 'x' * 300KB }
    Assert-Equal 'branch of a session' 'last', '', 'start', '' (& $module { Get-ClaudeSession 4 }).Branch
    'branch', 'detached', 'large' | ForEach-Object { Remove-Item (Join-Path $project "$_.jsonl") }

    Assert-Equal 'claude ready' 'Ready' (Get-Status 0 0)
    Assert-Equal 'claude broken' 'Broken' (Get-Status 1 0)
    Assert-Equal 'claude signed out' 'SignedOut' (Get-Status 0 1)
    Assert-Equal 'the launcher ignores the sign-in' 'Ready' (Get-Status 0 1 -SkipSignIn)
    Assert-Equal 'claude that cannot start' 'Broken' (& $module { function claude { throw 'bad image' }; Get-ClaudeStatus })

    $pwsh = (Get-Process -Id $PID).Path
    $path = $env:PATH
    try {
        $env:PATH = $root
        $output = & $pwsh -NoProfile -File (Join-Path $PSScriptRoot '../ccl.ps1') *>&1 | Out-String
        Assert-Equal 'ccl without claude exits with 1' 1 $LASTEXITCODE
        Assert-Equal 'ccl without claude explains the setup' $true ($output -match 'Claude Code is not set up' -and $output -notmatch 'Exception|ccl\.ps1:')
    }
    finally {
        $env:PATH = $path
    }

    $entry = "<id>https://www.powershellgallery.com/api/v2/Packages(Id='{0}',Version='{1}')</id>"
    $feed = ($entry -f 'ClaudeCodeLauncherHelper', '500.0'), ($entry -f 'ClaudeCodeLauncher', '99.1.0') -join "`n"
    Assert-Equal 'latest version, not of a similar package' '99.1.0' "$(& $module { param($f) Find-LatestVersion $f } $feed)"
    Assert-Equal 'package not in the feed' $null (& $module { Find-LatestVersion '<feed></feed>' })

    $notice = { param($task) Get-UpdateNotice $task }
    $cache = Join-Path $root 'home/launcher-latest-version.txt'
    $current = "$(& $module { Get-CurrentVersion })"
    Assert-Equal 'no notice without a known version' $null (& $module $notice)
    Assert-Equal 'notice for a newer version' $true ((& $module $notice ([Threading.Tasks.Task]::FromResult($feed))) -match "$current → 99\.1\.0")
    Assert-Equal 'latest version is remembered' $true ((& $module $notice) -match '99\.1\.0')
    Assert-Equal 'no new check on the same day' $null (& $module { Start-UpdateCheck })
    $offline = [Threading.Tasks.Task]::FromException[string]([Net.Http.HttpRequestException]::new('offline'))
    Assert-Equal 'offline keeps the remembered version' $true ((& $module $notice $offline) -match '99\.1\.0')
    $watch = [Diagnostics.Stopwatch]::StartNew()
    & $module $notice ([Threading.Tasks.TaskCompletionSource[string]]::new().Task) | Out-Null
    Assert-Equal 'a slow check does not block' $true ($watch.Elapsed.TotalSeconds -lt 3)
    Set-Content $cache $current
    Assert-Equal 'no notice on the latest version' $null (& $module $notice)

    $fromGallery = (New-Item -ItemType Directory -Force (Join-Path $root 'gallery/ClaudeCodeLauncher')).FullName
    Assert-Equal 'installed from a zip' 'Zip' (& $module { param($f) Get-InstallKind $f } $fromGallery)
    New-Item (Join-Path $fromGallery '..' '.git') | Out-Null
    Assert-Equal 'installed from a clone' 'Git' (& $module { param($f) Get-InstallKind $f } $fromGallery)
    New-Item (Join-Path $fromGallery 'PSGetModuleInfo.xml') | Out-Null
    Assert-Equal 'installed from the gallery' 'Gallery' (& $module { param($f) Get-InstallKind $f } $fromGallery)

    $update = {
        param($kind, $feed, $installed)
        function Invoke-WebRequest { if ($feed) { [pscustomobject]@{ Content = $feed } } else { throw 'offline' } }
        function Update-PSResource { }
        function Get-Module { [pscustomobject]@{ Version = [version] $installed } }
        try { Update-Launcher $kind 6>&1 | Out-String } catch { $_.Exception.Message }
    }
    Assert-Equal 'update' $true ((& $module $update Gallery $feed 99.1.0) -match "from $current to 99\.1\.0")
    Assert-Equal 'update that did not install' $true ((& $module $update Gallery $feed $current) -match 'failed')
    Assert-Equal 'nothing to update' $true ((& $module $update Gallery ($entry -f 'ClaudeCodeLauncher', $current) $current) -match 'up to date')
    Assert-Equal 'update offline' $true ((& $module $update Gallery '' $current) -match 'Could not check.*offline')
    Assert-Equal 'update of a clone' $true ((& $module $update Git $feed $current) -match 'git -C .* pull')

    $edit = { param($list, $folder, $remove) Edit-PathList $list $folder -Remove:$remove }
    Assert-Equal 'adds to PATH' 'C:\a;%X%\b;D:\bin' (& $module $edit 'C:\a;%X%\b' 'D:\bin')
    Assert-Equal 'keeps an existing PATH entry' 'D:\bin\;C:\a' (& $module $edit 'D:\bin\;C:\a' 'D:\bin')
    Assert-Equal 'removes from PATH' 'C:\a' (& $module $edit 'C:\a;D:\bin\' 'D:\bin' $true)

    $bin = & $module { param($f) New-Shim $f } (Join-Path $root 'shim')
    $modulePath = $env:PSModulePath
    try {
        $env:PSModulePath = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path + [IO.Path]::PathSeparator + $modulePath
        $shim = Join-Path $bin '../ccl.ps1'
        Assert-Equal 'command for other shells takes arguments' $repoB (& $pwsh -NoProfile -File $shim remove $repoA)
        Assert-Equal 'command for other shells shows the help' $true ((& $pwsh -NoProfile -File $shim help | Out-String) -match 'ccl init')
        Assert-Equal 'command for other shells checks the number' $true ((& $pwsh -NoProfile -File $shim sessions 0 *>&1 | Out-String) -match 'from 1 to 1000')
        foreach ($entry in $shim, (Join-Path $PSScriptRoot '../ccl.ps1')) {
            $output = & $pwsh -NoProfile -File $entry init *>&1 | Out-String
            Assert-Equal 'init finishes without questions' $true ($LASTEXITCODE -eq 0 -and $output -match 'Open a new terminal')
            foreach ($argument in 'unknown', '-Update') {
                $output = & $pwsh -NoProfile -File $entry $argument *>&1 | Out-String
                Assert-Equal "unknown command $argument" $true ($LASTEXITCODE -eq 1 -and $output -match "Unknown command '$argument'" -and $output -notmatch 'ccl\.ps1:')
            }
            $output = & $pwsh -NoProfile -File $entry --help *>&1 | Out-String
            Assert-Equal '--help shows the help' $true ($output -match 'ccl add <folder>')
            $output = & $pwsh -NoProfile -File $entry add *>&1 | Out-String
            Assert-Equal 'add without a folder' $true ($LASTEXITCODE -eq 1 -and $output -match 'Which folder')
            $output = & $pwsh -NoProfile -File $entry add $repoA $repoB
            Assert-Equal 'add with several folders' $repoA, $repoB $output
        }
        if ($IsWindows) { Assert-Equal 'command for cmd' $true ((& (Join-Path $bin 'ccl.cmd') help | Out-String) -match 'ccl init') }
    }
    finally {
        $env:PSModulePath = $modulePath
    }

    Assert-Equal 'claude folders' $repoA (& $module { Get-ClaudeFolder }).Path

    foreach ($size in @(120, 30), @(40, 8), @(20, 7), @(20, 6), @(20, 5)) {
        $withNotice = @(& $module { param($i, $w, $h) Format-Screen $i 1 '' $w $h ($script:LauncherView + @{ Notice = 'Update available: ' + 'x' * 200 }) Session } $sessions $size[0] $size[1])
        $plainNotice = $withNotice -replace '\x1b\[[0-9;]*m'
        Assert-Equal "notice fits $($size -join 'x')" $true ($withNotice.Count -le $size[1] -and -not ($plainNotice | Where-Object Length -ge $size[0]))
        Assert-Equal "notice on top $($size -join 'x')" ($size[1] -gt 6) ($plainNotice[0] -match '^Update available')
    }
}
finally {
    $env:CLAUDE_CONFIG_DIR = $previousHome
    Remove-Item -LiteralPath $root -Recurse -Force
}

if ($script:failed) { Write-Host "$script:failed failed"; exit 1 }
Write-Host 'All passed'
