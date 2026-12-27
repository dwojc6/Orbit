import SwiftUI
import CoreSpotlight
import LocalAuthentication

extension HomeView {
    private var networkPage: Bool { page == .local || page == .tailscale }

    // Keep the sidebar's network filter selected when the window narrows.
    private var compactSelection: Binding<LibraryPage> {
        Binding(get: { networkPage ? .library : page }, set: { page = $0 })
    }

    var libraryRoot: AnyView { AnyView(navigationRoot) }

    @ViewBuilder private var navigationRoot: some View {
        if sizeClass == .regular {
            NavigationSplitView(columnVisibility: $splitVisibility) {
                List {
                    sidebarItem(.library, count: library.macs.count)
                    if UIDevice.current.userInterfaceIdiom == .pad { sidebarItem(.activity) }
                    sidebarItem(.nearby)
                    sidebarItem(.sessions, count: minimized.count)
                    sidebarItem(.search)
                    Section("Networks") {
                        sidebarItem(.local, count: library.macs.filter { !$0.local.isEmpty }.count)
                        sidebarItem(.tailscale, count: library.macs.filter { !$0.tailscale.isEmpty }.count)
                        Button("Tailscale Devices", systemImage: "point.3.connected.trianglepath.dotted") { panel = .tailnet }
                    }
                }
                .scrollContentBackground(.hidden)
                .navigationTitle("Orbit")
                .modifier(LibrarySidebarToggle())
                .toolbar { ToolbarItem(placement: .topBarTrailing) { settingsButton } }
            } detail: {
                NavigationStack {
                    pageBody(page).modifier(LibrarySidebarButton(visibility: $splitVisibility))
                }.onGeometryChange(for: CGFloat.self) { $0.size.width } action: { detailWidth = $0 }
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { splitWidth = $0 }
        } else {
            TabView(selection: compactSelection) {
                Tab("Library", systemImage: "square.grid.2x2.fill", value: LibraryPage.library) {
                    NavigationStack { pageBody(networkPage ? page : .library) }
                }
                if UIDevice.current.userInterfaceIdiom == .pad {
                    Tab("Activity", systemImage: "waveform.path.ecg", value: LibraryPage.activity) {
                        NavigationStack { pageBody(.activity) }
                    }
                }
                Tab("Nearby", systemImage: "dot.radiowaves.left.and.right", value: LibraryPage.nearby) {
                    NavigationStack { pageBody(.nearby) }
                }
                Tab("Sessions", systemImage: "rectangle.stack.fill", value: LibraryPage.sessions) {
                    NavigationStack { pageBody(.sessions) }
                }.badge(minimized.count)
                Tab(value: LibraryPage.search, role: .search) {
                    NavigationStack { pageBody(.search) }
                }
            }
        }
    }

    private func sidebarItem(_ tab: LibraryPage, count: Int? = nil) -> some View {
        Button {
            page = tab
            // Dismiss only the overlay sidebar.
            if splitWidth > 0 && detailWidth > splitWidth - 160 {
                withAnimation(reduced ? nil : .default) { splitVisibility = .detailOnly }
            }
        } label: {
            HStack {
                Label {
                    Text(tab.title).foregroundStyle(page == tab ? Color.action : .primary)
                        .fontWeight(page == tab ? .semibold : .regular)
                } icon: {
                    Image(systemName: tab.icon).foregroundStyle(Color.action)
                }
                Spacer()
                if let count, count > 0 { Text("\(count)").font(.subheadline).foregroundStyle(.secondary) }
            }.contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .listRowBackground(Capsule().fill(page == tab ? Color.action.opacity(0.11) : .clear))
        .accessibilityAddTraits(page == tab ? .isSelected : [])
        .accessibilityIdentifier("sidebar.\(tab.title)")
    }

    private func pageBody(_ tab: LibraryPage) -> AnyView { AnyView(pageContent(tab)) }

    @ViewBuilder private func pageContent(_ tab: LibraryPage) -> some View {
        switch tab {
        case .activity:
            ActivityBoard(macs: matches, folders: library.folders, activeIDs: liveIDs, monitor: monitor,
                          open: { panel = .details($0) }, configure: { panel = .monitoring })
        case .nearby:
            NearbyView(active: page == .nearby && !locked && scene == .active, saved: library.macs, tailscale: { panel = .tailnet }) { mac in
                page = .library
                panel = .edit(mac)
            }
        case .sessions:
            liveSessions
        case .search:
            // Keep search usable when the toolbar moves to the side rail.
            gallery(for: tab).safeAreaInset(edge: .top, spacing: 0) {
                VStack(spacing: 0) {
                    compactHeading(.search)
                    HStack(spacing: 10) {
                        Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                        TextField("Name, address, or username", text: $filter)
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                            .submitLabel(.search).accessibilityIdentifier("macSearch")
                        if !filter.isEmpty {
                            Button { filter = "" } label: {
                                Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                                    .frame(width: 44, height: 44)
                            }.accessibilityLabel("Clear search")
                        }
                    }
                    .padding(.leading, 16).padding(.trailing, filter.isEmpty ? 16 : 4)
                    .frame(maxWidth: 660, minHeight: 48).orbitGlass(Capsule())
                    .padding(.horizontal, 18).padding(.vertical, 6)
                }
            }
        default:
            gallery(for: tab)
        }
    }

    var settingsButton: some View {
        Button("Settings", systemImage: "gearshape") { panel = .settings }
            .labelStyle(.iconOnly).tint(.primary)
    }

    var layoutMenu: some View {
        Menu {
            Picker("View", selection: $layout) {
                ForEach(GalleryLayout.allCases, id: \.self) { mode in
                    Label(mode.rawValue, systemImage: mode.symbol).tag(mode)
                }
            }
            Button("Tailscale Devices", systemImage: "point.3.connected.trianglepath.dotted") { panel = .tailnet }
            Button("Grid Size", systemImage: "slider.horizontal.3") {
                layout = .grid
                adjustingSize = true
            }.accessibilityIdentifier("gridSize")
            Toggle(isOn: $showIcons) { Label("Device Icons", systemImage: "desktopcomputer") }
                .accessibilityIdentifier("showDeviceIcons")
            if sizeClass != .regular && (page == .library || networkPage) {
                Picker("Network", selection: $page) {
                    Text("All connections").tag(LibraryPage.library)
                    Text("Local Network").tag(LibraryPage.local)
                    Text("Tailscale").tag(LibraryPage.tailscale)
                }.pickerStyle(.menu)
            }
            Section("Sort by") {
                Picker("Sort by", selection: $order) {
                    ForEach(GalleryOrder.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
            }
            Button("Mac setup guide", systemImage: "book") { panel = .guide }
        } label: {
            Image(systemName: layout.symbol)
        }.tint(.primary).accessibilityLabel("Layout and sorting").accessibilityIdentifier("layout")
    }

    var launchMenu: some View {
        Menu {
            Section("When tapping a connection") {
                Picker("Tap action", selection: $tap) {
                    ForEach(ConnectionTap.allCases, id: \.self) { mode in
                        Label(mode.rawValue, systemImage: mode.symbol).tag(mode)
                    }
                }
            }
        } label: {
            Image(systemName: tap == .choose ? "bolt" : "bolt.fill")
        }.tint(.primary).accessibilityLabel("Tap action").accessibilityIdentifier("tapAction")
    }
}

private struct LibrarySidebarToggle: ViewModifier {
    @Environment(\.hasVerticalToolbar) private var vertical

    func body(content: Content) -> some View {
        if vertical { content.toolbar(removing: .sidebarToggle) }
        else { content }
    }
}

private struct LibrarySidebarButton: ViewModifier {
    @Binding var visibility: NavigationSplitViewVisibility
    @Environment(\.hasVerticalToolbar) private var vertical
    @Environment(\.accessibilityReduceMotion) private var reduced

    func body(content: Content) -> some View {
        if vertical {
            content.toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Show Sidebar", systemImage: "sidebar.leading") {
                        withAnimation(reduced ? nil : .smooth(duration: 0.32)) {
                            visibility = visibility == .all ? .detailOnly : .all
                        }
                    }.tint(.primary)
                }.preferVerticalBar()
            }
        } else { content }
    }
}
