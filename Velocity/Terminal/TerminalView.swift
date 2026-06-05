import AppKit
import SwiftUI

#if canImport(SwiftTerm)
import SwiftTerm
#endif

struct TerminalView: NSViewRepresentable {
    let store: AppStore
    let session: SavedSession
    let theme: VelocityTerminalTheme
    let autocompleteEnabled: Bool
    let historyProvider: () -> [String]
    let onVelocityCommandRequested: () -> Void
    let onCommandCommitted: (String) -> Void
    let onCursorFrameChanged: (CGRect) -> Void
    let onCursorGridPositionChanged: (CGPoint) -> Void
    let onTerminalInteraction: () -> Void
    let terminalInputRequest: TerminalInputRequest?
    let onTerminalInputHandled: (TerminalInputRequest) -> Void
    let inlineCommandVisible: Bool
    let acceptsFocusRequest: Bool
    let focusRequestID: UUID

    func makeCoordinator() -> Coordinator {
        Coordinator(
            onVelocityCommandRequested: onVelocityCommandRequested,
            onCommandCommitted: onCommandCommitted,
            onCursorFrameChanged: onCursorFrameChanged,
            onCursorGridPositionChanged: onCursorGridPositionChanged,
            onTerminalInteraction: onTerminalInteraction
        )
    }

    func makeNSView(context: Context) -> NSView {
        #if canImport(SwiftTerm)
        let container = VelocityTerminalContainerView()
        container.configure(theme: theme)
        container.start(session: session)
        context.coordinator.attach(to: container)
        return container
        #else
        let view = FallbackTerminalView(frame: .zero)
        view.string = "SwiftTerm has not been resolved yet.\nOpen the Xcode project so Swift Package Manager can fetch SwiftTerm.\n"
        return view
        #endif
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        context.coordinator.onVelocityCommandRequested = onVelocityCommandRequested
        context.coordinator.onCommandCommitted = onCommandCommitted
        context.coordinator.onCursorFrameChanged = onCursorFrameChanged
        context.coordinator.onCursorGridPositionChanged = onCursorGridPositionChanged
        context.coordinator.onTerminalInteraction = onTerminalInteraction

        #if canImport(SwiftTerm)
        if let container = nsView as? VelocityTerminalContainerView {
            container.configure(theme: theme)
            container.start(session: session)
            container.onCursorFrameChanged = onCursorFrameChanged
            container.onCursorGridPositionChanged = onCursorGridPositionChanged
            if acceptsFocusRequest {
                container.focusIfNeeded(requestID: focusRequestID)
            }
            container.updateInlineCommand(isVisible: inlineCommandVisible, store: store)
            if let terminalInputRequest {
                container.sendInput(terminalInputRequest.text)
                onTerminalInputHandled(terminalInputRequest)
            }
        }
        #endif
    }

    final class Coordinator: NSObject {
        var onVelocityCommandRequested: () -> Void
        var onCommandCommitted: (String) -> Void
        var onCursorFrameChanged: (CGRect) -> Void
        var onCursorGridPositionChanged: (CGPoint) -> Void
        var onTerminalInteraction: () -> Void

        #if canImport(SwiftTerm)
        weak var container: VelocityTerminalContainerView?
        private var keyEventMonitor: Any?
        private var mouseEventMonitor: Any?
        #endif

        init(
            onVelocityCommandRequested: @escaping () -> Void,
            onCommandCommitted: @escaping (String) -> Void,
            onCursorFrameChanged: @escaping (CGRect) -> Void,
            onCursorGridPositionChanged: @escaping (CGPoint) -> Void,
            onTerminalInteraction: @escaping () -> Void
        ) {
            self.onVelocityCommandRequested = onVelocityCommandRequested
            self.onCommandCommitted = onCommandCommitted
            self.onCursorFrameChanged = onCursorFrameChanged
            self.onCursorGridPositionChanged = onCursorGridPositionChanged
            self.onTerminalInteraction = onTerminalInteraction
        }

