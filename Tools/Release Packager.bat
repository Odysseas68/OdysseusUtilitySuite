@echo off
rem OUS Release Packager: launch the interactive Windows PowerShell console.
rem Python owns production selection, local packaging, and archive validation.
setlocal DisableDelayedExpansion
pushd "%~dp0"
if errorlevel 1 goto location_error
set "launcher_host="
for %%P in (pwsh.exe) do set "launcher_host=%%~$PATH:P"
if not defined launcher_host set "launcher_host=%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe"
"%launcher_host%" -NoLogo -NoProfile -File "%~dp0release_packager.ps1"
set "launcher_exit=%errorlevel%"
popd
if not "%launcher_exit%"=="0" (
    echo ERROR: Release Packager launcher exited with code %launcher_exit%.
    echo Check the error above. If script execution was blocked, consult your administrator.
    pause
)
exit /b %launcher_exit%

:location_error
echo ERROR: Could not open the Release Packager launcher directory.
pause
exit /b 1
