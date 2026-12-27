import Foundation
import Network
import NIOCore
import NIOSSH
import NIOTransportServices
import HarborBridge
import Observation

/// NIO delivers callbacks on the channel event loop.
@MainActor
final class SSHConnection {
    enum Event {
        case progress(ConnectionStep)
        case verify(String, EventLoopPromise<Void>)
        case authenticationFailed(String)
        case ready(Channel)
        case workspaceReady(Channel)
        case screen(ScreenTunnel)
        case bytes([UInt8])
        case failed(String)
        case ended
        case setupEnded(Int)
    }

    var receive: (Event) -> Void = { _ in }
    private var parent: Channel?
    private var shell: Channel?
    private var closed = false
    private var borrowed = false
    private var workspaceMode = false
    private var screenMode = false
    private var attachment: UUID?
    private var attachTimeout: Task<Void, Never>?
    private var pendingBytes: [UInt8] = []

    func connect(host: String, port: UInt16, login: Login, key: NIOSSHPrivateKey?, screenPort: UInt16? = nil, workspaces: Bool = false) {
        workspaceMode = workspaces
        screenMode = screenPort != nil
        let deliver: @Sendable (Event) -> Void = { [weak self] event in
            DispatchQueue.main.async {
                guard let self, !self.closed else {
                    if case .verify(_, let promise) = event { promise.fail(CancellationError()) }
                    return
                }
                if case .ready(let channel) = event { self.shell = channel }
                if case .workspaceReady(let channel) = event { self.parent = channel }
                self.receive(event)
            }
        }
        let options = NWProtocolTCP.Options()
        options.noDelay = true
        options.enableKeepalive = true
        options.keepaliveIdle = 12
        options.keepaliveCount = 3
        options.keepaliveInterval = 3
        let bootstrap = NIOTSConnectionBootstrap(group: .singleton)
            .tcpOptions(options)
            .connectTimeout(.seconds(8))
            .channelInitializer { channel in
                channel.eventLoop.makeCompletedFuture {
                    let auth = SSHLogin(login: login, key: key, send: deliver)
                    let ssh = NIOSSHHandler(
                        role: .client(.init(userAuthDelegate: auth, serverAuthDelegate: auth)),
                        allocator: channel.allocator,
                        inboundChildChannelInitializer: nil
                    )
                    let pipeline = channel.pipeline.syncOperations
                    try pipeline.addHandler(ssh)
                    try pipeline.addHandler(SSHEvents(send: deliver, screenPort: screenPort, workspaces: workspaces, auth: auth, port: port))
                }
            }
        bootstrap.connect(host: host, port: Int(port)).whenComplete { [weak self] result in
            DispatchQueue.main.async {
                guard let self, !self.closed else {
                    if case .success(let channel) = result { channel.close(promise: nil) }
                    return
                }
                switch result {
                case .success(let channel):
                    self.parent = channel
                    self.receive(.progress(.negotiation))
                case .failure(let error): deliver(.failed(SSHFailure.explain(error, port: port)))
                }
            }
        }
    }

    func workspaceChannel() throws -> (SSHConnection, Channel) {
        guard screenMode, !closed, let parent, parent.isActive else { throw WorkspaceError.unavailable }
        let child = SSHConnection()
        child.parent = parent
        child.borrowed = true
        child.workspaceMode = true
        return (child, parent)
    }

    func fileChannel() async throws -> SFTP {
        guard workspaceMode, !closed, let parent, parent.isActive else { throw WorkspaceError.unavailable }
        return try await SFTP.connect(parent)
    }

    func wakeLockedDisplay(username: String, isCurrent: () -> Bool) async throws -> Bool {
        guard screenMode, !closed, let parent, parent.isActive else { throw WorkspaceError.unavailable }
        return try await MacDisplayWake.request(username: username, isCurrent: {
            !self.closed && self.parent === parent && parent.isActive && isCurrent()
        }, execute: { try await WorkspaceExec.execute($0, over: parent) })
    }

    func focusTern() async throws {
        guard screenMode, !closed, let parent, parent.isActive else { throw WorkspaceError.unavailable }
        _ = try await WorkspaceExec.execute(.openTern, over: parent)
        try Task.checkCancellation()
        guard !closed, self.parent === parent else { throw CancellationError() }
    }

    func installTern() async throws {
        guard screenMode, !closed, let parent, parent.isActive else { throw WorkspaceError.unavailable }
        _ = try await WorkspaceExec.execute(.install(.tern), over: parent)
        try Task.checkCancellation()
        guard !closed, self.parent === parent else { throw CancellationError() }
    }

    func shortcutProfile() async throws -> ShortcutProfile {
        guard screenMode, !closed, let parent, parent.isActive else { return .standard }
        let result = try await WorkspaceExec.execute(.device(.frontApp), over: parent)
        return ShortcutProfile(rawValue: String(decoding: result, as: UTF8.self).trim) ?? .standard
    }

    func metrics() async throws -> MachineMetrics {
        guard !closed, let parent, parent.isActive else { throw WorkspaceError.unavailable }
        let values = try await WorkspaceExec.metrics(over: parent)
        try Task.checkCancellation()
        guard !closed, parent.isActive else { throw WorkspaceError.unavailable }
        return values
    }

