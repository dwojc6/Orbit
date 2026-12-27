import SwiftUI
import LocalAuthentication
import rootshellVNC

struct SessionView: View {
    @Environment(\.displayScale) private var displayScale
    @Environment(\.verticalSizeClass) private var heightClass
    @Environment(\.scenePhase) var scene
    @State var model: Session
    @State private var user: String
    @State private var password = ""
    private enum LoginField { case username, password }
    @FocusState private var focusedLogin: LoginField?
    @State private var remember = false
    @State var networkCheck = SSHCheck()
    @State var confirmDirect = false
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var locked = false
    @State var unlocking = false
    @State private var resumeContext: LAContext?
    @AppStorage("showDeviceIcons") private var showIcons = true
    @AppStorage("keepAwake") private var keepAwake = false
    private let dismiss: () -> Void
    private let layout: (GeometryProxy) -> SessionPanes

    private var sessionEdges: Edge.Set {
        if model.phase == .connected, model.desktop != nil { return .all }
        if model.phase == .connected, model.tools != nil, model.console == nil { return .all }
        // Preserve the phone’s landscape insets while reclaiming the hidden side rail.
        return model.console != nil && heightClass != .compact ? .horizontal : []
    }

    init(model: Session, layout: @escaping (GeometryProxy) -> SessionPanes = SessionPanes.init, dismiss: @escaping () -> Void) {
        _model = State(initialValue: model)
        _locked = State(initialValue: model.requiresUnlock)
        _user = State(initialValue: model.username)
        self.layout = layout
        self.dismiss = dismiss
    }

    private var securedPanes: AnyView {
        let panes = ZStack {
            (model.project.tab == nil ? Color.sky : Color.black).ignoresSafeArea()
            if !locked {
                GeometryReader { proxy in
                    let panes = projectLayout(proxy)
                    content
                        .padding(.bottom, model.project.tab == nil ? 0 : 1)
                        .frame(width: panes.primary.width, height: panes.primary.height)
                        .clipped()
                        .position(x: panes.primary.midX, y: panes.primary.midY)
                    if let controls = panes.controls {
                        Group {
                            if model.project.tab != nil { ProjectPanel(session: model, desk: model.project) }
                            else { companion }
                        }
                            .frame(width: controls.width, height: controls.height)
                            .clipped()
                            .position(x: controls.midX, y: controls.midY)
                    }
                }
                // The desktop viewer already measures keyboard overlap.
                .ignoresSafeArea(model.phase == .connected && model.desktop != nil && model.project.tab == nil ? .keyboard : [])
                .ignoresSafeArea(.container, edges: sessionEdges)
                .disabled(scene != .active)
                .accessibilityHidden(scene != .active)
                .opacity(scene == .active ? 1 : 0)
            }
            if locked || scene != .active {
                LockPlate().overlay(alignment: .bottom) {
                    if locked && !unlocking {
                        VStack(spacing: 12) {
                            Button("Unlock Session", action: unlock)
                                .buttonStyle(ActionStyle())
                            Button("Disconnect", action: close).buttonStyle(ActionStyle(primary: false, compact: true))
                        }.frame(maxWidth: 248).padding(.bottom, 42)
                    }
                }
            }
        }
        .background {
            GeometryReader { proxy in
                let size = projectLayout(proxy).primary.size
                Color.clear.onChange(of: Viewport(size: size, scale: displayScale), initial: true) {
                    if size.width > 0 && size.height > 0 { model.viewport = (size, displayScale) }
                }
            }.ignoresSafeArea(.keyboard)
        }
        return AnyView(panes)
    }