        deinit {
            #if canImport(SwiftTerm)
            if let keyEventMonitor {
                NSEvent.removeMonitor(keyEventMonitor)
            }
            if let mouseEventMonitor {
                NSEvent.removeMonitor(mouseEventMonitor)
            }
            #endif
        }

        #if canImport(SwiftTerm)
        func attach(to container: VelocityTerminalContainerView) {
            self.container = container
            container.onCursorFrameChanged = onCursorFrameChanged
            container.onCursorGridPositionChanged = onCursorGridPositionChanged
            container.terminalView.onCommandCommitted = onCommandCommitted
            guard keyEventMonitor == nil else { return }

            keyEventMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                self?.handleKeyDown(event) ?? event
            }
            mouseEventMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] event in
                self?.handleMouseDown(event) ?? event
            }
        }

        private func handleKeyDown(_ event: NSEvent) -> NSEvent? {
            guard let container, container.owns(event: event) else { return event }

            if shouldOpenVelocityCommandPalette(for: event) {
                onVelocityCommandRequested()
                return nil
            }

            container.reportCursorFrame()
            return event
        }

        private func handleMouseDown(_ event: NSEvent) -> NSEvent? {
            guard let container, container.isTerminalClick(event: event) else { return event }
            onTerminalInteraction()
            return event
        }

        private func shouldOpenVelocityCommandPalette(for event: NSEvent) -> Bool {
            event.charactersIgnoringModifiers == "/"
                && event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command
        }

        private static func isCommandTextScalar(_ scalar: UnicodeScalar) -> Bool {
            guard scalar.value >= 0x20, scalar.value != 0x7F, scalar.value != 0xFFFD else { return false }
            switch scalar.properties.generalCategory {
            case .control, .format, .privateUse, .surrogate, .unassigned:
                return false
            default:
                return true
            }
        }

        private func commandLikelyPromptsForSecret(_ command: String) -> Bool {
            let lowercased = command.lowercased()
            guard !lowercased.isEmpty else { return false }

            if lowercased == "sudo" || lowercased.hasPrefix("sudo ") {
                return true
            }

            if lowercased == "su" || lowercased.hasPrefix("su ") {
                return true
            }

            if lowercased.hasPrefix("ssh ") || lowercased.hasPrefix("scp ") || lowercased.hasPrefix("sftp ") {
                return true
            }

            return false
        }
        #endif
    }
}

#if canImport(SwiftTerm)
final class VelocityLocalProcessTerminalView: LocalProcessTerminalView {
    var onCommandCommitted: ((String) -> Void)?
    private var pendingPassword: String?
    private var recentOutput = ""
    private var hasAnsweredPasswordPrompt = false
    private var commandBuffer = ""
    private var suppressNextCommittedInput = false
    private var isSuppressingConnectionPrelude = false
    private var connectionPreludeBuffer = ""
    private var connectionPreludeSuppressionID = UUID()

    override func dataReceived(slice: ArraySlice<UInt8>) {
        if let text = String(bytes: slice, encoding: .utf8) {
            recentOutput = String((recentOutput + text).suffix(500))
            answerPasswordPromptIfNeeded()

            if isSuppressingConnectionPrelude {
                connectionPreludeBuffer += text
                if let promptStart = connectionPromptStart(in: connectionPreludeBuffer) {
                    let visibleOutput = String(connectionPreludeBuffer[promptStart...])
                    stopSuppressingConnectionPrelude()
                    sendVisibleOutputToTerminal(visibleOutput)
                }
                return
            }
        }

        super.dataReceived(slice: slice)
    }

    override func send(source: SwiftTerm.TerminalView, data: ArraySlice<UInt8>) {
        trackProcessInput(data)
        super.send(source: source, data: data)
    }

    func preparePasswordAutofill(_ password: String) {
        pendingPassword = password.isEmpty ? nil : password
        recentOutput = ""
        hasAnsweredPasswordPrompt = false
    }

