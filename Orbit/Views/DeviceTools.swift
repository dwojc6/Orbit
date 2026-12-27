import SwiftUI
import HarborBridge

struct HostStatus {
    let system: String
    let flags: Set<String>
    var linux: Bool { system == "linux" }
    var managed: Bool { flags.contains("managed") }
    var installed: Bool { flags.contains("ready") }
    var screen: Bool { flags.contains("screen") }
    var apps: [RemoteApp] { RemoteApp.allCases.filter { flags.contains($0.id) } }

    init(_ data: Data) throws {
        let lines = String(decoding: data, as: UTF8.self).split(whereSeparator: \.isNewline).map(String.init)
        guard let start = lines.lastIndex(of: "orbit-device/1"), let end = lines.lastIndex(of: "orbit-device/end"),
              end > start + 1, ["linux","macOS","other"].contains(lines[start + 1])
        else { throw WorkspaceError.unavailable }
        system = lines[start + 1]
        flags = Set(lines[(start + 2)..<end])
    }
}

@MainActor @Observable
final class DeviceTools {
    private weak var connection: SSHConnection?
    private(set) var status: HostStatus?
    private(set) var port: UInt16
    private(set) var progress: String?
    var installing = false
    var message: String?
    var error: String?
    @ObservationIgnored private var task: Task<Void,Never>?
    var busy: Bool { installing || progress != nil }
    var canInstall: Bool { !busy && status?.linux == true && status?.flags.contains("apt") == true && status?.installed == false }

    init(connection: SSHConnection, port: UInt16) {
        self.connection = connection
        self.port = port
    }

    func refresh() { run(nil, text: "Checking services…") }
    func start() {
        guard status?.linux == true, status?.installed == true else { return }
        run(.start, text: "Starting desktop…")
    }
    func stop() {
        guard status?.managed == true else { return }
        run(.stop, text: "Stopping desktop…")
    }
    func launch(_ app: RemoteApp) {
        guard let status, status.apps.contains(app), status.system == "macOS" || status.linux && status.managed else { return }
        run(.launch(app, linux: status.linux), text: "Opening \(app.title)…")
    }

    private func run(_ operation: DeviceAction?, text: String) {
        guard !busy, let connection else { return }
        message = nil
        error = nil
        progress = text
        task = Task { [weak self] in
            guard let self else { return }
            defer { progress = nil; task = nil }
            do {
                if let operation {
                    _ = try await connection.run(.device(operation))
                    try Task.checkCancellation()
                    switch operation {
                    case .launch(let app, _): message = "Sent a request to open \(app.title)."; return
                    case .start: port = 5909
                    case .stop: try await Task.sleep(for: .milliseconds(500))
                    default: break
                    }
                }
                let reply = try await connection.run(.device(.check(port)))
                try Task.checkCancellation()
                let inventory = try HostStatus(reply)
                status = inventory
                if inventory.managed && !inventory.screen && port == 5909 {
                    message = "The desktop is starting. Refresh to check when it’s ready."
                }
            } catch is CancellationError { }
            catch { self.error = error.localizedDescription }
        }
    }

    func close() {
        task?.cancel()
        connection = nil
    }
}

struct DeviceToolsView: View {
    let session: Session
    @Bindable var tools: DeviceTools
    @State private var confirm: Decision?
    private enum Decision: String, Identifiable {
        case install = "Install TigerVNC and Xfce", screen = "Use private desktop", stop = "Stop desktop"
        var id: Self { self }
        var detail: String {
            switch self {
            case .install: "This installs packages through apt and creates a separate Xfce desktop. Approve sudo and choose a separate VNC password in the terminal. Keep Orbit open until setup finishes."
            case .screen: "Orbit will use VNC through SSH on port 5909. Changing the screen login or port clears the old screen password. Your SSH login stays saved."
            case .stop: "This closes applications on Orbit’s private display. Save your work first."
            }
        }
    }
    private var privateProfile: Bool {
        session.mac.screenLogin == .vnc && session.mac.screenPort == 5909 && session.mac.offersScreen
    }

