import AppKit
import AVKit
import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var store: AppStore

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .top) {
                MainWindowBackdrop(theme: store.selectedTheme)

                VStack(spacing: 0) {
                    if store.sessions.count > 1 {
                        SessionTabBar()
                    }

                    TerminalAreaView(onVelocityCommandRequested: {
                        store.isInlineCommandActive = true
                    })
                }

                if store.isOnboardingPresented {
                    TutorialOverlay()
                }

                if proxy.size.width < CompactSidePanelOverlay.compactDrawerThreshold,
                   let overlay = store.activeOverlay {
                    CompactSidePanelOverlay(overlay: overlay)
                }

                if let confirmationMessage = store.confirmationMessage {
                    ConfirmationToast(message: confirmationMessage)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                        .padding(.top, store.sessions.count > 1 ? 42 : 18)
                        .transition(.opacity.combined(with: .move(edge: .top)))
                        .zIndex(30)
                }
            }
        }
        .background(WindowConfigurator(theme: store.selectedTheme))
        .background(SidePanelWindowPresenter())
        .background(
            EscapeOverlayCloser(
                isEnabled: store.activeOverlay != nil && !store.isOnboardingPresented,
                close: {
                    store.activeOverlay = nil
                    store.terminalFocusRequestID = UUID()
                }
            )
        )
        .tint(Color.velocityHex(store.selectedTheme.cursorHex))
        .sheet(item: $store.pendingVariablePrompt) { prompt in
            CommandVariablePromptView(prompt: prompt)
                .environmentObject(store)
        }
        .sheet(item: $store.pendingZshRCConflict) { conflict in
            ZshRCConflictView(conflict: conflict)
                .environmentObject(store)
        }
        .animation(.snappy(duration: 0.16), value: store.activeOverlay)
        .animation(.snappy(duration: 0.16), value: store.isInlineCommandActive)
        .animation(.snappy(duration: 0.18), value: store.confirmationMessage)
        .animation(.easeInOut(duration: 0.22), value: store.selectedTheme)
        .animation(.easeInOut(duration: 0.22), value: store.isOnboardingPresented)
        .onExitCommand {
            if store.activeOverlay != nil {
                store.activeOverlay = nil
            } else if store.isInlineCommandActive {
                store.closeInlineCommand()
            }
        }
        .onAppear {
            if store.sessions.isEmpty {
                store.createLocalSession()
            }
        }
    }

}

private struct ConfirmationToast: View {
    @EnvironmentObject private var store: AppStore
    let message: String

    var body: some View {
        Label(message, systemImage: "checkmark.circle.fill")
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(.primary)
            .padding(.horizontal, 14)
            .frame(height: 36)
            .background(.thinMaterial)
            .background(Color.velocityHex(store.selectedTheme.backgroundHex).opacity(0.72))
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay {
                RoundedRectangle(cornerRadius: 8)
                    .strokeBorder(Color.white.opacity(0.18), lineWidth: 1)
            }
            .shadow(color: .black.opacity(0.22), radius: 18, y: 8)
    }
}

private struct MainWindowBackdrop: View {
    let theme: VelocityTerminalTheme

    var body: some View {
        ZStack {
            if theme.backgroundBlurEnabled {
                WindowBackgroundBlur(radius: theme.backgroundBlurIntensity * 32)
            }

            Color.velocityHex(theme.backgroundHex)
                .opacity(theme.backgroundOpacity)
        }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .ignoresSafeArea(edges: .top)
            .allowsHitTesting(false)
            .animation(.easeInOut(duration: 0.22), value: theme)
    }
}

private struct WindowBackgroundBlur: NSViewRepresentable {
    let radius: CGFloat

    func makeNSView(context: Context) -> BackdropView {
        let view = BackdropView()
        view.radius = radius
        return view
    }

    func updateNSView(_ view: BackdropView, context: Context) {
        view.radius = radius
    }

    final class BackdropView: NSView {
        var radius: CGFloat = 0 {
            didSet {
                updateFilter()
            }
        }

        private var backdropLayer: CALayer?

        override init(frame frameRect: NSRect) {
            super.init(frame: frameRect)
            wantsLayer = true
            layer = CALayer()
            layer?.backgroundColor = NSColor.clear.cgColor
            installBackdropLayer()
        }

        required init?(coder: NSCoder) {
            nil
        }

        override func layout() {
            super.layout()
            backdropLayer?.frame = bounds
        }

        private func installBackdropLayer() {
            guard backdropLayer == nil,
                  let backdropClass = NSClassFromString("CABackdropLayer") as? CALayer.Type else { return }

            let backdropLayer = backdropClass.init()
            backdropLayer.frame = bounds
            backdropLayer.backgroundColor = NSColor.clear.cgColor
            backdropLayer.masksToBounds = true
            backdropLayer.setValue(true, forKey: "allowsGroupBlending")
            backdropLayer.setValue(true, forKey: "windowServerAware")
            layer?.addSublayer(backdropLayer)
            self.backdropLayer = backdropLayer
            updateFilter()
        }

        private func updateFilter() {
            guard let backdropLayer else { return }
            guard radius > 0,
                  let filterClass = NSClassFromString("CAFilter") as AnyObject?,
                  let filter = filterClass.perform(NSSelectorFromString("filterWithName:"), with: "gaussianBlur")?.takeUnretainedValue() as? NSObject else {
                backdropLayer.filters = nil
                return
            }

            filter.setValue(radius, forKey: "inputRadius")
            filter.setValue(true, forKey: "inputNormalizeEdges")
            backdropLayer.filters = [filter]
        }
    }
}

private struct EscapeOverlayCloser: NSViewRepresentable {
    var isEnabled: Bool
    var close: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(isEnabled: isEnabled, close: close)
    }

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        context.coordinator.attach()
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {
        context.coordinator.isEnabled = isEnabled
        context.coordinator.close = close
    }

    final class Coordinator {
        var isEnabled: Bool
        var close: () -> Void
        private var monitor: Any?

        init(isEnabled: Bool, close: @escaping () -> Void) {
            self.isEnabled = isEnabled
            self.close = close
        }

        deinit {
            if let monitor {
                NSEvent.removeMonitor(monitor)
            }
        }

        func attach() {
            guard monitor == nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self, self.isEnabled, event.keyCode == 53 else { return event }
                self.close()
                return nil
            }
        }
    }
}

struct SessionTabBar: View {
    @EnvironmentObject private var store: AppStore

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                ForEach(store.sessions) { session in
                    HStack(spacing: 6) {
                        Circle()
                            .fill(session.id == store.selectedSessionID ? Color.velocityHex(store.selectedTheme.cursorHex) : Color.secondary.opacity(0.45))
                            .frame(width: 6, height: 6)

                        Text(session.command == "/bin/zsh" ? "Local" : session.name)
                            .font(.caption)
                            .lineLimit(1)

                        Button {
                            store.closeSession(session)
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 9, weight: .semibold))
                                .frame(width: 14, height: 14)
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(.secondary)
                        .help("Close Tab")
                    }
                    .padding(.horizontal, 10)
                    .frame(height: 24)
                    .background(session.id == store.selectedSessionID ? Color.white.opacity(0.11) : Color.clear)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                    .contentShape(Rectangle())
                    .onTapGesture {
                        store.selectedSessionID = session.id
                        store.terminalFocusRequestID = UUID()
                    }
                }

                Button {
                    store.createLocalSession()
                } label: {
                    Image(systemName: "plus")
                        .font(.caption)
                        .frame(width: 24, height: 24)
                }
                .buttonStyle(.plain)
                .help("New Tab")
            }
            .padding(.horizontal, 10)
        }
        .frame(height: 30)
        .animation(.easeInOut(duration: 0.22), value: store.selectedTheme)
    }
}

enum SidebarPanel: String, CaseIterable, Identifiable {
    case sessions = "Sessions"
    case hosts = "Hosts"
    case commands = "Commands"

    var id: String { rawValue }

