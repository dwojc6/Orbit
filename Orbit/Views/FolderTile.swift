import SwiftUI
import UniformTypeIdentifiers

struct FolderSurface: View {
    let tint: Color
    let radius: CGFloat
    var expanded = false
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var solid
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let dark = scheme == .dark
        ZStack {
            if solid || contrast == .increased {
                shape.fill(Color.surface)
            } else {
                GallerySurface(radius: radius)
                shape.fill(LinearGradient(colors: [
                    tint.opacity(expanded ? 0.10 : dark ? 0.18 : 0.12),
                    tint.opacity(expanded ? 0.03 : 0.05),
                    Color.primary.opacity(dark ? 0.055 : 0.018)
                ], startPoint: .topLeading, endPoint: .bottomTrailing))
            }
            shape.strokeBorder(LinearGradient(colors: [
                .white.opacity(dark ? 0.35 : 0.9), tint.opacity(0.19), .white.opacity(dark ? 0.2 : 0.51)
            ], startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 0.9)
        }.allowsHitTesting(false)
    }
}

/// Scale the artwork independently of Dynamic Type.
private struct FolderMosaic: View {
    let folder: DeviceFolder
    let devices: [Mac]
    let connected: Set<UUID>
    let monitor: Bool
    let wide: Bool
    @Environment(\.colorScheme) private var scheme
    @Environment(\.scenePhase) private var scene

    var body: some View {
        GeometryReader { proxy in
            let gap = min(8, max(3, proxy.size.width * 0.035))
            let columns = wide ? 4 : 2
            let width = (proxy.size.width - CGFloat(columns - 1) * gap) / CGFloat(columns)
            let height = wide ? proxy.size.height : (proxy.size.height - gap) / 2
            if devices.isEmpty {
                Image(systemName: "folder.badge.plus")
                    .symbolRenderingMode(.hierarchical)
                    .font(.system(size: min(proxy.size.width, proxy.size.height) * 0.57))
                    .foregroundStyle(folder.tint.color)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ForEach(0..<4, id: \.self) { index in
                    let shape = RoundedRectangle(cornerRadius: min(14, height * 0.26), style: .continuous)
                    ZStack {
                        shape.fill(.white.opacity(scheme == .dark ? 0.085 : 0.32))
                        shape.strokeBorder(.white.opacity(scheme == .dark ? 0.10 : 0.37), lineWidth: 0.6)
                        if index == 3 && devices.count > 4 {
                            Text("+\(devices.count - 3)").font(.system(size: min(22, height * 0.37), weight: .semibold, design: .rounded))
                                .foregroundStyle(.primary.opacity(0.76)).minimumScaleFactor(0.65).lineLimit(1)
                        } else if index < devices.count {
                            let mac = devices[index]
                            DeviceIcon(model: mac.hardware, wallpaper: mac.cover)
                                .padding(.vertical, height * 0.055).padding(.horizontal, 2)
                                .shadow(color: .black.opacity(0.18), radius: 2, y: 2)
                            if connected.contains(mac.id) || monitor {
                                FolderPresence(mac: mac, monitor: monitor && scene == .active,
                                               active: connected.contains(mac.id), size: min(8, height * 0.17))
                                    .id(mac.id)
                            }
                        }
                    }
                    .opacity(index < devices.count ? 1 : 0.38)
                    .frame(width: max(1,width), height: max(1,height))
                    .position(x: width / 2 + CGFloat(index % columns) * (width + gap),
                              y: height / 2 + CGFloat(index / columns) * (height + gap))
                }
            }
        }.accessibilityHidden(true)
    }
}

private struct FolderPresence: View {
    let mac: Mac
    let monitor: Bool
    let active: Bool
    let size: CGFloat
    private var presence: Presence { StatusCenter.shared.reading(mac.id)?.presence(at: .now) ?? .unknown }
    private struct Probe: Hashable { let device: Mac; let enabled: Bool }

    var body: some View {
        Circle().fill(active || presence == .online ? Color.green : presence == .offline ? .gray : .orange)
            .frame(width: max(4,size), height: max(4,size))
            .overlay(Circle().stroke(.white.opacity(0.83), lineWidth: 1))
            .padding(max(3,size * 0.65)).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .task(id: Probe(device: mac, enabled: monitor && !active)) {
                if monitor && !active { await StatusCenter.shared.monitor(mac) }
            }
    }
}

struct FolderTile<Actions: View>: View {
    let folder: DeviceFolder
    let devices: [Mac]
    let connected: Set<UUID>
    let monitor: Bool
    let list: Bool
    let large: Bool
    let compact: Bool
    let open: () -> Void
    @ViewBuilder let actions: () -> Actions
    @Environment(\.accessibilityReduceMotion) private var reduced

    private var metrics: GalleryTileMetrics { .init(large: large, compact: compact) }

    var body: some View {
        let radius = list ? GalleryTileMetrics.rowRadius : metrics.radius
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        ZStack(alignment: list ? .trailing : compact ? .topTrailing : .bottomTrailing) {
            Button(action: open) {
                Group {
                    if list {
                        HStack(spacing: 14) {
                            mosaic(wide: false).frame(width: 72, height: 54)
                            caption
                            Spacer(minLength: 0)
                        }.padding(.vertical, 9).padding(.leading, 13).padding(.trailing, 45)
                    } else {
                        VStack(alignment: .leading, spacing: 4) {
                            Color.clear.aspectRatio(metrics.imageRatio, contentMode: .fit)
                                .overlay {
                                    mosaic(wide: large).padding(.horizontal, compact ? 8 : 13)
                                        .padding(.bottom, compact ? 3 : 6)
                                }.padding(.top, compact ? 26 : 9)
                            caption.padding(metrics.caption)
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }
                }.contentShape(shape).contentShape(.contextMenuPreview, shape)
            }
            .buttonStyle(OrbitPress())
            .accessibilityLabel(folder.name).accessibilityValue(folder.countLabel)
            .accessibilityHint("Open folder").accessibilityIdentifier("folder." + folder.name)
            .contextMenu(menuItems: actions)
            Menu(content: actions) {
                Image(systemName: "ellipsis").font(.system(size: 16, weight: .semibold))
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }.buttonStyle(.plain)
                .accessibilityLabel("Folder options").accessibilityIdentifier("folderOptions." + folder.name)
                .padding(.trailing, list ? 5 : large ? 8 : 3)
                .padding(.bottom, list ? 0 : metrics.menuBottom)
                .offset(y: compact && !list ? -6 : 0)
        }
        .background { FolderSurface(tint: folder.tint.color, radius: radius) }
        .transition(reduced ? .opacity : .scale(scale: 0.92).combined(with: .opacity))
    }

    private func mosaic(wide: Bool) -> some View {
        FolderMosaic(folder: folder, devices: devices, connected: connected, monitor: monitor, wide: wide)
    }

    private var caption: some View {
        VStack(alignment: .leading, spacing: list ? 4 : 3) {
            Text(folder.name).font(list ? .headline : metrics.title)
                .lineLimit(list ? 2 : 1).minimumScaleFactor(0.8).truncationMode(.middle)
            HStack(spacing: 5) {
                Image(systemName: folder.emblem.rawValue).font(.caption2.weight(.semibold)).foregroundStyle(folder.tint.color)
                Text(folder.countLabel).foregroundStyle(.primary.opacity(0.73))
            }.font(list ? .subheadline : .caption).lineLimit(1).minimumScaleFactor(0.8)
        }
    }
}
