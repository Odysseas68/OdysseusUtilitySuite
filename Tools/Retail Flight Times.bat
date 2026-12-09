@echo off
rem OUS Retail Flight Times: launch the interactive Windows PowerShell console.
rem Python owns candidate generation, validation, and approved database promotion.
setlocal DisableDelayedExpansion
pushd "%~dp0"
if errorlevel 1 goto location_error
set "launcher_host="
for %%P in (pwsh.exe) do set "launcher_host=%%~$PATH:P"
if not defined launcher_host set "launcher_host=%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe"
"%launcher_host%" -NoLogo -NoProfile -File "%~dp0retail_flight_times.ps1"
set "launcher_exit=%errorlevel%"
popd
if not "%launcher_exit%"=="0" (
    echo ERROR: Retail Flight Times launcher exited with code %launcher_exit%.
    echo Check the error above. If script execution was blocked, consult your administrator.
    pause
)
exit /b %launcher_exit%

:location_error
echo ERROR: Could not open the Retail Flight Times launcher directory.
pause
exit /b 1
