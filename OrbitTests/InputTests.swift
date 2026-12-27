import XCTest
import UIKit
import Network
import SwiftUI
import HarborBridge
import LocalAuthentication
import NIOSSH
import rootshellVNC
import CryptoKit
@testable import Orbit

extension OrbitTests {
    func testKeyboardBackingIgnoresAccessoryOnlyInsetsAfterRotation() {
        for inset: CGFloat in [0, 34, 44, 62, 78] {
            XCTAssertFalse(DockedKeyboardBackground.needsBacking(coveredHeight: inset))
        }
        for inset: CGFloat in [162, 216, 346] {
            XCTAssertTrue(DockedKeyboardBackground.needsBacking(coveredHeight: inset))
        }
    }

    func testShellPathIsDisplayOnly() {
        func path(_ value: String) -> String? { TerminalContext.displayPath(Array(value.utf8)[...]) }
        let console = Console(SSHConnection())
        defer { console.end() }
        let terminal = console.view
        XCTAssertFalse(terminal.isProcessTrusted(source: terminal.getTerminal()))
        XCTAssertNil(console.context.label(account: "demo"))
        terminal.feed(text: "\u{1b}]7;file://studio/Users/demo/Test%20Project\u{7}")
        XCTAssertEqual(console.context.label(account: "demo"), "~/Test Project")
        XCTAssertEqual(console.context.label(account: "dem"), "/Users/demo/Test Project")
        XCTAssertNil(terminal.getTerminal().hostCurrentDirectory)
        terminal.feed(text: "\u{1b}]7;file:///home/demo/\u{1b}\\")
        XCTAssertEqual(console.context.label(account: "demo"), "~")
        for invalid in ["file://studio/a%0Aline", "file://demo:pass@studio/p", "file:///a?b", "https://example.com/a",
                        "file:///a%E2%80%AEtxt", "file:///a%07b", "file:///" + String(repeating: "a", count: 4096)] {
            XCTAssertNil(path(invalid))
        }
        terminal.feed(text: "\u{1b}]7;invalid\u{7}")
        XCTAssertNil(console.context.directory)
    }

    func testSearchSelectsExistingTextWithoutChangingBuffer() {
        let console = Console(SSHConnection())
        defer { console.end() }
        let view = console.view
        view.feed(text: "before\r\nProjects\r\nafter\r\nProjects")
        let before = view.getTerminal().getBufferAsData()
        XCTAssertTrue(view.findNext("Projects"))
        XCTAssertTrue(view.findPrevious("projects"))
        XCTAssertFalse(view.findNext("not-found"))
        view.clearSearch()
        XCTAssertFalse(view.selectionActive)
        XCTAssertEqual(before, view.getTerminal().getBufferAsData())
    }

    func testTerminalUsesSystemKeyboardAndCursorMode() throws {
        let console = Console(SSHConnection())
        defer { console.end() }
        let input = console.view
        XCTAssertNil(input.inputView)
        XCTAssertEqual(input.keyboardType, .default)
        XCTAssertEqual(input.keyboardAppearance, .default)
        XCTAssertEqual(input.autocorrectionType, .no)
        XCTAssertEqual(input.smartQuotesType, .no)
        XCTAssertEqual(input.inlinePredictionType, .no)
        let bar = try XCTUnwrap(input.inputAccessoryView as? SessionKeyboard)
        for width: CGFloat in [320, 375, 390, 466, 834, 1024, 1366] {
            bar.frame.size.width = width
            bar.setNeedsLayout()
            bar.layoutIfNeeded()
            let visible = bar.subviews.compactMap { $0 as? UIButton }.filter { !$0.isHidden }
            XCTAssertTrue(visible.contains { $0.accessibilityIdentifier == "hideTerminalKeyboard" })
            XCTAssertTrue(visible.contains { $0.accessibilityIdentifier == "moreSessionKeys" })
            for button in visible {
                XCTAssertGreaterThanOrEqual(button.bounds.width, 43.9)
                XCTAssertGreaterThanOrEqual(button.bounds.height, 44)
                XCTAssertTrue(bar.bounds.contains(button.frame.insetBy(dx: 0.1, dy: 0.1)))
            }
        }
        XCTAssertEqual(SessionKeyboard.cursor("A", application: false, control: false, meta: false), "\u{1b}[A")
        XCTAssertEqual(SessionKeyboard.cursor("D", application: true, control: false, meta: false), "\u{1b}OD")
        XCTAssertEqual(SessionKeyboard.cursor("C", application: true, control: true, meta: false), "\u{1b}[1;5C")
        XCTAssertEqual(SessionKeyboard.cursor("B", application: false, control: false, meta: true), "\u{1b}[1;3B")
        XCTAssertEqual(SessionKeyboard.cursor("3~", application: true, control: false, meta: false), "\u{1b}[3~")
        XCTAssertEqual(SessionKeyboard.cursor("6~", application: true, control: true, meta: false), "\u{1b}[6;5~")
    }

