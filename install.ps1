#Requires -Version 7.2
<#
.SYNOPSIS
Adds the ccl command in this folder to your user PATH and lets you choose the folders to pin.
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

if ($IsWindows) {
    # Windows marks downloaded files, and PowerShell then refuses to run ccl.ps1.
    Get-ChildItem -LiteralPath $PSScriptRoot -Recurse -File | Unblock-File
}
$module = Import-Module (Join-Path $PSScriptRoot 'ClaudeCodeLauncher' 'ClaudeCodeLauncher.psd1') -Force -PassThru

if ($Uninstall) {
    if ($IsWindows) {
        & $module { param($folder) Edit-UserPath $folder -Remove } $bin
        Write-Host "Removed $bin from your user PATH."
    }
    else {
        Write-Host "Remove $bin from the PATH line in your shell profile."
    }
    return
}

& $module { param($folder) Add-ToPath $folder } $bin
if ($Repos) { & $ccl -Add $Repos } else { & $ccl -Setup }
Write-Host 'Done. Open a new terminal and run: ccl'
