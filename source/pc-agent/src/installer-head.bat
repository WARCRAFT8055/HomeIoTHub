@echo off
rem Home Control PC helper: ONE-FILE installer. Double-click it (it asks for administrator rights once).
rem It installs an invisible startup task that runs as SYSTEM, opens TCP 8765 for your home network only,
rem starts the helper and then checks that the helper really answers. Log: C:\ProgramData\HomeControl\install.log
setlocal
set "SELF=%~f0"

if not defined HC_TEST (
    fltmc >nul 2>&1 || (
        if "%~1"=="elevated" (
            echo Could not get administrator rights. Right-click this file and choose "Run as administrator".
            pause
            exit /b 1
        )
        echo Asking for administrator rights...
        powershell -NoProfile -Command "Start-Process -FilePath '%SELF%' -ArgumentList 'elevated' -Verb RunAs"
        exit /b
    )
)

powershell -NoProfile -Command "$t = Get-Content -Raw -LiteralPath $env:SELF; $m = '#PS-' + 'BEGIN'; $i = $t.IndexOf($m); & ([scriptblock]::Create($t.Substring($i)))"
set "RC=%errorlevel%"
echo.
if not "%RC%"=="0" (
    echo THE INSTALL FAILED. The lines above say why. Send them, and C:\ProgramData\HomeControl\install.log, if you want help.
) else (
    echo Done. In the app: Settings, PC helper should say "Answering".
)
if not defined HC_TEST pause
exit /b %RC%
#PS-BEGIN