    var iconName: String {
        switch self {
        case .sessions: "terminal"
        case .hosts: "server.rack"
        case .commands: "text.badge.plus"
        }
    }
}

enum VelocityOverlay: Equatable, Hashable {
    case launcher
    case hosts
    case commands
    case history
    case themes
    case settings
}

struct VelocitySidePanel<Content: View>: View {
    @EnvironmentObject private var store: AppStore

    let title: String
    let systemImage: String
    let selectedOverlay: VelocityOverlay
    let addAction: (() -> Void)?
    var roundsAllCorners = false
    let switchOverlay: (VelocityOverlay) -> Void
    let close: () -> Void
    @ViewBuilder let content: Content

    private let switchableOverlays: [VelocityOverlay] = [.hosts, .commands, .history, .themes, .settings]

    var body: some View {
        let panel = VStack(spacing: 0) {
            HStack(spacing: 10) {
                Label(title, systemImage: systemImage)
                    .font(.headline)

                Spacer()

                if let addAction {
                    Button(action: addAction) {
                        Image(systemName: "plus")
                            .font(.system(size: 13, weight: .semibold))
                            .frame(width: 26, height: 26)
                    }
                    .buttonStyle(.plain)
                    .help("Add")
                }

                Button(action: close) {
                    Image(systemName: "xmark")
                        .font(.system(size: 12, weight: .semibold))
                        .frame(width: 26, height: 26)
                }
                .buttonStyle(.plain)
                .help("Close")
            }
            .padding(.leading, 26)
            .padding(.trailing, 14)
            .frame(height: 52)

            HStack(spacing: 4) {
                ForEach(switchableOverlays, id: \.self) { overlay in
                    Button {
                        switchOverlay(overlay)
                    } label: {
                        Image(systemName: overlay.switcherIcon)
                            .font(.system(size: 12, weight: .semibold))
                            .frame(width: 34, height: 26)
                            .background(overlay == selectedOverlay ? Color.white.opacity(0.15) : Color.clear)
                            .clipShape(RoundedRectangle(cornerRadius: 7))
                    }
                    .buttonStyle(.plain)
                    .help(overlay.switcherTitle)
                }

                Spacer()
            }
            .padding(.leading, 26)
            .padding(.trailing, 14)
            .padding(.bottom, 10)

            Rectangle()
                .fill(Color.white.opacity(0.10))
                .frame(height: 1)

            content
                .padding(.top, 8)
                .padding(.leading, 12)
        }
        .background(.ultraThinMaterial)
        .background(Color.velocityHex(store.selectedTheme.backgroundHex).opacity(max(store.selectedTheme.backgroundOpacity, 0.82)))
        .background(
            LinearGradient(
                colors: [
                    Color.white.opacity(0.13),
                    Color.white.opacity(0.05),
                    Color.black.opacity(0.18)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        )
        .shadow(color: .black.opacity(0.30), radius: 34, x: -16, y: 0)
        .onExitCommand {
            close()
        }

        if roundsAllCorners {
            panel
                .clipShape(RoundedRectangle(cornerRadius: 18))
                .overlay {
                    RoundedRectangle(cornerRadius: 18)
                        .strokeBorder(panelBorderGradient, lineWidth: 1)
                }
        } else {
            panel
                .clipShape(DrawerPanelShape(radius: 18))
                .overlay {
                    DrawerPanelShape(radius: 18)
                        .strokeBorder(panelBorderGradient, lineWidth: 1)
                }
        }
    }

    private var panelBorderGradient: LinearGradient {
        LinearGradient(
            colors: [Color.white.opacity(0.26), Color.white.opacity(0.08)],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }
}

private struct DrawerPanelShape: InsettableShape {
    var radius: CGFloat
    var insetAmount: CGFloat = 0

    func path(in rect: CGRect) -> Path {
        let rect = rect.insetBy(dx: insetAmount, dy: insetAmount)
        let radius = min(radius, rect.width / 2, rect.height / 2)
        var path = Path()

        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX - radius, y: rect.minY))
        path.addArc(
            center: CGPoint(x: rect.maxX - radius, y: rect.minY + radius),
            radius: radius,
            startAngle: .degrees(-90),
            endAngle: .degrees(0),
            clockwise: false
        )
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - radius))
        path.addArc(
            center: CGPoint(x: rect.maxX - radius, y: rect.maxY - radius),
            radius: radius,
            startAngle: .degrees(0),
            endAngle: .degrees(90),
            clockwise: false
        )
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.closeSubpath()

        return path
    }

    func inset(by amount: CGFloat) -> some InsettableShape {
        var shape = self
        shape.insetAmount += amount
        return shape
    }
}

private extension VelocityOverlay {
    var switcherTitle: String {
        switch self {
        case .launcher: "Launcher"
        case .hosts: "Hosts"
        case .commands: "Commands"
        case .history: "History"
        case .themes: "Themes"
        case .settings: "Settings"
        }
    }

    var switcherIcon: String {
        switch self {
        case .launcher: "command"
        case .hosts: "server.rack"
        case .commands: "text.badge.plus"
        case .history: "clock.arrow.circlepath"
        case .themes: "paintpalette"
        case .settings: "gearshape"
        }
    }
}

struct VelocityLauncher: View {
    @EnvironmentObject private var store: AppStore
    let setOverlay: (VelocityOverlay?) -> Void
    @State private var query = ""
    @FocusState private var isSearchFocused: Bool

    private var actions: [VelocityCommandAction] {
        var items = [
            VelocityCommandAction(title: "Connect to Host", subtitle: "Open saved hosts", token: "/host", systemImage: "server.rack") {
                setOverlay(.hosts)
            },
            VelocityCommandAction(title: "Command Library", subtitle: "Browse saved commands", token: "/command edit", systemImage: "text.badge.plus") {
                setOverlay(.commands)
            },
            VelocityCommandAction(title: "History", subtitle: "Search previous commands", token: "/history", systemImage: "clock.arrow.circlepath") {
                setOverlay(.history)
            },
            VelocityCommandAction(title: "Themes", subtitle: "Customize terminal appearance", token: "/themes", systemImage: "paintpalette") {
                setOverlay(.themes)
            },
            VelocityCommandAction(title: "Settings", subtitle: "Customize Velocity", token: "/settings", systemImage: "gearshape") {
                setOverlay(.settings)
            },
            VelocityCommandAction(title: "New Tab", subtitle: "Start a local shell session", token: "/tab", systemImage: "plus.square.on.square") {
                store.createLocalSession()
                setOverlay(nil)
            }
        ]

        items.append(contentsOf: store.hosts.map { host in
            VelocityCommandAction(title: host.name, subtitle: host.displaySubtitle, token: "@\(host.name)", systemImage: "network") {
                store.connect(to: host)
            }
        })

        return items
    }

    private var filteredActions: [VelocityCommandAction] {
        let normalizedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !normalizedQuery.isEmpty else { return actions }

        return actions.filter { action in
            action.title.lowercased().contains(normalizedQuery)
                || action.subtitle.lowercased().contains(normalizedQuery)
                || action.token.lowercased().contains(normalizedQuery)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)

                TextField("Command, host, or @ reference", text: $query)
                    .textFieldStyle(.plain)
                    .focused($isSearchFocused)

                Text("⌘/")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 14)
            .frame(height: 44)

            Divider()

            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(filteredActions) { action in
                        Button {
                            action.run()
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: action.systemImage)
                                    .frame(width: 18)
                                    .foregroundStyle(Color.velocityHex(store.selectedTheme.cursorHex))

                                VStack(alignment: .leading, spacing: 2) {
                                    Text(action.title)
                                        .foregroundStyle(.primary)
                                    Text(action.subtitle)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }

                                Spacer()

                                Text(action.token)
                                    .font(.caption.monospaced())
                                    .foregroundStyle(.secondary)
                            }
                            .padding(.horizontal, 12)
                            .frame(height: 50)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(8)
            }
            .frame(maxHeight: 320)
        }
        .velocityPanel(width: 520)
        .onAppear {
            isSearchFocused = true
        }
    }
}

