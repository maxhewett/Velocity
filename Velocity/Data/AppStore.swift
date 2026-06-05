import Combine
import Foundation

@MainActor
final class AppStore: ObservableObject {
    @Published var hosts: [SavedHost] {
        didSet {
            persist(hosts, for: Keys.hosts)
            pushCloudSnapshotIfNeeded()
        }
    }

    @Published var sessions: [SavedSession] {
        didSet { persist(sessions, for: Keys.sessions) }
    }

    @Published var commandLibrary: [CommandSnippet] {
        didSet {
            persist(commandLibrary, for: Keys.commandLibrary)
            pushCloudSnapshotIfNeeded()
        }
    }

    @Published var commandHistory: [String] {
        didSet {
            if commandHistory.count > preferences.historyLimit {
                commandHistory = Array(commandHistory.suffix(preferences.historyLimit))
            }
            persist(commandHistory, for: Keys.commandHistory)
            pushCloudSnapshotIfNeeded()
        }
    }

    @Published var preferences: AppPreferences {
        didSet {
            persist(preferences, for: Keys.preferences)
            if preferences.iCloudSyncEnabled, !isApplyingCloudSnapshot {
                pullCloudSnapshot()
                pushCloudSnapshotIfNeeded()
            }
        }
    }

    @Published var selectedSessionID: SavedSession.ID?
    @Published var activeOverlay: VelocityOverlay?
    @Published var isInlineCommandActive = false
    @Published var terminalCursorFrame: CGRect?
    @Published var terminalCursorGridPosition: CGPoint?
    @Published var terminalFocusRequestID = UUID()
    @Published var pendingTerminalInput: TerminalInputRequest?
    @Published var cloudSyncStatus = "iCloud sync is off"
    @Published var iCloudAccountStatus = "Checking iCloud account..."
    @Published var zshRCSyncStatus = ".zshrc has not been synced"
    @Published var isOnboardingPresented = false

    var isICloudAvailable: Bool {
        FileManager.default.ubiquityIdentityToken != nil
    }

    var selectedSession: SavedSession? {
        sessions.first { $0.id == selectedSessionID }
    }

    var selectedTheme: VelocityTerminalTheme {
        preferences.selectedTheme
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        hosts = (Self.load([SavedHost].self, from: defaults, key: Keys.hosts) ?? [])
            .filter { $0.name != "Example host" && $0.hostname != "example.com" }
        sessions = (Self.load([SavedSession].self, from: defaults, key: Keys.sessions) ?? [])
            .filter { $0.name != "Example host" }
        commandLibrary = Self.load([CommandSnippet].self, from: defaults, key: Keys.commandLibrary) ?? []
        commandHistory = (Self.load([String].self, from: defaults, key: Keys.commandHistory) ?? [])
            .compactMap(Self.sanitizedHistoryCommand)
        preferences = Self.load(AppPreferences.self, from: defaults, key: Keys.preferences) ?? AppPreferences()
        selectedSessionID = sessions.first?.id
        isOnboardingPresented = !preferences.hasCompletedOnboarding

        NotificationCenter.default.addObserver(
            forName: NSUbiquitousKeyValueStore.didChangeExternallyNotification,
            object: cloudStore,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.refreshICloudAccountStatus()
                self?.pullCloudSnapshot()
            }
        }

