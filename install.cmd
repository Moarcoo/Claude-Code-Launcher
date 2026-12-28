@echo off
setlocal
if not exist "%~dp0install.ps1" goto zipped

set "PWSH=pwsh"
where pwsh >nul 2>nul && goto run
set "PWSH=%ProgramFiles%\PowerShell\7\pwsh.exe"
if exist "%PWSH%" goto run

echo Claude Code Launcher needs PowerShell 7, which is not installed.
choice /c YN /m "Install it now with winget"
if errorlevel 2 goto manual
winget install --id Microsoft.PowerShell --exact --source winget
if exist "%PWSH%" goto run
set "PWSH=pwsh"
where pwsh >nul 2>nul && goto run

:zipped
echo Extract the whole zip first, then run install.cmd from the extracted folder.
set "CODE=1"
goto end

:manual
echo Install PowerShell 7 from https://aka.ms/powershell and run install.cmd again.
set "CODE=1"
goto end

:run
"%PWSH%" -NoLogo -NoProfile -ExecutionPolicy Bypass -File "%~dp0install.ps1" %*
set "CODE=%errorlevel%"

:end
pause
exit /b %CODE%