    func prepareConnectionPreludeSuppression(_ shouldSuppress: Bool) {
        connectionPreludeSuppressionID = UUID()
        connectionPreludeBuffer = ""
        isSuppressingConnectionPrelude = shouldSuppress

        guard shouldSuppress else { return }

        let suppressionID = connectionPreludeSuppressionID
        DispatchQueue.main.asyncAfter(deadline: .now() + 8) { [weak self] in
            guard let self,
                  self.isSuppressingConnectionPrelude,
                  self.connectionPreludeSuppressionID == suppressionID else { return }

            let bufferedOutput = self.connectionPreludeBuffer
            self.stopSuppressingConnectionPrelude()
            self.sendVisibleOutputToTerminal(bufferedOutput)
        }
    }

    private func answerPasswordPromptIfNeeded() {
        guard let pendingPassword, !pendingPassword.isEmpty, !hasAnsweredPasswordPrompt else { return }

        let normalizedOutput = recentOutput.lowercased()
        guard normalizedOutput.contains("password:") || normalizedOutput.contains("passphrase for key") else { return }

        hasAnsweredPasswordPrompt = true
        self.pendingPassword = nil

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { [weak self] in
            self?.sendPasswordWithoutHistory(pendingPassword)
        }
    }

    private func sendPasswordWithoutHistory(_ password: String) {
        let bytes = Array(password.utf8) + [10]
        process.send(data: ArraySlice(bytes))
    }

    private func stopSuppressingConnectionPrelude() {
        isSuppressingConnectionPrelude = false
        connectionPreludeBuffer = ""
    }

    private func sendVisibleOutputToTerminal(_ output: String) {
        guard !output.isEmpty else { return }
        super.dataReceived(slice: ArraySlice(output.utf8))
    }

    private func connectionPromptStart(in output: String) -> String.Index? {
        let lines = output.split(separator: "\n", omittingEmptySubsequences: false)
        var offset = output.startIndex

        for line in lines {
            let lineText = String(line).trimmingCharacters(in: .newlines)
            if isLikelyShellPrompt(lineText) {
                return offset
            }

            if let nextOffset = output.index(offset, offsetBy: line.count + 1, limitedBy: output.endIndex) {
                offset = nextOffset
            }
        }

        return nil
    }

    private func isLikelyShellPrompt(_ line: String) -> Bool {
        let trimmed = line
            .replacingOccurrences(of: "\r", with: "")
            .velocityRemovingANSIEscapeSequences()
            .trimmingCharacters(in: .newlines)
        guard trimmed.contains("@"),
              let last = trimmed.last,
              ["%", "$", "#"].contains(last) || trimmed.hasSuffix("% ") || trimmed.hasSuffix("$ ") || trimmed.hasSuffix("# ") else {
            return false
        }

        return !trimmed.localizedCaseInsensitiveContains("password:")
            && !trimmed.localizedCaseInsensitiveContains("last login")
    }

    private func trackProcessInput(_ data: ArraySlice<UInt8>) {
        for byte in data {
            switch byte {
            case 10, 13:
                commitCommandBuffer()
            case 8, 127:
                if !commandBuffer.isEmpty {
                    commandBuffer.removeLast()
                }
            case 3:
                commandBuffer = ""
                suppressNextCommittedInput = false
            case 21:
                commandBuffer = ""
            case 27:
                continue
            default:
                guard let scalar = UnicodeScalar(Int(byte)), Self.isCommandTextScalar(scalar) else { continue }
                commandBuffer.append(Character(scalar))
            }
        }
    }

    private func commitCommandBuffer() {
        let committed = commandBuffer.trimmingCharacters(in: .whitespacesAndNewlines)
        if suppressNextCommittedInput {
            suppressNextCommittedInput = false
        } else {
            onCommandCommitted?(committed)
            suppressNextCommittedInput = commandLikelyPromptsForSecret(committed)
        }
        commandBuffer = ""
    }

