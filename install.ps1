#Requires -Version 7.2
<#
.SYNOPSIS
Installs the ccl command: offers to install Claude Code if it is missing, adds ccl to your user PATH and lets you
choose the folders to pin.
.EXAMPLE
./install.ps1
.EXAMPLE
./install.ps1 -Repos D:\Repos\*
Pins these folders instead of asking.
.EXAMPLE
./install.ps1 -Uninstall
#>
param(
    [string[]] $Repos,
    [switch] $Uninstall
)

$ErrorActionPreference = 'Stop'
$bin = Join-Path $PSScriptRoot 'bin'
$ccl = Join-Path $PSScriptRoot 'ccl.ps1'
$interactive = -not ($Repos -or [Console]::IsInputRedirected -or [Console]::IsOutputRedirected)

function Edit-PathList([string] $List, [string] $Folder, [switch] $Remove) {
    $entries = @($List -split ';' | Where-Object { $_ -and $_.TrimEnd('\') -ne $Folder })
    if (-not $Remove) { $entries += $Folder }
    $entries -join ';'
}

function Edit-UserPath([string] $Folder, [switch] $Remove) {
    # [Environment]::SetEnvironmentVariable would replace variables such as %USERPROFILE% in PATH by their value.
    $key = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey('Environment', $true)
    try {
        $current = $key.GetValue('Path', '', 'DoNotExpandEnvironmentNames')
        $key.SetValue('Path', (Edit-PathList $current $Folder -Remove:$Remove), 'ExpandString')
    }
    finally {
        $key.Dispose()
    }

    # Writing any variable through .NET tells running programs, such as Explorer, to reload the environment.
    [Environment]::SetEnvironmentVariable('CLAUDE_LAUNCHER_REFRESH', '1', 'User')
    [Environment]::SetEnvironmentVariable('CLAUDE_LAUNCHER_REFRESH', $null, 'User')
    $env:Path = Edit-PathList $env:Path $Folder -Remove:$Remove
}

function Confirm-Step([string] $Question) {
    (Read-Host "$Question [Y/n]") -match '^\s*(y|yes)?\s*$'
}

function Install-ClaudeCode {
    if ($IsWindows) {
        # A separate process, so that an exit in the downloaded script does not end this one.
        & (Get-Process -Id $PID).Path -NoProfile -ExecutionPolicy Bypass -Command 'irm https://claude.ai/install.ps1 | iex'
    }
    else {
        bash -c 'curl -fsSL https://claude.ai/install.sh | bash'
    }

    $folder = Join-Path $HOME '.local' 'bin'
    if ((Get-Command claude -ErrorAction SilentlyContinue) -or -not (Test-Path (Join-Path $folder 'claude*'))) { return }

    if ($IsWindows) { Edit-UserPath $folder } else { $env:PATH += ":$folder" }
}

if ($Uninstall) {
    if ($IsWindows) {
        Edit-UserPath $bin -Remove
        Write-Host "Removed $bin from your user PATH."
    }
    else {
        Write-Host "Remove $bin from the PATH line in your shell profile."
    }
    return
}

if ($IsWindows) {
    # Windows marks downloaded files, and PowerShell then refuses to run ccl.ps1.
    Get-ChildItem -LiteralPath $PSScriptRoot -Recurse -File | Unblock-File
}

$module = Import-Module (Join-Path $PSScriptRoot 'ClaudeLauncher' 'ClaudeLauncher.psd1') -Force -PassThru
if ($interactive) {
    if ((& $module { Get-ClaudeStatus }) -eq 'Missing' -and (Confirm-Step 'Claude Code is not installed. Install it now?')) {
        try { Install-ClaudeCode } catch { Write-Warning "Installing Claude Code failed: $($_.Exception.Message)" }
    }
    if ((& $module { Get-ClaudeStatus }) -eq 'SignedOut' -and (Confirm-Step 'You are not signed in to Claude Code. Sign in now?')) {
        claude auth login
    }
}

if ($IsWindows) {
    Edit-UserPath $bin
    Write-Host "Added $bin to your user PATH."
}
else {
    chmod +x (Join-Path $bin 'ccl')
    Write-Host "Add this line to your shell profile: export PATH=`"`$PATH:$bin`""
}

if ($Repos) { & $ccl -Add $Repos } else { & $ccl -Setup }
Write-Host 'Done. Open a new terminal and run: ccl'