    func testGestureDefaultsPersistenceAndIsolation() throws {
        let mini = Mac(name:"Mac mini", local:"mini.local")
        XCTAssertTrue(mini.macControls())
        let linux = Mac(name:"ZGX7", local:"demo.local",screenLogin:.vnc, platform:"Linux")
        XCTAssertFalse(linux.macControls())
        let conventional = Mac(local:"office.local",screenLogin:.vnc)
        XCTAssertFalse(conventional.macControls())
        XCTAssertTrue(conventional.macControls(appleServer:true))
        var settings = mini.options.input
        XCTAssertEqual(settings.action(for: .swipeUp,mac:true), .mission)
        XCTAssertEqual(settings.action(for: .swipeDown,mac:true), .apps)
        XCTAssertEqual(settings.action(for: .swipeLeft,mac:true), .rightSpace)
        XCTAssertEqual(settings.action(for: .swipeRight,mac:true), .leftSpace)
        XCTAssertEqual(settings.action(for: .pencilDoubleTap,mac:true), .secondary)
        XCTAssertEqual(settings.action(for: .pencilSqueeze,mac:true), .shortcuts)
        XCTAssertEqual(settings.gestures(mac:false).swipeLeft, .none)
        XCTAssertNil(ControlAction.spotlight.chord(mac:false))
        XCTAssertEqual(ControlAction.undo.chord(mac:false), [0xffe3,0x7a])
        XCTAssertEqual(ControlAction.undo.chord(mac:true), [0xffeb,0x7a])
        XCTAssertEqual(ControlAction.mission.chord(mac:true), [0xffe3,0xff52])
        settings.assign(.windows, to:.swipeDown)
        settings.assign(.off, to:.swipeRight)
        settings.assign(.undo, to:.pencilDoubleTap)
        settings.assign(.redo, to:.pencilSqueeze)
        settings.hold = 0.5
        settings.controlOption = false
        var mac = mini
        mac.options.input = settings
        XCTAssertEqual(try JSONDecoder().decode(Mac.self,from:JSONEncoder().encode(mac)).options.input,settings)
        XCTAssertEqual(settings.gestures(mac:true).swipeRight,.none)
        XCTAssertEqual(settings.gestures(mac:true).swipeDown,.host)
        XCTAssertEqual(settings.action(for:.swipeDown,mac:false),.off)
        XCTAssertEqual(mini.options.input,RemoteControls())
        mac.options.input.hold = 100
        XCTAssertThrowsError(try ProfileArchive.read(JSONEncoder().encode(ProfileArchive([mac])),existing:[]))
    }

    func testSwipeRecognizerCommitsOnlyOnce() {
        for (delta, expected) in [(CGPoint(x:0,y:-70),RemoteInputGesture.swipeUp),
                                (CGPoint(x:0,y:70),.swipeDown),(CGPoint(x:70,y:0),.swipeRight),
                                (CGPoint(x:-70,y:0),.swipeLeft)] {
            var tracker = RemoteSwipeRecognizer()
            XCTAssertNil(tracker.sample(translation:CGPoint(x:8,y:8)))
            XCTAssertEqual(tracker.sample(translation:delta),expected)
            XCTAssertNil(tracker.sample(translation:delta, endingVelocity:CGPoint(x:0,y:-650)))
            tracker.reset()
            XCTAssertNil(tracker.sample(translation:CGPoint(x:70,y:65)))
            XCTAssertEqual(tracker.sample(translation:CGPoint(x:0,y:-30),endingVelocity:CGPoint(x:0,y:-650)),.swipeUp)
        }
    }

    func testAppSwitcherKeyReleaseAndTimeout() async throws {
        let keys = RemoteKeys(switchTimeout: .milliseconds(80))
        var events = [Int]()
        let sink: RemoteKeys.Sink = { down, key in events.append((down ? 1 : -1) * Int(key)) }
        keys.begin(send:sink)
        keys.step(back:true)
        keys.step(back:false)
        keys.finish()
        keys.finish()
        XCTAssertEqual(events,[0xffeb,0xff09,-0xff09,0xffe1,0xff09,-0xff09,-0xffe1,0xff09,-0xff09,-0xffeb])
        events.removeAll()
        keys.begin(send:sink)
        try await Task.sleep(for:.milliseconds(160))
        XCTAssertFalse(keys.switching)
        XCTAssertEqual(events,[0xffeb,0xff09,-0xff09,0xff1b,-0xff1b,-0xffeb])
        events.removeAll()
        keys.press([0xffe3,0xff52],send:sink)
        keys.begin(send:sink)
        keys.finish(cancel:true)
        XCTAssertEqual(Array(events.prefix(4)),[0xffe3,0xff52,-0xff52,-0xffe3])
        XCTAssertEqual(events.last,-0xffeb)
        let session = Session(Launch(mac:Mac(local:"test.example"),service:.desktop))
        session.remoteKeys.begin(send:sink)
        session.close()
        XCTAssertFalse(session.remoteKeys.switching)
        XCTAssertEqual(events.last,-0xffeb)
    }
}