struct VelocityCommandAction: Identifiable {
    let id = UUID()
    let title: String
    let subtitle: String
    let token: String
    let systemImage: String
    let run: () -> Void
}

struct InlineCommandView: View {
    @EnvironmentObject private var store: AppStore
    let suggestionsBelow: Bool
    let anchoredHeight: CGFloat
    let promptHeight: CGFloat
    let overlayWidth: CGFloat
    @State private var input = ""
    @State private var selectedIndex = 0
    @FocusState private var isFocused: Bool

    private var commandText: String {
        "/" + input
    }

    private var suggestions: [InlineCommandSuggestion] {
        InlineCommandSuggestion.suggestions(for: commandText, hosts: store.hosts, commands: store.commandLibrary)
    }

    private var isHostAddInput: Bool {
        let normalized = input.lowercased()
        return normalized.hasPrefix("host add")
    }

    private var suggestionBackground: Color {
        Color.velocityHex(store.selectedTheme.backgroundHex)
            .opacity(store.selectedTheme.backgroundOpacity > 0.85 ? 0.96 : 0.92)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if !suggestionsBelow {
                suggestionsContent
            }
            promptView
            if suggestionsBelow {
                suggestionsContent
            }
        }
        .frame(
            width: overlayWidth,
            height: anchoredHeight,
            alignment: suggestionsBelow ? .topLeading : .bottomLeading
        )
        .onAppear {
            isFocused = true
        }
        .onChange(of: input) { _, _ in
            selectedIndex = min(selectedIndex, max(suggestions.count - 1, 0))
        }
        .onExitCommand {
            store.closeInlineCommand()
        }
        .onKeyPress(.upArrow) {
            guard !suggestions.isEmpty else { return .ignored }
            selectedIndex = max(selectedIndex - 1, 0)
            return .handled
        }
        .onKeyPress(.downArrow) {
            guard !suggestions.isEmpty else { return .ignored }
            selectedIndex = min(selectedIndex + 1, suggestions.count - 1)
            return .handled
        }
        .onKeyPress(.tab) {
            if isHostAddInput {
                advanceHostAddInputIfNeeded()
                return .handled
            }

            guard suggestions.indices.contains(selectedIndex) else { return .ignored }
            accept(suggestions[selectedIndex])
            return .handled
        }
    }

    @ViewBuilder
    private var suggestionsContent: some View {
        if !suggestions.isEmpty {
            suggestionsView
        }
    }

    private var promptView: some View {
        HStack(alignment: .top, spacing: 8) {
            Text("/")
                .font(.system(size: 13, weight: .semibold, design: .monospaced))
                .foregroundStyle(Color.velocityHex(store.selectedTheme.cursorHex))

            ZStack(alignment: .leading) {
                if isHostAddInput {
                    Text(maskedHostAddInput(input))
                        .font(.system(size: 13, design: .monospaced))
                        .foregroundStyle(.primary)
                        .lineLimit(2)
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                }

                TextField("type a Velocity command", text: $input, axis: .vertical)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13, design: .monospaced))
                    .foregroundStyle(isHostAddInput ? .clear : .primary)
                    .tint(Color.velocityHex(store.selectedTheme.cursorHex))
                    .lineLimit(1...2)
                    .focused($isFocused)
                    .onSubmit {
                        runInput()
                    }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .padding(.horizontal, 0)
        .frame(width: overlayWidth, height: promptHeight)
    }

    private var suggestionsView: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(Array(suggestions.prefix(5).enumerated()), id: \.element.id) { index, suggestion in
                Button {
                    accept(suggestion)
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: suggestion.systemImage)
                            .frame(width: 16)
                            .foregroundStyle(Color.velocityHex(store.selectedTheme.cursorHex))

                        VStack(alignment: .leading, spacing: 1) {
                            Text(suggestion.title)
                                .foregroundStyle(.primary)
                            Text(suggestion.detail)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }

                        Spacer()

                        if isHostAddInput {
                            HStack(spacing: 4) {
                                Text("⇥")
                                    .font(.caption.monospaced().weight(.semibold))
                                Text("Tab next field")
                                    .font(.caption)
                            }
                            .foregroundStyle(.secondary)
                        } else {
                            Text(suggestion.completion)
                                .font(.caption.monospaced())
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                    }
                    .padding(.horizontal, 10)
                    .frame(height: 44)
                    .background(index == selectedIndex ? Color.white.opacity(0.10) : Color.clear)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(6)
        .frame(width: overlayWidth)
        .background(suggestionBackground)
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    private func accept(_ suggestion: InlineCommandSuggestion) {
        if suggestion.shouldRunImmediately {
            runDeferred {
                suggestion.run(store)
            }
        } else if suggestion.fillsInput {
            input = suggestion.inputText
        }
    }

    private func runInput() {
        if suggestions.indices.contains(selectedIndex), suggestions[selectedIndex].shouldRunFor(input: commandText) {
            let suggestion = suggestions[selectedIndex]
            runDeferred {
                suggestion.run(store)
            }
            return
        }

        let parts = commandText.split(separator: " ", maxSplits: 1).map(String.init)
        guard let command = parts.first else { return }

        if command == "/host",
           parts.count == 2 {
            let arguments = parts[1].split(separator: " ").map(String.init)
            if arguments.first?.lowercased() == "add", parseHostAddArguments(arguments) == nil {
                return
            }
        }

        runDeferred {
            switch command {
            case "/settings":
                store.activeOverlay = .settings
            case "/themes", "/theme":
                store.activeOverlay = .themes
            case "/history":
                store.activeOverlay = .history
            case "/commands", "/command":
                if command == "/commands" {
                    store.activeOverlay = .commands
                    break
                }

                if parts.count == 2 {
                    let arguments = parts[1].split(separator: " ", maxSplits: 1).map(String.init)
                    switch arguments.first?.lowercased() {
                    case "add":
                        if arguments.count == 2 {
                            store.addLastCommandSnippet(shortName: arguments[1])
                        } else {
                            store.activeOverlay = .commands
                        }
                    case "edit":
                        store.activeOverlay = .commands
                    default:
                        if let query = arguments.first,
                           let snippet = store.commandLibrary.first(where: { $0.shortName.localizedCaseInsensitiveCompare(query) == .orderedSame }) {
                            store.runSnippet(snippet)
                        } else {
                            store.activeOverlay = .commands
                        }
                    }
                } else {
                    store.activeOverlay = .commands
                }
            case "/tab":
                store.createLocalSession()
            case "/host":
                if parts.count == 2 {
                    let arguments = parts[1].split(separator: " ").map(String.init)
                    switch arguments.first?.lowercased() {
                    case "add":
                        if let draft = parseHostAddArguments(arguments) {
                            store.addHost(
                                name: draft.name,
                                hostname: draft.hostname,
                                username: draft.username,
                                password: draft.password
                            )
                        }
                    case "edit":
                        store.activeOverlay = .hosts
                    default:
                        if let query = arguments.first,
                           let host = store.hosts.first(where: { $0.name.localizedCaseInsensitiveContains(query) || $0.hostname.localizedCaseInsensitiveContains(query) }) {
                            store.connect(to: host)
                        } else {
                            store.activeOverlay = .hosts
                        }
                    }
                } else {
                    store.activeOverlay = .hosts
                }
            default:
                break
            }
        }
    }

    private func parseHostAddArguments(_ arguments: [String]) -> HostAddDraft? {
        guard arguments.count >= 5 else { return nil }
        let name = arguments[1]
        let hostname = arguments[2]
        let username = arguments[3]
        let password = arguments.dropFirst(4).joined(separator: " ")
        guard !name.isEmpty, !hostname.isEmpty, !username.isEmpty, !password.isEmpty else { return nil }
        return HostAddDraft(name: name, hostname: hostname, username: username, password: password)
    }

    private func maskedHostAddInput(_ rawInput: String) -> String {
        let tokens = rawInput.split(separator: " ", omittingEmptySubsequences: false).map(String.init)
        guard tokens.count > 5 else {
            return rawInput
        }

        var visibleTokens = Array(tokens.prefix(5))
        let password = tokens.dropFirst(5).joined(separator: " ")
        if !password.isEmpty {
            visibleTokens.append(String(repeating: "•", count: password.count))
        }

        return visibleTokens.joined(separator: " ")
    }

    private func advanceHostAddInputIfNeeded() {
        guard currentHostAddArgumentCount < 4 else { return }
        let trimmed = input.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty {
            input = "host add "
        } else if !input.hasSuffix(" ") {
            input += " "
        }
    }

    private var currentHostAddArgumentCount: Int {
        let tokens = input.split(separator: " ", omittingEmptySubsequences: false).map(String.init)
        guard tokens.count > 2 else { return 0 }
        return Array(tokens.dropFirst(2)).filter { !$0.isEmpty }.count
    }

    private func runDeferred(_ action: @escaping @MainActor () -> Void) {
        Task { @MainActor in
            action()
            store.closeInlineCommand()
        }
    }
}

