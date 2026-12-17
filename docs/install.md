# Install HeatTrail 2.8.0

[Home](../README.md) · [简体中文](install.zh-CN.md) · [Download 30s walkthrough (MP4)](https://github.com/jacklee1413/MacPulse/releases/download/v2.8.0/HeatTrail-2.8.0-install-en.mp4) · [GitHub Release](https://github.com/jacklee1413/MacPulse/releases/tag/v2.8.0)

**Apple silicon · macOS 14+ · Not notarized by Apple.** Ad hoc signed. macOS may block first launch. Verify the source before opening.

Check the chip and macOS version in Apple menu → About This Mac. Intel Macs are unsupported. Hardware readings have been checked on one M5 Pro MacBook Pro.

<a href="https://github.com/jacklee1413/MacPulse/releases/download/v2.8.0/HeatTrail-2.8.0-arm64.zip"><img src="../assets/install/download-en.png" width="326" alt="Install HeatTrail 2.8.0 · ZIP"></a>

The illustrations use sample readings. Menu labels and security messages vary by macOS version.

## 1. Download the app ZIP

Use the download button on the project page or choose HeatTrail-2.8.0-arm64.zip under Assets. Check the repository name jacklee1413/MacPulse. The separate Source code archives require a compiler.

![Download the app ZIP](../assets/install/en-1.png)

Optional verification · [SHA256SUMS.txt](https://github.com/jacklee1413/MacPulse/releases/download/v2.8.0/SHA256SUMS.txt) · ZIP SHA-256

`8a5162ab956f34133bb0824da899beb745418251bfaf50cecc70941ef0caa574`

A matching hash checks file integrity. It cannot prove who built the app.

## 2. Open the HeatTrail folder

Double-click the ZIP in Finder → Downloads. If your browser already extracted it, open the HeatTrail folder. Look for 脉温.app. Finder may hide the .app extension. If you only see build.py and source files, go back to step 1.

![Open the HeatTrail folder](../assets/install/en-2.png)

## 3. Drag the app to Applications

Move 脉温.app to Applications in the Finder sidebar. If a copy already exists, stop and check its version and data location before replacing anything. Double-click the app in Applications. No Terminal commands are needed.

![Drag the app to Applications](../assets/install/en-3.png)

## 4. Read the first-launch message

If the app opens normally, skip to step 6. This build is ad hoc signed. It has no Developer ID signature or Apple notarization. If macOS cannot verify the developer, dismiss the alert and check your download. Stop if the app is damaged, flagged as harmful or contains malware, or if you cannot verify its source.

![Read the first-launch message](../assets/install/en-4.png)

## 5. Confirm only a copy you trust

For an unverified-developer warning only, check the source and file first. Within an hour of the launch attempt, go to System Settings → Privacy & Security. Check that the blocked app is 脉温 before choosing Open Anyway and confirming the prompt. If the option is missing or your Mac is managed, stop and consult your administrator. Keep system protections enabled.

![Confirm only a copy you trust](../assets/install/en-5.png)

Apple Support · [Safely open apps on your Mac](https://support.apple.com/en-us/102445)

## 6. Click the temperatures in the menu bar

Wait for the first reading at the top of the screen. Click it to open the panel. Click outside or press Esc to close it. Use the language switch at the bottom. A dash means a reading is unavailable. No load test is needed for daily monitoring.

![Click the temperatures in the menu bar](../assets/install/en-6.png)

## Updates, removal and feedback

- End any running load test and quit HeatTrail before moving or replacing the app. This public build uses `org.macpulse.monitor`. Other builds with the same name may store their history separately.
- To uninstall, turn off **At login**, quit, then move only the app to the Trash. Local history stays in `~/Library/Application Support/org.macpulse.monitor/`.
- Missing a reading? Check [sensor coverage](compatibility.md) or [report your model and the missing fields](https://github.com/jacklee1413/MacPulse/issues/new?template=compatibility.md). Omit serial numbers and raw logs.
