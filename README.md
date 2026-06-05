<img width="150" height="150" alt="Velocity-iOS-Default-1024x1024@1x" src="https://github.com/user-attachments/assets/55640ba7-2021-491d-9c10-52895e901d15" />

# Velocity
### Velocity is a lightweight terminal client for macOS, built in Swift for Apple Silicon.

![macOS 26+](https://img.shields.io/badge/macOS-26%2B-black)
![Apple Silicon](https://img.shields.io/badge/Apple%20Silicon-only-black)
![Swift](https://img.shields.io/badge/Swift-5-orange)
![Xcode Project](https://img.shields.io/badge/project-Xcode-blue)
![iCloud](https://img.shields.io/badge/sync-iCloud-0A84FF)

Velocity feels like Terminal.app first: fast, quiet, and familiar. The extra functionality is there, but doesn't overwhelm.

Its distinguishing features are:

- it opens straight into a real local terminal
- it has a `Command+/` slash bar for Velocity actions that does not send text to your shell
- it supports saved hosts, saved commands, command history, themes, and settings
- it uses subtle tabs only when you have more than one session open
- it has a translucent, themeable window with optional background blur
- it can sync app data through iCloud, with explicit `.zshrc` upload/download controls

> Velocity is currently built for macOS 26+ on Apple Silicon only.

Velocity uses a locally vendored SwiftTerm package for terminal emulation. The local copy includes a small public caret-frame patch so Velocity can anchor inline UI to the actual terminal cursor while still relying on a proper terminal emulator.

## Screenshots
<img width="1006" height="700" alt="Velocity 2026-06-05 17 39 11" src="https://github.com/user-attachments/assets/75ca078f-0f99-42cb-ad7b-a45beaa7be01" />
<img width="1413" height="715" alt="Velocity 2026-06-05 17 39 30" src="https://github.com/user-attachments/assets/b21d3731-b04d-4b1e-9385-fe5c037fe375" />



## Building

Open `Velocity.xcodeproj` in Xcode, select the `Velocity` scheme, and run it on an Apple Silicon Mac with the macOS 26 SDK.

For iCloud sync, enable the iCloud container for `iCloud.com.maxhewett.Velocity` in Signing & Capabilities / Apple Developer before building a signed copy.
