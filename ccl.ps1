#Requires -Version 7.2
[CmdletBinding(DefaultParameterSetName = 'Pick', PositionalBinding = $false)]
param(
    [Parameter(Mandatory, Position = 0, ParameterSetName = 'Init')] [string] $Command,
    [Parameter(Mandatory, ParameterSetName = 'Setup', DontShow)] [switch] $Setup,
    [Parameter(Mandatory, ParameterSetName = 'Add')] [string[]] $Add,
    [Parameter(Mandatory, ParameterSetName = 'Remove')] [string[]] $Remove,
    [Parameter(ParameterSetName = 'Pick')] [int] $Sessions,
    [Parameter(Mandatory, ParameterSetName = 'Update')] [switch] $Update,
    [Parameter(Mandatory, ParameterSetName = 'Help')] [Alias('h', '-help')] [switch] $Help
)

Import-Module (Join-Path $PSScriptRoot 'ClaudeCodeLauncher' 'ClaudeCodeLauncher.psd1')
try {
    Start-ClaudeCodeLauncher @PSBoundParameters
}
catch {
    Write-Host $_.Exception.Message -ForegroundColor Yellow
    exit 1
}