    var body: some View {
        @Bindable var model = model
        securedPanes.tint(.action)
        .sessionContinuity(model)
        .overlay {
            if model.phase == .connected, model.desktop != nil || model.console != nil {
                DockedKeyboardBackground()
                    .ignoresSafeArea().allowsHitTesting(false).accessibilityHidden(true)
            }
        }
        .overlay(alignment: .top) {
            if model.installingTern && !locked && scene == .active {
                ProgressView("Installing Tern…").padding(14).orbitPanel(18)
            }
        }
        .alert("Install Stencil Tern on \(model.mac.name)?", isPresented: $model.offerTernInstall) {
            Button("Install Tern") { model.focusTern(installIfMissing: true) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Tern wasn’t found. Orbit can download the official installer from stencil.so, check it and install the matching build in your Mac account.")
        }
        .problem($model.notice)
        .task {
            model.onClose = dismiss
            if locked { unlock() }
            else if model.suspended { model.resume() }
            else { await model.prepare() }
            UIApplication.shared.isIdleTimerDisabled = model.phase == .connected && keepAwake
        }
        .onChange(of: model.desktop?.connectionState) { model.desktopChanged() }
        .onChange(of: model.desktop?.connectionPhaseDescription) { model.desktopProgress() }
        .onChange(of: model.phase) {
            networkCheck.cancel()
            if model.phase == .connected { StatusCenter.shared.mark(model.mac, responding: true) }
            UIApplication.shared.isIdleTimerDisabled = model.phase == .connected && keepAwake
            if model.phase == .login { user = model.username }
        }
        .onChange(of: scene) {
            if scene != .active { model.remoteKeys.finish(cancel: true) }
            if scene == .background {
                model.project.setActive(false)
                networkCheck.cancel()
                resumeContext?.invalidate()
                resumeContext = nil
                unlocking = false
                password = ""
                UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                guard model.phase == .connected || model.phase == .ended else { close(); return }
                locked = true
                model.requiresUnlock = true
                model.files?.conceal()
                model.workspaces?.interactive = false
                model.desktop?.suspendsDisplayPresentation = true
                model.clipboard?.sharedClipboardEnabled = false
                model.clipboard?.setHostFocused(false)
            } else if scene == .active, locked { unlock() }
        }
        .onDisappear {
            networkCheck.cancel()
            resumeContext?.invalidate()
            if !model.suspended { model.close() }
            UIApplication.shared.isIdleTimerDisabled = false
        }
    }

    private func projectLayout(_ proxy: GeometryProxy) -> SessionPanes {
        guard let client = model.desktop, model.project.tab != nil else { return layout(proxy) }
        let aspect = CGFloat(client.framebufferWidth) / CGFloat(max(1, client.framebufferHeight))
        return layout(proxy).workspace(true, aspect: aspect)
    }

    private func close() {
        model.disconnect()
    }

    private func unlock() {
        guard !unlocking else { return }
        unlocking = true
        let context = LAContext()
        resumeContext = context
        Task {
            defer {
                if resumeContext === context { unlocking = false; resumeContext = nil }
            }
            if (try? await context.evaluatePolicy(.deviceOwnerAuthentication,
                  localizedReason: "Return to your remote session")) == true,
               resumeContext === context, scene != .background {
                locked = false
                model.requiresUnlock = false
                model.resume()
            }
        }
    }

    private var content: AnyView { AnyView(sessionContent) }

    @ViewBuilder private var sessionContent: some View {
        if let console = model.console, model.phase == .connected || model.phase == .ended || isTerminalLoss {
            TerminalScreen(session: model, console: console).id(ObjectIdentifier(console))
        } else if model.phase == .connected && model.directoryResponse != nil {
            VStack(spacing: 20) {
                ProgressView("Reading Tailscale devices…")
                Button("Cancel", action: close)
            }
        } else if model.phase == .connected, let tools = model.tools {
            DeviceToolsView(session: model, tools: tools)
        } else if model.phase == .connected, let files = model.files {
            FilesView(session: model, browser: files)
        } else if model.phase == .connected, let board = model.workspaces {
            SSHWorkspacesView(session: model, board: board)
        } else if model.phase == .connected, let desktop = model.desktop {
            DesktopScreen(model: model, client: desktop, close: close)
                .id(ObjectIdentifier(desktop))
        } else {
            VStack(spacing: 0) {
                HStack {
                    Button("Cancel", action: close).font(.body.weight(.medium))
                        .padding(.horizontal, 18).frame(minHeight: 44)
                        .orbitGlass(Capsule(), interactive: true)
                    Spacer()
                    HStack(spacing: 8) {
                        ConnectionIcon(service: model.service, omp: model.pendingOMP, size: 25)
                        Text(model.pendingOMP ? "Oh My Pi" : model.service.rawValue).font(.headline)
                    }.foregroundStyle(Color.ink)
                }.padding(.horizontal, 24).padding(.vertical, 10)
                GeometryReader { geo in
                    ScrollView {
                        VStack(spacing: 20) {
                            Spacer(minLength: 8)
                            if model.phase != .unlocking {
                                if showIcons {
                                    DeviceIcon(model: model.mac.hardware, wallpaper: model.mac.cover)
                                        .frame(width: 174, height: 116)
                                        .shadow(color: .black.opacity(0.14), radius: 10, y: 7)
                                } else {
                                    ComputerImage(mac: model.mac)
                                        .frame(width: 130, height: 96)
                                        .clipShape(RoundedRectangle(cornerRadius: 15))
                                        .shadow(color: .black.opacity(0.16), radius: 14, y: 7)
                                }
                            }
                            Text(model.mac.name).font(.title.bold())
                                .multilineTextAlignment(.center).foregroundStyle(Color.ink)
                            details
                            Spacer(minLength: 30)
                        }.frame(maxWidth: 470).padding(.horizontal, 24)
                            .frame(maxWidth: .infinity, minHeight: geo.size.height)
                    }.scrollDismissesKeyboard(.interactively)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background { OrbitBackdrop(quiet: true) }
        }
    }

    private var isTerminalLoss: Bool {
        if case .failed = model.phase { return model.service == .terminal && model.console != nil }
        return false
    }

    private var canSubmit: Bool {
        (!model.needsUser || !user.trim.isEmpty) && (model.usesKey || !password.isEmpty)
    }

    private func submitCredentials() {
        guard model.phase == .login, canSubmit else { return }
        focusedLogin = nil
        model.submit(username: user, password: password, remember: remember)
        user = model.username
        password = ""
        remember = false
    }

    var credentials: some View {
        VStack(spacing: 18) {
            Text(model.askingForSSH ? "Sign in to the SSH tunnel" : model.usesKey ? "SSH device key" : !model.service.showsDesktop ? "SSH password" : model.mac.screenLogin.rawValue)
                .foregroundStyle(Color.muted)
            VStack(spacing: 0) {
                if model.needsUser {
                    TextField(model.mac.linux ? "Linux username" : "Mac username", text: $user).textContentType(.username)
                        .autocorrectionDisabled().textInputAutocapitalization(.never)
                        .focused($focusedLogin, equals: .username)
                        .submitLabel(model.usesKey ? .go : .next)
                        .onSubmit {
                            if model.usesKey { submitCredentials() }
                            else { focusedLogin = .password }
                        }
                        .frame(minHeight: 57).accessibilityIdentifier("loginUser")
                    if !model.usesKey { Divider() }
                }
                if !model.usesKey {
                    SecureField(model.needsUser ? "Password" : "VNC password", text: $password)
                        .textContentType(.password).frame(minHeight: 57).accessibilityIdentifier("password")
                        .focused($focusedLogin, equals: .password)
                        .submitLabel(.go).onSubmit(submitCredentials)
                }
            }.padding(.horizontal, 18).orbitPanel(23)
            if !model.usesKey {
                Toggle("Save to Keychain", isOn: $remember).font(.body.weight(.medium))
                    .padding(.horizontal, 4).accessibilityIdentifier("remember")
                    .sensoryFeedback(.selection, trigger: remember)
                if remember {
                    Label("Unlock with Face ID, Touch ID or passcode.", systemImage: "lock.shield")
                        .font(.footnote).foregroundStyle(Color.muted)
                        .transition(reduced ? .opacity : .move(edge: .top).combined(with: .opacity))
                }
            }
            if !model.needsUser && password.utf8.count > 8 {
                Text("Classic VNC uses only the first eight bytes of the password.").font(.footnote).foregroundStyle(.orange)
            }
            Button(action: submitCredentials) {
                Label(model.askingForSSH ? "Continue" : "Connect", systemImage: model.askingForSSH ? "lock.shield" : model.service.symbol)
            }.buttonStyle(ActionStyle()).disabled(!canSubmit)
                .accessibilityIdentifier("submit")
            if model.directoryResponse != nil {
                Text("Read the devices visible to Tailscale on this computer. Orbit won’t connect to any of them until you choose one.")
                    .font(.footnote).foregroundStyle(.secondary)
            } else if model.service == .tools {
                Text("Sign in to check screen sharing and available apps. Setup requires a separate confirmation.")
                    .font(.footnote).foregroundStyle(.secondary)
            } else if model.service == .tern {
                Text("Opens Stencil Tern on your Mac and displays it through Screen Sharing over SSH.")
                    .font(.footnote).foregroundStyle(Color.muted).multilineTextAlignment(.center)
            } else if model.service == .files {
                Text("Files connects over SFTP using this device’s SSH login.").font(.footnote).foregroundStyle(.secondary)
            } else if model.service == .workspaces {
                Text("Orbit uses your SSH login to check for Tern, tmux and Oh My Pi on this host.")
                    .font(.footnote).foregroundStyle(Color.muted).multilineTextAlignment(.center)
            }
            if let first = model.mac.routes(only: model.only).first {
                Text(model.only == nil && model.mac.routes().count > 1
                     ? "Automatic · \(first.rawValue) first" : "Via \(first.rawValue)")
                    .font(.footnote.weight(.medium)).foregroundStyle(Color.muted)
            }
            if model.askingForSSH || !model.service.showsDesktop {
                Text(model.mac.linux ? "Use the Linux username you normally sign in with over SSH." : "Use the short account name shown in Remote Login on your Mac.")
                    .font(.footnote).multilineTextAlignment(.center).foregroundStyle(.secondary)
                checkSSH.font(.subheadline)
            }
        }.animation(reduced ? nil : .smooth(duration: 0.27), value: remember)
    }
}
