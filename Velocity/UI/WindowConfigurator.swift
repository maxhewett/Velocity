import AppKit
import SwiftUI

struct WindowConfigurator: NSViewRepresentable {
    let theme: VelocityTerminalTheme

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async {
            configure(window: view.window)
        }
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {
        DispatchQueue.main.async {
            configure(window: view.window)
        }
    }

    private func configure(window: NSWindow?) {
        guard let window else { return }

        window.isOpaque = false
        window.backgroundColor = .clear
        window.sharingType = .readOnly
        window.hasShadow = true
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.styleMask.insert([.titled, .closable, .miniaturizable, .resizable])
        window.styleMask.insert(.fullSizeContentView)
        window.minSize = NSSize(width: 560, height: 420)
        window.isMovableByWindowBackground = false
        window.alphaValue = 1
        configureTrafficLights(in: window)
    }

    private func configureTrafficLights(in window: NSWindow) {
        guard let closeButton = window.standardWindowButton(.closeButton),
              let minimizeButton = window.standardWindowButton(.miniaturizeButton),
              let zoomButton = window.standardWindowButton(.zoomButton),
              let buttonContainer = closeButton.superview else { return }

        let leftInset: CGFloat = 15
        let topInset: CGFloat = 15
        let spacing: CGFloat = 8
        let y = max(buttonContainer.bounds.height - closeButton.frame.height - topInset, 0)

        closeButton.setFrameOrigin(CGPoint(x: leftInset, y: y))
        minimizeButton.setFrameOrigin(CGPoint(x: closeButton.frame.maxX + spacing, y: y))
        zoomButton.setFrameOrigin(CGPoint(x: minimizeButton.frame.maxX + spacing, y: y))
    }
}
