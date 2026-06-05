import Foundation
import Security

enum HostAuthenticationMethod: String, Codable, Hashable {
    case key
    case legacyPassword
}

struct SavedHost: Identifiable, Codable, Hashable {
    var id = UUID()
    var name: String
    var hostname: String
    var username: String
    var port: Int
    var password: String = ""
    var authenticationMethod: HostAuthenticationMethod = .legacyPassword
    var privateKey: String = ""
    var encryptedPrivateKey: String = ""
    var publicKey: String = ""
    var bootstrapPassword: String = ""
    var encryptedBootstrapPassword: String = ""
    var needsKeyBootstrap = false

    private enum CodingKeys: String, CodingKey {
        case id
        case name
        case hostname
        case username
        case port
        case password
        case authenticationMethod
        case privateKey
        case encryptedPrivateKey
        case publicKey
        case bootstrapPassword
        case encryptedBootstrapPassword
        case needsKeyBootstrap
    }

    init(
        id: UUID = UUID(),
        name: String,
        hostname: String,
        username: String,
        port: Int,
        password: String = "",
        authenticationMethod: HostAuthenticationMethod = .legacyPassword,
        privateKey: String = "",
        encryptedPrivateKey: String = "",
        publicKey: String = "",
        bootstrapPassword: String = "",
        encryptedBootstrapPassword: String = "",
        needsKeyBootstrap: Bool = false
    ) {
        self.id = id
        self.name = name
        self.hostname = hostname
        self.username = username
        self.port = port
        self.password = password
        self.authenticationMethod = authenticationMethod
        self.privateKey = privateKey
        self.encryptedPrivateKey = encryptedPrivateKey
        self.publicKey = publicKey
        self.bootstrapPassword = bootstrapPassword
        self.encryptedBootstrapPassword = encryptedBootstrapPassword
        self.needsKeyBootstrap = needsKeyBootstrap
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try container.decodeIfPresent(String.self, forKey: .name) ?? "Host"
        hostname = try container.decodeIfPresent(String.self, forKey: .hostname) ?? ""
        username = try container.decodeIfPresent(String.self, forKey: .username) ?? ""
        port = try container.decodeIfPresent(Int.self, forKey: .port) ?? 22
        password = try container.decodeIfPresent(String.self, forKey: .password) ?? ""
        authenticationMethod = try container.decodeIfPresent(HostAuthenticationMethod.self, forKey: .authenticationMethod) ?? (password.isEmpty ? .key : .legacyPassword)
        privateKey = try container.decodeIfPresent(String.self, forKey: .privateKey) ?? ""
        encryptedPrivateKey = try container.decodeIfPresent(String.self, forKey: .encryptedPrivateKey) ?? ""
        publicKey = try container.decodeIfPresent(String.self, forKey: .publicKey) ?? ""
        bootstrapPassword = try container.decodeIfPresent(String.self, forKey: .bootstrapPassword) ?? ""
        encryptedBootstrapPassword = try container.decodeIfPresent(String.self, forKey: .encryptedBootstrapPassword) ?? ""
        needsKeyBootstrap = try container.decodeIfPresent(Bool.self, forKey: .needsKeyBootstrap) ?? false
    }

    var sshCommand: String {
        let userPrefix = username.isEmpty ? "" : "\(username)@"
        return "ssh -p \(port) \(userPrefix)\(hostname)"
    }

    var displaySubtitle: String {
        let destination = username.isEmpty ? hostname : "\(username)@\(hostname)"
        let authLabel = authenticationMethod == .key ? "Key auth" : "Password auth"
        return "\(destination) · port \(port) · \(authLabel)"
    }

    var usesKeyAuthentication: Bool {
        authenticationMethod == .key
    }

    var isValidForConnection: Bool {
        !hostname.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && (1...65_535).contains(port)
    }
}

struct SavedSession: Identifiable, Codable, Hashable {
    var id = UUID()
    var name: String
    var command: String
    var workingDirectory: String
    var isConnected = false
    var savedPassword = ""
    var hidesConnectionPrelude = false

