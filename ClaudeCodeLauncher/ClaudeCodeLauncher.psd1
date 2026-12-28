@{
    RootModule        = 'ClaudeCodeLauncher.psm1'
    ModuleVersion     = '0.2.1'
    GUID              = '6f0c1c1e-5f0b-4d53-9a3e-2b7a5d0f8c41'
    Author            = 'Mobe'
    Description       = 'Pick a pinned repository or a previous session before starting Claude Code.'
    PowerShellVersion = '7.2'
    FunctionsToExport = @('Start-ClaudeCodeLauncher')
    CmdletsToExport   = @()
    VariablesToExport = @()
    AliasesToExport   = @('ccl')
    PrivateData       = @{
        PSData = @{
            Tags       = @('Claude', 'ClaudeCode', 'launcher', 'sessions')
            ProjectUri = 'https://github.com/Moarcoo/Claude-Code-Launcher'
            LicenseUri = 'https://github.com/Moarcoo/Claude-Code-Launcher/blob/main/LICENSE'
        }
    }
}
