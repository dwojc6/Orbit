import SwiftUI
import PhotosUI
import ImageIO
import LocalAuthentication

struct SettingsView: View {
    let library: Library
    @AppStorage("lockLibrary") private var lockLibrary = Library.lockByDefault
    @AppStorage("orbitHandoff") private var handoff = true
    @AppStorage("indexMacs") private var indexMacs = false
    @State private var securityError: String?
    @AppStorage("trackpad") private var trackpad = true
    @AppStorage("quality") private var quality = "standard"
    @AppStorage("audio") private var audio = false
    @AppStorage("keepAwake") private var keepAwake = false
    @AppStorage(DesktopSizing.startKey) private var startingSize = DesktopSizing.fit

    var body: some View {
        Form {
            Section {
                NavigationLink {
                    MonitoringSettings()
                } label: {
                    Label("Status Widgets", systemImage: "waveform.path.ecg.rectangle")
                }.accessibilityIdentifier("statusWidgets")
                NavigationLink { PersonalizationView() } label: {
                    Label("Appearance", systemImage: "paintpalette")
                }.accessibilityIdentifier("appearance")
            }.orbitFormRows()
            Section {
                Picker("Pointer", selection: $trackpad) {
                    Text("Trackpad").tag(true)
                    Text("Direct touch").tag(false)
                }
                Picker("Quality", selection: $quality) {
                    Text("Standard").tag("standard")
                    Text("Full quality").tag("full")
                    Text("High performance").tag("high")
                }
                if quality == "high" { Toggle("Remote audio", isOn: $audio) }
                Toggle("Keep screen awake", isOn: $keepAwake)
                Picker("Starting size", selection: $startingSize) {
                    ForEach(DesktopSizing.allCases, id: \.self) { mode in
                        Text(mode == .fit ? mode.label : "Fill screen (crop)").tag(mode)
                    }
                }
            } header: { GroupTitle("Remote screen") } footer: {
                Text("Standard works well on mobile networks. High performance uses UDP and needs a compatible Mac.")
            }.orbitFormRows()
            Section {
                NavigationLink("Terminal appearance") { AppearanceView() }
                NavigationLink("Agent notifications") { AgentNotificationSettings() }
                NavigationLink("Tern setup") { WorkspaceSetup() }
                NavigationLink("SSH device key") { KeyView() }
            } header: { GroupTitle("SSH") }
            .orbitFormRows()
            Section {
                Toggle("Lock Orbit", isOn: .init(get: { lockLibrary }, set: { enabled in
                    Task {
                        do {
                            if try await LAContext().evaluatePolicy(.deviceOwnerAuthentication,
                                localizedReason: "Change Orbit’s library lock") { lockLibrary = enabled }
                        } catch {
                            securityError = error.localizedDescription
                        }
                    }
                }))
                Text("Saved passwords and SSH private keys require Face ID, Touch ID or your device passcode. Orbit locks an open session when you leave the app.")
                    .foregroundStyle(Color.muted).font(.subheadline)
            }.orbitFormRows()
            Section {
                Toggle("Handoff between devices", isOn: $handoff)
                Toggle("Show Macs in Spotlight", isOn: $indexMacs)
                Text("Use Connect to Mac in Shortcuts, or choose Set as favorite in a Mac’s menu and add Orbit’s Home Screen widget.")
                    .font(.subheadline).foregroundStyle(Color.muted)
            } header: { GroupTitle("Quick connections") } footer: {
                Text("Spotlight indexes Mac names on this device. Shortcut links contain a profile identifier and ask before connecting.")
            }.orbitFormRows()
            Section {
                NavigationLink("Transfer profiles") { ProfileTransfer(library: library) }
                NavigationLink("Mac setup guide") { GuideView() }
                NavigationLink("Open source licenses") { LicensesView() }
            }.orbitFormRows()
        }
        .scrollContentBackground(.hidden).background { OrbitBackdrop(quiet: true) }
        .navigationTitle("Settings").toolbar { CloseButton() }.tint(.action).problem($securityError)
    }
}