    init(
        id: UUID = UUID(),
        name: String,
        command: String,
        workingDirectory: String,
        isConnected: Bool = false,
        savedPassword: String = "",
        hidesConnectionPrelude: Bool = false
    ) {
        self.id = id
        self.name = name
        self.command = command
        self.workingDirectory = workingDirectory
        self.isConnected = isConnected
        self.savedPassword = savedPassword
        self.hidesConnectionPrelude = hidesConnectionPrelude
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case name
        case command
        case workingDirectory
        case isConnected
        case savedPassword
        case hidesConnectionPrelude
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try container.decodeIfPresent(String.self, forKey: .name) ?? "Local"
        command = try container.decodeIfPresent(String.self, forKey: .command) ?? "/bin/zsh"
        workingDirectory = try container.decodeIfPresent(String.self, forKey: .workingDirectory)
            ?? FileManager.default.homeDirectoryForCurrentUser.path
        isConnected = try container.decodeIfPresent(Bool.self, forKey: .isConnected) ?? false
        savedPassword = try container.decodeIfPresent(String.self, forKey: .savedPassword) ?? ""
        hidesConnectionPrelude = try container.decodeIfPresent(Bool.self, forKey: .hidesConnectionPrelude) ?? false
    }
}

struct CommandSnippet: Identifiable, Codable, Hashable {
    var id = UUID()
    var title: String
    var shortName: String
    var command: String
    var variables: [CommandVariable]

    init(id: UUID = UUID(), title: String, shortName: String, command: String, variables: [CommandVariable] = []) {
        self.id = id
        self.title = title
        self.shortName = shortName
        self.command = command
        self.variables = variables
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case title
        case shortName
        case command
        case variables
        case notes
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        title = try container.decodeIfPresent(String.self, forKey: .title) ?? "Command"
        command = try container.decodeIfPresent(String.self, forKey: .command) ?? ""
        shortName = try container.decodeIfPresent(String.self, forKey: .shortName) ?? Self.makeShortName(from: title)
        variables = try container.decodeIfPresent([CommandVariable].self, forKey: .variables) ?? []
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(title, forKey: .title)
        try container.encode(shortName, forKey: .shortName)
        try container.encode(command, forKey: .command)
        try container.encode(variables, forKey: .variables)
    }

    static func makeShortName(from value: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        let normalized = value
            .lowercased()
            .unicodeScalars
            .map { allowed.contains($0) ? Character($0) : "-" }
        let collapsed = String(normalized)
            .split(separator: "-", omittingEmptySubsequences: true)
            .joined(separator: "-")
        return collapsed.isEmpty ? "command" : collapsed
    }
}

struct CommandVariable: Identifiable, Codable, Hashable {
    var id = UUID()
    var name: String
    var defaultValue: String
    var options: [String]

    var placeholder: String {
        "{{\(name)}}"
    }

    init(id: UUID = UUID(), name: String, defaultValue: String = "", options: [String] = []) {
        self.id = id
        self.name = name
        self.defaultValue = defaultValue
        self.options = options
    }
}

struct CommandVariablePrompt: Identifiable, Equatable {
    let id = UUID()
    var snippetID: UUID
    var snippetTitle: String
    var command: String
    var variables: [CommandVariable]
    var values: [UUID: String]
}

struct AppPreferences: Codable, Equatable {
    var theme: TerminalTheme = .system
    var autocompleteEnabled = true
    var historyLimit = 1_000
    var preferTouchIDSudo = false
    var iCloudSyncEnabled = false
    var zshRCSyncEnabled = false
    var hasCompletedOnboarding = false
    var selectedThemeID = VelocityTerminalTheme.graphite.id
    var terminalThemes: [VelocityTerminalTheme] = VelocityTerminalTheme.defaults
    var zshRCAuthoritativeDeviceID: String?
    var zshRCAuthoritativeDeviceName: String?
    var sshKeySyncSecret = Self.makeSSHKeySyncSecret()

    var selectedTheme: VelocityTerminalTheme {
        terminalThemes.first { $0.id == selectedThemeID } ?? terminalThemes.first ?? VelocityTerminalTheme.graphite
    }

