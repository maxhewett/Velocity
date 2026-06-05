import Combine
import CryptoKit
import Foundation
import AppKit
import SwiftUI

@MainActor
final class AppStore: ObservableObject {
    @Published var hosts: [SavedHost] {
        didSet {
            persist(hostsForPersistentStorage(), for: Keys.hosts)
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
    @Published var activeOverlay: VelocityOverlay? {
        didSet {
            if activeOverlay == nil {
                activeOverlayWindowNumber = nil
            } else if activeOverlayWindowNumber == nil {
                activeOverlayWindowNumber = Self.currentWindowNumber()
            }
        }
    }
    @Published private var activeOverlayWindowNumber: Int?
    @Published var isInlineCommandActive = false
    @Published var terminalCursorFrame: CGRect?
    @Published var terminalCursorGridPosition: CGPoint?
    @Published var terminalFocusRequestID = UUID()
    @Published var pendingTerminalInput: TerminalInputRequest?
    @Published var cloudSyncStatus = "iCloud sync is off"
    @Published var iCloudAccountStatus = "Checking iCloud account..."
    @Published var zshRCSyncStatus = ".zshrc has not been synced"
    @Published var touchIDSudoStatus = "Uses macOS sudo Touch ID when your system PAM policy enables it."
    @Published var isOnboardingPresented = false
    @Published var pendingVariablePrompt: CommandVariablePrompt?
    @Published var pendingZshRCConflict: ZshRCConflict?
    @Published var confirmationMessage: String?

    var isICloudAvailable: Bool {
        FileManager.default.ubiquityIdentityToken != nil || cloudStore.synchronize()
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
        if preferences.sshKeySyncSecret.isEmpty {
            preferences.sshKeySyncSecret = AppPreferences().sshKeySyncSecret
        }
        hosts = hostsFromEncryptedRecords(hosts, preferences: preferences)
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
        guard host.isValidForConnection else {
            cloudSyncStatus = "Host needs a hostname and valid port"
            return
        }

        let command = sshCommand(for: host)
        let session = SavedSession(
            name: host.name,
            command: command,
            workingDirectory: FileManager.default.homeDirectoryForCurrentUser.path,
            isConnected: true,
            savedPassword: host.usesKeyAuthentication ? host.bootstrapPassword : host.password,
            hidesConnectionPrelude: true
        )

        if host.usesKeyAuthentication,
           host.needsKeyBootstrap,
           let index = hosts.firstIndex(where: { $0.id == host.id }) {
            hosts[index].needsKeyBootstrap = false
        }

        sessions.append(session)
        selectedSessionID = session.id
        activeOverlay = nil
    }

    func closeSession(_ session: SavedSession) {
        if sessions.count <= 1 {
            sessions.removeAll { $0.id == session.id }
            createLocalSession()
            terminalFocusRequestID = UUID()
            return
        }

        let closedIndex = sessions.firstIndex { $0.id == session.id }
        sessions.removeAll { $0.id == session.id }

        if selectedSessionID == session.id {
            let replacementIndex = min(closedIndex ?? 0, sessions.count - 1)
            selectedSessionID = sessions[replacementIndex].id
            terminalFocusRequestID = UUID()
        }
    }

    func addHost() {
        hosts.append(SavedHost(name: "New Host", hostname: "", username: NSUserName(), port: 22))
    }

    func addHost(name: String, hostname: String, username: String, password: String, port: Int = 22) {
        let keyPair = Self.generateSSHKeyPair(comment: "velocity-\(name)")
        let host = SavedHost(
            name: name.trimmingCharacters(in: .whitespacesAndNewlines),
            hostname: hostname.trimmingCharacters(in: .whitespacesAndNewlines),
            username: username.trimmingCharacters(in: .whitespacesAndNewlines),
            port: port,
            password: "",
            authenticationMethod: .key,
            privateKey: keyPair.privateKey,
            publicKey: keyPair.publicKey,
            bootstrapPassword: password,
            needsKeyBootstrap: !password.isEmpty
        )
        hosts.append(host)
        activeOverlay = nil
        let message = host.publicKey.isEmpty ? "Added \(host.name); key generation failed" : "Added \(host.name) with generated key"
        cloudSyncStatus = message
        showConfirmation(message)
    }

    func binding(for host: SavedHost) -> Binding<SavedHost>? {
        guard hosts.contains(where: { $0.id == host.id }) else { return nil }
        return Binding(
            get: { self.hosts.first(where: { $0.id == host.id }) ?? host },
            set: { updatedHost in
                guard let index = self.hosts.firstIndex(where: { $0.id == host.id }) else { return }
                self.hosts[index] = updatedHost
            }
        )
    }

    func deleteHost(_ host: SavedHost) {
        hosts.removeAll { $0.id == host.id }
    }

    func closeInlineCommand() {
        isInlineCommandActive = false
        terminalFocusRequestID = UUID()
    }

    func showConfirmation(_ message: String) {
        confirmationMessage = message
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_200_000_000)
            if confirmationMessage == message {
                confirmationMessage = nil
            }
        }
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
        let variables = variablesNeeded(for: snippet)
        guard !variables.isEmpty else {
            runCommand(snippet.command)
            return
        }

        pendingVariablePrompt = CommandVariablePrompt(
            snippetID: snippet.id,
            snippetTitle: snippet.title,
            command: snippet.command,
            variables: variables,
            values: Dictionary(uniqueKeysWithValues: variables.map { ($0.id, $0.defaultValue) })
        )
    }