    private static func isCommandTextScalar(_ scalar: UnicodeScalar) -> Bool {
        guard scalar.value >= 0x20, scalar.value != 0x7F, scalar.value != 0xFFFD else { return false }
        switch scalar.properties.generalCategory {
        case .control, .format, .privateUse, .surrogate, .unassigned:
            return false
        default:
            return true
        }
    }

    private func commandLikelyPromptsForSecret(_ command: String) -> Bool {
        let lowercased = command.lowercased()
        guard !lowercased.isEmpty else { return false }

        if lowercased == "sudo" || lowercased.hasPrefix("sudo ") {
            return true
        }

        if lowercased == "su" || lowercased.hasPrefix("su ") {
            return true
        }

        if lowercased.hasPrefix("ssh ") || lowercased.hasPrefix("scp ") || lowercased.hasPrefix("sftp ") {
            return true
        }

        return false
    }
}

final class VelocityTerminalContainerView: NSView {
    let terminalView = VelocityLocalProcessTerminalView(frame: .zero)
    var onCursorFrameChanged: ((CGRect) -> Void)?
    var onCursorGridPositionChanged: ((CGPoint) -> Void)?
    private var hasStarted = false
    private var startedSessionID: UUID?
    private var cursorTimer: Timer?
    private var lastFocusRequestID: UUID?
    private var inlineHostingView: NSHostingView<AnyView>?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        registerForDraggedTypes([.fileURL])