        NotificationCenter.default.addObserver(
            forName: NSNotification.Name.NSUbiquityIdentityDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.refreshICloudAccountStatus()
            }
        }

        refreshICloudAccountStatus()
        cloudStore.synchronize()
        if preferences.iCloudSyncEnabled {
            pullCloudSnapshot()
        }
    }

    func createLocalSession() {
        let session = SavedSession(
            name: "Local",
            command: "/bin/zsh",
            workingDirectory: FileManager.default.homeDirectoryForCurrentUser.path,
            isConnected: true
        )
        sessions.append(session)
        selectedSessionID = session.id
    }

    func connect(to host: SavedHost) {
        let session = SavedSession(
            name: host.name,
            command: host.sshCommand,
            workingDirectory: FileManager.default.homeDirectoryForCurrentUser.path,
            isConnected: true
        )
        sessions.append(session)
        selectedSessionID = session.id
        activeOverlay = nil
    }

    func closeSession(_ session: SavedSession) {
        guard sessions.count > 1 else { return }
        let closedIndex = sessions.firstIndex { $0.id == session.id }
        sessions.removeAll { $0.id == session.id }

        if selectedSessionID == session.id {
            let replacementIndex = min(closedIndex ?? 0, sessions.count - 1)
            selectedSessionID = sessions[replacementIndex].id
            terminalFocusRequestID = UUID()
        }
    }

    func addHost() {
        hosts.append(SavedHost(name: "New Host", hostname: "hostname.local", username: NSUserName(), port: 22))
    }

    func deleteHost(_ host: SavedHost) {
        hosts.removeAll { $0.id == host.id }
    }

    func closeInlineCommand() {
        isInlineCommandActive = false
        terminalFocusRequestID = UUID()
    }

    func addSnippet(command: String = "", shortName: String? = nil) {
        let resolvedShortName = shortName?.trimmingCharacters(in: .whitespacesAndNewlines)
        let fallback = command.isEmpty ? "command" : CommandSnippet.makeShortName(from: command)
        commandLibrary.append(
            CommandSnippet(
                title: command.isEmpty ? "New Command" : command,
                shortName: resolvedShortName?.isEmpty == false ? resolvedShortName! : uniqueCommandShortName(fallback),
                command: command
            )
        )
    }

    func deleteSnippet(_ snippet: CommandSnippet) {
        commandLibrary.removeAll { $0.id == snippet.id }
    }

    func addLastCommandSnippet(shortName: String) {
        guard let lastCommand = commandHistory.last else { return }
        addSnippet(command: lastCommand, shortName: CommandSnippet.makeShortName(from: shortName))
        activeOverlay = .commands
    }

    func runSnippet(_ snippet: CommandSnippet) {
        runCommand(snippet.command)
    }

    func runCommand(_ command: String) {
        let trimmed = command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        pendingTerminalInput = TerminalInputRequest(text: trimmed + "\n")
    }

    func terminalInputWasHandled(_ request: TerminalInputRequest) {
        guard pendingTerminalInput?.id == request.id else { return }
        pendingTerminalInput = nil
    }

    func recordCommand(_ command: String) {
        guard let trimmed = Self.sanitizedHistoryCommand(command) else { return }
        guard !trimmed.isEmpty else { return }
        guard !Self.looksSensitive(trimmed) else { return }
        commandHistory.removeAll { $0 == trimmed }
        commandHistory.append(trimmed)
    }

    func deleteHistoryCommand(_ command: String) {
        commandHistory.removeAll { $0 == command }
    }

    func addTheme() {
        var theme = selectedTheme
        theme.id = UUID().uuidString
        theme.name = uniqueThemeName("\(theme.name) Copy")
        preferences.terminalThemes.append(theme)
        preferences.selectedThemeID = theme.id
    }

    func deleteSelectedTheme() {
        guard !VelocityTerminalTheme.defaults.contains(where: { $0.id == preferences.selectedThemeID }) else { return }
        preferences.terminalThemes.removeAll { $0.id == preferences.selectedThemeID }
        preferences.selectedThemeID = preferences.terminalThemes.first?.id ?? VelocityTerminalTheme.graphite.id
    }

    func updateSelectedTheme(_ update: (inout VelocityTerminalTheme) -> Void) {
        guard let index = preferences.terminalThemes.firstIndex(where: { $0.id == preferences.selectedThemeID }) else { return }
        update(&preferences.terminalThemes[index])
    }

    func completeOnboarding() {
        preferences.hasCompletedOnboarding = true
        isOnboardingPresented = false
    }

    func rerunOnboarding() {
        isOnboardingPresented = true
    }

    func setICloudSyncEnabled(_ isEnabled: Bool) {
        refreshICloudAccountStatus()
        guard isEnabled else {
            preferences.iCloudSyncEnabled = false
            cloudSyncStatus = "iCloud sync is off"
            return
        }

        guard isICloudAvailable else {
            preferences.iCloudSyncEnabled = false
            cloudSyncStatus = "Sign in to iCloud in System Settings first"
            return
        }

        preferences.iCloudSyncEnabled = true
        pullCloudSnapshot()
        pushCloudSnapshotIfNeeded()
    }

    func refreshICloudAccountStatus() {
        if isICloudAvailable {
            iCloudAccountStatus = "iCloud account is available"
        } else {
            iCloudAccountStatus = "No iCloud account available"
            if preferences.iCloudSyncEnabled {
                preferences.iCloudSyncEnabled = false
            }
            cloudSyncStatus = "Sign in to iCloud in System Settings first"
        }
    }

    func pushZshRCToICloud() {
        guard preferences.zshRCSyncEnabled else {
            zshRCSyncStatus = "Turn on .zshrc sync first"
            return
        }

        let localURL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".zshrc")
        guard FileManager.default.fileExists(atPath: localURL.path) else {
            zshRCSyncStatus = "No local .zshrc found"
            return
        }

        guard let cloudURL = cloudZshRCURL(createDirectory: true) else {
            zshRCSyncStatus = "iCloud Drive is unavailable"
            return
        }

        do {
            if FileManager.default.fileExists(atPath: cloudURL.path) {
                try FileManager.default.removeItem(at: cloudURL)
            }
            try FileManager.default.copyItem(at: localURL, to: cloudURL)
            zshRCSyncStatus = "Uploaded .zshrc to iCloud"
        } catch {
            zshRCSyncStatus = "Could not upload .zshrc"
        }
    }

    func pullZshRCFromICloud() {
        guard preferences.zshRCSyncEnabled else {
            zshRCSyncStatus = "Turn on .zshrc sync first"
            return
        }

        guard let cloudURL = cloudZshRCURL(createDirectory: false),
              FileManager.default.fileExists(atPath: cloudURL.path) else {
            zshRCSyncStatus = "No iCloud .zshrc found"
            return
        }

        let localURL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".zshrc")
        let backupURL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".zshrc.velocity-backup")

        do {
            if FileManager.default.fileExists(atPath: localURL.path) {
                if FileManager.default.fileExists(atPath: backupURL.path) {
                    try FileManager.default.removeItem(at: backupURL)
                }
                try FileManager.default.copyItem(at: localURL, to: backupURL)
                try FileManager.default.removeItem(at: localURL)
            }
            try FileManager.default.copyItem(at: cloudURL, to: localURL)
            zshRCSyncStatus = "Downloaded .zshrc; previous file backed up"
        } catch {
            zshRCSyncStatus = "Could not download .zshrc"
        }
    }

    private let defaults: UserDefaults
    private let cloudStore = NSUbiquitousKeyValueStore.default
    private var isApplyingCloudSnapshot = false

    private enum Keys {
        static let hosts = "velocity.hosts"
        static let sessions = "velocity.sessions"
        static let commandLibrary = "velocity.commandLibrary"
        static let commandHistory = "velocity.commandHistory"
        static let preferences = "velocity.preferences"
        static let cloudSnapshot = "velocity.cloud.snapshot"
        static let lastAppliedCloudSnapshotDate = "velocity.cloud.lastAppliedSnapshotDate"
    }

    private enum CloudFiles {
        static let directoryName = "Velocity"
        static let zshRCFileName = ".zshrc"
    }

    private func persist<T: Encodable>(_ value: T, for key: String) {
        guard let data = try? JSONEncoder().encode(value) else { return }
        defaults.set(data, forKey: key)
    }

    private func pushCloudSnapshotIfNeeded() {
        guard preferences.iCloudSyncEnabled, !isApplyingCloudSnapshot else { return }

        let snapshot = VelocitySyncSnapshot(
            hosts: hosts,
            commandLibrary: commandLibrary,
            commandHistory: commandHistory,
            preferences: preferences,
            modifiedAt: Date().timeIntervalSince1970
        )

        guard let data = try? JSONEncoder().encode(snapshot) else {
            cloudSyncStatus = "Could not prepare iCloud sync"
            return
        }

        cloudStore.set(data, forKey: Keys.cloudSnapshot)
        cloudStore.synchronize()
        defaults.set(snapshot.modifiedAt, forKey: Keys.lastAppliedCloudSnapshotDate)
        cloudSyncStatus = "Synced app data with iCloud"
    }

    private func pullCloudSnapshot() {
        guard preferences.iCloudSyncEnabled else {
            cloudSyncStatus = "iCloud sync is off"
            return
        }

        cloudStore.synchronize()
        guard let data = cloudStore.data(forKey: Keys.cloudSnapshot),
              let snapshot = try? JSONDecoder().decode(VelocitySyncSnapshot.self, from: data) else {
            cloudSyncStatus = "No iCloud app data yet"
            return
        }

        let lastApplied = defaults.double(forKey: Keys.lastAppliedCloudSnapshotDate)
        guard snapshot.modifiedAt > lastApplied else {
            cloudSyncStatus = "iCloud app data is current"
            return
        }

        isApplyingCloudSnapshot = true
        hosts = snapshot.hosts
        commandLibrary = snapshot.commandLibrary
        commandHistory = snapshot.commandHistory.compactMap(Self.sanitizedHistoryCommand)
        preferences = snapshot.preferences
        isApplyingCloudSnapshot = false

        defaults.set(snapshot.modifiedAt, forKey: Keys.lastAppliedCloudSnapshotDate)
        cloudSyncStatus = "Updated app data from iCloud"
    }

    private func cloudZshRCURL(createDirectory: Bool) -> URL? {
        guard let containerURL = FileManager.default.url(forUbiquityContainerIdentifier: nil) else {
            return nil
        }

        let directoryURL = containerURL
            .appendingPathComponent("Documents", isDirectory: true)
            .appendingPathComponent(CloudFiles.directoryName, isDirectory: true)

        if createDirectory, !FileManager.default.fileExists(atPath: directoryURL.path) {
            try? FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)
        }

        return directoryURL.appendingPathComponent(CloudFiles.zshRCFileName)
    }

    private static func load<T: Decodable>(_ type: T.Type, from defaults: UserDefaults, key: String) -> T? {
        guard let data = defaults.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    private static func looksSensitive(_ value: String) -> Bool {
        let lowercased = value.lowercased()
        let sensitiveMarkers = ["password", "passphrase", "token=", "secret=", "apikey=", "api_key="]
        return sensitiveMarkers.contains { lowercased.contains($0) }
    }

    private static func sanitizedHistoryCommand(_ value: String) -> String? {
        let sanitizedScalars = value.unicodeScalars.filter { scalar in
            guard scalar.value != 0xFFFD else { return false }
            switch scalar.properties.generalCategory {
            case .control, .format, .privateUse, .surrogate, .unassigned:
                return false
            default:
                return true
            }
        }
        let sanitized = String(String.UnicodeScalarView(sanitizedScalars))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return sanitized.isEmpty ? nil : sanitized
    }

    private func uniqueCommandShortName(_ proposed: String) -> String {
        let base = CommandSnippet.makeShortName(from: proposed)
        let existing = Set(commandLibrary.map { $0.shortName.lowercased() })
        guard existing.contains(base) else { return base }

        var index = 2
        while existing.contains("\(base)-\(index)") {
            index += 1
        }
        return "\(base)-\(index)"
    }

    private func uniqueThemeName(_ proposed: String) -> String {
        let existing = Set(preferences.terminalThemes.map(\.name))
        guard existing.contains(proposed) else { return proposed }

        var index = 2
        while existing.contains("\(proposed) \(index)") {
            index += 1
        }
        return "\(proposed) \(index)"
    }
}