private struct HostAddDraft {
    let name: String
    let hostname: String
    let username: String
    let password: String
}

struct InlineCommandSuggestion: Identifiable {
    let id = UUID()
    let title: String
    let detail: String
    let completion: String
    let systemImage: String
    let shouldRunImmediately: Bool
    let fillsInput: Bool
    let run: @MainActor (AppStore) -> Void

    init(
        title: String,
        detail: String,
        completion: String,
        systemImage: String,
        shouldRunImmediately: Bool,
        fillsInput: Bool = true,
        run: @escaping @MainActor (AppStore) -> Void
    ) {
        self.title = title
        self.detail = detail
        self.completion = completion
        self.systemImage = systemImage
        self.shouldRunImmediately = shouldRunImmediately
        self.fillsInput = fillsInput
        self.run = run
    }

    var inputText: String {
        completion.hasPrefix("/") ? String(completion.dropFirst()) : completion
    }

    func shouldRunFor(input: String) -> Bool {
        input == completion
    }

    @MainActor
    static func suggestions(for input: String, hosts: [SavedHost], commands: [CommandSnippet]) -> [InlineCommandSuggestion] {
        let normalized = input.lowercased()
        let parts = input.split(separator: " ", maxSplits: 1).map(String.init)

        if normalized.hasPrefix("/host ") {
            if normalized.hasPrefix("/host add") {
                return hostAddFieldSuggestions(for: input)
            }

            let hostQuery = parts.count > 1 ? parts[1].lowercased() : ""
            let hostActions = [
                InlineCommandSuggestion(title: "Add Host", detail: "/host add servername address username password", completion: "/host add ", systemImage: "plus", shouldRunImmediately: false) { store in
                    store.activeOverlay = nil
                },
                InlineCommandSuggestion(title: "Edit Hosts", detail: "Open saved host editor", completion: "/host edit", systemImage: "square.and.pencil", shouldRunImmediately: true) { store in
                    store.activeOverlay = .hosts
                }
            ]

            let matchingActions = hostActions.filter {
                hostQuery.isEmpty || $0.completion.lowercased().contains(hostQuery) || $0.title.lowercased().contains(hostQuery)
            }

            let matchingHosts = hosts
                .filter { hostQuery.isEmpty || $0.name.lowercased().contains(hostQuery) || $0.hostname.lowercased().contains(hostQuery) }
                .map { host in
                    InlineCommandSuggestion(
                        title: host.name,
                        detail: host.displaySubtitle,
                        completion: "/host \(host.name)",
                        systemImage: "network",
                        shouldRunImmediately: true
                    ) { store in
                        store.connect(to: host)
                    }
                }

            return matchingActions + matchingHosts
        }

        if normalized.hasPrefix("/command ") {
            let commandQuery = parts.count > 1 ? parts[1].lowercased() : ""
            let commandActions = [
                InlineCommandSuggestion(title: "Add Last Command", detail: "Use /command add shortname", completion: "/command add ", systemImage: "plus", shouldRunImmediately: false) { store in
                    store.activeOverlay = .commands
                },
                InlineCommandSuggestion(title: "Edit Commands", detail: "Open command editor", completion: "/command edit", systemImage: "square.and.pencil", shouldRunImmediately: true) { store in
                    store.activeOverlay = .commands
                }
            ]

            let matchingActions = commandActions.filter {
                commandQuery.isEmpty || $0.completion.lowercased().contains(commandQuery) || $0.title.lowercased().contains(commandQuery)
            }

            let matchingCommands = commands
                .filter { commandQuery.isEmpty || $0.shortName.lowercased().contains(commandQuery) || $0.title.lowercased().contains(commandQuery) || $0.command.lowercased().contains(commandQuery) }
                .map { snippet in
                    InlineCommandSuggestion(
                        title: snippet.shortName,
                        detail: snippet.command,
                        completion: "/command \(snippet.shortName)",
                        systemImage: "terminal",
                        shouldRunImmediately: true
                    ) { store in
                        store.runSnippet(snippet)
                    }
                }

            return matchingActions + matchingCommands
        }

        let base = [
            InlineCommandSuggestion(title: "/host", detail: "Connect, add, or edit hosts", completion: "/host ", systemImage: "server.rack", shouldRunImmediately: false) { store in
                store.activeOverlay = .hosts
            },
            InlineCommandSuggestion(title: "/host add", detail: "Add host with name, address, username, and password", completion: "/host add ", systemImage: "plus", shouldRunImmediately: false) { store in
                store.activeOverlay = nil
            },
            InlineCommandSuggestion(title: "/settings", detail: "Open settings", completion: "/settings", systemImage: "gearshape", shouldRunImmediately: true) { store in
                store.activeOverlay = .settings
            },
            InlineCommandSuggestion(title: "/tab", detail: "Open a new terminal tab", completion: "/tab", systemImage: "plus.square.on.square", shouldRunImmediately: true) { store in
                store.createLocalSession()
            },
            InlineCommandSuggestion(title: "/history", detail: "Search command history", completion: "/history", systemImage: "clock.arrow.circlepath", shouldRunImmediately: true) { store in
                store.activeOverlay = .history
            },
            InlineCommandSuggestion(title: "/themes", detail: "Customize terminal appearance", completion: "/themes", systemImage: "paintpalette", shouldRunImmediately: true) { store in
                store.activeOverlay = .themes
            },
            InlineCommandSuggestion(title: "/command", detail: "Run or edit a saved command", completion: "/command ", systemImage: "text.badge.plus", shouldRunImmediately: false) { store in
                store.activeOverlay = .commands
            }
        ]

        guard normalized != "/" else { return base }
        return base.filter { $0.title.lowercased().contains(normalized) || $0.completion.lowercased().contains(normalized) }
    }

    private static func hostAddFieldSuggestions(for input: String) -> [InlineCommandSuggestion] {
        let tokens = input.split(separator: " ", omittingEmptySubsequences: false).map(String.init)
        let fields = [
            (title: "servername", detail: "Saved name to show in Velocity", token: "servername", systemImage: "tag"),
            (title: "address", detail: "DNS name or IP address", token: "address", systemImage: "network"),
            (title: "username", detail: "SSH username", token: "username", systemImage: "person"),
            (title: "password", detail: "Hidden while you type", token: String(repeating: "•", count: 8), systemImage: "lock")
        ]

        let fieldIndex = currentHostAddFieldIndex(input: input, tokens: tokens)
        guard fields.indices.contains(fieldIndex) else { return [] }

        let field = fields[fieldIndex]
        let displayPrefix = Array(tokens.prefix(min(tokens.count, 2 + fieldIndex)))
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        let completion = displayPrefix.isEmpty ? field.token : "\(displayPrefix) \(field.token)"

        return [
            InlineCommandSuggestion(
                title: field.title,
                detail: field.detail,
                completion: completion,
                systemImage: field.systemImage,
                shouldRunImmediately: false,
                fillsInput: false
            ) { _ in }
        ]
    }