        terminalView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(terminalView)
        NSLayoutConstraint.activate([
            terminalView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            terminalView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            terminalView.topAnchor.constraint(equalTo: topAnchor, constant: 12),
            terminalView.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -12)
        ])
    }

    required init?(coder: NSCoder) {
        nil
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        draggedPathText(from: sender) == nil ? [] : .copy
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard let text = draggedPathText(from: sender) else { return false }
        terminalView.send(txt: text)
        return true
    }

    deinit {
        cursorTimer?.invalidate()
    }

    func start(session: SavedSession) {
        guard !hasStarted || startedSessionID != session.id else { return }
        hasStarted = true
        startedSessionID = session.id
        terminalView.preparePasswordAutofill(session.savedPassword)
        terminalView.prepareConnectionPreludeSuppression(session.hidesConnectionPrelude)

        if session.command == "/bin/zsh" {
            let shell = ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh"
            terminalView.startProcess(
                executable: shell,
                args: ["-l"],
                environment: themedEnvironment(),
                execName: "-" + URL(fileURLWithPath: shell).lastPathComponent,
                currentDirectory: session.workingDirectory
            )
        } else {
            let shell = ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh"
            terminalView.startProcess(
                executable: shell,
                args: ["-lc", session.command],
                environment: themedEnvironment(),
                execName: "-" + URL(fileURLWithPath: shell).lastPathComponent,
                currentDirectory: session.workingDirectory
            )
        }

        cursorTimer?.invalidate()
        cursorTimer = Timer.scheduledTimer(withTimeInterval: 0.15, repeats: true) { [weak self] _ in
            self?.reportCursorFrame()
        }
    }

    func configure(theme: VelocityTerminalTheme) {
        let palette = TerminalPalette(theme: theme)
        layer?.backgroundColor = NSColor.clear.cgColor
        terminalView.wantsLayer = true
        terminalView.layer?.backgroundColor = NSColor.clear.cgColor
        terminalView.nativeBackgroundColor = palette.background
        terminalView.nativeForegroundColor = palette.foreground
        terminalView.caretColor = palette.accent
        terminalView.selectedTextBackgroundColor = palette.selection
        terminalView.installColors(palette.ansiColors)
        terminalView.font = NSFont(name: theme.fontName, size: CGFloat(theme.fontSize))
            ?? NSFont.monospacedSystemFont(ofSize: CGFloat(theme.fontSize), weight: .regular)
    }

    func setCaretHiddenForOverlay(_ isHidden: Bool) {
        terminalView.isCaretHiddenForOverlay = isHidden
    }

    func sendInput(_ text: String) {
        terminalView.send([0x15])
        terminalView.send(txt: text)
        reportCursorFrame()
    }

    private func draggedPathText(from sender: NSDraggingInfo) -> String? {
        let pasteboard = sender.draggingPasteboard
        let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: nil) as? [URL] ?? []
        let escapedPaths = urls
            .filter { $0.isFileURL }
            .map { shellEscapedPath($0.path) }
        guard !escapedPaths.isEmpty else { return nil }
        return escapedPaths.joined(separator: " ")
    }

    private func shellEscapedPath(_ path: String) -> String {
        "'\(path.replacingOccurrences(of: "'", with: "'\\''"))'"
    }

    private func themedEnvironment() -> [String] {
        var environment = ProcessInfo.processInfo.environment
        environment["TERM"] = "xterm-256color"
        environment["COLORTERM"] = "truecolor"
        environment["TERM_PROGRAM"] = "Velocity"
        environment["CLICOLOR"] = "1"
        environment["FORCE_COLOR"] = environment["FORCE_COLOR"] ?? "1"
        environment["LESS"] = environment["LESS"] ?? "-R"
        return environment.map { "\($0.key)=\($0.value)" }
    }

    func owns(event: NSEvent) -> Bool {
        guard event.window === window else { return false }
        guard let firstResponder = window?.firstResponder as? NSView else { return false }
        return firstResponder === terminalView || firstResponder.isDescendant(of: terminalView)
    }

    func isTerminalClick(event: NSEvent) -> Bool {
        guard event.window === window else { return false }
        let point = convert(event.locationInWindow, from: nil)
        guard bounds.contains(point) else { return false }

        if let inlineHostingView {
            let inlinePoint = inlineHostingView.convert(point, from: self)
            if inlineHostingView.bounds.contains(inlinePoint) {
                return false
            }
        }

        let terminalPoint = terminalView.convert(point, from: self)
        return terminalView.bounds.contains(terminalPoint)
    }

    func focusIfNeeded(requestID: UUID) {
        guard lastFocusRequestID != requestID else { return }
        lastFocusRequestID = requestID
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            window?.makeFirstResponder(terminalView)
        }
    }

    func reportCursorFrame() {
        guard let terminal = terminalView.terminal, terminal.cols > 0, terminal.rows > 0 else { return }

        let contentWidth = max(terminalView.bounds.width, 1)
        let contentHeight = max(terminalView.bounds.height, 1)
        let cellWidth = contentWidth / CGFloat(terminal.cols)
        let cellHeight = contentHeight / CGFloat(terminal.rows)
        let x = terminalView.frame.minX + CGFloat(terminal.buffer.x) * cellWidth
        let y = terminalView.frame.maxY - CGFloat(terminal.buffer.y + 1) * cellHeight
        let rect = CGRect(x: x, y: y, width: cellWidth, height: cellHeight)

        onCursorGridPositionChanged?(CGPoint(x: CGFloat(terminal.buffer.x), y: CGFloat(terminal.buffer.y)))
        onCursorFrameChanged?(convert(rect, to: nil))
        positionInlineCommand()
    }

    @MainActor
    func updateInlineCommand(isVisible: Bool, store: AppStore) {
        guard isVisible else {
            inlineHostingView?.removeFromSuperview()
            inlineHostingView = nil
            setCaretHiddenForOverlay(false)
            return
        }

        setCaretHiddenForOverlay(true)

        let suggestionsBelow = shouldShowSuggestionsBelow()
        let promptHeight = inlineCommandPromptHeight
        let anchoredHeight = inlineCommandHeight
        let layout = inlineCommandLayout()
        let rootView = AnyView(
            InlineCommandView(
                suggestionsBelow: suggestionsBelow,
                anchoredHeight: anchoredHeight,
                promptHeight: promptHeight,
                overlayWidth: layout.width
            )
                .environmentObject(store)
        )

        if let inlineHostingView {
            inlineHostingView.rootView = rootView
        } else {
            let hostingView = NSHostingView(rootView: rootView)
            hostingView.wantsLayer = true
            hostingView.layer?.backgroundColor = NSColor.clear.cgColor
            addSubview(hostingView, positioned: .above, relativeTo: terminalView)
            inlineHostingView = hostingView
        }

        positionInlineCommand()
    }

    private func positionInlineCommand() {
        guard let inlineHostingView else { return }
        inlineHostingView.frame = inlineCommandLayout()
    }

    private func inlineCommandLayout() -> CGRect {
        let suggestionsBelow = shouldShowSuggestionsBelow()
        let height = inlineCommandHeight
        let caretFrame = caretFrameInContainer() ?? fallbackCaretFrameInContainer()
        let minimumWidth: CGFloat = 420
        let windowPadding: CGFloat = 12
        let maxWidth = max(bounds.width - windowPadding * 2, minimumWidth)
        let preferredX = max(caretFrame.minX, windowPadding)
        let availableRight = bounds.width - preferredX - windowPadding
        let width = min(max(availableRight, minimumWidth), maxWidth)

        let x = min(preferredX, max(bounds.width - width - windowPadding, windowPadding))
        let promptHeight = inlineCommandPromptHeight
        let promptY = caretFrame.maxY - promptHeight
        let y = suggestionsBelow ? promptY - (height - promptHeight) : promptY
        return CGRect(
            x: x,
            y: min(max(y, 8), max(bounds.height - height - 8, 8)),
            width: width,
            height: height
        )
    }

    private var inlineCommandHeight: CGFloat {
        inlineCommandPromptHeight + (5 * 46) + 18
    }

    private var inlineCommandPromptHeight: CGFloat {
        let fallback: CGFloat = 44
        guard let caretFrame = caretFrameInContainer() else { return fallback }
        return max(caretFrame.height * 2, fallback)
    }

    private func shouldShowSuggestionsBelow() -> Bool {
        guard let caretFrame = caretFrameInContainer() else { return true }
        return caretFrame.minY > inlineCommandHeight - inlineCommandPromptHeight + 24
    }

    private func caretFrameInContainer() -> CGRect? {
        terminalView.caretFrameInWindow.map { convert($0, from: nil) }
    }

    private func fallbackCaretFrameInContainer() -> CGRect {
        guard let terminal = terminalView.terminal, terminal.cols > 0, terminal.rows > 0 else {
            return CGRect(x: terminalView.frame.minX, y: terminalView.frame.maxY - 28, width: 10, height: 22)
        }

        let cellWidth = max(terminalView.bounds.width, 1) / CGFloat(terminal.cols)
        let cellHeight = max(terminalView.bounds.height, 1) / CGFloat(terminal.rows)
        return CGRect(
            x: terminalView.frame.minX + CGFloat(terminal.buffer.x) * cellWidth,
            y: terminalView.frame.maxY - CGFloat(terminal.buffer.y + 1) * cellHeight,
            width: cellWidth,
            height: cellHeight
        )
    }
}