struct GuideView: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                step("display", "Share your screen", "In System Settings → General → Sharing, allow your account to use Screen Sharing and Remote Login. Orbit uses an SSH tunnel by default. Choose Mac login for Screen Sharing.")
                step("terminal", "Open a terminal", "In Sharing, turn on Remote Login and allow your account. Enter your short username in Orbit. On first connection, compare the SSH fingerprint with the matching host key on your Mac before trusting it.")
                Text("for key in /etc/ssh/ssh_host_*_key.pub; do ssh-keygen -lf \"$key\"; done").font(.system(.footnote, design: .monospaced)).textSelection(.enabled)
                step("key", "Use your device key", "After signing in with an SSH password, tap Set up key. Add the public key on the host, then use Test key and enable. Screen Sharing keeps its own login.")
                step("wifi", "Save both addresses", "Find the local IP in Network → Wi-Fi → Details, or use Find nearby. Connect Tailscale on both devices and copy your Mac’s Tailscale IP or MagicDNS name. Choose which address to try first.")
                step("arrow.triangle.branch", "Switch routes", "Tap Screen or SSH to try both addresses in order. Tap an address to use just that route. Switching a regular SSH route opens a new shell. For long jobs, choose SSH workspaces from the device menu.")
                step("hand.draw", "Control the desktop", "Move one finger to steer the cursor in Trackpad mode. Tap to click, use a two-finger tap to right-click and swipe with two fingers to scroll. Pinch to zoom. Use the session menu for shortcuts, displays and clipboard.")
                step("slider.horizontal.3", "Session controls", "Tap the sliders to choose Fit entire screen or Fill screen, capture the desktop, observe without sending input, or switch displays on compatible Macs. Minimize to open another session.")
                step("lock.shield", "Screen over SSH", "In Edit Mac → Screen options, turn on Screen over SSH. Allow both Remote Login and Screen Sharing for your account. Sign in to SSH, then Screen Sharing. The tunnel only connects to this Mac’s screen port.")
                step("star", "Favorite Mac", "Choose Set as favorite from the Mac’s menu. Add the Orbit widget to open Screen, Observe, SSH or Tern. You can also select any saved Mac from Connect to Mac in Shortcuts.")
                step("lock", "Keep access private", "Use trusted Wi-Fi or Tailscale. A local IP can belong to someone else on another network. Avoid forwarding VNC ports to the internet. If you’re away, tap the Tailscale address to restrict the connection to it.")
                Link("Apple Screen Sharing guide", destination: URL(string: "https://support.apple.com/guide/mac-help/mh11848/mac")!)
                Link("Apple Remote Login guide", destination: URL(string: "https://support.apple.com/guide/mac-help/mchlp1066/mac")!)
                Link("Connect with Tailscale", destination: URL(string: "https://tailscale.com/docs/how-to/connect-to-devices")!)
            }.padding(24)
        }.navigationTitle("Mac setup guide").background(Color.sky)
    }

    private func step(_ icon: String, _ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(title, systemImage: icon).font(.headline).foregroundStyle(Color.action)
            Text(text).foregroundStyle(Color.ink).lineSpacing(4)
        }
    }
}

private struct LicensesView: View {
    var body: some View {
        ScrollView {
            if let url = Bundle.main.url(forResource: "Acknowledgments", withExtension: "txt"),
               let text = try? String(contentsOf: url, encoding: .utf8) {
                Text(text).font(.caption).textSelection(.enabled).padding()
            }
        }.navigationTitle("Licenses")
    }
}

/// The photo is local, downsampled, metadata-free and excluded from backups.
enum PersonalPhoto {
    static var file: URL { URL.applicationSupportDirectory.appending(path: "Appearance/Library.jpg") }

    static func thumbnail(_ data: Data) throws -> UIImage {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 2400
              ] as CFDictionary) else { throw CocoaError(.fileReadCorruptFile) }
        return UIImage(cgImage: image)
    }

    static func save(_ data: Data) throws {
        var folder = file.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try folder.setResourceValues(values)
        guard let bytes = try thumbnail(data).jpegData(compressionQuality: 0.9) else {
            throw CocoaError(.fileWriteUnknown)
        }
        try bytes.write(to: file, options: [.atomic, .completeFileProtection])
    }
}

