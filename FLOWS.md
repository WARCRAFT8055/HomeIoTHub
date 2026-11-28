# Home Control: exact flows of Wake and Shutdown

Read from the code (`home_control/lib/core/scenes.dart` and the drivers). Times are the defaults; the fade times,
the light levels and the AVR watt limit can be changed in Settings. "Parallel" means the steps start at the same moment.
Every device call has its own time limit and Stop ends whatever is waiting at once. A device that does not answer gives a
warning in the log, never a hang. The Stereo switch (2-gang channel 1) and the Mi box are NOT touched by either scene.

## WAKE (question first: "Wake the PC too?", default yes unless the PC is already up)

Four tracks run in parallel (A to D). When all four are finished, track E runs.

**A. Room light (bulb)**
1. Read the bulb. No answer: warning, track ends. Already off: "already off", track ends.
2. Fade out over 90 s in 30 steps (one every 3 s), from the current level down to the minimum (1 %). A step that fails is skipped.
3. Switch the bulb off (up to 4 tries, 3 s apart), wait 0.4 s, then put the old level back while it is off, so the next switch-on is at the old level.

**B. PC**
1. You said no: PC up gives "already on", PC down gives "left alone". Track ends.
2. PC already answering (helper status, or ping/port): "already on". If the helper says it is at the sign-in screen: "enter your PIN".
3. Otherwise send Wake-on-LAN, repeat it every 30 s, wait up to 150 s for the PC to answer. Then the sign-in note as above.

**C. Projector**
1. Read the projector status page. On: nothing to do. Unreadable: warning, NOTHING is pressed.
2. Off: ONE power press, wait up to 60 s for the status to become On. Never repeated.

**D. AVR chain**
1. Read the AVR plug. No answer: error, track ends. Off: switch it on. On: leave it.
2. Wait for the Denon to answer (it boots about 70 s after power), limit 150 s. No answer: error "use Power-cycle AVR", track ends.
3. If it is in standby: power on, wait up to 20 s. If still not on: power on once more, wait up to 30 s. Still not on: error, track ends.
4. If Zone 2 is on: switch it off.
5. Choose the input. PC up: input named "PC". PC not up (and you asked to wake it): wait up to 60 s more for it first. Still not up: input named "MI".
   The name is looked up on the AVR itself; if no input has that name, the saved codes (SAT/CBL for PC, MPLAY for MI) are used with a warning.
6. Send the input, check it reads back for up to 12 s, otherwise send it once more.
7. If the MI input was chosen: wake the Mi box (only if it is paired, reachable and asleep; a box in deep sleep cannot be woken, the log says so).
8. Wait up to 120 s (checking every 5 s) for the projector to report On. If not: warning, nothing pressed.

**E. WLED strip (only after A to D are all finished)**
1. WLED on: fade out over 25 s in 12 steps down to the minimum, then switch it off while keeping its brightness stored. WLED off or not answering: noted.
2. Cut the 2-gang channel 2 (the strip's power).
3. "Wake finished" (or "finished with errors" if any track logged an error).

## SHUTDOWN (question first: "Shut the PC down too?", default no; also shows tonight's WLED look)

Three tracks run in parallel (A to C).

**A. Room light (bulb), starts immediately**
1. Read the bulb. No answer: warning, track ends.
2. Bulb already on in white mode: carry on from its current level. Bulb off or in colour mode: ONE command that switches it on, sets white and sets 5 %; read it back and correct it if it came on brighter than about 11 %.
3. Rise to 80 % over 210 s in 70 steps (one every 3 s), then set 80 % exactly. Already at 80 % or more: left alone.

**B. PC**
1. Not chosen: "left on". Already off: "already off".
2. Ask the PC helper to shut down (shared token). Helper not answering: warning, PC left on.
3. Wait up to 120 s for the PC to stop answering.

**C. Projector and AVR, then the strip**
1. In parallel:
   - **Projector:** status On: TWO power presses 2 s apart, wait up to 60 s for the status to leave On. Already off: nothing. Unreadable: nothing sent. (Can be switched off in Settings; then the projector's own no-signal timer is used.)
   - **AVR:** read the plug. No answer or already off: nothing more. Otherwise Denon status: on gives Standby command, wait up to 45 s for it to report STANDBY (if not: error, the plug stays on).
     Then wait up to 60 s for the plug's power draw to fall under 8 W (checked every 3 s; if not: error, the plug stays on). Then switch the AVR plug off.
2. When BOTH are finished: switch the 2-gang channel 2 on (the strip gets power).
3. Wait up to 45 s (every 3 s) for WLED to answer, then apply tonight's look (on, brightness, effect, palette, speed, intensity).
4. "Shutdown finished" when A, B and C are all finished (the light fade is the longest, about 3.5 minutes).

## Shared rules
- Only one scene runs at a time. While one runs, the Home switches for the AVR, projector, WLED strip power and room light are locked; Stereo and the TV remote stay usable.
- Stop (Home page) ends a scene at once, wherever it is waiting.
- The projector power key is a toggle: it is only pressed after reading the status page, once to switch on, twice (2 s apart) to switch off, never retried.
