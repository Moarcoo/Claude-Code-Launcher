#Requires -Version 7.2
<#
.SYNOPSIS
Runs the tests and puts everything needed to install ccl in dist/ClaudeLauncher-<version>.zip.
#>
$ErrorActionPreference = 'Stop'

& (Get-Process -Id $PID).Path -NoProfile -File (Join-Path $PSScriptRoot 'tests' 'ClaudeLauncher.Tests.ps1')
if ($LASTEXITCODE) { throw 'The tests failed, no zip was made.' }

$version = (Import-PowerShellDataFile (Join-Path $PSScriptRoot 'ClaudeLauncher' 'ClaudeLauncher.psd1')).ModuleVersion
$dist = Join-Path $PSScriptRoot 'dist'
$zip = Join-Path $dist "ClaudeLauncher-$version.zip"
$staging = Join-Path ([IO.Path]::GetTempPath()) "claude-launcher-build-$([guid]::NewGuid())"
$folder = Join-Path $staging 'ClaudeLauncher'

try {
    New-Item -ItemType Directory -Force -Path $dist, $folder | Out-Null
    foreach ($item in 'install.cmd', 'install.ps1', 'ccl.ps1', 'README.md', 'bin', 'ClaudeLauncher') {
        Copy-Item -LiteralPath (Join-Path $PSScriptRoot $item) -Destination $folder -Recurse
    }
    Compress-Archive -LiteralPath $folder -DestinationPath $zip -Force
}
finally {
    Remove-Item -LiteralPath $staging -Recurse -Force -ErrorAction SilentlyContinue
}

Write-Host "Created $zip"
