# PC helper

A tiny program for your PC. With it the app can shut the PC down, and it can tell whether the PC is
at the sign-in screen. Without it everything else still works; the app says "PC helper not
answering" and the Shutdown dialog greys out "Shut the PC down too?".

## What it can do
Only two things, only for the app (it checks a shared secret):
- `STATUS`: is the sign-in or lock screen showing, which user, uptime
- `SHUTDOWN`: shut down in 5 seconds

It cannot type your PIN, and it cannot run any other command.

## Install: one file
1. Copy `HomeControl-PC-Helper-Install.bat` to the PC. Just that one file.
2. Double-click it. It asks for administrator rights once.

It then checks by itself that the helper answers, and says so. If it fails it prints why and keeps a
log at `C:\ProgramData\HomeControl\install.log` (and `agent.log` for the helper itself).

It runs invisibly (no window, no tray icon), starts at every boot before anyone signs in, and
restarts itself if it stops. Technically it is a startup task running as SYSTEM, which is how a hidden
background service is normally done without extra tools.

What the installer does, exactly:
1. writes the helper to `C:\ProgramData\HomeControl` (only SYSTEM and administrators can read it)
2. opens TCP port 8765 in the firewall for the local network only
3. creates the startup task `HomeControlAgent`, starts it, and asks it for its status

## Check it
In the app, Settings > PC helper says "Answering", and the PC tile on Home shows "Signed in as ..."
or "At the sign-in screen".

## Remove it
Double-click `HomeControl-PC-Helper-Uninstall.bat`.

## Changing the helper
`HomeAgent.ps1` is the source. After changing it, run `sh build-installer.sh` to rebuild the
one-file installer.

## Security
The secret inside the installer is also inside the app. Keep these files to yourself.
The port is only open to your local network.
