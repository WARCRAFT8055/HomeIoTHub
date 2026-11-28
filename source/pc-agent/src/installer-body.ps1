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
@@AGENT@@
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