    private static func currentHostAddFieldIndex(input: String, tokens: [String]) -> Int {
        let arguments = Array(tokens.dropFirst(2))
        guard !arguments.isEmpty else { return 0 }

        for index in 0..<4 {
            guard arguments.indices.contains(index) else { return index }

            if arguments[index].isEmpty {
                return index
            }

            if index == arguments.count - 1, !input.hasSuffix(" ") {
                return index
            }
        }

        return 4
    }
}

struct CompactSidePanelOverlay: View {
    @EnvironmentObject private var store: AppStore

    static let compactDrawerThreshold: CGFloat = 860

    let overlay: VelocityOverlay

    var body: some View {
        ZStack {
            Color.black.opacity(0.42)
                .ignoresSafeArea()
                .onTapGesture {
                    store.activeOverlay = nil
                    store.terminalFocusRequestID = UUID()
                }

            VelocitySidePanel(
                title: title(for: overlay),
                systemImage: systemImage(for: overlay),
                selectedOverlay: overlay,
                addAction: addAction(for: overlay),
                roundsAllCorners: true,
                switchOverlay: { nextOverlay in
                    store.activeOverlay = nextOverlay
                },
                close: {
                    store.activeOverlay = nil
                    store.terminalFocusRequestID = UUID()
                }
            ) {
                content(for: overlay)
            }
            .frame(width: min(width(for: overlay), 520), height: minPanelHeight(for: overlay), alignment: .top)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
            .padding(20)
        }
        .transition(.opacity.combined(with: .scale(scale: 0.985)))
        .zIndex(18)
        .onExitCommand {
            store.activeOverlay = nil
            store.terminalFocusRequestID = UUID()
        }
    }

