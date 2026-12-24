# Jarvis Pod (iPhone 5, iOS 10.3.4, jailbroken)

Offline music player in the Jarvis look. Native Objective-C (armv7) with a WKWebView UI.
Playback, queue, shuffle and repeat all live in native code so they keep working with the screen locked.

**Status: the Objective-C has not been compiled yet** (it was written on a PC without Theos). Expect a few compile errors on the first build; paste them back and they are quick to fix.

## Build (Windows, via WSL Ubuntu)

1. Install Theos in WSL (once):
   ```
   sudo apt update && sudo apt install -y git build-essential fakeroot curl perl clang lld libtinfo5
   export THEOS=~/theos
   git clone --recursive https://github.com/theos/theos.git $THEOS
   ```
   Then add the **iPhoneOS 10.3 SDK** (Theos does not ship it): download `iPhoneOS10.3.sdk` (for example from the theos/sdks repo) into `$THEOS/sdks/`.
   Add `export THEOS=~/theos` to `~/.bashrc`.
2. Copy this folder into the WSL filesystem (building on /mnt/c is slow and breaks file modes):
   ```
   cp -r /mnt/c/Users/joven/JarvisPlayer5 ~/JarvisPlayer5 && cd ~/JarvisPlayer5
   chmod 755 layout/DEBIAN/postinst
   ```
3. Build:
   ```
   make package FINALPACKAGE=1        # makes packages/com.jarvis.player5_1.0.0_iphoneos-arm.deb
   ```
4. Optional .ipa (for Filza + AppSync):
   ```
   mkdir -p ipa/Payload && rm -rf ipa/Payload/JarvisPlayer.app
   cp -r .theos/_/Applications/JarvisPlayer.app ipa/Payload/
   (cd ipa && zip -qr ../JarvisPlayer.ipa Payload)
   ```

## Install on the phone

- **.deb**: copy it over (Filza/SSH/AirDrop), open it in Filza and tap Install. `postinst` runs `uicache`.
- **.ipa**: open it in Filza and choose Install (AppSync Unified makes unsigned apps install). Respring or run `uicache` if the icon does not appear.

## Using it

- Music is read from `/var/mobile/Documents/Music`, the app's own Documents, and (with the no-container entitlement) anything under those folders: mp3, m4a, aac, wav, aif, caf. FLAC is not supported (iOS 10's AVAudioPlayer cannot play it).
- Also reachable from iTunes/Finder file sharing (the app's Documents).
- **WiFi** button: starts the upload server on port 8080 and shows `http://<phone ip>:8080` plus a 6-digit PIN. Open it on a computer on the same Wi-Fi, enter the PIN, drop songs. Stop it when done; it only runs when you turn it on.
- If the no-container entitlement is not honoured by your jailbreak, delete the `CODESIGN_FLAGS` line in the Makefile: the app then uses its own sandbox folder (`Documents/Music`), which the upload server and file sharing still use.

## Notes

- Shuffle is a true Fisher-Yates pass: every song plays once before any repeat, the current song stays first when you turn shuffle on, and the next pass never starts with the song that just played.
- Repeat: off (stops at the end), all, one. A skipped/next press wraps even with repeat off.
- UI JS is ES5 only. CSS avoids `inset`, `gap`, `clamp()` and `backdrop-filter`.
- The visualizer uses AVAudioPlayer metering (overall level), not a spectrum.
