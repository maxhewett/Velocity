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
            }
        }
        .background(WindowConfigurator(theme: store.selectedTheme))
        .background(SidePanelWindowPresenter())
        .tint(Color.velocityHex(store.selectedTheme.cursorHex))
        .animation(.snappy(duration: 0.16), value: store.activeOverlay)
        .animation(.snappy(duration: 0.16), value: store.isInlineCommandActive)
        .animation(.easeInOut(duration: 0.22), value: store.selectedTheme)
        .onAppear {
            if store.sessions.isEmpty {
                store.createLocalSession()
            }
        }
    }

}

private struct MainWindowBackdrop: View {
    let theme: VelocityTerminalTheme

    var body: some View {
        ZStack {
            if theme.backgroundBlurEnabled {
                Rectangle()
                    .fill(.ultraThinMaterial)
                    .opacity(theme.backgroundBlurIntensity)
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

struct SessionTabBar: View {
    @EnvironmentObject private var store: AppStore

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                ForEach(store.sessions) { session in
                    Button {
                        store.selectedSessionID = session.id
                        store.terminalFocusRequestID = UUID()
                    } label: {
                        HStack(spacing: 6) {
                            Circle()
                                .fill(session.id == store.selectedSessionID ? Color.velocityHex(store.selectedTheme.cursorHex) : Color.secondary.opacity(0.45))
                                .frame(width: 6, height: 6)

                            Text(session.command == "/bin/zsh" ? "Local" : session.name)
                                .font(.caption)
                                .lineLimit(1)

                            if store.sessions.count > 1 {
                                Image(systemName: "xmark")
                                    .font(.system(size: 9, weight: .semibold))
                                    .foregroundStyle(.secondary)
                                    .padding(.leading, 2)
                                    .onTapGesture {
                                        store.closeSession(session)
                                    }
                            }
                        }
                        .padding(.horizontal, 10)
                        .frame(height: 24)
                        .background(session.id == store.selectedSessionID ? Color.white.opacity(0.11) : Color.clear)
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                    }
                    .buttonStyle(.plain)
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
    let switchOverlay: (VelocityOverlay) -> Void
    let close: () -> Void
    @ViewBuilder let content: Content

    private let switchableOverlays: [VelocityOverlay] = [.hosts, .commands, .history, .themes, .settings]

    var body: some View {
        VStack(spacing: 0) {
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
        .background(Color.velocityHex(store.selectedTheme.backgroundHex).opacity(0.28))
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
        .clipShape(DrawerPanelShape(radius: 18))
        .overlay {
            DrawerPanelShape(radius: 18)
                .strokeBorder(
                    LinearGradient(
                        colors: [Color.white.opacity(0.26), Color.white.opacity(0.08)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 1
                )
        }
        .shadow(color: .black.opacity(0.30), radius: 34, x: -16, y: 0)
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
            VelocityCommandAction(title: host.name, subtitle: host.sshCommand, token: "@\(host.name)", systemImage: "network") {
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
    @State private var input = ""
    @State private var selectedIndex = 0
    @FocusState private var isFocused: Bool

    private var commandText: String {
        "/" + input
    }

    private var suggestions: [InlineCommandSuggestion] {
        InlineCommandSuggestion.suggestions(for: commandText, hosts: store.hosts, commands: store.commandLibrary)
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
            width: 420,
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
        HStack(spacing: 8) {
            Text("/")
                .font(.system(size: 13, weight: .semibold, design: .monospaced))
                .foregroundStyle(Color.velocityHex(store.selectedTheme.cursorHex))

            TextField("hosts server1", text: $input)
                .textFieldStyle(.plain)
                .font(.system(size: 13, design: .monospaced))
                .focused($isFocused)
                .onSubmit {
                    runInput()
                }
        }
        .padding(.horizontal, 0)
        .frame(width: 420, height: promptHeight)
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

                        Text(suggestion.completion)
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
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
        .frame(width: 420)
        .background(suggestionBackground)
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    private func accept(_ suggestion: InlineCommandSuggestion) {
        if suggestion.shouldRunImmediately {
            runDeferred {
                suggestion.run(store)
            }
        } else {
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
            case "/hosts":
                if parts.count == 2 {
                    switch parts[1].lowercased() {
                    case "add":
                        store.addHost()
                        store.activeOverlay = .hosts
                    case "edit":
                        store.activeOverlay = .hosts
                    default:
                        if let host = store.hosts.first(where: { $0.name.localizedCaseInsensitiveContains(parts[1]) || $0.hostname.localizedCaseInsensitiveContains(parts[1]) }) {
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

    private func runDeferred(_ action: @escaping @MainActor () -> Void) {
        Task { @MainActor in
            action()
            store.closeInlineCommand()
        }
    }
}

struct InlineCommandSuggestion: Identifiable {
    let id = UUID()
    let title: String
    let detail: String
    let completion: String
    let systemImage: String
    let shouldRunImmediately: Bool
    let run: @MainActor (AppStore) -> Void

    var inputText: String {
        completion.hasPrefix("/") ? String(completion.dropFirst()) : completion
    }

    func shouldRunFor(input: String) -> Bool {
        input == completion || shouldRunImmediately
    }

    @MainActor
    static func suggestions(for input: String, hosts: [SavedHost], commands: [CommandSnippet]) -> [InlineCommandSuggestion] {
        let normalized = input.lowercased()
        let parts = input.split(separator: " ", maxSplits: 1).map(String.init)

        if normalized.hasPrefix("/hosts ") {
            let hostQuery = parts.count > 1 ? parts[1].lowercased() : ""
            let hostActions = [
                InlineCommandSuggestion(title: "Add Host", detail: "Create a saved host", completion: "/hosts add", systemImage: "plus", shouldRunImmediately: true) { store in
                    store.addHost()
                    store.activeOverlay = .hosts
                },
                InlineCommandSuggestion(title: "Edit Hosts", detail: "Open saved host editor", completion: "/hosts edit", systemImage: "square.and.pencil", shouldRunImmediately: true) { store in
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
                        detail: host.sshCommand,
                        completion: "/hosts \(host.name)",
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
            InlineCommandSuggestion(title: "/hosts", detail: "Connect to a saved host", completion: "/hosts ", systemImage: "server.rack", shouldRunImmediately: false) { store in
                store.activeOverlay = .hosts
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

    private let steps = TutorialStep.defaults

    private var step: TutorialStep {
        steps[stepIndex]
    }

    var body: some View {
        ZStack {
            Color.black.opacity(0.38)
                .ignoresSafeArea()

            VStack(alignment: .leading, spacing: 18) {
                HStack {
                    Label("Welcome to Velocity", systemImage: "bolt.fill")
                        .font(.title3.weight(.semibold))

                    Spacer()

                    Button {
                        store.completeOnboarding()
                    } label: {
                        Image(systemName: "xmark")
                            .frame(width: 28, height: 28)
                    }
                    .buttonStyle(.plain)
                }

                TutorialMediaSlot(step: step)

                VStack(alignment: .leading, spacing: 8) {
                    Text(step.title)
                        .font(.headline)

                    Text(step.body)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                HStack {
                    HStack(spacing: 6) {
                        ForEach(steps.indices, id: \.self) { index in
                            Circle()
                                .fill(index == stepIndex ? Color.velocityHex(store.selectedTheme.cursorHex) : Color.secondary.opacity(0.35))
                                .frame(width: 6, height: 6)
                        }
                    }

                    Spacer()

                    Button("Skip") {
                        store.completeOnboarding()
                    }
                    .buttonStyle(.plain)

                    Button(stepIndex == steps.count - 1 ? "Finish" : "Next") {
                        if stepIndex == steps.count - 1 {
                            store.completeOnboarding()
                        } else {
                            stepIndex += 1
                        }
                    }
                    .keyboardShortcut(.defaultAction)
                }
            }
            .padding(22)
            .frame(width: 520)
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
}

private struct TutorialMediaSlot: View {
    let step: TutorialStep

    var body: some View {
        ZStack {
            if let videoName = step.videoName,
               let url = Bundle.main.url(forResource: videoName, withExtension: "mov") {
                VideoPlayer(player: AVPlayer(url: url))
            } else if let assetName = step.imageName, NSImage(named: assetName) != nil {
                Image(assetName)
                    .resizable()
                    .scaledToFill()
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
        .frame(height: 190)
        .frame(maxWidth: .infinity)
        .background(Color.black.opacity(0.20))
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay {
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(Color.white.opacity(0.10), lineWidth: 1)
        }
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

    static let defaults = [
        TutorialStep(
            title: "Start with a real terminal",
            body: "Velocity opens straight into a local shell. It should feel familiar first, then reveal extra tools only when you ask for them.",
            systemImage: "terminal",
            mediaTitle: "A quiet terminal first",
            mediaSubtitle: "No dashboard, no clutter",
            imageName: nil,
            videoName: nil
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
            imageName: nil,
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
                Toggle("", isOn: $store.preferences.preferTouchIDSudo)
                    .labelsHidden()
            }

            Text("Uses macOS sudo Touch ID when your system PAM policy enables it.")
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

            HStack(spacing: 8) {
                Button("Upload") {
                    store.pushZshRCToICloud()
                }

                Button("Download") {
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

                        FontComboBox(selection: themeStringBinding(\.fontName), fonts: TerminalFontChoice.available)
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
                        range: 5...100,
                        step: 1,
                        display: "\(Int(opacityPercentBinding.wrappedValue))%"
                    )

                    Toggle(isOn: themeBoolBinding(\.backgroundBlurEnabled)) {
                        Label("Blur background", systemImage: "sparkle.magnifyingglass")
                    }
                    .toggleStyle(.switch)

                    themeSliderRow(
                        title: "Blur",
                        systemImage: "camera.filters",
                        value: blurPercentBinding,
                        range: 0...100,
                        step: 1,
                        display: "\(Int(blurPercentBinding.wrappedValue))%"
                    )
                    .opacity(store.selectedTheme.backgroundBlurEnabled ? 1 : 0.45)
                    .disabled(!store.selectedTheme.backgroundBlurEnabled)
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
                            .opacity(store.selectedTheme.backgroundBlurIntensity)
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

        static var available: [TerminalFontChoice] {
            let fonts: [String] = NSFontManager.shared.availableFonts
            let choices: [TerminalFontChoice] = fonts.compactMap { (name: String) -> TerminalFontChoice? in
                guard let font = NSFont(name: name, size: 13) else { return nil }
                return TerminalFontChoice(postScriptName: name, displayName: font.displayName ?? name)
            }

            return choices.sorted {
                $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending
            }
        }
    }

    private struct FontComboBox: NSViewRepresentable {
        @Binding var selection: String
        let fonts: [TerminalFontChoice]

        func makeCoordinator() -> Coordinator {
            Coordinator(selection: $selection, fonts: fonts)
        }

        func makeNSView(context: Context) -> NSComboBox {
            let comboBox = NSComboBox()
            comboBox.usesDataSource = true
            comboBox.completes = true
            comboBox.isEditable = true
            comboBox.numberOfVisibleItems = 14
            comboBox.dataSource = context.coordinator
            comboBox.delegate = context.coordinator
            comboBox.font = NSFont.systemFont(ofSize: 12)
            comboBox.bezelStyle = .roundedBezel
            comboBox.stringValue = context.coordinator.displayName(for: selection)
            return comboBox
        }

        func updateNSView(_ comboBox: NSComboBox, context: Context) {
            context.coordinator.selection = $selection
            context.coordinator.fonts = fonts
            let displayName = context.coordinator.displayName(for: selection)
            if comboBox.stringValue != displayName, comboBox.currentEditor() == nil {
                comboBox.stringValue = displayName
            }
            comboBox.reloadData()
        }

        final class Coordinator: NSObject, NSComboBoxDataSource, NSComboBoxDelegate, NSControlTextEditingDelegate {
            var selection: Binding<String>
            var fonts: [TerminalFontChoice]

            init(selection: Binding<String>, fonts: [TerminalFontChoice]) {
                self.selection = selection
                self.fonts = fonts
            }

            func numberOfItems(in comboBox: NSComboBox) -> Int {
                fonts.count
            }

            func comboBox(_ comboBox: NSComboBox, objectValueForItemAt index: Int) -> Any? {
                guard fonts.indices.contains(index) else { return nil }
                return fonts[index].displayName
            }

            func comboBoxSelectionDidChange(_ notification: Notification) {
                guard let comboBox = notification.object as? NSComboBox else { return }
                guard fonts.indices.contains(comboBox.indexOfSelectedItem) else { return }
                selection.wrappedValue = fonts[comboBox.indexOfSelectedItem].postScriptName
            }

            func controlTextDidEndEditing(_ notification: Notification) {
                guard let comboBox = notification.object as? NSComboBox else { return }
                commit(comboBox.stringValue)
                comboBox.stringValue = displayName(for: selection.wrappedValue)
            }

            func displayName(for postScriptName: String) -> String {
                fonts.first { $0.postScriptName == postScriptName }?.displayName ?? postScriptName
            }

            private func commit(_ value: String) {
                let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else { return }

                if let font = fonts.first(where: {
                    $0.displayName.localizedCaseInsensitiveCompare(trimmed) == .orderedSame
                        || $0.postScriptName.localizedCaseInsensitiveCompare(trimmed) == .orderedSame
                }) {
                    selection.wrappedValue = font.postScriptName
                } else if NSFont(name: trimmed, size: 13) != nil {
                    selection.wrappedValue = trimmed
                }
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
                    theme.backgroundOpacity = min(max(value, 5), 100) / 100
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
