@echo off
rem Home Control PC helper: ONE-FILE uninstaller. Removes the startup task, the firewall rule and the files.
setlocal
set "SELF=%~f0"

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

powershell -NoProfile -Command "Stop-ScheduledTask -TaskName HomeControlAgent -ErrorAction SilentlyContinue; Unregister-ScheduledTask -TaskName HomeControlAgent -Confirm:$false -ErrorAction SilentlyContinue; Remove-NetFirewallRule -DisplayName HomeControlAgent -ErrorAction SilentlyContinue; Start-Sleep -Seconds 2; Remove-Item -LiteralPath (Join-Path $env:ProgramData 'HomeControl') -Recurse -Force -ErrorAction SilentlyContinue"

echo.
echo The Home Control PC helper has been removed.
pause