    @ViewBuilder
    private func content(for overlay: VelocityOverlay) -> some View {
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

    private func addAction(for overlay: VelocityOverlay) -> (() -> Void)? {
        switch overlay {
        case .hosts:
            return { store.addHost() }
        case .commands:
            return { store.addSnippet() }
        case .launcher, .history, .themes, .settings:
            return nil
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

    private func width(for overlay: VelocityOverlay) -> CGFloat {
        switch overlay {
        case .commands, .history, .themes: 420
        default: 390
        }
    }

    private func minPanelHeight(for overlay: VelocityOverlay) -> CGFloat? {
        switch overlay {
        case .launcher:
            return nil
        default:
            return 360
        }
    }
}

struct TerminalAreaView: View {
    @EnvironmentObject private var store: AppStore
    let onVelocityCommandRequested: () -> Void

    var body: some View {
        if store.sessions.isEmpty {
            ContentUnavailableView("No Session", systemImage: "terminal", description: Text("Create a local session to begin."))
        } else {
            ZStack {
                ForEach(store.sessions) { session in
                    let isSelected = session.id == store.selectedSessionID

                    TerminalView(
                        store: store,
                        session: session,
                        theme: store.selectedTheme,
                        autocompleteEnabled: store.preferences.autocompleteEnabled,
                        historyProvider: { store.commandHistory },
                        onVelocityCommandRequested: onVelocityCommandRequested,
                        onCommandCommitted: { command in
                            store.recordCommand(command)
                        },
                        onCursorFrameChanged: { frame in
                            guard isSelected, store.terminalCursorFrame?.integral != frame.integral else { return }
                            store.terminalCursorFrame = frame
                        },
                        onCursorGridPositionChanged: { position in
                            guard isSelected, store.terminalCursorGridPosition != position else { return }
                            store.terminalCursorGridPosition = position
                        },
                        onTerminalInteraction: {
                            if store.isInlineCommandActive {
                                store.closeInlineCommand()
                            }
                            if store.activeOverlay != nil {
                                store.activeOverlay = nil
                                store.terminalFocusRequestID = UUID()
                            }
                        },
                        terminalInputRequest: isSelected ? store.pendingTerminalInput : nil,
                        onTerminalInputHandled: { request in
                            store.terminalInputWasHandled(request)
                        },
                        inlineCommandVisible: isSelected && store.isInlineCommandActive,
                        acceptsFocusRequest: isSelected,
                        focusRequestID: store.terminalFocusRequestID
                    )
                    .opacity(isSelected ? 1 : 0)
                    .allowsHitTesting(isSelected)
                    .accessibilityHidden(!isSelected)
                }
            }
        }
    }
}

struct TutorialOverlay: View {
    @EnvironmentObject private var store: AppStore
    @State private var stepIndex = 0
    @State private var stepDirection = 1

    private let steps = TutorialStep.defaults

    private var step: TutorialStep {
        steps[stepIndex]
    }

    var body: some View {
        ZStack {
            Color.black.opacity(0.38)
                .ignoresSafeArea()

            VStack(alignment: .leading, spacing: 18) {
                ZStack {
                    HStack(spacing: 10) {
                        TutorialHeaderMark()

                        Text("Welcome to Velocity")
                            .font(.title3.weight(.semibold))
                    }
                    .frame(maxWidth: .infinity)

                    HStack {
                        Spacer()

                        Button {
                            closeTutorial()
                        } label: {
                            Image(systemName: "xmark")
                                .frame(width: 28, height: 28)
                        }
                        .buttonStyle(.plain)
                    }
                }

                VStack(alignment: .leading, spacing: 18) {
                    if step.hasMedia {
                        TutorialMediaSlot(step: step)
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        Text(step.title)
                            .font(.headline)

                        Text(step.body)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .id(stepIndex)
                .transition(.asymmetric(
                    insertion: .opacity.combined(with: .move(edge: stepDirection > 0 ? .trailing : .leading)),
                    removal: .opacity.combined(with: .move(edge: stepDirection > 0 ? .leading : .trailing))
                ))
                .animation(.snappy(duration: 0.22), value: stepIndex)

                HStack {
                    HStack(spacing: 6) {
                        ForEach(steps.indices, id: \.self) { index in
                            Circle()
                                .fill(index == stepIndex ? Color.velocityHex(store.selectedTheme.cursorHex) : Color.secondary.opacity(0.35))
                                .frame(width: 6, height: 6)
                        }
                    }

                    Spacer()

                    if stepIndex > 0 {
                        Button("Back") {
                            move(to: stepIndex - 1)
                        }
                        .buttonStyle(.plain)
                    }

                    Button(stepIndex == steps.count - 1 ? "Finish" : "Next") {
                        if stepIndex == steps.count - 1 {
                            closeTutorial()
                        } else {
                            move(to: stepIndex + 1)
                        }
                    }
                    .keyboardShortcut(.defaultAction)
                }
            }
            .padding(22)
            .frame(maxWidth: 520)
            .padding(.horizontal, 20)
            .background(.ultraThinMaterial)
            .background(Color.velocityHex(store.selectedTheme.backgroundHex).opacity(0.34))
            .clipShape(RoundedRectangle(cornerRadius: 16))
            .overlay {
                RoundedRectangle(cornerRadius: 16)
                    .strokeBorder(Color.white.opacity(0.16), lineWidth: 1)
            }
            .shadow(color: .black.opacity(0.35), radius: 38, y: 18)
        }
        .transition(.opacity.combined(with: .scale(scale: 0.98)))
        .zIndex(20)
    }

    private func move(to index: Int) {
        stepDirection = index > stepIndex ? 1 : -1
        withAnimation(.snappy(duration: 0.22)) {
            stepIndex = index
        }
    }

    private func closeTutorial() {
        withAnimation(.easeInOut(duration: 0.22)) {
            store.completeOnboarding()
        }
    }
}

private struct TutorialHeaderMark: View {
    private static let image = Bundle.main
        .url(forResource: "tutorial-mark", withExtension: "png")
        .flatMap(NSImage.init(contentsOf:))
        .flatMap(Self.croppedTransparentEdges)

    var body: some View {
        Group {
            if let image = Self.image {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFit()
            } else {
                Image(systemName: "bolt.fill")
                    .font(.title3.weight(.semibold))
            }
        }
        .frame(width: 96, height: 96)
    }

    private static func croppedTransparentEdges(_ image: NSImage) -> NSImage {
        guard let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil),
              let data = cgImage.dataProvider?.data,
              let bytes = CFDataGetBytePtr(data),
              cgImage.bitsPerPixel == 32 else {
            return image
        }

        let width = cgImage.width
        let height = cgImage.height
        let bytesPerRow = cgImage.bytesPerRow
        var minX = width
        var minY = height
        var maxX = 0
        var maxY = 0

        for y in 0..<height {
            for x in 0..<width {
                let alpha = bytes[y * bytesPerRow + x * 4 + 3]
                guard alpha > 6 else { continue }
                minX = min(minX, x)
                minY = min(minY, y)
                maxX = max(maxX, x)
                maxY = max(maxY, y)
            }
        }

        guard minX <= maxX, minY <= maxY else { return image }
        let padding = 12
        let cropX = max(minX - padding, 0)
        let cropY = max(minY - padding, 0)
        let cropMaxX = min(maxX + padding, width - 1)
        let cropMaxY = min(maxY + padding, height - 1)
        let cropRect = CGRect(x: cropX, y: cropY, width: cropMaxX - cropX + 1, height: cropMaxY - cropY + 1)

        guard let cropped = cgImage.cropping(to: cropRect) else { return image }
        return NSImage(cgImage: cropped, size: NSSize(width: cropRect.width, height: cropRect.height))
    }
}

private struct TutorialMediaSlot: View {
    let step: TutorialStep

    var body: some View {
        ZStack {
            if step.videoName != nil,
               let url = step.bundleVideoURL {
                LoopingTutorialVideo(url: url)
            } else if let image = step.bundleImage {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                VStack(spacing: 10) {
                    Image(systemName: step.systemImage)
                        .font(.system(size: 36, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Text(step.mediaTitle)
                        .font(.caption.weight(.semibold))
                    Text(step.mediaSubtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: step.mediaHeight)
        .background(Color.black.opacity(0.20))
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay {
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(Color.white.opacity(0.10), lineWidth: 1)
        }
    }
}

private struct LoopingTutorialVideo: NSViewRepresentable {
    let url: URL

    func makeNSView(context: Context) -> LoopingTutorialVideoView {
        let view = LoopingTutorialVideoView()
        view.configure(url: url)
        return view
    }

    func updateNSView(_ view: LoopingTutorialVideoView, context: Context) {
        view.configure(url: url)
    }
}

private final class LoopingTutorialVideoView: NSView {
    let playerLayer = AVPlayerLayer()
    private var currentURL: URL?
    private var player: AVQueuePlayer?
    private var looper: AVPlayerLooper?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer = CALayer()
        playerLayer.videoGravity = .resizeAspectFill
        layer?.addSublayer(playerLayer)
    }

    required init?(coder: NSCoder) {
        nil
    }

    func configure(url: URL) {
        guard currentURL != url else {
            player?.play()
            return
        }

        currentURL = url
        let item = AVPlayerItem(url: url)
        let player = AVQueuePlayer()
        player.actionAtItemEnd = .none
        player.isMuted = true
        playerLayer.player = player
        self.player = player
        looper = AVPlayerLooper(player: player, templateItem: item)

        DispatchQueue.main.async {
            player.seek(to: .zero)
            player.play()
        }
    }

    override func layout() {
        super.layout()
        playerLayer.frame = bounds
    }
}

private struct TutorialStep {
    var title: String
    var body: String
    var systemImage: String
    var mediaTitle: String
    var mediaSubtitle: String
    var imageName: String?
    var videoName: String?
    var hasMedia = true
    var mediaHeight: CGFloat = 268

    var bundleVideoURL: URL? {
        guard let videoName else { return nil }
        let extensions = ["mov", "mp4", "m4v"]

        for fileExtension in extensions {
            if let url = Bundle.main.url(forResource: videoName, withExtension: fileExtension) {
                return url
            }
        }

        return nil
    }

    var bundleImage: NSImage? {
        guard let imageName else { return nil }
        let extensions = ["png", "jpg", "jpeg", "heic"]

        for fileExtension in extensions {
            if let url = Bundle.main.url(forResource: imageName, withExtension: fileExtension),
               let image = NSImage(contentsOf: url) {
                return image
            }
        }

        return NSImage(named: imageName)
    }

    static let defaults = [
        TutorialStep(
            title: "Start with a real terminal",
            body: "Velocity opens straight into a local shell. It should feel familiar first, then reveal extra tools only when you ask for them.",
            systemImage: "terminal",
            mediaTitle: "A quiet terminal first",
            mediaSubtitle: "No dashboard, no clutter",
            imageName: nil,
            videoName: "tutorial-start"
        ),
        TutorialStep(
            title: "Use Command-/ for Velocity actions",
            body: "Open the inline slash bar without sending anything to your shell. Try hosts, saved commands, history, settings, and themes from there.",
            systemImage: "command",
            mediaTitle: "Add a host",
            mediaSubtitle: "Command-/ keeps Velocity actions separate from shell input",
            imageName: nil,
            videoName: "tutorial-add-host"
        ),
        TutorialStep(
            title: "Keep your setup portable",
            body: "Use iCloud sync for hosts, commands, history, themes, and settings. Upload or download .zshrc explicitly when you want shell config changes to move.",
            systemImage: "icloud",
            mediaTitle: "Sync when you are ready",
            mediaSubtitle: "App data syncs automatically; .zshrc stays explicit",
            imageName: "tutorial-sync",
            videoName: nil
        )
    ]
}

struct SettingsView: View {
    @EnvironmentObject private var store: AppStore

    var body: some View {
        VStack(spacing: 0) {
            SettingsRow(systemImage: "sparkles", title: "Autocomplete") {
                Toggle("", isOn: $store.preferences.autocompleteEnabled)
                    .labelsHidden()
            }

            Divider().opacity(0.35)

            SettingsRow(systemImage: "clock.arrow.circlepath", title: "History Limit") {
                Stepper("\(store.preferences.historyLimit)", value: $store.preferences.historyLimit, in: 100...10_000, step: 100)
                    .frame(width: 118)
            }

            Divider().opacity(0.35)

            SettingsRow(systemImage: "touchid", title: "Touch ID sudo") {
                if store.preferences.preferTouchIDSudo {
                    Button("On") {
                        store.preferences.preferTouchIDSudo = false
                    }
                } else {
                    Button("Enable") {
                        store.installTouchIDSudoPolicy()
                    }
                }
            }

            Text(store.touchIDSudoStatus)
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 14)
                .padding(.top, 8)

            Divider().opacity(0.35)
                .padding(.top, 12)

            SettingsRow(systemImage: "icloud", title: "iCloud Sync") {
                Button(store.preferences.iCloudSyncEnabled ? "Turn Off" : "Turn On") {
                    store.setICloudSyncEnabled(!store.preferences.iCloudSyncEnabled)
                }
                .disabled(!store.isICloudAvailable && !store.preferences.iCloudSyncEnabled)
            }

            Text(store.iCloudAccountStatus)
                .font(.caption)
                .foregroundStyle(store.isICloudAvailable ? Color.secondary : Color.orange)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 14)
                .padding(.top, 4)

            Text(store.cloudSyncStatus)
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 14)
                .padding(.top, 4)

            Divider().opacity(0.35)
                .padding(.top, 12)

            SettingsRow(systemImage: "doc.text", title: ".zshrc Sync") {
                Toggle("", isOn: $store.preferences.zshRCSyncEnabled)
                    .labelsHidden()
            }

            Text(zshRCSyncDetail)
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 14)
                .padding(.top, 4)

            HStack(spacing: 8) {
                Button("Use This Mac") {
                    store.pushZshRCToICloud()
                }

                Button("Use iCloud Copy") {
                    store.pullZshRCFromICloud()
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 34)
            .padding(.top, 4)

            Text(store.zshRCSyncStatus)
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 14)
                .padding(.top, 4)

            Divider().opacity(0.35)
                .padding(.top, 12)

            SettingsRow(systemImage: "questionmark.circle", title: "Tutorial") {
                Button("Run Again") {
                    store.rerunOnboarding()
                }
            }

            Spacer(minLength: 0)
        }
        .padding(14)
    }

    private var zshRCSyncDetail: String {
        if let deviceName = store.preferences.zshRCAuthoritativeDeviceName {
            return "Source Mac: \(deviceName). Other Macs will back up and replace their local .zshrc with this source."
        }

        return "Velocity will ask which Mac should be the source if synced .zshrc files differ."
    }
}

private struct ZshRCConflictView: View {
    @EnvironmentObject private var store: AppStore
    let conflict: ZshRCConflict

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label(".zshrc differs across Macs", systemImage: "exclamationmark.triangle")
                .font(.headline)

            Text("Choose which .zshrc should be the source. The other Mac keeps a .zshrc.velocity-backup before Velocity overwrites it.")
                .font(.caption)
                .foregroundStyle(.secondary)

            VStack(alignment: .leading, spacing: 8) {
                sourceRow(
                    title: "This Mac",
                    subtitle: conflict.local.map { "\(lineCount($0.content)) lines" } ?? "No local .zshrc found",
                    actionTitle: "Use This Mac"
                ) {
                    store.chooseLocalZshRCAsSource()
                }

                sourceRow(
                    title: conflict.cloud.deviceName,
                    subtitle: "\(lineCount(conflict.cloud.content)) lines",
                    actionTitle: "Use iCloud Copy"
                ) {
                    store.chooseCloudZshRCAsSource()
                }
            }
        }
        .padding(20)
        .frame(width: 440)
    }

    private func sourceRow(title: String, subtitle: String, actionTitle: String, action: @escaping () -> Void) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Button(actionTitle, action: action)
        }
        .padding(10)
        .background(Color.white.opacity(0.08))
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    private func lineCount(_ content: String) -> Int {
        content.split(separator: "\n", omittingEmptySubsequences: false).count
    }
}

private struct SettingsRow<Accessory: View>: View {
    @EnvironmentObject private var store: AppStore

