# Velocity
### Velocity is a lightweight terminal client for macOS, built in Swift for Apple Silicon.

![macOS 26+](https://img.shields.io/badge/macOS-26%2B-black)
![Apple Silicon](https://img.shields.io/badge/Apple%20Silicon-only-black)
![Swift](https://img.shields.io/badge/Swift-5-orange)
![Xcode Project](https://img.shields.io/badge/project-Xcode-blue)
![iCloud](https://img.shields.io/badge/sync-iCloud-0A84FF)

Velocity is trying to feel like Terminal.app first: fast, quiet, and familiar. The extra bits are there when you ask for them, rather than sitting around making the window look like a dashboard.

Its distinguishing features are:

- it opens straight into a real local terminal
- it has a `Command-/` slash bar for Velocity actions that does not send text to your shell
- it supports saved hosts, saved commands, command history, themes, and settings
- it uses subtle tabs only when you have more than one session open
- it has a translucent, themeable window with optional background blur
- it can sync app data through iCloud, with explicit `.zshrc` upload/download controls
- it is an Xcode project, not a Swift package

> ! BTW: Velocity is currently built for macOS 26+ on Apple Silicon only.

Velocity uses a locally vendored SwiftTerm package for terminal emulation. The local copy includes a small public caret-frame patch so Velocity can anchor inline UI to the actual terminal cursor while still relying on a proper terminal emulator.

![Velocity screenshot placeholder](Docs/velocity-screenshot.png)

## Building

Open `Velocity.xcodeproj` in Xcode, select the `Velocity` scheme, and run it on an Apple Silicon Mac with the macOS 26 SDK.

For iCloud sync, enable the iCloud container for `iCloud.com.maxhewett.Velocity` in Signing & Capabilities / Apple Developer before building a signed copy.

## Notes

Velocity is early and moving quickly. The current focus is getting the core terminal feel right before adding heavier workflow features.