    private enum CodingKeys: String, CodingKey {
        case theme
        case autocompleteEnabled
        case historyLimit
        case preferTouchIDSudo
        case iCloudSyncEnabled
        case zshRCSyncEnabled
        case hasCompletedOnboarding
        case selectedThemeID
        case terminalThemes
        case zshRCAuthoritativeDeviceID
        case zshRCAuthoritativeDeviceName
        case sshKeySyncSecret
    }

    init() {}

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        theme = try container.decodeIfPresent(TerminalTheme.self, forKey: .theme) ?? .system
        autocompleteEnabled = try container.decodeIfPresent(Bool.self, forKey: .autocompleteEnabled) ?? true
        historyLimit = try container.decodeIfPresent(Int.self, forKey: .historyLimit) ?? 1_000
        preferTouchIDSudo = try container.decodeIfPresent(Bool.self, forKey: .preferTouchIDSudo) ?? false
        iCloudSyncEnabled = try container.decodeIfPresent(Bool.self, forKey: .iCloudSyncEnabled) ?? false
        zshRCSyncEnabled = try container.decodeIfPresent(Bool.self, forKey: .zshRCSyncEnabled) ?? false
        hasCompletedOnboarding = try container.decodeIfPresent(Bool.self, forKey: .hasCompletedOnboarding) ?? false
        terminalThemes = try container.decodeIfPresent([VelocityTerminalTheme].self, forKey: .terminalThemes) ?? VelocityTerminalTheme.defaults
        selectedThemeID = try container.decodeIfPresent(String.self, forKey: .selectedThemeID) ?? theme.defaultThemeID
        zshRCAuthoritativeDeviceID = try container.decodeIfPresent(String.self, forKey: .zshRCAuthoritativeDeviceID)
        zshRCAuthoritativeDeviceName = try container.decodeIfPresent(String.self, forKey: .zshRCAuthoritativeDeviceName)
        sshKeySyncSecret = try container.decodeIfPresent(String.self, forKey: .sshKeySyncSecret) ?? Self.makeSSHKeySyncSecret()

        if !terminalThemes.contains(where: { $0.id == selectedThemeID }) {
            selectedThemeID = terminalThemes.first?.id ?? VelocityTerminalTheme.graphite.id
        }
    }

    private static func makeSSHKeySyncSecret() -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        return Data(bytes).base64EncodedString()
    }
}

struct VelocitySyncSnapshot: Codable, Equatable {
    var hosts: [SavedHost]
    var commandLibrary: [CommandSnippet]
    var commandHistory: [String]
    var preferences: AppPreferences
    var zshRC: ZshRCDocument?
    var modifiedAt: TimeInterval

    private enum CodingKeys: String, CodingKey {
        case hosts
        case commandLibrary
        case commandHistory
        case preferences
        case zshRC
        case modifiedAt
    }

    init(
        hosts: [SavedHost],
        commandLibrary: [CommandSnippet],
        commandHistory: [String],
        preferences: AppPreferences,
        zshRC: ZshRCDocument?,
        modifiedAt: TimeInterval
    ) {
        self.hosts = hosts
        self.commandLibrary = commandLibrary
        self.commandHistory = commandHistory
        self.preferences = preferences
        self.zshRC = zshRC
        self.modifiedAt = modifiedAt
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        hosts = try container.decodeIfPresent([SavedHost].self, forKey: .hosts) ?? []
        commandLibrary = try container.decodeIfPresent([CommandSnippet].self, forKey: .commandLibrary) ?? []
        commandHistory = try container.decodeIfPresent([String].self, forKey: .commandHistory) ?? []
        preferences = try container.decodeIfPresent(AppPreferences.self, forKey: .preferences) ?? AppPreferences()
        zshRC = try container.decodeIfPresent(ZshRCDocument.self, forKey: .zshRC)
        modifiedAt = try container.decodeIfPresent(TimeInterval.self, forKey: .modifiedAt) ?? 0
    }
}

struct ZshRCDocument: Codable, Equatable {
    var content: String
    var contentHash: String
    var deviceID: String
    var deviceName: String
    var modifiedAt: TimeInterval
}

struct ZshRCConflict: Identifiable, Equatable {
    let id = UUID()
    var local: ZshRCDocument?
    var cloud: ZshRCDocument
}

