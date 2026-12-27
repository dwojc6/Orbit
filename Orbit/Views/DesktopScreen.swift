import SwiftUI
import LocalAuthentication
import rootshellVNC

struct DesktopScreen: View {
    let model: Session
    let client: VNCSession
    let close: () -> Void
    @State var keyboard = VNCKeyboardCapture()
    @State var controls = VNCDesktopControls()
    @AppStorage("trackpad") var trackpad = true
    @AppStorage(DesktopSizing.startKey) private var startingSize = DesktopSizing.fit
    @State private var sessionSize: DesktopSizing?
    var sizing: DesktopSizing { sessionSize ?? startingSize }
    @State var zoomReset: UInt = 0

    @State private var showInspector = false
    @State var edits = false
    @State var preference = ShortcutProfile.auto
    @State var detected = ShortcutProfile.standard
    @State private var showControls = false
    @State private var showSessions = false
    @State var padOnly = false
    @State var wakingDisplay = false
    @State private var restorePointer: RemotePointerMode = .trackpad
    @State private var feedback: String?
    @State private var feedbackID = 0
    var input: RemoteControls { model.options.input }
    private var detectedMac: Bool { model.mac.macControls(appleServer: client.serverUsesAppleModifierConvention) }
    var macControls: Bool { input.macOverride ?? detectedMac }
    private var live: Bool {
        model.phase == .connected && model.desktop === client && !model.observing && !model.requiresUnlock &&
        !model.suspended && scene == .active && !showInspector && !showControls && !showSessions
    }
    private var inputBinding: Binding<RemoteControls> {
        Binding(get: { model.options.input }, set: { settings in
            var options = model.options
            options.input = settings
            model.apply(options)
        })
    }
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.scenePhase) private var scene

    var body: some View {
        Group {
            if model.observing {
                ObserveScreen(client: client, model: model, inspector: { showInspector = true }, close: close,
                              zoomReset: zoomReset, sizing: sizing)
            } else {
                controlSurface
            }
        }
        .background(Color.black.ignoresSafeArea())
        .statusBarHidden(true)
        .persistentSystemOverlays(.hidden)
        .sheet(isPresented: $showInspector) {
            ScreenInspector(model: model, client: client,
                            sizing: Binding(get: { sizing }, set: { setSizing($0) }),
                            resetZoom: { zoomReset &+= 1 },
                            showFiles: { controls.toggleFileTransfers() },
                            showCurtain: { controls.requestCurtainPrompt() })
                .privateWhileInactive()
        }
        .sheet(isPresented: $showSessions, onDismiss: { if live { keyboard.capture() } }) {
            SessionPicker(model: model).privateWhileInactive()
        }
        .sheet(isPresented: $showControls) {
            NavigationStack {
                GestureControlsView(input: inputBinding, detectedMac: detectedMac).toolbar { CloseButton() }
            }.privateWhileInactive()
        }
        .onChange(of: scene) {
            if scene != .active { model.remoteKeys.finish(cancel: true) }
            if scene == .background {
                wakingDisplay = false
                keyboard.supplementalModifiers = []
                keyboard.softwareKeyboardRequested = false
                showInspector = false; showControls = false; showSessions = false; edits = false
            }
        }
        .onDisappear { model.remoteKeys.finish(cancel: true) }
        .task(id: wakingDisplay) {
            guard wakingDisplay else { return }
            defer { wakingDisplay = false }
            await wakeDisplay()
        }
        .onChange(of: model.project.tab, initial: true) { previous, current in
            if current != nil {
                edits = false
                keyboard.softwareKeyboardRequested = false
                keyboard.release()
                if padOnly { setPad(false) }
            } else if previous != nil && live { keyboard.capture() }
        }
        .onChange(of: showControls) {
            if !showControls && live { keyboard.capture() }
        }
        .onChange(of: model.remoteKeys.switching) { _, switching in
            if !switching && live { keyboard.capture() }
        }
        .onChange(of: input.controlOption ?? macControls, initial: true) { _, value in
            keyboard.controlOptionAsCommand = value
        }
        .task(id: edits && preference == .auto) { if edits { await detectProfile() } }
        .task(id: keyboard.softwareKeyboardRequested) {
            if keyboard.softwareKeyboardRequested { await detectProfile() }
        }
        .onChange(of: activeProfile) {
            if keyboard.softwareKeyboardRequested {
                keyboard.inputViews = .init(accessory: SessionKeyboard.desktop(capture: keyboard, client: client,
                    mac: macControls, profile: activeProfile))
            }
        }
        .onChange(of: keyboard.controlOptionAsCommand) { _, enabled in
            if live && enabled != (input.controlOption ?? macControls) {
                inputBinding.wrappedValue.controlOption = enabled
            }
        }
        .onChange(of: controls.pointerMode) { _, mode in
            if padOnly && mode != .trackpad { padOnly = false }
        }
        .onChange(of: showInspector) {
            if !showInspector && !model.observing { keyboard.capture() }
        }
        .onChange(of: model.observing) {
            if model.observing {
                wakingDisplay = false
                padOnly = false
                edits = false
                keyboard.softwareKeyboardRequested = false
                keyboard.inputViews = .packageDefault
                keyboard.release()
            } else { keyboard.capture() }
        }
    }

    private func wakeDisplay() async {
        guard let connection = model.ssh else { return }
        func current() -> Bool {
            !Task.isCancelled && live && model.supportsDisplayWake && model.ssh === connection &&
                client.connectionState.isConnected && !client.configuration.enableProtocolTrace
        }
        guard current() else { return }
        let context = LAContext()
        defer { context.invalidate() }
        do {
            let reason = "Wake the locked display on \(model.mac.name)"
            guard try await context.evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics,
                                                   localizedReason: reason), current() else { return }
            let confirmed = try await connection.wakeLockedDisplay(username: model.username, isCurrent: current)
            guard current() else { return }
            model.notice = confirmed
                ? "Display wake requested. Check the Mac’s login screen and sign in manually."
                : "Couldn’t confirm the same locked Mac account. Check the screen before continuing."
        } catch is CancellationError {
            return
        } catch {
            if current() { model.notice = "Couldn’t verify the display wake request. Check the Mac’s screen." }
        }
    }

    private var controlSurface: some View {
        ZStack(alignment: .top) {
            interactive
                .allowsHitTesting(!model.remoteKeys.switching)
                .accessibilityHidden(model.remoteKeys.switching)
            if model.remoteKeys.switching {
                AppSwitcherOverlay(keys: model.remoteKeys)
                    .transition(.opacity)
            } else {
                VStack(spacing: 8) {
                    if padOnly {
                        Button("Show Screen", systemImage: "display") { setPad(false) }
                            .font(.subheadline.weight(.semibold)).padding(.horizontal, 18)
                            .frame(minHeight: 44).orbitGlass(Capsule(), interactive: true)
                            .accessibilityIdentifier("showDesktop")
                    }
                    if edits && !keyboard.softwareKeyboardRequested {
                        HStack(spacing: 9) {
                            if macControls || input.up != nil || input.down != nil || input.left != nil || input.right != nil {
                                HStack(spacing: 9) {
                                    Image(systemName: "arrow.up.and.down.and.arrow.left.and.right")
                                    Text("Swipe here")
                                }
                                .font(.subheadline.weight(.semibold)).frame(width: 158,height: 53)
                                .orbitGlass(Capsule())
                                .overlay { PracticeInput { direction in _ = gesture(direction) } }
                                .accessibilityElement(children: .ignore)
                                .accessibilityLabel("One-finger shortcuts").accessibilityIdentifier("thumbPad")
                            }
                            if !model.openSessions().isEmpty {
                                Button { perform(.sessions) } label: {
                                    Image(systemName: "rectangle.on.rectangle").font(.headline)
                                        .frame(width: 53, height: 53).orbitGlass(Circle(),interactive: true)
                                }.accessibilityLabel("Switch Sessions").accessibilityIdentifier("sessionPicker")
                            }
                        }
                    }
                    if let feedback {
                        Text(feedback).font(.subheadline.weight(.medium))
                            .padding(.horizontal, 16).padding(.vertical, 10)
                            .orbitGlass(Capsule()).allowsHitTesting(false)
                            .transition(.opacity).accessibilityIdentifier("controlFeedback")
                    }
                }
                .padding(.top, 40)
            }
        }
        .foregroundStyle(.white)
        .animation(reduced ? nil : .smooth(duration: 0.2), value: model.remoteKeys.switching)
        .animation(reduced ? nil : .smooth(duration: 0.2), value: feedback)
        .task(id: feedbackID) {
            guard feedback != nil else { return }
            do { try await Task.sleep(for: .milliseconds(900)) } catch { return }
            feedback = nil
        }
    }

    private func announce(_ title: String) {
        guard input.showFeedback else { return }
        feedback = title
        feedbackID += 1
    }

    func gesture(_ gesture: RemoteInputGesture) -> Bool {
        guard live, !model.remoteKeys.switching else { return true }
        let action = input.action(for: gesture, mac: macControls)
        if action == .secondary { return false }
        perform(action)
        return true
    }

    func setPad(_ enabled: Bool) {
        guard enabled != padOnly else { return }
        edits = false
        if enabled {
            restorePointer = controls.pointerMode
            controls.setPointerMode(.trackpad)
        } else { controls.setPointerMode(restorePointer) }
        padOnly = enabled
    }

    func setSizing(_ mode: DesktopSizing) {
        if padOnly { setPad(false) }
        sessionSize = mode
        zoomReset &+= 1
    }

    func perform(_ action: ControlAction) {
        guard live, !model.remoteKeys.switching, macControls || !action.macOnly else { return }
        let send: RemoteKeys.Sink = { [weak client] down, key in client?.sendKeyEvent(downFlag: down, key: key) }
        if let chord = action.chord(mac: macControls) {
            keyboard.noteExternalInput()
            model.remoteKeys.press(chord, send: send)
            announce(action.title)
            return
        }
        switch action {
        case .apps:
            if padOnly { setPad(false) }
            feedback = nil
            edits = false
            keyboard.noteExternalInput()
            keyboard.softwareKeyboardRequested = false
            keyboard.release()
            model.remoteKeys.begin(send: send)
        case .sessions:
            edits = false
            keyboard.softwareKeyboardRequested = false
            keyboard.release()
            showSessions = true
        case .keyboard:
            keyboard.capture()
            keyboard.softwareKeyboardRequested.toggle()
        case .pointer:
            if padOnly { setPad(false) }
            else { controls.setPointerMode(controls.pointerMode == .trackpad ? .direct : .trackpad) }
        case .pad: setPad(!padOnly)
        case .shortcuts:
            withAnimation(reduced ? nil : .spring(duration: 0.31, bounce: 0.10)) { edits.toggle() }
        case .fit:
            let mode: DesktopSizing = sizing == .fit ? .fill : .fit
            setSizing(mode)
            announce(mode.label)
        default: break
        }
    }

    func configureControls() {
        edits = false
        keyboard.softwareKeyboardRequested = false
        keyboard.release()
        showControls = true
    }

    func inspect() {
        if padOnly { setPad(false) }
        edits = false
        keyboard.softwareKeyboardRequested = false
        keyboard.release()
        showInspector = true
    }

    func icon(_ symbol: String, _ width: CGFloat) -> some View {
        Image(systemName: symbol).font(.system(size: 18, weight: .medium))
            .frame(width: width, height: 46).contentShape(Rectangle())
    }
}