    let systemImage: String
    let title: String
    @ViewBuilder let accessory: Accessory

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: systemImage)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Color.velocityHex(store.selectedTheme.cursorHex))
                .frame(width: 22)

            Text(title)
                .frame(maxWidth: .infinity, alignment: .leading)

            accessory
        }
        .frame(minHeight: 42)
    }
}

struct ThemeSettingsView: View {
    @EnvironmentObject private var store: AppStore

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                themeStrip
                preview

                themeSection("Identity", systemImage: "tag") {
                    TextField("Theme name", text: themeStringBinding(\.name))
                        .textFieldStyle(.plain)
                        .padding(.horizontal, 10)
                        .frame(height: 34)
                        .background(Color.white.opacity(0.08))
                        .clipShape(RoundedRectangle(cornerRadius: 7))
                }

                themeSection("Colours", systemImage: "eyedropper") {
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                        themeColorPicker("Text", keyPath: \.foregroundHex, systemImage: "textformat")
                        themeColorPicker("Cursor", keyPath: \.cursorHex, systemImage: "cursorarrow")
                        themeColorPicker("Background", keyPath: \.backgroundHex, systemImage: "rectangle.fill")
                        themeColorPicker("Selection", keyPath: \.selectionHex, systemImage: "selection.pin.in.out")
                    }
                }

                themeSection("Typography", systemImage: "textformat.size") {
                    HStack(spacing: 12) {
                        Label("Font", systemImage: "textformat")
                            .foregroundStyle(.secondary)

                        Spacer()

                        FontPopUpButton(selection: themeStringBinding(\.fontName), fonts: TerminalFontChoice.available)
                            .frame(width: 214, height: 28)
                    }

                    HStack(spacing: 12) {
                        Label("Size", systemImage: "textformat.size")
                            .foregroundStyle(.secondary)

                        Spacer()

                        TextField("13", value: themeDoubleBinding(\.fontSize, range: 8...32), formatter: fontSizeFormatter)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 58)
                    }
                }

                themeSection("Glass", systemImage: "square.stack.3d.up") {
                    themeSliderRow(
                        title: "Opacity",
                        systemImage: "circle.lefthalf.filled",
                        value: opacityPercentBinding,
                        range: 0...100,
                        step: 1,
                        display: "\(Int(opacityPercentBinding.wrappedValue))%"
                    )

                    blurSliderRow
                }
            }
            .padding(14)
        }
    }

    private var themeStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(store.preferences.terminalThemes) { theme in
                    Button {
                        store.preferences.selectedThemeID = theme.id
                    } label: {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 4) {
                                Circle().fill(Color.velocityHex(theme.foregroundHex)).frame(width: 8, height: 8)
                                Circle().fill(Color.velocityHex(theme.cursorHex)).frame(width: 8, height: 8)
                                Circle().fill(Color.velocityHex(theme.selectionHex)).frame(width: 8, height: 8)
                            }

                            Text(theme.name)
                                .font(.caption)
                                .lineLimit(1)
                        }
                        .padding(10)
                        .frame(width: 118, height: 58, alignment: .leading)
                        .background(Color.velocityHex(theme.backgroundHex).opacity(theme.backgroundOpacity))
                        .overlay {
                            RoundedRectangle(cornerRadius: 8)
                                .stroke(theme.id == store.preferences.selectedThemeID ? Color.velocityHex(theme.cursorHex) : Color.white.opacity(0.12), lineWidth: 1)
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                    }
                    .buttonStyle(.plain)
                }

                Button {
                    store.addTheme()
                } label: {
                    Image(systemName: "plus")
                        .frame(width: 42, height: 52)
                        .background(Color.white.opacity(0.08))
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var preview: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label(store.selectedTheme.name, systemImage: store.selectedTheme.backgroundBlurEnabled ? "sparkles.rectangle.stack" : "rectangle")
                    .font(.headline)

                Spacer()

                Button(role: .destructive) {
                    store.deleteSelectedTheme()
                } label: {
                    Image(systemName: "trash")
                        .frame(width: 26, height: 26)
                }
                .buttonStyle(.plain)
                .disabled(VelocityTerminalTheme.defaults.contains(where: { $0.id == store.preferences.selectedThemeID }))
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("max@velocity ~ % cd ~/Developer/Velocity")
                Text("max@velocity Velocity % swift build")
                    .foregroundStyle(Color.velocityHex(store.selectedTheme.cursorHex))
                Text("Build complete.")
            }
            .font(.custom(store.selectedTheme.fontName, size: store.selectedTheme.fontSize))
            .foregroundStyle(Color.velocityHex(store.selectedTheme.foregroundHex))
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                ZStack {
                    if store.selectedTheme.backgroundBlurEnabled {
                        Rectangle()
                            .fill(.ultraThinMaterial)
                    }

                    Color.velocityHex(store.selectedTheme.backgroundHex)
                        .opacity(store.selectedTheme.backgroundOpacity)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .overlay {
                RoundedRectangle(cornerRadius: 10)
                    .stroke(Color.velocityHex(store.selectedTheme.selectionHex).opacity(0.75), lineWidth: 1)
            }
        }
    }

    private func themeSection<Content: View>(_ title: String, systemImage: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(title, systemImage: systemImage)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.primary)

            VStack(spacing: 10) {
                content()
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.white.opacity(0.07))
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .overlay {
                RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(Color.white.opacity(0.10), lineWidth: 1)
            }
        }
    }

    private func themeSliderRow(
        title: String,
        systemImage: String,
        value: Binding<Double>,
        range: ClosedRange<Double>,
        step: Double,
        display: String
    ) -> some View {
        HStack(spacing: 10) {
            Label(title, systemImage: systemImage)
                .foregroundStyle(.secondary)
                .frame(width: 92, alignment: .leading)

            Slider(value: value, in: range, step: step)

            Text(display)
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 40, alignment: .trailing)
        }
        .font(.caption)
    }

    private var blurSliderRow: some View {
        HStack(spacing: 10) {
            Toggle("", isOn: themeBoolBinding(\.backgroundBlurEnabled))
                .toggleStyle(.checkbox)
                .labelsHidden()
                .frame(width: 18)

            Label("Blur", systemImage: "sparkle.magnifyingglass")
                .foregroundStyle(.secondary)
                .frame(width: 92, alignment: .leading)

            Slider(value: blurPercentBinding, in: 0...100, step: 1)
                .disabled(!store.selectedTheme.backgroundBlurEnabled)

            Text("\(Int(blurPercentBinding.wrappedValue))%")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 40, alignment: .trailing)
        }
        .font(.caption)
    }

    private func themeColorPicker(_ title: String, keyPath: WritableKeyPath<VelocityTerminalTheme, String>, systemImage: String) -> some View {
        ColorPicker(selection: themeColorBinding(keyPath), supportsOpacity: false) {
            HStack(spacing: 8) {
                Image(systemName: systemImage)
                    .foregroundStyle(Color.velocityHex(store.selectedTheme.cursorHex))
                    .frame(width: 16)

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                    Text(store.selectedTheme[keyPath: keyPath].uppercased())
                        .font(.caption2.monospaced())
                        .foregroundStyle(.secondary)
                }
            }
        }
        .font(.caption)
        .padding(10)
        .background(Color.black.opacity(0.14))
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    private struct TerminalFontChoice: Identifiable {
        let postScriptName: String
        let displayName: String
        var id: String { postScriptName }

        static let available: [TerminalFontChoice] = {
            let fonts: [String] = NSFontManager.shared.availableFonts
            let choices: [TerminalFontChoice] = fonts.compactMap { (name: String) -> TerminalFontChoice? in
                guard let font = NSFont(name: name, size: 13) else { return nil }
                guard font.isFixedPitch else { return nil }
                return TerminalFontChoice(postScriptName: name, displayName: font.displayName ?? name)
            }

            let defaults = [
                TerminalFontChoice(postScriptName: "SFMono-Regular", displayName: "SF Mono"),
                TerminalFontChoice(postScriptName: "Menlo-Regular", displayName: "Menlo")
            ]
            let unique = Dictionary(grouping: defaults + choices, by: \.postScriptName)
                .compactMap { $0.value.first }

            return unique.sorted {
                $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending
            }
        }()
    }

    private struct FontPopUpButton: NSViewRepresentable {
        @Binding var selection: String
        let fonts: [TerminalFontChoice]

        func makeCoordinator() -> Coordinator {
            Coordinator(selection: $selection, fonts: fonts)
        }

        func makeNSView(context: Context) -> NSPopUpButton {
            let popUp = NSPopUpButton(frame: .zero, pullsDown: false)
            popUp.target = context.coordinator
            popUp.action = #selector(Coordinator.selectionDidChange(_:))
            context.coordinator.configure(popUp)
            return popUp
        }

        func updateNSView(_ popUp: NSPopUpButton, context: Context) {
            context.coordinator.selection = $selection
            context.coordinator.fonts = fonts
            context.coordinator.configure(popUp)
        }

        final class Coordinator: NSObject {
            var selection: Binding<String>
            var fonts: [TerminalFontChoice]

            init(selection: Binding<String>, fonts: [TerminalFontChoice]) {
                self.selection = selection
                self.fonts = fonts
            }

            func configure(_ popUp: NSPopUpButton) {
                popUp.removeAllItems()
                for font in fonts {
                    let item = NSMenuItem()
                    item.title = font.displayName
                    item.representedObject = font.postScriptName
                    let itemFont = NSFont(name: font.postScriptName, size: 13) ?? .systemFont(ofSize: 13)
                    item.attributedTitle = NSAttributedString(
                        string: font.displayName,
                        attributes: [.font: itemFont]
                    )
                    popUp.menu?.addItem(item)
                }

                let selectedIndex = fonts.firstIndex { $0.postScriptName == selection.wrappedValue } ?? 0
                popUp.selectItem(at: selectedIndex)
                if fonts.indices.contains(selectedIndex),
                   let font = NSFont(name: fonts[selectedIndex].postScriptName, size: 12) {
                    popUp.font = font
                }
            }

            @objc func selectionDidChange(_ sender: NSPopUpButton) {
                guard let value = sender.selectedItem?.representedObject as? String else { return }
                selection.wrappedValue = value
            }
        }
    }

    private var fontSizeFormatter: NumberFormatter {
        let formatter = NumberFormatter()
        formatter.minimum = 8
        formatter.maximum = 32
        formatter.maximumFractionDigits = 0
        formatter.allowsFloats = false
        return formatter
    }

    private func themeStringBinding(_ keyPath: WritableKeyPath<VelocityTerminalTheme, String>) -> Binding<String> {
        Binding(
            get: { store.selectedTheme[keyPath: keyPath] },
            set: { value in
                store.updateSelectedTheme { theme in
                    theme[keyPath: keyPath] = value
                }
            }
        )
    }

    private func themeDoubleBinding(_ keyPath: WritableKeyPath<VelocityTerminalTheme, Double>, range: ClosedRange<Double>) -> Binding<Double> {
        Binding(
            get: { store.selectedTheme[keyPath: keyPath] },
            set: { value in
                store.updateSelectedTheme { theme in
                    theme[keyPath: keyPath] = min(max(value, range.lowerBound), range.upperBound)
                }
            }
        )
    }

    private var opacityPercentBinding: Binding<Double> {
        Binding(
            get: { store.selectedTheme.backgroundOpacity * 100 },
            set: { value in
                store.updateSelectedTheme { theme in
                    theme.backgroundOpacity = min(max(value, 0), 100) / 100
                }
            }
        )
    }

    private var blurPercentBinding: Binding<Double> {
        Binding(
            get: { store.selectedTheme.backgroundBlurIntensity * 100 },
            set: { value in
                store.updateSelectedTheme { theme in
                    theme.backgroundBlurIntensity = min(max(value, 0), 100) / 100
                }
            }
        )
    }

    private func themeBoolBinding(_ keyPath: WritableKeyPath<VelocityTerminalTheme, Bool>) -> Binding<Bool> {
        Binding(
            get: { store.selectedTheme[keyPath: keyPath] },
            set: { value in
                store.updateSelectedTheme { theme in
                    theme[keyPath: keyPath] = value
                }
            }
        )
    }

    private func themeColorBinding(_ keyPath: WritableKeyPath<VelocityTerminalTheme, String>) -> Binding<Color> {
        Binding(
            get: { Color.velocityHex(store.selectedTheme[keyPath: keyPath]) },
            set: { color in
                store.updateSelectedTheme { theme in
                    theme[keyPath: keyPath] = color.velocityHexString
                }
            }
        )
    }
}

