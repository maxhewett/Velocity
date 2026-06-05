import SwiftUI

struct HostsPanel: View {
    @EnvironmentObject private var store: AppStore

    var body: some View {
        ScrollView {
            VStack(spacing: 10) {
                if store.hosts.isEmpty {
                    EmptyPanelState(title: "No hosts", systemImage: "server.rack")
                }

                ForEach(store.hosts) { host in
                    if let binding = store.binding(for: host) {
                        HostEditorRow(host: binding)
                    }
                }
            }
            .padding(14)
        }
    }
}

struct CommandLibraryPanel: View {
    @EnvironmentObject private var store: AppStore

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 10) {
                if store.commandLibrary.isEmpty {
                    EmptyPanelState(title: "No commands", systemImage: "text.badge.plus")
                }

                ForEach($store.commandLibrary) { $snippet in
                    CommandEditorRow(snippet: $snippet)
                }
            }
            .padding(14)
        }
    }
}

struct HistoryPanel: View {
    @EnvironmentObject private var store: AppStore
    @State private var query = ""

    private var filteredHistory: [String] {
        let items = Array(store.commandHistory.reversed())
        let normalized = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !normalized.isEmpty else { return items }
        return items.filter { $0.lowercased().contains(normalized) }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)

                TextField("Search history", text: $query)
                    .textFieldStyle(.plain)
            }
            .padding(.horizontal, 12)
            .frame(height: 34)
            .padding(.horizontal, 14)
            .background(Color.white.opacity(0.07))
            .clipShape(RoundedRectangle(cornerRadius: 7))
            .padding(.horizontal, 14)
            .padding(.bottom, 10)

            HStack(spacing: 10) {
                Text("Command")
                    .frame(maxWidth: .infinity, alignment: .leading)

                Text("Actions")
                    .frame(width: 68, alignment: .trailing)
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 14)
            .padding(.bottom, 6)

            ScrollView {
                LazyVStack(spacing: 0) {
                    if filteredHistory.isEmpty {
                        EmptyPanelState(title: "No history", systemImage: "clock.arrow.circlepath")
                    }

                    ForEach(filteredHistory, id: \.self) { command in
                        HistoryRow(command: command)
                            .contextMenu {
                                Button("Run") {
                                    store.runCommand(command)
                                }

                                Button("Delete", role: .destructive) {
                                    store.deleteHistoryCommand(command)
                                }
                            }

                        Divider()
                            .opacity(0.35)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 14)
            }
        }
    }
}

private struct HistoryRow: View {
    @EnvironmentObject private var store: AppStore
    let command: String

    var body: some View {
        HStack(spacing: 10) {
            Text(command)
                .font(.system(.body, design: .monospaced))
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .leading)

            Button(role: .destructive) {
                store.deleteHistoryCommand(command)
            } label: {
                Image(systemName: "trash")
                    .font(.system(size: 12, weight: .semibold))
                    .frame(width: 28, height: 28)
            }
            .buttonStyle(.plain)
            .help("Delete")

            Button {
                store.runCommand(command)
            } label: {
                Image(systemName: "play")
                    .font(.system(size: 12, weight: .semibold))
                    .frame(width: 28, height: 28)
            }
            .buttonStyle(.plain)
            .help("Run")
        }
        .padding(.horizontal, 10)
        .frame(height: 36)
        .background(Color.white.opacity(0.035))
        .contentShape(Rectangle())
    }
}

private struct HostEditorRow: View {
    @EnvironmentObject private var store: AppStore
    @Binding var host: SavedHost
    @State private var isPasswordVisible = false

