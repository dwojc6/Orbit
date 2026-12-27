import SwiftUI
import CoreSpotlight
import LocalAuthentication

extension HomeView {
    // Keep the title on the wallpaper, outside the moving grid.
    @ViewBuilder func compactHeading(_ tab: LibraryPage) -> some View {
        if sizeClass != .regular {
            Text(tab.title).font(.title2.bold()).accessibilityAddTraits(.isHeader)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 18).padding(.top, 6).padding(.bottom, 5)
        }
    }

    func gallery(for tab: LibraryPage) -> some View {
        let groups = tab == .library ? orderedFolders : []
        let devices = matches
        let grouped = Set(groups.flatMap(\.members))
        let visible = devices.filter { !grouped.contains($0.id) }
        let list = layout == .list || typeSize.isAccessibilitySize
        let empty = groups.isEmpty && visible.isEmpty
        return VStack(spacing: 0) {
            if tab != .search { compactHeading(tab) }
            if library.macs.isEmpty && groups.isEmpty && tab == .library {
                EmptyLibrary(add: { panel = .edit(Mac()) }, nearby: { page = .nearby })
            } else if empty {
                if tab == .search && !filter.trim.isEmpty {
                    ContentUnavailableView.search(text: filter)
                } else {
                    ContentUnavailableView("No connections", systemImage: tab.icon,
                                           description: Text("Use the plus button to save a Mac."))
                }
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 24) {
                        if !minimized.isEmpty && tab == .library {
                            SessionShelf(sessions: minimized, resume: resume)
                        }
                        LazyVGrid(columns: list ? [GridItem(.flexible())] : columns, spacing: list ? 10 : tileSpacing) {
                            ForEach(groups) { folder in
                                folderTile(folder, devices: devices, list: list)
                            }
                            ForEach(visible) { mac in tile(mac, list: list) }
                        }
                    }.padding(.horizontal, 18).padding(.top, 12).padding(.bottom, 36)
                    .animation(reduced ? nil : .spring(duration: 0.36, bounce: 0.11), value: groups)
                    .animation(reduced ? nil : .smooth(duration: 0.38), value: layout)
                    .animation(reduced ? nil : .smooth(duration: 0.38), value: showIcons)
                    .animation(reduced ? nil : .spring(duration: 0.38, bounce: 0.11), value: devices.map(\.id))
                    .animation(reduced ? nil : .smooth(duration: 0.2), value: gridSize)
                    .animation(reduced ? nil : .smooth(duration: 0.36), value: minimized.map(\.id))
                }
                .scrollDismissesKeyboard(.immediately)
                .modifier(GalleryFade(enabled: tab != .search))
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
        .modifier(GalleryHeading(title: tab.title))
        .safeAreaInset(edge: .bottom, spacing: 8) {
            if adjustingSize && layout == .grid && !typeSize.isAccessibilitySize {
                HStack(spacing: 12) {
                    Image(systemName: "square.grid.3x3")
                    Slider(value: $gridSize, in: 96...246, step: 10)
                        .accessibilityLabel("Grid size").accessibilityIdentifier("tileSize")
                    Image(systemName: "square.grid.2x2")
                    Button {
                        adjustingSize = false
                    } label: {
                        Image(systemName: "checkmark").font(.headline)
                            .frame(width: 44, height: 44).foregroundStyle(.white)
                            .background(Color.orbit, in: Circle())
                    }.accessibilityLabel("Done")
                }.padding(.leading, 20).padding(8).orbitGlass(Capsule())
                    .frame(maxWidth: 395).padding(.horizontal, 18)
                    .transition(reduced ? .opacity : .move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(reduced ? nil : .spring(duration: 0.32, bounce: 0.09), value: adjustingSize)
        .background {
            OrbitBackdrop().overlay {
                if empty {
                    LinearGradient(stops: [.init(color: .clear, location: 0.3),
                                           .init(color: Color.sky.opacity(0.55), location: 0.58),
                                           .init(color: .clear, location: 0.81)],
                                   startPoint: .top, endPoint: .bottom).ignoresSafeArea()
                }
            }
        }
        .toolbar {
            if sizeClass != .regular {
                ToolbarItem(placement: .topBarLeading) { settingsButton }.preferVerticalBar()
            }
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button("Tailscale", systemImage: "point.3.connected.trianglepath.dotted") { panel = .tailnet }
                    .accessibilityIdentifier("tailnetDevices").tint(.primary)
                launchMenu
                layoutMenu
                Menu {
                    Button("New Connection", systemImage: "desktopcomputer") { panel = .edit(Mac()) }
                        .accessibilityIdentifier("newConnection")
                    Button("New Folder", systemImage: "folder.badge.plus") {
                        page = .library
                        panel = .folder(DeviceFolder(), editing: false)
                    }.accessibilityIdentifier("newFolder")
                    Divider()
                    Button("Find Nearby", systemImage: "dot.radiowaves.left.and.right") { page = .nearby }
                    Button("Tailscale Devices", systemImage: "point.3.connected.trianglepath.dotted") { panel = .tailnet }
                } label: { Image(systemName: "plus") }
                    .accessibilityLabel("Add").tint(.action).accessibilityIdentifier("addToolbar")
            }.preferVerticalBar()
        }

    }

    private var tileSpacing: CGFloat { layout == .large ? 16 : gridSize < 146 ? 10 : 12 }

    private var columns: [GridItem] {
        if sizeClass == .regular || heightClass == .compact || (layout == .grid && (gridSize < 156 || gridSize >= 206)) {
            return [GridItem(.adaptive(minimum: layout == .large ? 286 : CGFloat(gridSize)), spacing: tileSpacing)]
        }
        return Array(repeating: GridItem(.flexible(), spacing: tileSpacing), count: layout == .large ? 1 : 2)
    }

    private var orderedFolders: [DeviceFolder] {
        let favorite = library.macs.first { $0.pinned == true }?.id
        return library.folders.sorted { a, b in
            if let favorite, a.members.contains(favorite) != b.members.contains(favorite) {
                return a.members.contains(favorite)
            }
            return order == .name && a.name.localizedStandardCompare(b.name) == .orderedAscending
        }
    }

    private func folderTile(_ folder: DeviceFolder, devices: [Mac], list: Bool) -> some View {
        FolderTile(folder: folder, devices: devices.filter { folder.members.contains($0.id) },
                   connected: liveIDs, monitor: monitor && openFolder == nil, list: list,
                   large: layout == .large, compact: layout == .grid && gridSize < 156,
                   open: { showFolder(folder.id) }) {
            Button("Edit Folder", systemImage: "slider.horizontal.3") { panel = .folder(folder, editing: true) }
            Button("Remove Folder", systemImage: "folder.badge.minus", role: .destructive) { removingFolder = folder }
        }
        .matchedTransitionSource(id: folder.id, in: folderMotion)
        .folderDropTarget(tint: folder.tint.color) { id in
            guard canGroup(id), library.folders.contains(where: { $0.id == folder.id }) else { return false }
            move(id, to: folder.id)
            return true
        }
    }

    private func canGroup(_ id: UUID) -> Bool {
        page == .library && openFolder == nil && panel == nil && active == nil && !locked &&
            scene == .active && library.macs.contains { $0.id == id } && library.folder(for: id) == nil
    }

    private func folderActions(_ mac: Mac) -> some View {
        Menu {
            Button("New Folder", systemImage: "folder.badge.plus") {
                panel = .folder(DeviceFolder(members: [mac.id]), editing: false)
            }
            let current = library.folder(for: mac.id)
            if current != nil {
                Button("Remove from Folder", systemImage: "arrow.uturn.left") { move(mac.id, to: nil) }
            }
            ForEach(orderedFolders) { folder in
                Button(folder.name, systemImage: current?.id == folder.id ? "checkmark" : folder.emblem.rawValue) {
                    move(mac.id, to: folder.id)
                }.disabled(current?.id == folder.id).accessibilityIdentifier("moveTo." + folder.name)
            }
        } label: { Label("Move to Folder", systemImage: "folder") }.accessibilityIdentifier("moveToFolder")
    }

    private func move(_ id: UUID, to folder: UUID?) {
        do {
            try withAnimation(reduced ? nil : .smooth(duration: 0.3)) { try library.move(id, to: folder) }
        } catch { self.error = error.localizedDescription }
    }

    @ViewBuilder func tile(_ mac: Mac, list: Bool, inFolder: Bool = false) -> some View {
        let button = connection(mac, list: list, inFolder: inFolder)
        if page == .library && !inFolder {
            button.draggable(DeviceReference(id: mac.id)) {
                DeviceIcon(model: mac.hardware, wallpaper: library.artwork(for: mac))
                    .frame(width: 100, height: 74).padding(8).orbitPanel(21)
            }.folderDropTarget(tint: .action) { source in
                guard source != mac.id, canGroup(source), canGroup(mac.id) else { return false }
                panel = .folder(DeviceFolder(members: [source, mac.id]), editing: false)
                return true
            }
        } else { button }
    }

    func connection(_ mac: Mac, list: Bool, inFolder: Bool) -> some View {
        ConnectionTile(mac: mac, wallpaper: library.artwork(for: mac), list: list,
                       showsLarge: !inFolder && layout == .large,
                       compact: (inFolder || layout == .grid) && gridSize < 156,
                       monitor: monitor && (inFolder || openFolder == nil),
                       connected: minimized.contains { $0.mac.id == mac.id && $0.phase == .connected },
                       tap: tap, open: {
            if let service = tap.service { connect(Launch(mac: mac, service: service)) }
            else { panel = .details(mac) }
        }) {
            Button("Connection details", systemImage: "info.circle") { panel = .details(mac) }
            Button("Device Tools", systemImage: "square.grid.2x2") { connect(Launch(mac: mac, service: .tools)) }
                .accessibilityIdentifier("deviceTools")
            Button("Browse Files", systemImage: "folder") { connect(Launch(mac: mac, service: .files)) }
            Button("SSH workspaces", systemImage: "rectangle.stack") { connect(Launch(mac: mac, service: .workspaces)) }
                .accessibilityIdentifier("sshWorkspaces")
            Button("Observe only", systemImage: "eye") { connect(Launch(mac: mac, service: .desktop, observe: true)) }
            if supportsWindows {
                Button("Open in new window", systemImage: "macwindow.badge.plus") {
                    openWindow(value: QuickConnect(.screen, computer: mac.id))
                }
            }
            Divider()
            folderActions(mac)
            Button("Edit Mac", systemImage: "pencil") { panel = .edit(mac) }
            Button("Change preview", systemImage: "photo") { panel = .artwork(mac) }
            Button(mac.pinned == true ? "Remove favorite" : "Set as favorite", systemImage: "star") {
                do { try library.toggleFavorite(mac) } catch { self.error = error.localizedDescription }
            }
            Menu("Copy shortcut link", systemImage: "link") {
                ForEach(OpenMode.allCases, id: \.self) { mode in
                    Button(mode.label) { UIPasteboard.general.string = QuickConnect(mode, computer: mac.id).url.absoluteString }
                }
            }
            Button("Remove Mac", systemImage: "trash", role: .destructive) { deleting = mac }
        }
        .matchedTransitionSource(id: mac.id, in: tileMotion)
    }
}
