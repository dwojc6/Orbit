import XCTest
import UIKit
import Network
import SwiftUI
import HarborBridge
import LocalAuthentication
import NIOCore
import NIOSSH
import NIOTransportServices
import RFBTransport
import rootshellVNC
import CryptoKit
@testable import Orbit

extension LoopbackTests {
    func testDisplayWakeOverExistingTunnel() async throws {
        try fixture()
        let model = Session(Launch(mac: mac, service: .desktop, only: .local))
        defer { model.close(); try? Vault.remove(model.mac.pinID) }
        try await beginScreen(model, screenPassword: password)
        try await until("No desktop") {
            model.desktopChanged()
            return model.phase == .connected
        }
        XCTAssertFalse(model.supportsDisplayWake, "Classic VNC should not expose the Mac display action")
        let connection = try XCTUnwrap(model.ssh)
        let confirmed = try await connection.wakeLockedDisplay(username: login, isCurrent: { model.ssh === connection })
        XCTAssertTrue(confirmed)
        XCTAssertEqual(model.phase, .connected)
        XCTAssertTrue(model.ssh === connection)
    }

    func testScreenFallbackAndBidirectionalInput() async throws {
        try fixture()
        let model = Session(Launch(mac: mac, service: .desktop))
        defer { model.close(); try? Vault.remove(model.mac.pinID) }
        try await beginScreen(model, screenPassword: password)
        try await until("No desktop") {
            model.desktopChanged()
            return model.phase == .connected
        }
        let client = try XCTUnwrap(model.desktop)
        XCTAssertEqual(model.route, .local)
        XCTAssertEqual(model.attempts, [.tailscale, .local])
        try await until("Missing screen image") { client.currentImage != nil }
        XCTAssertEqual(client.currentImage?.width, 640)
        let wide = ProcessInfo.processInfo.environment["ORBIT_FIXTURE_WIDE"] == "1"
        XCTAssertEqual(client.currentImage?.height, wide ? 360 : 400)
        let before = client.currentImage
        client.sendPointerEvent(buttonMask: 1, x: 25, y: 27)
        client.sendPointerEvent(buttonMask: 0, x: 25, y: 27)
        try await until("Click not reflected on desktop") { client.currentImage !== before }
        let clicked = client.currentImage
        client.sendKeyEvent(downFlag: true, key: 65)
        client.sendKeyEvent(downFlag: false, key: 65)
        try await until("Key not reflected on desktop") { client.currentImage !== clicked }
        client.sendKeyEvent(downFlag: true, key: 0xff1b)
        try await until("Connection did not recover after a dropped socket") {
            model.desktopChanged()
            return model.desktop !== client && model.phase == .connected
        }
    }

    func testKeychainOnlySavesAcceptedLogin() async throws {
        try fixture()
        let host = mac
        let id = host.passwordID(.desktop)
        defer { try? Vault.remove(id) }
        func status() -> OSStatus {
            let query: [String: Any] = [
                kSecClass as String: kSecClassGenericPassword, kSecAttrAccount as String: id,
                kSecReturnAttributes as String: true
            ]
            var result: CFTypeRef?
            return SecItemCopyMatching(query as CFDictionary, &result)
        }
        let model = Session(Launch(mac: host, service: .desktop, only: .local))
        defer { model.close(); try? Vault.remove(host.pinID) }
        try await beginScreen(model, screenPassword: "wrong", save: true)
        try await until("Bad login should be refused") {
            model.desktopChanged()
            if case .failed = model.phase { return true }
            return false
        }
        XCTAssertEqual(status(), errSecItemNotFound)
        XCTAssertEqual(model.diagnostics.steps[.local], .screen)
        XCTAssertTrue(model.diagnostics.failures.contains(.local))
        model.submit(username: "", password: password, remember: true)
        try await until("Valid login should connect") {
            model.desktopChanged()
            return model.phase == .connected
        }
        XCTAssertNil(model.notice)
        XCTAssertEqual(status(), errSecSuccess)
        try host.erasePasswords()
        XCTAssertEqual(status(), errSecItemNotFound)
    }

    func testFailedLoginStopsFallback() async throws {
        try fixture()
        var host = mac
        host.preferred = .local
        let model = Session(Launch(mac: host, service: .desktop))
        defer { model.close(); try? Vault.remove(host.pinID) }
        try await beginScreen(model, screenPassword: "wrong")
        try await until("Missing failure") {
            model.desktopChanged()
            if case .failed = model.phase { return true }
            return false
        }
        XCTAssertEqual(model.attempts, [.local])
    }
}