private extension String {
    func velocityRemovingANSIEscapeSequences() -> String {
        var result = ""
        var index = startIndex

        while index < endIndex {
            if self[index] == "\u{1B}" {
                index = self.index(after: index)
                if index < endIndex, self[index] == "[" {
                    index = self.index(after: index)
                    while index < endIndex {
                        let scalar = self[index].unicodeScalars.first?.value ?? 0
                        let nextIndex = self.index(after: index)
                        index = nextIndex
                        if scalar >= 0x40, scalar <= 0x7E {
                            break
                        }
                    }
                    continue
                }

                continue
            }

            result.append(self[index])
            index = self.index(after: index)
        }

        return result
    }
}

private struct TerminalPalette {
    let background: NSColor
    let foreground: NSColor
    let accent: NSColor
    let selection: NSColor
    let ansiColors: [SwiftTerm.Color]

    init(theme: VelocityTerminalTheme) {
        background = .clear
        foreground = NSColor.velocityColor(hex: theme.foregroundHex, fallback: .labelColor)
        accent = NSColor.velocityColor(hex: theme.cursorHex, fallback: .systemMint)
        selection = NSColor.velocityColor(hex: theme.selectionHex, fallback: .selectedTextBackgroundColor)
        let themeBackground = NSColor.velocityColor(hex: theme.backgroundHex, fallback: .black)
        ansiColors = Self.makeAnsiColors(
            background: themeBackground,
            foreground: foreground,
            accent: accent,
            selection: selection
        )
    }

