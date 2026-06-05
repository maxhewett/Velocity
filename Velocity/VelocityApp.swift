import SwiftUI

@main
struct VelocityApp: App {
    @StateObject private var store = AppStore()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(store)
                .frame(minWidth: 980, minHeight: 640)
        }
        .windowStyle(.hiddenTitleBar)
        .commands {
            CommandGroup(after: .newItem) {
                Button("New Tab") {
                    store.createLocalSession()
                }
                .keyboardShortcut("t", modifiers: [.command])
            }

            CommandMenu("Velocity") {
                Button("Inline Command") {
                    store.isInlineCommandActive = true
                }
                .keyboardShortcut("/", modifiers: [.command])

                Divider()

                Button("Saved Hosts") {
                    store.activeOverlay = .hosts
                }
                .keyboardShortcut("h", modifiers: [.command, .shift])

                Button("Command Library") {
                    store.activeOverlay = .commands
                }
                .keyboardShortcut("l", modifiers: [.command, .shift])

                Button("History") {
                    store.activeOverlay = .history
                }
                .keyboardShortcut("y", modifiers: [.command, .shift])

                Button("Themes") {
                    store.activeOverlay = .themes
                }
                .keyboardShortcut("p", modifiers: [.command, .shift])

                Button("Settings") {
                    store.activeOverlay = .settings
                }
                .keyboardShortcut(",", modifiers: [.command])

                Button("New Tab") {
                    store.createLocalSession()
                }
                .keyboardShortcut("t", modifiers: [.command])
            }
        }

        Settings {
            SettingsView()
                .environmentObject(store)
        }
    }
}
