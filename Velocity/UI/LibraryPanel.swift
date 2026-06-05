import SwiftUI

struct HostsPanel: View {
    @EnvironmentObject private var store: AppStore

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 10) {
                if store.hosts.isEmpty {
                    EmptyPanelState(title: "No hosts", systemImage: "server.rack")
                }

                ForEach($store.hosts) { $host in
                    HostEditorRow(host: $host)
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

    var body: some View {
        VStack(spacing: 10) {
            HStack {
                TextField("Name", text: $host.name)
                    .font(.headline)
                    .textFieldStyle(.plain)

                Spacer()

                IconButton(systemImage: "trash", role: .destructive) {
                    store.deleteHost(host)
                }
            }

            TextField("Host", text: $host.hostname)
                .textFieldStyle(.roundedBorder)

            HStack(spacing: 8) {
                TextField("User", text: $host.username)
                    .textFieldStyle(.roundedBorder)

                Stepper(":\(host.port)", value: $host.port, in: 1...65_535)
                    .labelsHidden()
                    .frame(width: 72)
                    .help("Port \(host.port)")
            }

            HStack {
                Button {
                    store.connect(to: host)
                } label: {
                    Label("Connect", systemImage: "bolt.horizontal.circle")
                }
                .buttonStyle(.bordered)

                Button {
                    store.addSnippet(command: host.sshCommand)
                } label: {
                    Image(systemName: "plus.square.on.square")
                }
                .buttonStyle(.borderless)
                .help("Save SSH Command")

                Spacer()
            }
        }
        .padding(12)
        .panelCard()
    }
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