    var body: some View {
        NavigationStack {
            List {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 12) {
                        DeviceIcon(model: session.mac.hardware, wallpaper: session.mac.cover).frame(width: 86, height: 66)
                        VStack(alignment: .leading, spacing: 6) {
                            Text(session.mac.name).font(.headline)
                            Label("\(session.username) · \(session.route?.rawValue ?? "")", systemImage: "lock.fill")
                                .font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                    Divider()
                    LabeledContent("SSH", value: "Connected").foregroundStyle(.primary, .green)
                    if let status = tools.status {
                        LabeledContent("Screen · \(String(tools.port))", value: status.screen ? "Responding" : (status.flags.contains("unchecked") || status.system == "other") ? "Unknown" : "No response")
                            .accessibilityIdentifier("screenStatus")
                    }
                    if let progress = tools.progress { ProgressView(progress) }
                    if tools.installing { ProgressView("Opening setup terminal…") }
                }.padding(.vertical, 6).listRowBackground(GallerySurface(radius: 24))
                LiveDeviceActivity(session: session)
                    .listRowBackground(GallerySurface(radius: 24))
                if let status = tools.status {
                    if status.linux {
                        Section {
                            if status.managed {
                                Label("Private desktop is running", systemImage: "display").foregroundStyle(.green)
                                if tools.port != 5909 || status.screen || status.flags.contains("unchecked") {
                                    Button("Open Private Desktop", systemImage: "display") {
                                        if privateProfile { session.switchTo(.desktop) } else { confirm = .screen }
                                    }.accessibilityIdentifier("openPrivate")
                                }
                                Button("Stop Desktop", role: .destructive) { confirm = .stop }
                            } else if status.installed {
                                Button("Start Private Desktop", systemImage: "play.fill", action: tools.start)
                                    .accessibilityIdentifier("startPrivate")
                            } else if status.flags.contains("apt") {
                                Button("Install TigerVNC and Xfce", systemImage: "arrow.down.circle") { confirm = .install }
                                    .accessibilityIdentifier("setupPrivate")
                            } else {
                                Text("Setup needs Debian or Ubuntu with apt and a regular account that can use sudo. You can also configure an existing VNC server in Edit Mac.")
                            }
                        } header: { Text("Linux desktop") } footer: {
                            Text("This separate desktop listens on localhost through SSH. It stays open after disconnecting. Start it again after a reboot.")
                        }.orbitFormRows()
                    } else if status.system == "macOS" && !status.screen {
                        Section {
                            Text("On this Mac, enable Screen Sharing in System Settings → General → Sharing and allow this account. Then refresh the check.")
                        } header: { Text("Screen Sharing") }
                        .orbitFormRows()
                    }
                    if !status.apps.isEmpty && (status.system == "macOS" || status.managed) {
                        Section {
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 81, maximum: 122), spacing: 10)], spacing: 14) {
                                ForEach(status.apps) { app in
                                    Button { tools.launch(app) } label: {
                                        VStack(spacing: 8) {
                                            app.icon
                                            Text(app.title).font(.caption.weight(.medium)).lineLimit(1)
                                                .minimumScaleFactor(0.75).foregroundStyle(.primary)
                                        }.frame(maxWidth: .infinity).contentShape(Rectangle())
                                    }.buttonStyle(OrbitPress()).accessibilityIdentifier("launch." + app.id)
                                }
                            }.padding(.vertical, 6)
                            .listRowBackground(GallerySurface(radius: 24))
                        } header: { Text("Launch Apps") } footer: {
                            Text(status.linux ? "Opens on the private desktop." : "Opens in the signed-in Mac desktop. The app may require a local confirmation.")
                        }
                    }
                }
                Section {
                    if session.mac.offersScreen && (tools.status?.managed != true || !privateProfile) {
                        Button("Screen Sharing", systemImage: "display") { session.switchTo(.desktop) }
                    }
                    Button("Open SSH", systemImage: "terminal") { session.switchTo(.terminal) }
                    Button("Browse Files", systemImage: "folder") { session.switchTo(.files) }
                    Button("SSH workspaces", systemImage: "rectangle.stack") { session.switchTo(.workspaces) }
                }.orbitFormRows()
            }
            .disabled(tools.busy)
            .safeAreaInset(edge: .bottom) {
                if let message = tools.message {
                    Text(message).font(.subheadline.weight(.medium))
                        .padding(.horizontal, 18).padding(.vertical, 12)
                        .orbitGlass(Capsule()).padding(.horizontal, 12).padding(.bottom, 8)
                        .task(id: message) {
                            do { try await Task.sleep(for: .seconds(5)) } catch { return }
                            if tools.message == message { tools.message = nil }
                        }
                }
            }
            .scrollContentBackground(.hidden)
            .background { OrbitBackdrop(quiet: true) }
            .navigationTitle("Device Tools").navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.hidden, for: .navigationBar)
            .modifier(PinnedToolbar())
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    DeviceBackButton(action: session.disconnect)
                        .accessibilityHint("Ends this Device Tools connection.")
                }.preferVerticalBar()
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Refresh services", systemImage: "arrow.clockwise", action: tools.refresh)
                        .labelStyle(.iconOnly).tint(.primary).disabled(tools.busy)
                }.preferVerticalBar()
            }
            .alert(item: $confirm) { action in
                let go = {
                    switch action {
                    case .install: session.startInstallation()
                    case .stop: tools.stop()
                    case .screen:
                        do {
                            try session.savePrivateDesktop(session.username)
                            session.switchTo(.desktop)
                        } catch { tools.error = error.localizedDescription }
                    }
                }
                return Alert(title: Text("\(action.rawValue) on \(session.mac.name)?"), message: Text(action.detail),
                             primaryButton: action == .stop ? .destructive(Text("Stop"), action: go) : .default(Text("Continue"), action: go),
                             secondaryButton: .cancel())
            }
            .problem($tools.error)
        }
        .tint(.action)
        .accessibilityAction(.escape, session.disconnect)
    }
}

private extension RemoteApp {
    @ViewBuilder var icon: some View {
        if let image = UIImage(named: "MacIcons/" + rawValue + ".png") {
            Image(uiImage: image).resizable().interpolation(.high).frame(width: 51, height: 51).scaleEffect(1.2)
        } else {
            Image(systemName: symbol).font(.title2).foregroundStyle(.white)
                .frame(width: 51,height: 51).background(tint.gradient,in: RoundedRectangle(cornerRadius: 13))
        }
    }

    var symbol: String {
        switch self {
        case .finder, .files: "folder.fill"
        case .safari, .firefox: "safari.fill"
        case .terminal, .console: "terminal"
        case .xcode: "hammer.fill"
        case .code: "chevron.left.forwardslash.chevron.right"
        case .tern: "bird.fill"
        case .editor: "doc.text.fill"
        }
    }
    var tint: Color {
        switch self {
        case .terminal, .console, .tern: .indigo
        case .firefox: .orange
        case .editor: .teal
        default: .blue
        }
    }
}