struct PersonalizationView: View {
    @AppStorage("libraryBackground") private var selection = "Horizon"
    @AppStorage("checkReachability") private var online = true
    @State private var photo: PhotosPickerItem?
    @State private var issue: String?
    @State private var icon = UIApplication.shared.alternateIconName
    @State private var loading = false
    @State private var hasPhoto = FileManager.default.fileExists(atPath: PersonalPhoto.file.path)

    var body: some View {
        Form {
            Section("Background") {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 80), spacing: 12)], spacing: 12) {
                    ForEach(["Horizon"] + Wallpaper.allCases.map(\.rawValue), id: \.self) { name in
                        Button { selection = name } label: {
                            VStack(spacing: 4) {
                                Image(name).resizable().scaledToFill()
                                    .frame(height: 69).frame(maxWidth: .infinity)
                                    .clipShape(RoundedRectangle(cornerRadius: 13))
                                    .overlay(alignment: .bottomTrailing) {
                                        if selection == name {
                                            Image(systemName: "checkmark.circle.fill").symbolRenderingMode(.palette)
                                                .foregroundStyle(.white, Color.action).padding(5)
                                        }
                                    }
                                Text(name).font(.caption)
                            }.foregroundStyle(.primary)
                        }.buttonStyle(.plain).accessibilityIdentifier("background." + name)
                            .accessibilityAddTraits(selection == name ? .isSelected : [])
                    }
                }.padding(.vertical, 6)
                PhotosPicker(selection: $photo, matching: .images) {
                    Label(loading ? "Saving photo…" : "Choose a Photo", systemImage: "photo")
                }.disabled(loading).accessibilityIdentifier("choosePhoto")
                if hasPhoto {
                    Button {
                        selection = "photo-" + UUID().uuidString
                    } label: {
                        HStack {
                            Text("My Photo")
                            Spacer()
                            if selection.hasPrefix("photo-") { Image(systemName: "checkmark") }
                        }
                    }
                    Button("Remove My Photo", role: .destructive) {
                        do {
                            try FileManager.default.removeItem(at: PersonalPhoto.file)
                            hasPhoto = false
                            if selection.hasPrefix("photo-") { selection = "Horizon" }
                        } catch { issue = error.localizedDescription }
                    }
                }
            }.orbitFormRows()
            Section {
                Toggle("Show online status", isOn: $online)
            } footer: {
                Text("Green means a saved service answered. Gray means no response and amber means checking. Orbit checks visible devices once a minute while the library is open, without signing in.")
            }.orbitFormRows()
            if UIApplication.shared.supportsAlternateIcons {
                Section {
                    iconChoice(nil, "Original")
                    iconChoice("OrbitNight", "Midnight")
                    iconChoice("OrbitLagoon", "Lagoon")
                } header: { Text("Home Screen icon") } footer: {
                    Text("For your own picture, create an Open App shortcut for Orbit, choose Add to Home Screen and select your photo as the shortcut icon.")
                }.orbitFormRows()
            }
        }
        .navigationTitle("Appearance").navigationBarTitleDisplayMode(.inline)
        .scrollContentBackground(.hidden).background { OrbitBackdrop(quiet: true) }
        .task(id: photo) {
            guard let photo else { return }
            loading = true
            defer { loading = false }
            do {
                guard let bytes = try await photo.loadTransferable(type: Data.self) else { throw CocoaError(.fileReadCorruptFile) }
                try Task.checkCancellation()
                try await Task.detached(priority: .userInitiated) { try PersonalPhoto.save(bytes) }.value
                hasPhoto = true
                selection = "photo-" + UUID().uuidString
            } catch is CancellationError { }
            catch { issue = "Couldn’t save that photo. Choose another image." }
        }
        .problem($issue)
    }

    private func iconChoice(_ id: String?, _ name: String) -> some View {
        Button {
            guard id != icon else { return }
            Task {
                do {
                    try await UIApplication.shared.setAlternateIconName(id)
                    icon = UIApplication.shared.alternateIconName
                } catch { issue = error.localizedDescription }
            }
        } label: {
            HStack(spacing: 13) {
                Image(id.map { $0 + "-preview" } ?? "Logo")
                    .resizable().frame(width: 47, height: 47).clipShape(RoundedRectangle(cornerRadius: 11))
                Text(name).foregroundStyle(.primary)
                Spacer()
                if id == icon { Image(systemName: "checkmark") }
            }
        }
    }
}