    func runVariablePrompt(_ prompt: CommandVariablePrompt) {
        var resolved = prompt.command
        for variable in prompt.variables {
            let value = prompt.values[variable.id] ?? variable.defaultValue
            resolved = resolved.replacingOccurrences(of: variable.placeholder, with: shellEscapedVariableValue(value))
        }
        pendingVariablePrompt = nil
        runCommand(resolved)
    }

    func cancelVariablePrompt() {
        pendingVariablePrompt = nil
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

    func installTouchIDSudoPolicy() {
        touchIDSudoStatus = "Requesting administrator permission..."

        let script = """
        set -e
        target="/etc/pam.d/sudo_local"
        if [ ! -f "$target" ]; then
          if [ -f "/etc/pam.d/sudo_local.template" ]; then
            cp "/etc/pam.d/sudo_local.template" "$target"
          else
            touch "$target"
          fi
        fi
        if grep -Eq '^[[:space:]]*auth[[:space:]]+sufficient[[:space:]]+pam_tid\\.so' "$target"; then
          echo "Touch ID sudo is already enabled."
          exit 0
        fi
        backup="$target.velocity-backup.$(date +%Y%m%d%H%M%S)"
        cp "$target" "$backup"
        tmp="$(mktemp)"
        awk 'BEGIN{inserted=0} /^[[:space:]]*auth[[:space:]]/ && inserted==0 { print "auth       sufficient     pam_tid.so"; inserted=1 } { print } END { if (inserted==0) print "auth       sufficient     pam_tid.so" }' "$target" > "$tmp"
        cat "$tmp" > "$target"
        rm "$tmp"
        echo "Touch ID sudo enabled. Backup: $backup"
        """

        let appleScript = "do shell script \(Self.appleScriptQuoted(script)) with administrator privileges"

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            process.arguments = ["-e", appleScript]

            let outputPipe = Pipe()
            let errorPipe = Pipe()
            process.standardOutput = outputPipe
            process.standardError = errorPipe

            do {
                try process.run()
                process.waitUntilExit()
                let output = String(data: outputPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                let error = String(data: errorPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?
                    .trimmingCharacters(in: .whitespacesAndNewlines)

                DispatchQueue.main.async {
                    if process.terminationStatus == 0 {
                        self?.preferences.preferTouchIDSudo = true
                        self?.touchIDSudoStatus = output?.isEmpty == false ? output! : "Touch ID sudo is enabled."
                    } else {
                        self?.touchIDSudoStatus = error?.isEmpty == false ? error! : "Could not enable Touch ID sudo."
                    }
                }
            } catch {
                DispatchQueue.main.async {
                    self?.touchIDSudoStatus = "Could not request administrator permission."
                }
            }
        }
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

    func overlay(for windowNumber: Int?) -> VelocityOverlay? {
        guard let windowNumber, windowNumber == activeOverlayWindowNumber else { return nil }
        return activeOverlay
    }

    func showOverlay(_ overlay: VelocityOverlay, in window: NSWindow?) {
        activeOverlayWindowNumber = window?.windowNumber ?? Self.currentWindowNumber()
        activeOverlay = overlay
    }

    func closeOverlay(in window: NSWindow?) {
        guard activeOverlayWindowNumber == nil || activeOverlayWindowNumber == window?.windowNumber else { return }
        activeOverlay = nil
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

    func chooseLocalZshRCAsSource() {
        preferences.zshRCSyncEnabled = true
        preferences.zshRCAuthoritativeDeviceID = deviceID
        preferences.zshRCAuthoritativeDeviceName = deviceName
        pendingZshRCConflict = nil
        pushCloudSnapshotIfNeeded()
        zshRCSyncStatus = "Using this Mac's .zshrc as source"
    }

    func chooseCloudZshRCAsSource() {
        guard let conflict = pendingZshRCConflict else { return }
        preferences.zshRCSyncEnabled = true
        preferences.zshRCAuthoritativeDeviceID = conflict.cloud.deviceID
        preferences.zshRCAuthoritativeDeviceName = conflict.cloud.deviceName
        pendingZshRCConflict = nil
        applyCloudZshRC(conflict.cloud)
        pushCloudSnapshotIfNeeded()
        zshRCSyncStatus = "Using \(conflict.cloud.deviceName)'s .zshrc as source"
    }

    func refreshICloudAccountStatus() {
        if FileManager.default.ubiquityIdentityToken != nil {
            iCloudAccountStatus = "iCloud account is available"
        } else if cloudStore.synchronize() {
            iCloudAccountStatus = "iCloud app data is available"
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
            preferences.zshRCAuthoritativeDeviceID = deviceID
            preferences.zshRCAuthoritativeDeviceName = deviceName
            pushCloudSnapshotIfNeeded()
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
            preferences.zshRCAuthoritativeDeviceID = nil
            preferences.zshRCAuthoritativeDeviceName = nil
            zshRCSyncStatus = "Downloaded .zshrc; previous file backed up"
        } catch {
            zshRCSyncStatus = "Could not download .zshrc"
        }
    }

    private let defaults: UserDefaults
    private let cloudStore = NSUbiquitousKeyValueStore.default
    private var isApplyingCloudSnapshot = false

    private struct SSHKeyPair {
        var privateKey: String
        var publicKey: String
    }

    private var deviceID: String {
        if let existing = defaults.string(forKey: Keys.deviceID) {
            return existing
        }

        let generated = UUID().uuidString
        defaults.set(generated, forKey: Keys.deviceID)
        return generated
    }

    private var deviceName: String {
        Host.current().localizedName ?? NSUserName()
    }

    private enum Keys {
        static let hosts = "velocity.hosts"
        static let sessions = "velocity.sessions"
        static let commandLibrary = "velocity.commandLibrary"
        static let commandHistory = "velocity.commandHistory"
        static let preferences = "velocity.preferences"
        static let cloudSnapshot = "velocity.cloud.snapshot"
        static let lastAppliedCloudSnapshotDate = "velocity.cloud.lastAppliedSnapshotDate"
        static let deviceID = "velocity.deviceID"
    }

    private enum CloudFiles {
        static let directoryName = "Velocity"
        static let zshRCFileName = ".zshrc"
    }

    private func sshCommand(for host: SavedHost) -> String {
        guard host.usesKeyAuthentication,
              !host.privateKey.isEmpty,
              let keyURL = materializePrivateKey(for: host) else {
            return host.sshCommand
        }

        let userPrefix = host.username.isEmpty ? "" : "\(host.username)@"
        let destination = "\(userPrefix)\(host.hostname)"
        let keyCommand = "ssh -i \(Self.shellEscapedString(keyURL.path)) -p \(host.port) \(destination)"

        guard host.needsKeyBootstrap,
              !host.bootstrapPassword.isEmpty,
              !host.publicKey.isEmpty else {
            return keyCommand
        }

        let publicKey = host.publicKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let installScript = """
        umask 077; mkdir -p ~/.ssh; touch ~/.ssh/authorized_keys; grep -qxF \(Self.shellEscapedString(publicKey)) ~/.ssh/authorized_keys || echo \(Self.shellEscapedString(publicKey)) >> ~/.ssh/authorized_keys
        """
        return "ssh -p \(host.port) \(destination) \(Self.shellEscapedString(installScript)) && \(keyCommand)"
    }

    private func materializePrivateKey(for host: SavedHost) -> URL? {
        guard let directory = sshKeyDirectory(create: true) else { return nil }
        let keyURL = directory.appendingPathComponent("\(host.id.uuidString).key")

        do {
            try host.privateKey.write(to: keyURL, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: keyURL.path)
            return keyURL
        } catch {
            cloudSyncStatus = "Could not prepare SSH key for \(host.name)"
            return nil
        }
    }

    private func sshKeyDirectory(create: Bool) -> URL? {
        guard let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
            return nil
        }

        let directory = support.appendingPathComponent("Velocity/SSHKeys", isDirectory: true)
        guard create else { return directory }

        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            return directory
        } catch {
            return nil
        }
    }

    private static func generateSSHKeyPair(comment: String) -> SSHKeyPair {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("Velocity-\(UUID().uuidString)", isDirectory: true)
        let keyURL = directory.appendingPathComponent("id_ed25519")

        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            defer {
                try? FileManager.default.removeItem(at: directory)
            }

            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/ssh-keygen")
            process.arguments = [
                "-q",
                "-t", "ed25519",
                "-N", "",
                "-C", comment,
                "-f", keyURL.path
            ]

            try process.run()
            process.waitUntilExit()
            guard process.terminationStatus == 0 else {
                return SSHKeyPair(privateKey: "", publicKey: "")
            }

            return SSHKeyPair(
                privateKey: (try? String(contentsOf: keyURL, encoding: .utf8)) ?? "",
                publicKey: (try? String(contentsOf: keyURL.appendingPathExtension("pub"), encoding: .utf8)) ?? ""
            )
        } catch {
            return SSHKeyPair(privateKey: "", publicKey: "")
        }
    }

    private static func shellEscapedPath(_ path: String) -> String {
        shellEscapedString(path)
    }

    private static func shellEscapedString(_ value: String) -> String {
        "'\(value.replacingOccurrences(of: "'", with: "'\\''"))'"
    }

    private func encryptPrivateKey(_ privateKey: String) -> String {
        guard let key = sshKeySyncKey(from: preferences.sshKeySyncSecret),
              let data = privateKey.data(using: .utf8),
              let sealedBox = try? AES.GCM.seal(data, using: key),
              let combined = sealedBox.combined else {
            return ""
        }

        return combined.base64EncodedString()
    }

    private func decryptPrivateKey(_ encryptedPrivateKey: String, secret: String) -> String? {
        guard let key = sshKeySyncKey(from: secret),
              let data = Data(base64Encoded: encryptedPrivateKey),
              let sealedBox = try? AES.GCM.SealedBox(combined: data),
              let decrypted = try? AES.GCM.open(sealedBox, using: key) else {
            return nil
        }

        return String(data: decrypted, encoding: .utf8)
    }

    private func sshKeySyncKey(from secret: String) -> SymmetricKey? {
        guard let data = Data(base64Encoded: secret), data.count == 32 else { return nil }
        return SymmetricKey(data: data)
    }

    private func persist<T: Encodable>(_ value: T, for key: String) {
        guard let data = try? JSONEncoder().encode(value) else { return }
        defaults.set(data, forKey: key)
    }

    private func pushCloudSnapshotIfNeeded() {
        guard preferences.iCloudSyncEnabled, !isApplyingCloudSnapshot, pendingZshRCConflict == nil else { return }

        let snapshot = VelocitySyncSnapshot(
            hosts: hostsForCloudSnapshot(),
            commandLibrary: commandLibrary,
            commandHistory: commandHistory,
            preferences: preferences,
            zshRC: zshRCDocumentForSnapshot(),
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
        hosts = hostsFromEncryptedRecords(snapshot.hosts, preferences: snapshot.preferences)
        commandLibrary = snapshot.commandLibrary
        commandHistory = snapshot.commandHistory.compactMap(Self.sanitizedHistoryCommand)
        preferences = snapshot.preferences
        isApplyingCloudSnapshot = false

        resolveZshRC(snapshot.zshRC, preferences: snapshot.preferences)

        defaults.set(snapshot.modifiedAt, forKey: Keys.lastAppliedCloudSnapshotDate)
        cloudSyncStatus = "Updated app data from iCloud"
    }

    private func hostsForCloudSnapshot() -> [SavedHost] {
        hostsForPersistentStorage()
    }

    private func hostsForPersistentStorage() -> [SavedHost] {
        hosts.map { host in
            var cloudHost = host
            if host.usesKeyAuthentication, !host.privateKey.isEmpty {
                let encryptedPrivateKey = encryptPrivateKey(host.privateKey)
                if !encryptedPrivateKey.isEmpty {
                    cloudHost.encryptedPrivateKey = encryptedPrivateKey
                    cloudHost.privateKey = ""
                }
            }
            if host.usesKeyAuthentication, !host.bootstrapPassword.isEmpty {
                let encryptedBootstrapPassword = encryptPrivateKey(host.bootstrapPassword)
                if !encryptedBootstrapPassword.isEmpty {
                    cloudHost.encryptedBootstrapPassword = encryptedBootstrapPassword
                    cloudHost.bootstrapPassword = ""
                }
            }
            cloudHost.password = host.usesKeyAuthentication ? "" : host.password
            return cloudHost
        }
    }

    private func hostsFromEncryptedRecords(_ cloudHosts: [SavedHost], preferences snapshotPreferences: AppPreferences) -> [SavedHost] {
        let localHostsByID = Dictionary(uniqueKeysWithValues: hosts.map { ($0.id, $0) })
        return cloudHosts.map { cloudHost in
            var resolvedHost = cloudHost
            if resolvedHost.privateKey.isEmpty,
               let localHost = localHostsByID[cloudHost.id],
               !localHost.privateKey.isEmpty {
                resolvedHost.privateKey = localHost.privateKey
            }

            if resolvedHost.privateKey.isEmpty,
               !resolvedHost.encryptedPrivateKey.isEmpty,
               let privateKey = decryptPrivateKey(resolvedHost.encryptedPrivateKey, secret: snapshotPreferences.sshKeySyncSecret) {
                resolvedHost.privateKey = privateKey
            }

            if resolvedHost.bootstrapPassword.isEmpty,
               !resolvedHost.encryptedBootstrapPassword.isEmpty,
               let bootstrapPassword = decryptPrivateKey(resolvedHost.encryptedBootstrapPassword, secret: snapshotPreferences.sshKeySyncSecret) {
                resolvedHost.bootstrapPassword = bootstrapPassword
            }

            resolvedHost.password = resolvedHost.usesKeyAuthentication ? "" : resolvedHost.password
            return resolvedHost
        }
    }

    private func zshRCDocumentForSnapshot() -> ZshRCDocument? {
        guard preferences.zshRCSyncEnabled else { return nil }

        if preferences.zshRCAuthoritativeDeviceID == deviceID {
            return localZshRCDocument()
        }

        if preferences.zshRCAuthoritativeDeviceID == nil {
            return localZshRCDocument()
        }

        return currentCloudSnapshot()?.zshRC
    }

    private func resolveZshRC(_ cloudDocument: ZshRCDocument?, preferences snapshotPreferences: AppPreferences) {
        guard snapshotPreferences.zshRCSyncEnabled else {
            zshRCSyncStatus = ".zshrc sync is off"
            return
        }

        guard let cloudDocument else {
            guard let localDocument = localZshRCDocument() else {
                zshRCSyncStatus = "No .zshrc found to sync"
                return
            }
            preferences.zshRCAuthoritativeDeviceID = deviceID
            preferences.zshRCAuthoritativeDeviceName = deviceName
            pushCloudSnapshotIfNeeded()
            zshRCSyncStatus = "Added this Mac's .zshrc to iCloud sync"
            _ = localDocument
            return
        }

        let localDocument = localZshRCDocument()
        if localDocument?.contentHash == cloudDocument.contentHash {
            zshRCSyncStatus = ".zshrc is current"
            return
        }

        let authoritativeDeviceID = snapshotPreferences.zshRCAuthoritativeDeviceID
        if authoritativeDeviceID == deviceID {
            pushCloudSnapshotIfNeeded()
            zshRCSyncStatus = "Updated iCloud with this Mac's .zshrc"
        } else if authoritativeDeviceID == cloudDocument.deviceID || authoritativeDeviceID != nil {
            applyCloudZshRC(cloudDocument)
        } else {
            pendingZshRCConflict = ZshRCConflict(local: localDocument, cloud: cloudDocument)
            zshRCSyncStatus = ".zshrc differs across Macs; choose a source"
        }
    }

    private func applyCloudZshRC(_ document: ZshRCDocument) {
        let localURL = localZshRCURL
        let backupURL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".zshrc.velocity-backup")

        do {
            if FileManager.default.fileExists(atPath: localURL.path) {
                if FileManager.default.fileExists(atPath: backupURL.path) {
                    try FileManager.default.removeItem(at: backupURL)
                }
                try FileManager.default.copyItem(at: localURL, to: backupURL)
            }

            try document.content.write(to: localURL, atomically: true, encoding: .utf8)
            zshRCSyncStatus = "Applied \(document.deviceName)'s .zshrc; previous file backed up"
        } catch {
            zshRCSyncStatus = "Could not apply synced .zshrc"
        }
    }

    private func currentCloudSnapshot() -> VelocitySyncSnapshot? {
        cloudStore.synchronize()
        guard let data = cloudStore.data(forKey: Keys.cloudSnapshot) else { return nil }
        return try? JSONDecoder().decode(VelocitySyncSnapshot.self, from: data)
    }

    private var localZshRCURL: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".zshrc")
    }

    private func localZshRCDocument() -> ZshRCDocument? {
        let url = localZshRCURL
        guard let content = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        let modifiedAt = ((try? FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate]) as? Date)?.timeIntervalSince1970
            ?? Date().timeIntervalSince1970
        return ZshRCDocument(
            content: content,
            contentHash: Self.sha256(content),
            deviceID: deviceID,
            deviceName: deviceName,
            modifiedAt: modifiedAt
        )
    }

    private static func sha256(_ value: String) -> String {
        let digest = SHA256.hash(data: Data(value.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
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

    private static func appleScriptQuoted(_ value: String) -> String {
        "\"\(value.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\""))\""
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

    private func variablesNeeded(for snippet: CommandSnippet) -> [CommandVariable] {
        let placeholders = Self.placeholderNames(in: snippet.command)
        guard !placeholders.isEmpty else { return [] }

        return placeholders.map { name in
            snippet.variables.first { $0.name == name } ?? CommandVariable(name: name)
        }
    }

    private static func placeholderNames(in command: String) -> [String] {
        var names: [String] = []
        var searchStart = command.startIndex

        while let openRange = command.range(of: "{{", range: searchStart..<command.endIndex),
              let closeRange = command.range(of: "}}", range: openRange.upperBound..<command.endIndex) {
            let name = command[openRange.upperBound..<closeRange.lowerBound]
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !name.isEmpty, !names.contains(name) {
                names.append(name)
            }
            searchStart = closeRange.upperBound
        }

        return names
    }

    private func shellEscapedVariableValue(_ value: String) -> String {
        guard !value.isEmpty else { return "" }
        let safeScalars = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "@%_+=:,./-"))
        if value.unicodeScalars.allSatisfy({ safeScalars.contains($0) }) {
            return value
        }
        return "'\(value.replacingOccurrences(of: "'", with: "'\\''"))'"
    }

    private static func currentWindowNumber() -> Int? {
        if let mainWindow = NSApp.mainWindow, !(mainWindow is NSPanel) {
            return mainWindow.windowNumber
        }
        if let keyWindow = NSApp.keyWindow {
            if let parentWindow = keyWindow.parent {
                return parentWindow.windowNumber
            }
            return keyWindow.windowNumber
        }
        return nil
    }
}