/// A slow reader must slow the server down instead of losing the connection.
final class ScreenTunnelTests: XCTestCase {
    func testSlowReaderDoesNotCloseTunnel() async throws {
        let total = 64 * 1024 * 1024
        let flood = Flood(total: total)
        let hostKey = NIOSSHPrivateKey(ed25519Key: Curve25519.Signing.PrivateKey())
        let server = try await NIOTSListenerBootstrap(group: NIOTSEventLoopGroup.singleton)
            .childChannelInitializer { channel in
                channel.eventLoop.makeCompletedFuture {
                    try channel.pipeline.syncOperations.addHandler(NIOSSHHandler(
                        role: .server(.init(hostKeys: [hostKey], userAuthDelegate: AcceptAll())),
                        allocator: channel.allocator
                    ) { child, _ in
                        child.eventLoop.makeCompletedFuture { try child.pipeline.syncOperations.addHandler(flood) }
                    })
                }
            }
            .bind(host: "127.0.0.1", port: 0).get()
        defer { server.close(promise: nil) }
        let port = try XCTUnwrap(server.localAddress?.port)
        let client = try await NIOTSConnectionBootstrap(group: NIOTSEventLoopGroup.singleton)
            .channelInitializer { channel in
                channel.eventLoop.makeCompletedFuture {
                    try channel.pipeline.syncOperations.addHandler(NIOSSHHandler(
                        role: .client(.init(userAuthDelegate: AcceptAll(), serverAuthDelegate: AcceptAll())),
                        allocator: channel.allocator, inboundChildChannelInitializer: nil))
                }
            }
            .connect(host: "127.0.0.1", port: port).get()
        defer { client.close(promise: nil) }

        let opened = client.eventLoop.makePromise(of: ScreenTunnel.self)
        client.eventLoop.execute {
            do {
                let ssh = try client.pipeline.syncOperations.handler(type: NIOSSHHandler.self)
                let ready = client.eventLoop.makePromise(of: Channel.self)
                ready.futureResult.whenFailure { opened.fail($0) }
                let origin = try SocketAddress(ipAddress: "127.0.0.1", port: 0)
                ssh.createChannel(ready, channelType: .directTCPIP(.init(
                    targetHost: "127.0.0.1", targetPort: 5900, originatorAddress: origin))) { channel, _ in
                    channel.eventLoop.makeCompletedFuture {
                        try channel.pipeline.syncOperations.addHandler(
                            ScreenChannel(channel: channel) { opened.succeed($0) })
                    }
                }
            } catch { opened.fail(error) }
        }
        let tunnel = try await opened.futureResult.get()
        let deadline = Task {
            try await Task.sleep(for: .seconds(60))
            await tunnel.close()
        }
        defer { deadline.cancel() }

        // Leave the data unread until the server stops making progress.
        var previous = -1
        var stalled = false
        for _ in 0..<60 {
            try await Task.sleep(for: .milliseconds(500))
            let sent = flood.sent
            if sent >= 4 * 1024 * 1024 && sent == previous {
                stalled = true
                break
            }
            previous = sent
        }
        XCTAssertTrue(stalled, "The server did not pause while the decoder was idle")
        XCTAssertLessThan(flood.sent, total, "The server was never slowed down")

        var received = 0
        while received < total {
            let bytes = try await tunnel.read(upTo: 256 * 1024)
            guard bytes.first == Flood.byte(at: received),
                  bytes.last == Flood.byte(at: received + bytes.count - 1) else {
                return XCTFail("Bytes were lost or reordered near \(received)")
            }
            received += bytes.count
        }
        XCTAssertEqual(received, total)
        await tunnel.close()
    }
}

private struct AcceptAll: NIOSSHClientUserAuthenticationDelegate, NIOSSHClientServerAuthenticationDelegate,
                          NIOSSHServerUserAuthenticationDelegate {
    var supportedAuthenticationMethods: NIOSSHAvailableUserAuthenticationMethods { .password }

    func requestReceived(request: NIOSSHUserAuthenticationRequest,
                         responsePromise: EventLoopPromise<NIOSSHUserAuthenticationOutcome>) {
        responsePromise.succeed(.success)
    }

    func validateHostKey(hostKey: NIOSSHPublicKey, validationCompletePromise: EventLoopPromise<Void>) {
        validationCompletePromise.succeed(())
    }

    func nextAuthenticationType(availableMethods: NIOSSHAvailableUserAuthenticationMethods,
                                nextChallengePromise: EventLoopPromise<NIOSSHUserAuthenticationOffer?>) {
        nextChallengePromise.succeed(.init(username: "demo", serviceName: "ssh-connection",
                                           offer: .password(.init(password: "demo"))))
    }
}

