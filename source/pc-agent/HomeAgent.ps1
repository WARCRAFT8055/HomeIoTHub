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
