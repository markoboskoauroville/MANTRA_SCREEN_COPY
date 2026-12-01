---
name: screen-copy
description: Screen Copy (Mantra), the Mac app that mirrors Marko's Android phones in tabs (repo MANTRA_SCREEN_COPY): routes USB / Wi-Fi / Tailscale, the Wi-Fi relay, the rotate button, phone volume, test hooks. Use for ANY Screen Copy / phone mirror / scrcpy tab task.
---
# Screen Copy (Mantra)

- Read TAKEOVER.md (the newest "Where it stopped") and LESSONS.md first. Requests go word for word into momentaryupdates.md and are pushed before code.
- Built only by GitHub Actions (push to main, release v<N> Latest); install = gh release download, codesign "Mantra Apps" --identifier community.auroville.screencopy, quit with osascript (the quit restores the phones), copy to /Applications, open -g.
- Log: ~/Library/Logs/ScreenCopyMantra.log. Test hooks: `open -g screencopy://tab/N`, `screencopy://rotate` (one press), `screencopy://volume/N`.
- A Wi-Fi phone with "No route to host" = the shared adb server has no Local Network permission: the app's relay (app/Relay.swift) handles it; never kill the shared adb server (Connection Keeper).
- Rotation: one press = one turn; presses wait until the picture turned; fixed-to-user-rotation holds landscape; auto-rotate off while connected, restored on quit.
- NDI (v33+): every tab is an NDI source "<phone> Screen Copy" (app/Ndi.swift, own decoder, 30 Hz, paced phone sound, idle without receivers); check with `python3 ~/Developer/MANTRA_NDI/scripts/ndi_probe.py --source "<phone> Screen Copy" --seconds 30`; switch with POST /ndi {tab, on} or screencopy://ndi/on|off.
- Sound (v36+): VOL = Mac speakers only per phone (POST /vol); NDI and the recorder are pre-fader; the app never sets the phone's volume. Measure with POST /testtone {tab, dbfs, seconds} + GET /tabs level_in_db / level_out_db + ndi_probe, VOL 0 so nothing is heard.
- Stress test before calling it done: six fast rotate presses (= one turn), one press back, a route cut (`adb disconnect <route>`, back in seconds), readback of `dumpsys window displays | grep mCurrentRotation` on each phone; both phones left portrait.

## Run log
- 14.11.2026 v21: Wi-Fi relay, rotation seen through, auto-rotate off while connected; stress-tested on Nothing (USB) and Pixel (Wi-Fi relay).
- 29.11.2026 v33-v35: NDI output per phone, NDI button (green = on), VOL label; probe 30/30 OK on Pixel, Nothing, emulator; reconnect kept the receiver.
- 29.11.2026 v36: VOL on the Mac only, NDI pre-fader full level; measured with the test tone (NDI -23.0 at VOL 0, 3 %, MONITOR off, tab hidden).
- 1.12.2026 v39: remote access (adb tcpip 5555) is switched on by itself over USB / Wi-Fi; a phone restart loses it. A refused 5555 with a good `tailscale ping` means exactly that. Test the route alone with `scrcpy -s <tailscale ip>:5555 --no-window --audio-dup --time-limit=12 --record=...`.
