import SwiftUI

struct DeviceBackButton: View {
    let action: () -> Void

    var body: some View {
        Button("Back to devices", systemImage: "chevron.backward", action: action)
            .labelStyle(.iconOnly).tint(.primary).keyboardShortcut(.cancelAction)
    }
}

struct ConnectionSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.colorScheme) private var scheme
    let mac: Mac
    let wallpaper: Wallpaper
    let activeSSH: SSHConnection?
    let launch: (Launch) -> Void
    @State private var route: Route?
    @Namespace private var selection

    init(mac: Mac, wallpaper: Wallpaper, activeSSH: SSHConnection? = nil,
         initialRoute: Route? = nil, launch: @escaping (Launch) -> Void) {
        self.mac = mac
        self.wallpaper = wallpaper
        self.activeSSH = activeSSH
        self.launch = launch
        _route = State(initialValue: initialRoute)
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                DeviceIcon(model: mac.hardware, wallpaper: wallpaper)
                    .frame(width: 165, height: 110).shadow(color: .black.opacity(0.16), radius: 8, y: 6)
                    .accessibilityHidden(true)
                Text(mac.name).font(.title2.bold()).multilineTextAlignment(.center).padding(.top, 3)
                if !mac.username.isEmpty {
                    Text(mac.username).font(.subheadline).foregroundStyle(.secondary).padding(.top, 2)
                }
                ComputerStatus(mac: mac, activeSSH: activeSSH) {
                    launch(Launch(mac: mac, service: .tools, only: route))
                }.padding(.top, 16)
                VStack(spacing: 0) {
                    if mac.offersScreen { action("Screen Sharing", .desktop) }
                    else { action("Set Up Screen", .tools) }
                    if mac.offersScreen && mac.options.tunnel {
                        Divider().padding(.leading, 68)
                        Button {
                            launch(Launch(mac: mac, service: .desktop, only: route, observe: false, panel: .terminal))
                        } label: {
                            HStack(spacing: 13) {
                                Image(systemName: "rectangle.split.2x1.fill").foregroundStyle(.white)
                                    .frame(width: 38, height: 38).background(Color.indigo.gradient, in: RoundedRectangle(cornerRadius: 10))
                                Text("Split workspace").font(.body.weight(.medium))
                                Spacer()
                                Image(systemName: "chevron.right").font(.footnote.bold()).foregroundStyle(.tertiary)
                            }.padding(.horizontal, 16).frame(minHeight: 58).contentShape(Rectangle())
                        }.buttonStyle(OrbitPress()).accessibilityIdentifier("openProject")
                    }
                    Divider().padding(.leading, 68)
                    action("SSH", .terminal)
                    Divider().padding(.leading, 68)
                    action("Files", .files)
                    Divider().padding(.leading, 68)
                    action("Tern", .tern)
                    action("Oh My Pi", .workspaces, omp: true)
                    if mac.offersScreen {
                        Divider().padding(.leading, 68)
                        action("Device Tools", .tools)
                    }
                }
                .padding(.vertical, 3).orbitPanel(26).padding(.top, 12)
                .padding(.bottom, 16)
                VStack(spacing: 0) {
                    if mac.routes().count > 1 {
                        routeChoice(nil, "Automatic", "\(mac.preferred.rawValue) first")
                    }
                    ForEach(mac.routes()) { item in
                        routeChoice(item, item.rawValue, mac.address(item))
                    }
                }
                .padding(5)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 28))
                .sensoryFeedback(.selection, trigger: route)
                if !mac.offersScreen {
                    Label("SSH and Files are ready to configure", systemImage: "lock.shield").font(.footnote)
                        .foregroundStyle(.secondary).padding(.top, 14)
                } else if mac.options.tunnel {
                    Label("Screen Sharing uses SSH", systemImage: "lock.shield").font(.footnote)
                        .foregroundStyle(.primary.opacity(0.70)).padding(.top, 14)
                } else {
                    Label("Direct screen · \((route ?? mac.routes().first ?? mac.preferred).rawValue) only", systemImage: "exclamationmark.shield")
                        .font(.footnote).foregroundStyle(.primary).padding(.top, 14)
                }
            }.padding(.horizontal, 20).padding(.top, 10).padding(.bottom, 18)
                .frame(maxWidth: 480).frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
        .background {
            Color.sky.opacity(opaque ? 1 : 0.34).ignoresSafeArea()
            if !opaque {
                Image(wallpaper.rawValue).resizable().scaledToFill().blur(radius: 40)
                    .opacity(scheme == .dark ? 0.43 : 0.30).ignoresSafeArea()
            }
        }
        // A second detent lets an upward scroll dismiss the zoomed sheet on iPhone.
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .modifier(PinnedToolbar())
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                DeviceBackButton { dismiss() }
            }.preferVerticalBar()
        }
        .accessibilityAction(.escape) { dismiss() }
    }

    private func action(_ title: String, _ service: Service, omp: Bool = false) -> some View {
        Button {
            launch(Launch(mac: mac, service: service, only: route, openOMP: omp))
        } label: {
            HStack(spacing: 13) {
                if omp {
                    Image(systemName: "arrow.turn.down.right")
                        .font(.callout.weight(.medium)).foregroundStyle(.secondary).frame(width: 38)
                }
                ConnectionIcon(service: service, omp: omp, size: omp ? 30 : 38)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.body.weight(.medium))
                    if service == .tools {
                        Text("Apps and screen setup").font(.caption).foregroundStyle(.secondary)
                    } else if service == .tern {
                        Text(mac.usesWorkspaceTern ? "Persistent SSH" : "Open on Mac").font(.caption).foregroundStyle(.secondary)
                    }
                }
                if omp && !typeSize.isAccessibilitySize {
                    Text("OMP").font(.footnote.weight(.medium)).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 16).padding(.vertical, 7)
            .frame(minHeight: omp ? 50 : 58).contentShape(Rectangle())
        }
        .buttonStyle(OrbitPress())
        .accessibilityLabel(omp ? "Oh My Pi in Tern" : title)
        .accessibilityIdentifier("connect.\(omp ? "OMP" : service.rawValue)")
    }

    private func routeChoice(_ candidate: Route?, _ title: String, _ caption: String) -> some View {
        let active = route == candidate || mac.routes().count == 1
        return Button {
            withAnimation(reduced ? nil : .spring(duration: 0.39, bounce: 0.14)) { route = candidate }
        } label: {
            HStack(spacing: 9) {
                Image(systemName: candidate?.symbol ?? "arrow.triangle.branch")
                    .foregroundStyle(active ? Color.action : .secondary).frame(width: 26)
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) {
                        Text(title).font(.subheadline.weight(.medium)).fixedSize()
                        Spacer(minLength: 2)
                        Text(caption).font(.footnote).foregroundStyle(.secondary).fixedSize()
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        Text(title).font(.subheadline.weight(.medium))
                        Text(caption).font(.footnote).foregroundStyle(.secondary)
                            .lineLimit(2).truncationMode(.middle)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
                if active {
                    Image(systemName: "checkmark").font(.footnote.bold()).foregroundStyle(Color.action)
                        .transition(.opacity)
                }
            }
            .padding(.vertical, 6).padding(.horizontal, 12).frame(minHeight: 47)
            .background {
                if active {
                    RoundedRectangle(cornerRadius: 23, style: .continuous)
                        .fill(.clear)
                        .orbitGlass(RoundedRectangle(cornerRadius: 23), interactive: true)
                        .matchedGeometryEffect(id: "route", in: selection)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityIdentifier("route.\(title)")
        .accessibilityAddTraits(active ? .isSelected : [])
    }
}