    private static func makeAnsiColors(
        background: NSColor,
        foreground: NSColor,
        accent: NSColor,
        selection: NSColor
    ) -> [SwiftTerm.Color] {
        let dimForeground = foreground.velocityBlended(toward: background, fraction: 0.34)
        let softAccent = accent.velocityBlended(toward: background, fraction: 0.42)
        let brightAccent = accent.velocityBlended(toward: foreground, fraction: 0.22)
        let softSelection = selection.velocityBlended(toward: background, fraction: 0.28)
        let brightSelection = selection.velocityBlended(toward: foreground, fraction: 0.24)
        let elevatedBackground = background.velocityBlended(toward: foreground, fraction: 0.16)
        let strongForeground = foreground.velocityBlended(toward: .white, fraction: 0.10)

        return [
            background,
            softAccent,
            accent,
            softSelection,
            selection,
            dimForeground,
            accent,
            foreground,
            elevatedBackground,
            brightAccent,
            brightAccent,
            brightAccent,
            brightSelection,
            foreground,
            brightAccent,
            strongForeground
        ].map { $0.velocityTerminalColor() }
    }
}

private extension NSColor {
    static func velocityColor(hex: String, fallback: NSColor) -> NSColor {
        let trimmed = hex.trimmingCharacters(in: CharacterSet(charactersIn: "# "))
        guard trimmed.count == 6, let value = Int(trimmed, radix: 16) else { return fallback }
        return NSColor(
            calibratedRed: CGFloat((value >> 16) & 0xFF) / 255,
            green: CGFloat((value >> 8) & 0xFF) / 255,
            blue: CGFloat(value & 0xFF) / 255,
            alpha: 1
        )
    }

    func velocityBlended(toward color: NSColor, fraction: CGFloat) -> NSColor {
        let base = usingColorSpace(.deviceRGB) ?? self
        let target = color.usingColorSpace(.deviceRGB) ?? color
        return base.blended(withFraction: min(max(fraction, 0), 1), of: target) ?? base
    }

    func velocityTerminalColor() -> SwiftTerm.Color {
        guard let color = usingColorSpace(.deviceRGB) else {
            return SwiftTerm.Color(red: 0xFFFF, green: 0xFFFF, blue: 0xFFFF)
        }

        var red: CGFloat = 0
        var green: CGFloat = 0
        var blue: CGFloat = 0
        var alpha: CGFloat = 1
        color.getRed(&red, green: &green, blue: &blue, alpha: &alpha)

        return SwiftTerm.Color(
            red: UInt16(min(max(red, 0), 1) * 65535),
            green: UInt16(min(max(green, 0), 1) * 65535),
            blue: UInt16(min(max(blue, 0), 1) * 65535)
        )
    }
}
#else
final class FallbackTerminalView: NSTextView {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        isEditable = false
        font = NSFont.monospacedSystemFont(ofSize: 13, weight: .regular)
        textColor = .secondaryLabelColor
        backgroundColor = NSColor.black.withAlphaComponent(0.8)
        textContainerInset = NSSize(width: 14, height: 14)
    }

    required init?(coder: NSCoder) {
        nil
    }
}
#endif