    var body: some View {
        VStack(spacing: 10) {
            HStack {
                TextField("Name", text: $host.name)
                    .font(.headline)
                    .textFieldStyle(.roundedBorder)

                Spacer()

                IconButton(systemImage: "trash", role: .destructive) {
                    store.deleteHost(host)
                }
            }

            TextField("Host", text: $host.hostname)
                .textFieldStyle(.roundedBorder)

            if host.usesKeyAuthentication {
                TextField("Port", value: $host.port, formatter: Self.portFormatter)
                    .textFieldStyle(.roundedBorder)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .help("SSH port")

                HStack(spacing: 8) {
                    Label(host.publicKey.isEmpty ? "Key generation failed" : "Generated SSH key", systemImage: host.publicKey.isEmpty ? "exclamationmark.triangle" : "key.horizontal")
                        .font(.caption)
                        .foregroundStyle(host.publicKey.isEmpty ? Color.orange : Color.secondary)

                    Spacer()

                    if !host.publicKey.isEmpty {
                        Button {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(host.publicKey, forType: .string)
                        } label: {
                            Image(systemName: "doc.on.doc")
                                .font(.system(size: 12, weight: .semibold))
                                .frame(width: 28, height: 28)
                        }
                        .buttonStyle(.plain)
                        .help("Copy public key")
                    }
                }
            } else {
                HStack(spacing: 8) {
                    TextField("User", text: $host.username)
                        .textFieldStyle(.roundedBorder)

                    TextField("Port", value: $host.port, formatter: Self.portFormatter)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 72)
                        .help("SSH port")

                    Button("22") {
                        host.port = 22
                    }
                    .buttonStyle(.borderless)
                    .help("Use default SSH port")
                }

                HStack(spacing: 8) {
                    Group {
                        if isPasswordVisible {
                            TextField("Password", text: $host.password)
                        } else {
                            SecureField("Password", text: $host.password)
                        }
                    }
                    .textFieldStyle(.roundedBorder)

                    Button {
                        isPasswordVisible.toggle()
                    } label: {
                        Image(systemName: isPasswordVisible ? "eye.slash" : "eye")
                            .font(.system(size: 12, weight: .semibold))
                            .frame(width: 28, height: 28)
                    }
                    .buttonStyle(.plain)
                    .help(isPasswordVisible ? "Hide Password" : "Show Password")
                }
            }

            if !host.isValidForConnection {
                Label("Enter a hostname and port before connecting.", systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            Text(host.displaySubtitle)
                .font(.caption.monospaced())
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .leading)

            HStack {
                Button {
                    store.connect(to: host)
                } label: {
                    Label("Connect", systemImage: "bolt.horizontal.circle")
                }
                .buttonStyle(.bordered)
                .disabled(!host.isValidForConnection)

                Button {
                    store.addSnippet(command: host.sshCommand)
                } label: {
                    Image(systemName: "plus.square.on.square")
                }
                .buttonStyle(.borderless)
                .help("Save SSH Command")
                .disabled(!host.isValidForConnection)

                Spacer()
            }
        }
        .padding(12)
        .panelCard()
    }

    private static let portFormatter: NumberFormatter = {
        let formatter = NumberFormatter()
        formatter.minimum = 1
        formatter.maximum = 65_535
        formatter.allowsFloats = false
        formatter.usesGroupingSeparator = false
        return formatter
    }()
}

private struct CommandEditorRow: View {
    @EnvironmentObject private var store: AppStore
    @Binding var snippet: CommandSnippet

    var body: some View {
        VStack(spacing: 10) {
            HStack {
                TextField("Title", text: $snippet.title)
                    .font(.headline)
                    .textFieldStyle(.plain)

                Spacer()

                IconButton(systemImage: "trash", role: .destructive) {
                    store.deleteSnippet(snippet)
                }
            }

            TextField("Command", text: $snippet.command, axis: .vertical)
                .font(.system(.body, design: .monospaced))
                .textFieldStyle(.roundedBorder)

            TextField("Shortname", text: shortNameBinding)
                .textFieldStyle(.roundedBorder)
                .font(.system(.body, design: .monospaced))

            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Label("Variables", systemImage: "curlybraces")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)

                    Spacer()

                    Menu {
                        ForEach(CommandVariablePreset.common) { preset in
                            Button(preset.name) {
                                addVariable(preset)
                            }
                        }
                    } label: {
                        Image(systemName: "plus")
                            .font(.system(size: 12, weight: .semibold))
                            .frame(width: 24, height: 24)
                    }
                    .menuStyle(.borderlessButton)
                    .help("Add Variable")
                }

                if snippet.variables.isEmpty {
                    Text("Use {{name}} in the command to request input before running.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach($snippet.variables) { $variable in
                        CommandVariableRow(variable: $variable) {
                            snippet.variables.removeAll { $0.id == variable.id }
                        }
                    }
                }
            }
            .padding(10)
            .background(Color.white.opacity(0.05))
            .clipShape(RoundedRectangle(cornerRadius: 7))

            HStack {
                Button {
                    store.runSnippet(snippet)
                } label: {
                    Label("Run", systemImage: "play")
                }
                .buttonStyle(.bordered)
                .disabled(snippet.command.isEmpty)

                Text("/command \(snippet.shortName)")
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)

                Spacer()
            }
        }
        .padding(12)
        .panelCard()
    }

    private var shortNameBinding: Binding<String> {
        Binding(
            get: { snippet.shortName },
            set: { snippet.shortName = CommandSnippet.makeShortName(from: $0) }
        )
    }

    private func addVariable(_ preset: CommandVariablePreset) {
        if !snippet.variables.contains(where: { $0.name == preset.name }) {
            snippet.variables.append(CommandVariable(name: preset.name, options: preset.options))
        }

        let placeholder = "{{\(preset.name)}}"
        if !snippet.command.contains(placeholder) {
            snippet.command += snippet.command.isEmpty ? placeholder : " \(placeholder)"
        }
    }
}

