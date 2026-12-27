import SwiftUI

struct GalleryFade: ViewModifier {
    let enabled: Bool
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        if enabled {
            content.mask {
                VStack(spacing: 0) {
                    if !opaque && contrast != .increased {
                        LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom)
                            .frame(height: 15)
                    }
                    Color.black
                }.ignoresSafeArea(.container, edges: .bottom)
            }
        } else {
            content
        }
    }
}

struct GalleryHeading: ViewModifier {
    let title: String
    @Environment(\.horizontalSizeClass) private var width

    func body(content: Content) -> some View {
        header(content).modifier(PinnedToolbar())
    }

    @ViewBuilder private func header(_ content: Content) -> some View {
        if #available(iOS 26, *) {
            content
                .navigationBarTitleDisplayMode(.inline)
                .toolbarBackground(.hidden, for: .navigationBar)
                .scrollEdgeEffectStyle(.soft, for: .top)
                .toolbar {
                    if width == .regular {
                        ToolbarItem(placement: .title) {
                            Text(title).font(.title2.bold()).accessibilityAddTraits(.isHeader)
                        }.sharedBackgroundVisibility(.hidden)
                    }
                }
        } else {
            content.navigationTitle(width == .regular ? title : "").navigationBarTitleDisplayMode(.inline)
                .toolbarBackground(.hidden, for: .navigationBar)
        }
    }
}

// Folders and devices occupy the same row at every grid setting.
struct GalleryTileMetrics {
    let large: Bool
    let compact: Bool
    static let rowRadius: CGFloat = 20
    static let gridRatio: CGFloat = 1.62
    var radius: CGFloat { large ? 30 : compact ? 19 : 23 }
    var imageRatio: CGFloat { large ? 2.08 : Self.gridRatio }
    var title: Font { (large ? Font.title3 : compact ? .subheadline : .callout).weight(.semibold) }
    var caption: EdgeInsets {
        EdgeInsets(top: 0, leading: large ? 21 : compact ? 11 : 14,
                   bottom: large ? 20 : compact ? 11 : 13, trailing: compact ? 8 : 39)
    }
    var menuBottom: CGFloat { compact ? 0 : large ? 16 : 9 }
}

struct GallerySurface: View {
    let radius: CGFloat

    var body: some View {
        Color.clear.orbitGlass(RoundedRectangle(cornerRadius: radius, style: .continuous))
            .allowsHitTesting(false)
    }
}

enum LibraryPage: Hashable {
    case library, activity, nearby, sessions, search, local, tailscale
    var title: String {
        switch self {
        case .library: "Connections"
        case .activity: "Activity"
        case .nearby: "Nearby"
        case .sessions: "Sessions"
        case .search: "Search"
        case .local: "Local Network"
        case .tailscale: "Tailscale"
        }
    }
    var icon: String {
        switch self {
        case .library: "square.grid.2x2"
        case .activity: "waveform.path.ecg"
        case .nearby: "dot.radiowaves.left.and.right"
        case .sessions: "rectangle.stack"
        case .search: "magnifyingglass"
        case .local: "wifi"
        case .tailscale: Route.tailscale.symbol
        }
    }
}

enum GalleryLayout: String, CaseIterable {
    case grid = "Grid", large = "Large Previews", list = "List"
    var symbol: String {
        switch self {
        case .grid: "square.grid.2x2"
        case .large: "rectangle"
        case .list: "list.bullet"
        }
    }
}

enum GalleryOrder: String, CaseIterable { case saved = "Date Added", name = "Name" }

enum ConnectionTap: String, CaseIterable {
    case choose = "Show Options", screen = "Screen Sharing", ssh = "SSH", files = "Files", tern = "Tern"
    var service: Service? {
        switch self {
        case .choose: nil
        case .screen: .desktop
        case .ssh: .terminal
        case .files: .files
        case .tern: .tern
        }
    }
    var symbol: String { service?.symbol ?? "ellipsis.circle" }
}
