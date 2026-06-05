import AppKit
import SwiftUI

struct SidePanelWindowPresenter: NSViewRepresentable {
    @EnvironmentObject private var store: AppStore

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        context.coordinator.hostView = view
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {
        context.coordinator.hostView = view
        context.coordinator.update(store: store)
    }

    final class Coordinator: NSObject {
        weak var hostView: NSView?
        private var panel: NSPanel?
        private var hostingController: NSHostingController<AnyView>?
        private var currentOverlay: VelocityOverlay?

        @MainActor
        func update(store: AppStore) {
            guard let parentWindow = hostView?.window else { return }
            let overlay = store.overlay(for: parentWindow.windowNumber)

            guard parentWindow.frame.width >= CompactSidePanelOverlay.compactDrawerThreshold else {
                closePanel(parentWindow: parentWindow)
                currentOverlay = nil
                return
            }

            guard let overlay else {
                closePanel(parentWindow: parentWindow)
                currentOverlay = nil
                return
            }

            let panel = ensurePanel(parentWindow: parentWindow)
            let previousOverlay = currentOverlay
            currentOverlay = overlay
            hostingController?.rootView = AnyView(
                VelocitySidePanel(
                    title: title(for: overlay),
                    systemImage: systemImage(for: overlay),
                    selectedOverlay: overlay,
                    addAction: addAction(for: overlay, store: store),
                    switchOverlay: { nextOverlay in
                        store.showOverlay(nextOverlay, in: parentWindow)
                    },
                    close: {
                        store.closeOverlay(in: parentWindow)
                        store.terminalFocusRequestID = UUID()
                    }
                ) {
                    content(for: overlay, store: store)
                }
                .environmentObject(store)
            )

            if !panel.isVisible {
                panel.setFrame(hiddenFrame(beside: parentWindow, overlay: overlay), display: false)
                panel.alphaValue = 0
                panel.level = parentWindow.level
                parentWindow.addChildWindow(panel, ordered: .below)
                panel.order(.below, relativeTo: parentWindow.windowNumber)
                slideIn(panel: panel, beside: parentWindow, overlay: overlay)
                panel.makeKey()
            } else {
                panel.level = parentWindow.level
                panel.order(.below, relativeTo: parentWindow.windowNumber)
                if previousOverlay == overlay {
                    positionWithoutAnimation(panel: panel, to: targetFrame(beside: parentWindow, overlay: overlay), alpha: 1)
                } else {
                    animate(panel: panel, to: targetFrame(beside: parentWindow, overlay: overlay), alpha: 1)
                }
                panel.makeKey()
            }
        }

        @MainActor
        private func ensurePanel(parentWindow: NSWindow) -> NSPanel {
            if let panel {
                return panel
            }

            let width: CGFloat = 390
            let height = max(parentWindow.frame.height - 72, 420)
            let panel = VelocityDrawerPanel(
                contentRect: NSRect(x: parentWindow.frame.maxX - width, y: parentWindow.frame.minY + 36, width: width, height: height),
                styleMask: [.borderless],
                backing: .buffered,
                defer: false
            )
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.sharingType = .readOnly
            panel.hasShadow = false
            panel.hidesOnDeactivate = false
            panel.alphaValue = 0
            panel.collectionBehavior = [.fullScreenAuxiliary, .moveToActiveSpace]
            panel.level = parentWindow.level

            let hostingController = NSHostingController(rootView: AnyView(EmptyView()))
            hostingController.view.wantsLayer = true
            hostingController.view.layer?.masksToBounds = false
            panel.contentViewController = hostingController

            self.panel = panel
            self.hostingController = hostingController
            return panel
        }

        @MainActor
        private func content(for overlay: VelocityOverlay, store: AppStore) -> some View {
            Group {
                switch overlay {
                case .launcher:
                    VelocityLauncher { nextOverlay in
                        store.activeOverlay = nextOverlay
                    }
                case .hosts:
                    HostsPanel()
                case .commands:
                    CommandLibraryPanel()
                case .history:
                    HistoryPanel()
                case .themes:
                    ThemeSettingsView()
                case .settings:
                    ScrollView {
                        SettingsView()
                    }
                }
            }
        }

        private func title(for overlay: VelocityOverlay) -> String {
            switch overlay {
            case .launcher: "Velocity"
            case .hosts: "Hosts"
            case .commands: "Commands"
            case .history: "History"
            case .themes: "Themes"
            case .settings: "Settings"
            }
        }

        private func systemImage(for overlay: VelocityOverlay) -> String {
            switch overlay {
            case .launcher: "command"
            case .hosts: "server.rack"
            case .commands: "text.badge.plus"
            case .history: "clock.arrow.circlepath"
            case .themes: "paintpalette"
            case .settings: "gearshape"
            }
        }

        @MainActor
        private func addAction(for overlay: VelocityOverlay, store: AppStore) -> (() -> Void)? {
            switch overlay {
            case .hosts:
                return { store.addHost() }
            case .commands:
                return { store.addSnippet() }
            case .launcher, .history, .themes, .settings:
                return nil
            }
        }

        private func width(for overlay: VelocityOverlay) -> CGFloat {
            switch overlay {
            case .commands, .history, .themes: 420
            default: 390
            }
        }

        private func targetFrame(beside parentWindow: NSWindow, overlay: VelocityOverlay) -> NSRect {
            let width = width(for: overlay)
            let height = max(parentWindow.frame.height - 72, 420)
            return NSRect(
                x: parentWindow.frame.maxX - 1,
                y: parentWindow.frame.minY + 36,
                width: width,
                height: height
            )
        }

        private func hiddenFrame(beside parentWindow: NSWindow, overlay: VelocityOverlay) -> NSRect {
            var frame = targetFrame(beside: parentWindow, overlay: overlay)
            frame.origin.x = parentWindow.frame.maxX - frame.width
            return frame
        }

        private func slideIn(panel: NSPanel, beside parentWindow: NSWindow, overlay: VelocityOverlay) {
            animate(panel: panel, to: targetFrame(beside: parentWindow, overlay: overlay), alpha: 1)
        }

        private func animate(panel: NSPanel, to frame: NSRect, alpha: CGFloat, completion: (() -> Void)? = nil) {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.22
                context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                panel.animator().alphaValue = alpha
                panel.animator().setFrame(frame, display: true)
            } completionHandler: {
                completion?()
            }
        }

        private func positionWithoutAnimation(panel: NSPanel, to frame: NSRect, alpha: CGFloat) {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0
                context.allowsImplicitAnimation = false
                panel.alphaValue = alpha
                panel.setFrame(frame, display: true)
            }
        }

        private func closePanel(parentWindow: NSWindow) {
            guard let panel else { return }
            let overlay = currentOverlay ?? .hosts
            animate(panel: panel, to: hiddenFrame(beside: parentWindow, overlay: overlay), alpha: 0) {
                parentWindow.removeChildWindow(panel)
                panel.orderOut(nil)
            }
        }
    }
}

private final class VelocityDrawerPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}
