import SwiftUI
import rootshellVNC

extension DesktopScreen {
    private static let toolbarHeight: CGFloat = 46

    var interactive: some View {
        GeometryReader { proxy in
            let frame = client.desktopLayout(in: proxy.size, fill: sizing == .fill).size
            let bottomMargin = (proxy.size.height - frame.height) / 2
            // Float below the desktop when the toolbar and its 12-point inset fit there.
            let roomBelow = !padOnly && frame.height > 0 && bottomMargin >= Self.toolbarHeight + 12
            remoteDesktop(hudEdges: roomBelow ? .top : .vertical)
        }
    }

    private func remoteDesktop(hudEdges: Edge.Set) -> some View {
        RemoteDesktopView(session: client, keyboardCapture: keyboard, isFullScreen: true,
                          keyboardAvoidanceMode: model.project.tab == nil ? .automatic : .hostManaged,
                          hudSafeAreaEdges: hudEdges,
                          clipboardSynchronizer: model.clipboard, initialPointerMode: trackpad ? .trackpad : .direct,
                          pointerSpeed: model.options.pointerSpeed,
                          cursorHeight: 21, touchGestures: input.gestures(mac: macControls),
                          commandPlatform: macControls ? .mac : .other,
                          hostOwnsRecoveryChrome: true,
                          hudMenuExtras: VNCHUDMenuExtras(actions: {
                              Button("Session controls", systemImage: "slider.horizontal.3") { inspect() }
                              if !model.openSessions().isEmpty {
                                  Button("Switch Sessions", systemImage: "rectangle.on.rectangle") { perform(.sessions) }
                              }
                              Button("Gestures & Keyboard", systemImage: "hand.tap", action: configureControls)
                              Button(padOnly ? "Show Screen" : "Trackpad Only", systemImage: "rectangle.and.hand.point.up.left") { setPad(!padOnly) }
                              if model.supportsDisplayWake && !client.configuration.enableProtocolTrace {
                                  Button("Wake Mac Display", systemImage: "sun.max") { wakingDisplay = true }
                                      .disabled(wakingDisplay)
                              }
                              Button("Observe only", systemImage: "eye") { model.changeMode(observe: true) }
                              Button("Open Tern on Mac", systemImage: "bird.fill") {
                                  if model.tunneled { model.focusTern() } else { model.switchTo(.tern) }
                              }
                              Button("SSH workspaces", systemImage: "rectangle.stack") { model.switchTo(.workspaces) }
                              Button("Open SSH", systemImage: "terminal") { model.switchTo(.terminal) }
                              Button("Minimize session", systemImage: "rectangle.on.rectangle") { model.minimize() }
                              Menu("Hot corners", systemImage: "rectangle.dashed") {
                                  ForEach(0..<4, id: \.self) { index in
                                      Button(["Top left", "Top right", "Bottom left", "Bottom right"][index]) {
                                          client.sendPointerEvent(buttonMask: 0,
                                              x: index % 2 == 0 ? 0 : UInt16(clamping: client.framebufferWidth - 1),
                                              y: index < 2 ? 0 : UInt16(clamping: client.framebufferHeight - 1))
                                      }
                                  }
                              }
                          }))
            .hidesHUD(model.remoteKeys.switching, whenTyping: true)
            .onRemoteGesture(trackpadOnly: padOnly, gesture)
            .fillsDesktop(sizing == .fill && !padOnly, reset: zoomReset, onFit: { setSizing(.fit) })
            .screenPlaceholder { if padOnly { TrackpadSurface(name: model.mac.name) } }
            .desktopControls(controls)
            .hudPlacement(.overlay)
            .hudAccessory(docksToBottom: false, providesKeyboardButton: true,
                          buttonStyle: { width in
                VNCHUDButtonStyle(size: CGSize(width: min(50, floor(width / 8)), height: Self.toolbarHeight), symbolPointSize: 18)
            }, behind: { width in
                if edits {
                    VStack(spacing: 0) {
                        if macControls {
                            appRow
                            Divider().overlay(.white.opacity(0.1)).padding(.horizontal, 12)
                            macRow
                            Divider().overlay(.white.opacity(0.1)).padding(.horizontal, 12)
                        }
                        editingRow
                        Divider().overlay(.white.opacity(0.1)).padding(.horizontal, 12)
                        Color.clear.frame(height: Self.toolbarHeight)
                    }.frame(width: min(50, floor(width / 8)) * 8)
                }
            }) { style in
                toolbar(width: style.size.width).environment(\.colorScheme, .dark)
            }
            .tint(.white)
            .onChange(of: keyboard.softwareKeyboardRequested) { _, visible in
                if visible { edits = false }
                keyboard.supplementalModifiers = []
                if !visible { keyboard.onSupplementalModifiersConsumed = nil }
                keyboard.inputViews = .init(accessory: visible
                    ? SessionKeyboard.desktop(capture: keyboard, client: client, mac: macControls, profile: activeProfile) : nil)
            }
    }