private extension View {
    func velocityPanel(width: CGFloat) -> some View {
        self
            .frame(width: width)
            .background(.regularMaterial)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .shadow(radius: 18, y: 8)
    }

    func panelCard() -> some View {
        self
            .background(Color.white.opacity(0.08))
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay {
                RoundedRectangle(cornerRadius: 8)
                    .stroke(Color.white.opacity(0.12), lineWidth: 1)
            }
    }
}

private extension Color {
    static func velocityHex(_ hex: String) -> Color {
        let trimmed = hex.trimmingCharacters(in: CharacterSet(charactersIn: "# "))
        guard trimmed.count == 6, let value = Int(trimmed, radix: 16) else { return .white }
        return Color(
            red: Double((value >> 16) & 0xFF) / 255,
            green: Double((value >> 8) & 0xFF) / 255,
            blue: Double(value & 0xFF) / 255
        )
    }

    var velocityHexString: String {
        #if os(macOS)
        guard let cgColor,
              let nsColor = NSColor(cgColor: cgColor)?.usingColorSpace(.deviceRGB) else {
            return "#FFFFFF"
        }
        return String(
            format: "#%02X%02X%02X",
            Int(nsColor.redComponent * 255),
            Int(nsColor.greenComponent * 255),
            Int(nsColor.blueComponent * 255)
        )
        #else
        return "#FFFFFF"
        #endif
    }
}