private struct CommandVariableRow: View {
    @Binding var variable: CommandVariable
    let delete: () -> Void

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 8) {
                TextField("Name", text: variableNameBinding)
                    .textFieldStyle(.roundedBorder)
                    .font(.caption.monospaced())

                TextField("Default", text: $variable.defaultValue)
                    .textFieldStyle(.roundedBorder)
                    .font(.caption)

                IconButton(systemImage: "trash", role: .destructive, action: delete)
            }

            TextField("Options, comma separated", text: optionsBinding)
                .textFieldStyle(.roundedBorder)
                .font(.caption)
        }
    }

    private var variableNameBinding: Binding<String> {
        Binding(
            get: { variable.name },
            set: { value in
                variable.name = CommandSnippet.makeShortName(from: value)
            }
        )
    }

    private var optionsBinding: Binding<String> {
        Binding(
            get: { variable.options.joined(separator: ", ") },
            set: { value in
                variable.options = value
                    .split(separator: ",")
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }
            }
        )
    }
}

struct CommandVariablePromptView: View {
    @EnvironmentObject private var store: AppStore
    @State private var prompt: CommandVariablePrompt

    init(prompt: CommandVariablePrompt) {
        _prompt = State(initialValue: prompt)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Label(prompt.snippetTitle, systemImage: "curlybraces")
                    .font(.headline)

                Spacer()
            }

            VStack(spacing: 10) {
                ForEach(prompt.variables) { variable in
                    HStack(spacing: 10) {
                        Text(variable.name)
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                            .frame(width: 92, alignment: .leading)

                        if variable.options.isEmpty {
                            TextField("Value", text: valueBinding(for: variable))
                                .textFieldStyle(.roundedBorder)
                        } else {
                            Picker("", selection: valueBinding(for: variable)) {
                                ForEach(variable.options, id: \.self) { option in
                                    Text(option).tag(option)
                                }
                            }
                            .labelsHidden()
                            .pickerStyle(.menu)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
            }

            Text(prompt.command)
                .font(.caption.monospaced())
                .foregroundStyle(.secondary)
                .lineLimit(3)
                .truncationMode(.middle)

            HStack {
                Spacer()

                Button("Cancel") {
                    store.cancelVariablePrompt()
                }

                Button("Run") {
                    store.runVariablePrompt(prompt)
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 430)
    }

    private func valueBinding(for variable: CommandVariable) -> Binding<String> {
        Binding(
            get: { prompt.values[variable.id] ?? variable.defaultValue },
            set: { prompt.values[variable.id] = $0 }
        )
    }
}

private struct CommandVariablePreset: Identifiable {
    let name: String
    let options: [String]
    var id: String { name }

    static let common = [
        CommandVariablePreset(name: "environment", options: ["dev", "staging", "prod"]),
        CommandVariablePreset(name: "region", options: ["us-east-1", "us-west-2", "eu-west-1", "ap-southeast-2"]),
        CommandVariablePreset(name: "branch", options: []),
        CommandVariablePreset(name: "service", options: []),
        CommandVariablePreset(name: "host", options: []),
        CommandVariablePreset(name: "namespace", options: ["default", "kube-system"]),
        CommandVariablePreset(name: "profile", options: []),
        CommandVariablePreset(name: "path", options: [])
    ]
}

private struct EmptyPanelState: View {
    let title: String
    let systemImage: String

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: systemImage)
                .font(.title2)
                .foregroundStyle(.secondary)

            Text(title)
                .font(.headline)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 36)
        .panelCard()
    }
}

private struct IconButton: View {
    let systemImage: String
    let role: ButtonRole?
    let action: () -> Void

    var body: some View {
        Button(role: role, action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 12, weight: .semibold))
                .frame(width: 26, height: 26)
        }
        .buttonStyle(.plain)
    }
}

private extension View {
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
