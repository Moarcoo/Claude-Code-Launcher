#Requires -Version 7.2
Import-Module (Join-Path $PSScriptRoot 'ClaudeCodeLauncher' 'ClaudeCodeLauncher.psd1')
try {
    Start-ClaudeCodeLauncher @args
}
catch {
    Write-Host $_.Exception.Message -ForegroundColor Yellow
    exit 1
}