    func run(_ command: WorkspaceCommand) async throws -> Data {
        guard workspaceMode, !closed, let parent, parent.isActive else { throw WorkspaceError.unavailable }
        let bytes = try await WorkspaceExec.execute(command, over: parent)
        try Task.checkCancellation()
        guard !closed, self.parent === parent else { throw CancellationError() }
        return bytes
    }

    /// Each interactive attachment uses its own channel.
    func attach(_ workspace: AgentWorkspace) throws { try interactive(workspace: workspace) }
    func installDesktop() throws { try interactive(workspace: nil) }

    private func interactive(workspace: AgentWorkspace?) throws {
        guard workspaceMode, !closed, let parent, parent.isActive else { throw WorkspaceError.unavailable }
        detach()
        let token = UUID()
        attachment = token
        let deliver: @Sendable (Event) -> Void = { [weak self] event in
            DispatchQueue.main.async {
                guard let self, !self.closed, self.attachment == token else {
                    if case .ready(let channel) = event { channel.close(promise: nil) }
                    return
                }
                switch event {
                case .ready(let channel):
                    self.attachTimeout?.cancel()
                    self.shell = channel
                    self.receive(event)
                    if !self.pendingBytes.isEmpty { self.receive(.bytes(self.pendingBytes)); self.pendingBytes = [] }
                case .bytes(let bytes) where self.shell == nil:
                    guard self.pendingBytes.count + bytes.count <= 262144 else {
                        self.detach()
                        self.receive(.ended)
                        return
                    }
                    self.pendingBytes += bytes
                case .setupEnded:
                    self.detach()
                    self.receive(event)
                case .ended, .authenticationFailed:
                    self.detach()
                    self.receive(.ended)
                case .failed:
                    self.detach()
                    self.receive(event)
                default: self.receive(event)
                }
            }
        }
        attachTimeout = Task {
            try? await Task.sleep(for: .seconds(12))
            if !Task.isCancelled { deliver(.ended) }
        }
        parent.eventLoop.execute {
            do {
                let ssh = try parent.pipeline.syncOperations.handler(type: NIOSSHHandler.self)
                let ready = parent.eventLoop.makePromise(of: Channel.self)
                ready.futureResult.whenFailure { _ in deliver(.ended) }
                ssh.createChannel(ready, channelType: .session) { channel, _ in
                    channel.eventLoop.makeCompletedFuture {
                        try channel.pipeline.syncOperations.addHandler(ShellHandler(send: deliver, workspace: workspace, setup: workspace == nil))
                    }
                }
            } catch { deliver(.ended) }
        }
    }

    func detach() {
        attachment = nil
        attachTimeout?.cancel()
        attachTimeout = nil
        pendingBytes = []
        shell?.close(promise: nil)
        shell = nil
    }

    func write(_ bytes: [UInt8]) {
        guard let shell else { return }
        let data = SSHChannelData(type: .channel, data: .byteBuffer(ByteBuffer(bytes: bytes)))
        shell.writeAndFlush(data, promise: nil)
    }

    func resize(cols: Int, rows: Int) {
        guard cols > 0, rows > 0 else { return }
        shell?.triggerUserOutboundEvent(SSHChannelRequestEvent.WindowChangeRequest(
            terminalCharacterWidth: cols, terminalRowHeight: rows,
            terminalPixelWidth: 0, terminalPixelHeight: 0
        ), promise: nil)
    }

    func close() {
        closed = true
        detach()
        if !borrowed { parent?.close(promise: nil) }
        shell = nil
        parent = nil
    }
}

enum MacDisplayWake {
    private struct Console: Decodable {
        let CGSSessionUniqueSessionUUID: UUID
        let kCGSSessionUserNameKey: String
        let kCGSSessionOnConsoleKey: Bool
        let kCGSessionLoginDoneKey: Bool
        let CGSSessionScreenIsLocked: Bool
    }

    static func lockedSession(in data: Data, username: String) -> UUID? {
        guard !username.isEmpty, let users = try? JSONDecoder().decode([Console].self, from: data),
              users.count == 1, let user = users.first, user.kCGSSessionUserNameKey == username,
              user.kCGSSessionOnConsoleKey, user.kCGSessionLoginDoneKey,
              user.CGSSessionScreenIsLocked else { return nil }
        return user.CGSSessionUniqueSessionUUID
    }

    @MainActor static func request(username: String, isCurrent: () -> Bool,
                                   execute: (WorkspaceCommand) async throws -> Data) async throws -> Bool {
        func check() throws {
            guard !Task.isCancelled, isCurrent() else { throw CancellationError() }
        }
        func currentConsole() async throws -> UUID? {
            try check()
            let start = ContinuousClock.now
            let data = try await execute(.consoleUsers)
            try check()
            guard start.duration(to: .now) < .seconds(1) else { return nil }
            return lockedSession(in: data, username: username)
        }
        guard let session = try await currentConsole() else { return false }
        try check()
        _ = try await execute(.wakeDisplay)
        return try await currentConsole() == session
    }
}