/// Sends a repeating pattern as fast as the SSH window allows.
private final class Flood: ChannelInboundHandler, @unchecked Sendable {
    typealias InboundIn = SSHChannelData
    private static let chunk = 32 * 1024
    private let total: Int
    private let lock = NSLock()
    private var count = 0
    var sent: Int { lock.withLock { count } }

    init(total: Int) { self.total = total }

    static func byte(at offset: Int) -> UInt8 { UInt8(offset % 251) }

    func channelActive(context: ChannelHandlerContext) { pump(context) }
    func channelWritabilityChanged(context: ChannelHandlerContext) { pump(context) }

    private func pump(_ context: ChannelHandlerContext) {
        while context.channel.isWritable {
            let start = sent
            guard start < total else { return }
            let bytes = ByteBuffer(bytes: (start..<start + Self.chunk).map(Self.byte))
            lock.withLock { count += Self.chunk }
            context.channel.writeAndFlush(SSHChannelData(type: .channel, data: .byteBuffer(bytes)), promise: nil)
        }
    }
}

final class DisplayWakeTests: XCTestCase {
    func testRequiresOneExplicitlyLockedConsoleForTheSameUser() throws {
        let id = UUID()
        let console: [String: Any] = [
            "CGSSessionUniqueSessionUUID": id.uuidString,
            "kCGSSessionUserNameKey": "demo",
            "kCGSSessionOnConsoleKey": true,
            "kCGSessionLoginDoneKey": true,
            "CGSSessionScreenIsLocked": true
        ]
        func check(_ users: [[String: Any]], username: String = "demo") throws -> UUID? {
            MacDisplayWake.lockedSession(in: try JSONSerialization.data(withJSONObject: users), username: username)
        }
        XCTAssertEqual(try check([console]), id)
        XCTAssertNil(try check([]))
        XCTAssertNil(try check([console, console]))
        XCTAssertNil(try check([console], username: "other"))
        XCTAssertNil(MacDisplayWake.lockedSession(in: Data("invalid".utf8), username: "demo"))
        for key in console.keys {
            var partial = console
            partial[key] = nil
            XCTAssertNil(try check([partial]), key)
        }
        for key in ["CGSSessionScreenIsLocked", "kCGSSessionOnConsoleKey", "kCGSessionLoginDoneKey"] {
            for value: Any in [false, 1, "true"] as [Any] {
                var uncertain = console
                uncertain[key] = value
                XCTAssertNil(try check([uncertain]), key)
            }
        }
    }

    @MainActor func testWakeIsBoundToOneLiveConsole() async throws {
        let id = UUID()
        func console(_ id: UUID) throws -> Data {
            try JSONSerialization.data(withJSONObject: [[
                "CGSSessionUniqueSessionUUID": id.uuidString, "kCGSSessionUserNameKey": "demo",
                "kCGSSessionOnConsoleKey": true, "kCGSessionLoginDoneKey": true,
                "CGSSessionScreenIsLocked": true
            ]])
        }
        let initial = try console(id)
        for final in [id, UUID()] {
            var requests: [String] = []
            let accepted = try await MacDisplayWake.request(username: "demo", isCurrent: { true }) { command in
                requests.append(try command.script())
                return requests.count == 1 ? initial : try console(final)
            }
            XCTAssertEqual(accepted, final == id)
            let check = try WorkspaceCommand.consoleUsers.script()
            XCTAssertEqual(requests, [check, "/usr/bin/caffeinate -u -t 1", check])
        }
        let wrongAccount = try await MacDisplayWake.request(username: "other", isCurrent: { true }) { command in
            guard case .consoleUsers = command else { XCTFail("Unexpected wake"); return Data() }
            return initial
        }
        XCTAssertFalse(wrongAccount)
        var active = true
        do {
            _ = try await MacDisplayWake.request(username: "demo", isCurrent: { active }) { command in
                guard case .consoleUsers = command else { XCTFail("Wake after disconnect"); return Data() }
                active = false
                return initial
            }
            XCTFail("Disconnected session was accepted")
        } catch is CancellationError {}
    }
}
