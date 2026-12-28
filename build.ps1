#Requires -Version 7.2
<#
.SYNOPSIS
Runs the tests and puts everything needed to install ccl in dist/ClaudeCodeLauncher-<version>.zip.
#>
$ErrorActionPreference = 'Stop'

& (Get-Process -Id $PID).Path -NoProfile -File (Join-Path $PSScriptRoot 'tests' 'ClaudeCodeLauncher.Tests.ps1')
if ($LASTEXITCODE) { throw 'The tests failed, no zip was made.' }

$version = (Import-PowerShellDataFile (Join-Path $PSScriptRoot 'ClaudeCodeLauncher' 'ClaudeCodeLauncher.psd1')).ModuleVersion
$dist = Join-Path $PSScriptRoot 'dist'
$zip = Join-Path $dist "ClaudeCodeLauncher-$version.zip"
$staging = Join-Path ([IO.Path]::GetTempPath()) "claude-launcher-build-$([guid]::NewGuid())"
$folder = Join-Path $staging 'ClaudeCodeLauncher'

try {
    New-Item -ItemType Directory -Force -Path $dist, $folder | Out-Null
    foreach ($item in 'install.cmd', 'install.ps1', 'ccl.ps1', 'README.md', 'LICENSE', 'bin', 'ClaudeCodeLauncher') {
        Copy-Item -LiteralPath (Join-Path $PSScriptRoot $item) -Destination $folder -Recurse
    }
    Compress-Archive -LiteralPath $folder -DestinationPath $zip -Force
}
finally {
    Remove-Item -LiteralPath $staging -Recurse -Force -ErrorAction SilentlyContinue
}

Write-Host "Created $zip"
