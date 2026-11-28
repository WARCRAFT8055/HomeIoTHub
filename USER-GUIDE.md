# Home Control: user guide

One app on the phone for the whole home theatre, over your own Wi-Fi only (no cloud, no hub, no
server). Install `HomeControl.apk` on an Android phone on the home Wi-Fi.

## Install
1. Copy `HomeControl.apk` to the phone and open it. Allow "install unknown apps" if Android asks.
2. First start: Android asks about notifications and about "stop optimizing battery usage". Allow
   both if you want scenes to keep running with the screen off (Settings > Background).

## The five tabs
**Home**
- **Wake**: asks "Wake the PC too?". It starts the projector (one checked power press, only if it
  is off), fades the room light out, switches the AVR plug on, waits for the Denon to boot, powers
  it on, picks the input named PC (or MI if you chose not to wake the PC), and when everything is
  ready dims the WLED strip, switches it off and cuts the strip's power channel (the 2-gang switch
  channel 2). Shutdown switches that channel back on.
- **Shutdown**: asks about shutting the PC down too (needs the PC helper) and shows tonight's WLED
  look. It turns the projector off, sends the Denon to standby, cuts the AVR plug once it is idle
  (under 8 W), switches the WLED strip on with tonight's look, and brings the room light up to 80%
  over 3.5 minutes.
- **Stop** ends a running scene at once. The list shows only finished steps; the detail is in
  Settings > Log.
- Device tiles with a status dot (green on, grey off/unknown, red no answer). Every switch shows a
  spinner until the device confirms it.

**Sound**
- **AVR** button: popup with the AVR plug (and watts), Theatre (main zone) and Zone 2 with its input.
- Power button (top right): main zone on / standby (switches the plug on first if it is off).
- Volume in dB (0 dB is the ceiling, set on the AVR itself). The Denon only accepts volume while it
  is on.
- Remote pad copied from the Denon key pad: Info, Option, Back, Setup, arrows, Enter, Eco, Mute.
- Bottom row: Input (shows the current input; tap to choose, names come from the AVR), then Music,
  Movie, Auto. Press and hold a mode key to change which mode it selects.

**TV** (Mi box, Android TV remote protocol)
- First time: Scan for TVs, tap Pair, type the 6 character code the TV shows. After that it stays
  paired. TV volume and mute (top left of the box), power (top right), arrows, OK, Back, Home.
  The power button is smart: if the box says it is asleep it wakes it; if it is on, it asks before putting
  it to sleep (a sleeping box has its Wi-Fi off, so only its own remote wakes it).
  A box in DEEP sleep has its Wi-Fi off and cannot be reached by the app; wake it with its own remote
  (the box has been set not to auto-sleep: "turn off after" is Never and HDMI-CEC auto device off is off,
  so it should not fall into deep sleep by itself any more).

**Lights**
- Room light: three bars (brightness, warm to cool, colour), presets, colour swatches, your own saved
  colours (long-press to remove).
- WLED strip: power, brightness, colour, effect, palette, speed, intensity, device presets.
- Shutdown look: which WLED looks are in the rotation, random / in order / same every time, create
  your own, preview. Random never repeats last night's look.

**Settings**
- Wake scene (locked list of steps and device IPs; Edit unlocks IPs, fade time, saved inputs).
- Shutdown scene (light fade time and level, projector key on/off, AVR standby watt limit).
- Background service on/off.
- Other devices (read only), PC helper status.
- **Log**: every device call with its timing, every scene step. Copy all to send to someone.

## Good to know
- The projector power key is a toggle. The app only presses it after reading the projector's status
  page, presses at most once to switch on or twice (2 s apart) to switch off, and never retries.
- Keep "Standby Mode: Communication On" in the projector's own menu. The app needs the projector's
  network alive in standby.
- If a device shows "no answer", it has missed three reads in a row. Check its power and Wi-Fi.
- Tuya devices (AVR plug, 2-gang switch, bulb) are controlled locally with fixed keys inside the
  app. If you remove and re-add one in Smart Life, its key changes and the app needs a rebuild.

## PC helper (optional, for "Shut the PC down too")
Extract `HomeControl-PC-Helper.zip` on the PC, then double-click
`HomeControl-PC-Helper-Install.bat`. It checks itself and prints that the helper answers. Remove it
with `HomeControl-PC-Helper-Uninstall.bat`.

## Latest changes
- **Shutdown** no longer touches the Mi box (the option is gone): the box is left as it is.
- **Stereo** switch (Home page) works at any time, also while Wake or Shutdown is running. The scenes never touch it.
- **Wake** with the MI input also tries to wake the Mi box (works only if it is not in deep sleep).
- **Shutdown light** now starts at 5 % (Settings, "Starts at") and rises to 80 %. Wake also cuts the WLED strip's
  power channel after fading it out.
- **Home page** now keeps updating every device while a scene runs.
- **New icon (house with a clapper, one colour):** app icon in light and dark variants plus a themed (wallpaper-coloured) version, the same house as status-bar icon, and a **Quick Settings tile** "Home Control" (top panel): tap to open the app. Add it once: swipe down twice, tap the pencil or "+", drag "Home Control" into the grid. `FLOWS.md` lists the exact Wake and Shutdown steps.
- **Denon volume is instant now:** the slider moves the volume while you drag, +/- act the moment you touch them and repeat when held, and remote keys no longer lag. Cause was the app (one slow connection per command), not the Denon.