struct TerminalInputRequest: Identifiable, Equatable {
    let id = UUID()
    var text: String
}

enum TerminalTheme: String, Codable, CaseIterable, Identifiable {
    case system = "System"
    case graphite = "Graphite"
    case light = "Light"

    var id: String { rawValue }

    var defaultThemeID: String {
        switch self {
        case .system: VelocityTerminalTheme.midnight.id
        case .graphite: VelocityTerminalTheme.graphite.id
        case .light: VelocityTerminalTheme.paper.id
        }
    }
}

struct VelocityTerminalTheme: Identifiable, Codable, Equatable, Hashable {
    var id: String
    var name: String
    var backgroundHex: String
    var foregroundHex: String
    var cursorHex: String
    var selectionHex: String
    var fontName: String
    var fontSize: Double
    var backgroundOpacity: Double
    var backgroundBlurEnabled: Bool
    var backgroundBlurIntensity: Double

    private enum CodingKeys: String, CodingKey {
        case id
        case name
        case backgroundHex
        case foregroundHex
        case cursorHex
        case selectionHex
        case fontName
        case fontSize
        case backgroundOpacity
        case backgroundBlurEnabled
        case backgroundBlurIntensity
    }

    init(
        id: String,
        name: String,
        backgroundHex: String,
        foregroundHex: String,
        cursorHex: String,
        selectionHex: String,
        fontName: String,
        fontSize: Double,
        backgroundOpacity: Double,
        backgroundBlurEnabled: Bool,
        backgroundBlurIntensity: Double
    ) {
        self.id = id
        self.name = name
        self.backgroundHex = backgroundHex
        self.foregroundHex = foregroundHex
        self.cursorHex = cursorHex
        self.selectionHex = selectionHex
        self.fontName = fontName
        self.fontSize = fontSize
        self.backgroundOpacity = backgroundOpacity
        self.backgroundBlurEnabled = backgroundBlurEnabled
        self.backgroundBlurIntensity = backgroundBlurIntensity
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        backgroundHex = try container.decode(String.self, forKey: .backgroundHex)
        foregroundHex = try container.decode(String.self, forKey: .foregroundHex)
        cursorHex = try container.decode(String.self, forKey: .cursorHex)
        selectionHex = try container.decode(String.self, forKey: .selectionHex)
        fontName = try container.decode(String.self, forKey: .fontName)
        fontSize = try container.decode(Double.self, forKey: .fontSize)
        backgroundOpacity = try container.decode(Double.self, forKey: .backgroundOpacity)
        backgroundBlurEnabled = try container.decodeIfPresent(Bool.self, forKey: .backgroundBlurEnabled) ?? false
        backgroundBlurIntensity = try container.decodeIfPresent(Double.self, forKey: .backgroundBlurIntensity) ?? 0.75
    }

    static let midnight = VelocityTerminalTheme(
        id: "midnight",
        name: "Midnight",
        backgroundHex: "#000000",
        foregroundHex: "#E8E8E8",
        cursorHex: "#00D4C8",
        selectionHex: "#284B63",
        fontName: "SFMono-Regular",
        fontSize: 13,
        backgroundOpacity: 0.82,
        backgroundBlurEnabled: true,
        backgroundBlurIntensity: 0.7
    )

    static let graphite = VelocityTerminalTheme(
        id: "graphite",
        name: "Velocity",
        backgroundHex: "#000015",
        foregroundHex: "#A5CBED",
        cursorHex: "#00BE8C",
        selectionHex: "#3A3A3C",
        fontName: "Menlo-Regular",
        fontSize: 12,
        backgroundOpacity: 0.85,
        backgroundBlurEnabled: true,
        backgroundBlurIntensity: 0.71
    )

    static let paper = VelocityTerminalTheme(
        id: "paper",
        name: "Paper",
        backgroundHex: "#F2F2F2",
        foregroundHex: "#1F1F1F",
        cursorHex: "#007AFF",
        selectionHex: "#B8D7FF",
        fontName: "SFMono-Regular",
        fontSize: 13,
        backgroundOpacity: 0.92,
        backgroundBlurEnabled: false,
        backgroundBlurIntensity: 0.45
    )

    static let defaults = [midnight, graphite, paper]
}