    func toolbar(width: CGFloat) -> some View {
        HStack(spacing: 0) {
            Button(action: close) { icon("xmark", width) }.accessibilityLabel("Disconnect")
            Menu {
                Text(model.mac.name)
                if model.tunneled {
                    Button(model.project.tab == nil ? "Split workspace" : "Full desktop", systemImage: "rectangle.split.2x1") {
                        if model.project.tab == nil { model.project.select(.terminal, in: model) }
                        else { model.project.hide() }
                    }.accessibilityIdentifier("splitWorkspace")
                }
                Button(DesktopSizing.fit.label, systemImage: "arrow.down.right.and.arrow.up.left") {
                    setSizing(.fit)
                }
                Button(DesktopSizing.fill.label, systemImage: "arrow.up.left.and.arrow.down.right") {
                    setSizing(.fill)
                }
                if !padOnly {
                    Button("Reset zoom", systemImage: "arrow.counterclockwise") { zoomReset &+= 1 }
                        .accessibilityIdentifier("resetZoom")
                }
                Button(padOnly ? "Show Screen" : "Trackpad Only", systemImage: "rectangle.and.hand.point.up.left") { perform(.pad) }
                    .accessibilityIdentifier("trackpadOnly")
                if let route = model.route { Text("Connected via \(route.rawValue)") }
                ForEach(model.mac.routes()) { route in
                    Button("Switch to \(route.rawValue)", systemImage: route.symbol) { model.start(only: route) }
                }
                if model.tunneled && model.mac.routes().count > 1 {
                    Button("Reconnect automatically", systemImage: "arrow.triangle.branch") { model.start(only: nil) }
                }
            } label: {
                icon(model.route?.symbol ?? "network", width)
                    .overlay(alignment: .topTrailing) {
                        Circle().fill(.mint).frame(width: 6, height: 6).padding(.top, 9).padding(.trailing, 6)
                    }
            }.accessibilityLabel("Connected via \(model.route?.rawValue ?? "network")")
                .accessibilityIdentifier("screenRoute")
            Button { perform(.keyboard) } label: {
                icon(keyboard.softwareKeyboardRequested ? "keyboard.chevron.compact.down" : "keyboard", width)
            }.accessibilityLabel("Keyboard")
            Button { perform(.pointer) } label: {
                icon(padOnly ? "display" : controls.pointerMode == .trackpad ? "arrow.up.and.down.and.arrow.left.and.right" : "hand.tap", width)
            }.accessibilityLabel(padOnly ? "Return to screen" : controls.pointerMode == .trackpad ? "Use direct touch" : "Use trackpad")
            Button { perform(.shortcuts) } label: {
                icon("command", width).foregroundStyle(edits ? Color.action : .primary)
            }.accessibilityLabel("Editing shortcuts").accessibilityAddTraits(edits ? .isSelected : [])
            Button { model.minimize() } label: { icon("rectangle.on.rectangle", width) }
                .accessibilityLabel("Minimize")
            Button(action: inspect) { icon("slider.horizontal.3", width) }.accessibilityLabel("Session controls")
        }.buttonStyle(.plain)
    }

    private var macRow: some View {
        HStack(spacing: 0) {
            ForEach([ControlAction.leftSpace, .mission, .apps, .windows, .spotlight, .nextWindow, .rightSpace]) { action in
                Button { perform(action) } label: {
                    Image(systemName: action.symbol).font(.system(size: 17, weight: .medium))
                        .frame(maxWidth: .infinity, minHeight: 45).contentShape(Rectangle())
                }.accessibilityLabel(action.title).accessibilityIdentifier("mac." + action.rawValue)
            }
        }.buttonStyle(.plain)
    }

    private var editingRow: some View {
        HStack(spacing: 0) {
            editKey("Undo", "arrow.uturn.backward", "z")
            editKey("Redo", "arrow.uturn.forward", "z", shift: true)
            editKey("Cut", "scissors", "x")
            editKey("Copy", "doc.on.doc", "c")
            editKey("Paste", "doc.on.clipboard", "v")
            editKey("Select All", "character.textbox", "a")
            Button(action: configureControls) {
                Image(systemName: "hand.tap").font(.system(size: 18))
                    .frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle())
            }.accessibilityLabel("Gestures & Keyboard").accessibilityIdentifier("gestureSettings")
        }.buttonStyle(.plain)
    }

    private func editKey(_ title: String, _ icon: String, _ letter: Character, shift: Bool = false) -> some View {
        Button {
            keyboard.noteExternalInput()
            let handler = KeyboardInputHandler(
                sendKeyEvent: { down, key in client.sendKeyEvent(downFlag: down, key: key) },
                usesAppleModifierConvention: { client.serverUsesAppleModifierConvention }
            )
            var modifiers: VNCKeyboardModifiers = macControls ? .command : .control
            if shift { modifiers.insert(.shift) }
            handler.handleShortcutTap(letter, modifiers: modifiers)
        } label: {
            Image(systemName: icon).font(.system(size: 18))
                .frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle())
        }.accessibilityLabel(title)
    }
}
