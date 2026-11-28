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
$ErrorActionPreference = 'Stop'
$test = [bool]$env:HC_TEST
$port = if ($test) { 8769 } else { 8765 }
$dir = if ($test) { Join-Path $env:TEMP 'hc-test' } else { Join-Path $env:ProgramData 'HomeControl' }
$log = Join-Path $dir 'install.log'

function Say($m) {
    Write-Host $m
    try { Add-Content -LiteralPath $log -Value ('{0} {1}' -f (Get-Date -Format s), $m) } catch {}
}

# Ask the helper something over TCP, exactly as the app does.
function Ask($token, $command, $p) {
    $c = [System.Net.Sockets.TcpClient]::new()
    try {
        $c.ReceiveTimeout = 3000
        $c.SendTimeout = 3000
        $c.Connect('127.0.0.1', $p)
        $s = $c.GetStream()
        $w = [System.IO.StreamWriter]::new($s, [System.Text.UTF8Encoding]::new($false))
        $w.NewLine = "`n"
        $w.AutoFlush = $true
        $w.WriteLine("$token $command")
        $r = [System.IO.StreamReader]::new($s, [System.Text.Encoding]::UTF8)
        return $r.ReadLine()
    }
    finally { $c.Close() }
}

try {
    New-Item -ItemType Directory -Force $dir | Out-Null
    Say "Installing the Home Control PC helper into $dir"

    $agentText = @'
# Home Control PC helper.
# Listens on one TCP port for one-line commands from the Home Control app:
#   "<token> STATUS"    -> OK locked=0|1 user=<name> up=<seconds since boot>
#   "<token> SHUTDOWN"  -> OK   (the PC shuts down in 5 seconds)
# Anything else, or a wrong token, gets "ERR". It cannot run any other command.
# Runs as SYSTEM from a scheduled task at startup, so it is up before anyone signs in.
param(
    [int]$Port = 8765,
    [string]$Bind = '0.0.0.0',
    [switch]$DryRun,   # answer SHUTDOWN with "OK dryrun" and do nothing (for testing)
    [string]$LogPath = (Join-Path (Join-Path $env:ProgramData 'HomeControl') 'agent.log')
)

$Token = '27fa0058d91676b6dcba66cb3b18f0ac710551593bcde702'

function Write-Log($m) {
    try { Add-Content -LiteralPath $LogPath -Value ('{0} {1}' -f (Get-Date -Format s), $m) } catch {}
}

try {
    $listener = [System.Net.Sockets.TcpListener]::new([System.Net.IPAddress]::Parse($Bind), $Port)
    $listener.Start()
    Write-Log "listening on ${Bind}:$Port (dry run: $DryRun)"
}
catch {
    Write-Log "cannot listen on ${Bind}:$Port : $_"
    exit 1
}

function Get-Status {
    # LogonUI.exe is running while the sign-in or lock screen is showing.
    $locked = [bool](Get-Process -Name LogonUI -ErrorAction SilentlyContinue)
    $user = (Get-CimInstance Win32_ComputerSystem -ErrorAction SilentlyContinue).UserName
    if (-not $user) { $user = 'none' }
    $boot = (Get-CimInstance Win32_OperatingSystem -ErrorAction SilentlyContinue).LastBootUpTime
    $up = if ($boot) { [int]((Get-Date) - $boot).TotalSeconds } else { 0 }
    return ('OK locked={0} user={1} up={2}' -f ([int]$locked), ($user -replace '\s', '_'), $up)
}

while ($true) {
    $client = $listener.AcceptTcpClient()
    try {
        $client.ReceiveTimeout = 3000
        $client.SendTimeout = 3000
        $stream = $client.GetStream()
        $reader = [System.IO.StreamReader]::new($stream, [System.Text.Encoding]::UTF8)
        $writer = [System.IO.StreamWriter]::new($stream, [System.Text.UTF8Encoding]::new($false))
        $writer.NewLine = "`n"
        $writer.AutoFlush = $true

        $line = $reader.ReadLine()
        $parts = if ($line) { $line.Trim() -split ' ', 2 } else { @() }
        if ($parts.Count -ne 2 -or $parts[0] -cne $Token) {
            Start-Sleep -Seconds 1   # slows down guessing
            $writer.WriteLine('ERR')
        }
        elseif ($parts[1] -eq 'STATUS') {
            $writer.WriteLine((Get-Status))
        }
        elseif ($parts[1] -eq 'SHUTDOWN') {
            Write-Log 'SHUTDOWN requested'
            if ($DryRun) {
                $writer.WriteLine('OK dryrun')
            }
            else {
                $writer.WriteLine('OK')
                & shutdown.exe /s /t 5 /c 'Home Control shutdown'
            }
        }
        else {
            $writer.WriteLine('ERR')
        }
    }
    catch {
        # a client that connects and says nothing, or drops: ignore and carry on
    }
    finally {
        $client.Close()
    }
}
'@
    $agentPath = Join-Path $dir 'HomeAgent.ps1'
    Set-Content -LiteralPath $agentPath -Value $agentText -Encoding UTF8
    Say 'Wrote HomeAgent.ps1'

    $token = [regex]::Match($agentText, "\$Token = '([0-9a-f]+)'").Groups[1].Value
    if (-not $token) { throw 'Could not find the shared secret inside the helper.' }

    if ($test) {
        # Test mode: no task, no firewall. Run the helper by hand in dry-run mode on a spare port.
        $logPath = Join-Path $dir 'agent.log'
        $p = Start-Process powershell -WindowStyle Hidden -PassThru -ArgumentList '-NoProfile', '-Command', "& ([scriptblock]::Create((Get-Content -Raw -LiteralPath '$agentPath'))) -Port $port -Bind 127.0.0.1 -DryRun -LogPath '$logPath'"
        $answer = $null
        for ($i = 0; $i -lt 20 -and -not $answer; $i++) {
            Start-Sleep -Milliseconds 500
            try { $answer = Ask $token 'STATUS' $port } catch {}
        }
        $dry = $null
        try { $dry = Ask $token 'SHUTDOWN' $port } catch {}
        $bad = $null
        try { $bad = Ask 'wrong-token' 'STATUS' $port } catch {}
        Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue
        Say "TEST status reply:        $answer"
        Say "TEST dry-run shutdown:    $dry"
        Say "TEST wrong token reply:   $bad"
        if ($answer -notlike 'OK*' -or $dry -ne 'OK dryrun' -or $bad -ne 'ERR') { throw 'Test mode: the helper did not behave as expected.' }
        Say 'TEST PASSED'
        exit 0
    }

    # Only SYSTEM and administrators may read the folder (it holds the shared secret).
    # Well-known SIDs are used so this works on any Windows language.
    icacls $dir /inheritance:r /grant:r '*S-1-5-18:(OI)(CI)F' '*S-1-5-32-544:(OI)(CI)F' | Out-Null
    Say 'Locked the folder to SYSTEM and administrators'

    if (-not (Get-NetFirewallRule -DisplayName HomeControlAgent -ErrorAction SilentlyContinue)) {
        New-NetFirewallRule -DisplayName HomeControlAgent -Direction Inbound -Protocol TCP -LocalPort $port -RemoteAddress LocalSubnet -Action Allow -Profile Any | Out-Null
    }
    Say "Firewall: TCP $port open for the local network only"

    Unregister-ScheduledTask -TaskName HomeControlAgent -Confirm:$false -ErrorAction SilentlyContinue
    $action = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument "-NoProfile -WindowStyle Hidden -Command `"& ([scriptblock]::Create((Get-Content -Raw -LiteralPath '$agentPath')))`""
    $trigger = New-ScheduledTaskTrigger -AtStartup
    $principal = New-ScheduledTaskPrincipal -UserId 'SYSTEM' -LogonType ServiceAccount -RunLevel Highest
    $settings = New-ScheduledTaskSettingsSet -ExecutionTimeLimit ([TimeSpan]::Zero) -RestartCount 5 -RestartInterval (New-TimeSpan -Minutes 1) -StartWhenAvailable -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries
    Register-ScheduledTask -TaskName HomeControlAgent -Action $action -Trigger $trigger -Principal $principal -Settings $settings -Force | Out-Null
    Say 'Created the startup task HomeControlAgent (runs as SYSTEM, no window)'

    Start-ScheduledTask -TaskName HomeControlAgent
    Say 'Started it. Checking that it answers...'

    $answer = $null
    for ($i = 0; $i -lt 30 -and -not $answer; $i++) {
        Start-Sleep -Milliseconds 500
        try { $answer = Ask $token 'STATUS' $port } catch {}
    }
    if ($answer -like 'OK*') {
        Say "The helper is running and answering: $answer"
        Say 'It will start by itself at every boot.'
        exit 0
    }
    $agentLog = Join-Path $dir 'agent.log'
    $tail = if (Test-Path $agentLog) { (Get-Content $agentLog -Tail 5) -join "`n" } else { '(no agent.log yet)' }
    throw "The helper was installed but did not answer on port $port.`nagent.log says:`n$tail"
}
catch {
    Say "ERROR: $($_.Exception.Message)"
    Say "At: $($_.InvocationInfo.PositionMessage)"
    exit 1
}
