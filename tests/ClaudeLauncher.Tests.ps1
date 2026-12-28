#Requires -Version 7.2
$ErrorActionPreference = 'Stop'
$root = Join-Path ([IO.Path]::GetTempPath()) "claude-launcher-$([guid]::NewGuid())"
$previousHome = $env:CLAUDE_CONFIG_DIR
$env:CLAUDE_CONFIG_DIR = Join-Path $root 'home'
$module = Import-Module (Join-Path $PSScriptRoot '../ClaudeLauncher/ClaudeLauncher.psd1') -Force -PassThru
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

function Invoke-Picker($Item, [object[]] $Keys, [switch] $Multiple) {
    $queue = [Collections.Queue]::new($Keys)
    & $module { param($i, $k, $m) Read-Choice $i { $k.Dequeue() }.GetNewClosure() {} -Multiple:$m } $Item $queue $Multiple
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

    Assert-Equal 'no pins at first' 0 @(& $module { Get-RepoItem }).Count
    Assert-Equal 'pin by wildcard' $repoA, $repoB (ccl -Add (Join-Path $root 'repos/*'))
    Assert-Equal 'pin twice' $repoA, $repoB (ccl -Add $repoA)
    Assert-Equal 'unpin' $repoB (ccl -Remove $repoA)
    Assert-Equal 'unpin the last' 0 @(ccl -Remove $repoB).Count
    Assert-Equal 'pin again' $repoA, $repoB (ccl -Add $repoA, $repoB)

    Assert-Equal 'help' $true ((ccl -Help) -match 'ccl -Add')

    $items = @(& $module { Get-RepoItem }) + @($sessions)
    Assert-Equal 'enter opens the first' $repoA (Invoke-Picker $items (New-Key Enter)).Path
    Assert-Equal 'tab goes to sessions' 'ai' (Invoke-Picker $items (New-Key Tab), (New-Key Enter)).Id
    Assert-Equal 'down, down, up' $repoB (Invoke-Picker $items (New-Key DownArrow), (New-Key DownArrow), (New-Key UpArrow), (New-Key Enter)).Path
    Assert-Equal 'up wraps to the end' 'quoted' (Invoke-Picker $items (New-Key UpArrow), (New-Key Enter)).Id
    Assert-Equal 'filter' 'custom' (Invoke-Picker $items (New-Key R 'r'), (New-Key E 'e'), (New-Key N 'n'), (New-Key Enter)).Id
    Assert-Equal 'enter without a match waits' $repoA (Invoke-Picker $items (New-Key Z '~'), (New-Key Enter), (New-Key Tab), (New-Key UpArrow), (New-Key Backspace), (New-Key Enter)).Path
    Assert-Equal 'escape clears, then quits' 0 @(Invoke-Picker $items (New-Key A 'a'), (New-Key Escape), (New-Key Escape)).Count
    Assert-Equal 'ctrl+c quits' 0 @(Invoke-Picker $items (New-Key C 3 -Control)).Count

    foreach ($size in @(120, 30), @(40, 8), @(20, 5)) {
        $lines = @(& $module { param($i, $w, $h) Format-Screen $i 4 '' $w $h } $items $size[0] $size[1])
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

    $gitRepo = (New-Item -ItemType Directory -Force (Join-Path $root 'repos/Git')).FullName
    $deep = (New-Item -ItemType Directory -Force (Join-Path $gitRepo 'src/deep')).FullName
    New-Item -ItemType Directory -Force (Join-Path $gitRepo '.git') | Out-Null
    Set-Content (Join-Path $deep 'file.txt') 'x'
    $history = Join-Path $root 'history.txt'
    Set-Content $history "cd $repoA", 'cd relative', 'git status', "Set-Location -Path '$deep'", 'cd ..', "cd `"$repoB`"", 'cd ~'
    Assert-Equal 'folders from the history, newest first' $HOME, $repoB, $deep, $repoA (& $module { param($f) Get-HistoryFolder $f } $history).Path

    if ($IsWindows) {
        $recent = (New-Item -ItemType Directory -Force (Join-Path $root 'recent')).FullName
        $link = (New-Object -ComObject WScript.Shell).CreateShortcut((Join-Path $recent 'file.lnk'))
        $link.TargetPath = Join-Path $deep 'file.txt'
        $link.Save()
        Assert-Equal 'target of a recent shortcut' (Join-Path $deep 'file.txt') (& $module { param($f) Get-RecentShortcut $f } $recent).Path
    }
    Assert-Equal 'git root of a file' $gitRepo (& $module { param($f) Find-GitRoot $f } (Join-Path $deep 'file.txt'))

    Assert-Equal 'claude folders' $repoA (& $module { Get-ClaudeFolder }).Path

    $getSetup = {
        param($a, $b, $git, $claude)
        function Get-RecentFolder { foreach ($p in $a, $b, $git, "$git/", $HOME, "$git-gone", ($IsWindows ? "$env:windir\System32" : '/')) { [pscustomobject]@{ Path = $p; Time = $null } } }
        Get-SetupItem -IncludeClaude:$claude
    }
    ccl -Remove (Join-Path $root 'repos/*') | Out-Null
    $setup = @(& $module $getSetup $repoA $repoB $gitRepo $true)
    Assert-Equal 'setup lists claude folders first, without duplicates' "Claude $repoA", "Recent $repoB", "Recent $gitRepo" ($setup | ForEach-Object { "$($_.Kind) $($_.Path)" })
    Assert-Equal 'first setup selects claude folders' $true, $false, $false $setup.Checked
    Assert-Equal 'setup without claude' 'Recent', 'Recent', 'Recent' (& $module $getSetup $repoA $repoB $gitRepo $false).Kind

    ccl -Add $repoB | Out-Null
    $setup = @(& $module $getSetup $repoA $repoB $gitRepo $true)
    Assert-Equal 'later setup selects only the pins' 'Pinned True', 'Claude False', 'Recent False' ($setup | ForEach-Object { "$($_.Kind) $($_.Checked)" })

    Assert-Equal 'enter confirms the selection' $true (Invoke-Picker $setup (New-Key Spacebar ' '), (New-Key DownArrow), (New-Key Spacebar ' '), (New-Key Enter) -Multiple)
    Assert-Equal 'space toggles' $false, $true, $false $setup.Checked
    Assert-Equal 'escape skips the selection' 0 @(Invoke-Picker $setup (New-Key Escape) -Multiple).Count

    foreach ($size in @(120, 30), @(40, 8), @(20, 5)) {
        $lines = @(& $module { param($i, $w, $h) Format-Screen $i 1 '' $w $h $script:SetupView } $setup $size[0] $size[1])
        $plain = $lines -replace '\x1b\[[0-9;]*m'
        Assert-Equal "setup fits $($size -join 'x')" $true ($lines.Count -le $size[1] -and -not ($plain | Where-Object Length -ge $size[0]))
        Assert-Equal "setup shows the selected box $($size -join 'x')" 1 @($plain -match '^❯.*\[x\]').Count
    }
}
finally {
    $env:CLAUDE_CONFIG_DIR = $previousHome
    Remove-Item -LiteralPath $root -Recurse -Force
}

if ($script:failed) { Write-Host "$script:failed failed"; exit 1 }
Write-Host 'All passed'
