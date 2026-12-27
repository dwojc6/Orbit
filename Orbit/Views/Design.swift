import SwiftUI
import LocalAuthentication

extension Color {
    static let ink = Color.primary
    static let muted = Color.secondary
    static let sky = Color(uiColor: .systemGroupedBackground)
    static let surface = Color(uiColor: .secondarySystemGroupedBackground)
    static let action = Color(uiColor: UIColor { trait in
        trait.userInterfaceStyle == .dark
            ? UIColor(red: 0.36, green: 0.76, blue: 1, alpha: 1)
            : UIColor(red: 0.0, green: 0.35, blue: 0.84, alpha: 1)
    })
    static let orbit = Color(red: 0.01, green: 0.35, blue: 0.88)
}

struct ActionStyle: ButtonStyle {
    var primary = true
    var compact = false
    @Environment(\.isEnabled) var enabled
    @Environment(\.accessibilityReduceMotion) private var reduced
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(compact ? .subheadline.weight(.semibold) : .headline)
            .frame(maxWidth: .infinity, minHeight: compact ? 46 : 52)
            .foregroundStyle(primary ? Color.white : Color.primary)
            .orbitGlass(Capsule(), interactive: enabled, tint: primary ? Color.orbit : nil)
            .scaleEffect(!reduced && configuration.isPressed ? 0.976 : 1)
            .animation(reduced ? nil : .spring(duration: 0.24, bounce: 0.18), value: configuration.isPressed)
            .background(primary ? Color.orbit : .clear, in: Capsule())
            .opacity(enabled ? (configuration.isPressed ? 0.80 : 1) : 0.42)
            .contentShape(Capsule())
    }
}

struct GroupTitle: View {
    let title: String
    init(_ title: String) { self.title = title }
    var body: some View {
        Text(title).font(.subheadline.weight(.semibold)).textCase(nil).foregroundStyle(.secondary)
    }
}

// Sheets must also conceal content when the scene deactivates.
private struct PrivateSheet: ViewModifier {
    @Environment(\.scenePhase) private var phase
    func body(content: Content) -> some View {
        content.opacity(phase == .active ? 1 : 0)
            .accessibilityHidden(phase != .active)
            .allowsHitTesting(phase == .active)
            .animation(nil, value: phase)
    }
}

extension View {
    func privateWhileInactive() -> some View { modifier(PrivateSheet()) }
}

/// Never reveal profile information before the foreground unlock.
struct LockPlate: View {
    private var symbol: String {
        let auth = LAContext()
        _ = auth.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
        return switch auth.biometryType {
        case .faceID: "faceid"
        case .touchID: "touchid"
        default: "lock.fill"
        }
    }
    var body: some View {
        Color.clear
            .background {
                OrbitBackdrop(allowPersonal: false)
            }
            .ignoresSafeArea()
            .overlay {
                Image(systemName: symbol).font(.system(size: 50, weight: .medium))
                    .foregroundStyle(Color.action).frame(width: 106, height: 106)
                    .orbitGlass(RoundedRectangle(cornerRadius: 32))
                    .shadow(color: .black.opacity(0.16), radius: 14, y: 6)
            }
            .accessibilityElement(children: .ignore).accessibilityLabel("Orbit locked")
    }
}

/// The wallpaper is static so rendering stays available for the desktop.
struct OrbitBackdrop: View {
    var quiet = false
    var allowPersonal = true
    @AppStorage("libraryBackground") private var selection = "Horizon"
    @Environment(\.scenePhase) private var phase
    @Environment(\.colorScheme) private var scheme
    @State private var personal: UIImage?
    private var name: String { allowPersonal ? selection : "Horizon" }
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        ZStack {
            Color(uiColor: .systemGroupedBackground)
            if !reduceTransparency && contrast != .increased {
                if name == "Horizon" {
                    Image("Horizon").resizable().interpolation(.high)
                        .opacity(quiet ? 0.33 : 1)
                } else {
                    GeometryReader { proxy in
                        Group {
                            if name.hasPrefix("photo-") {
                                if let personal, phase == .active { Image(uiImage: personal).resizable().scaledToFill() }
                            } else { Image(name).resizable().scaledToFill() }
                        }
                        .frame(width: proxy.size.width, height: proxy.size.height)
                        .clipped()
                        .overlay(LinearGradient(colors: [(scheme == .dark ? Color.black : .white).opacity(0.60),
                                                         .clear, .clear], startPoint: .top, endPoint: .bottom))
                    }.opacity(quiet ? 0.23 : 0.88)
                }
            }
        }
        .ignoresSafeArea()
        .accessibilityHidden(true).allowsHitTesting(false)
        .task(id: name + (phase == .active ? "active" : "")) {
            personal = nil
            guard name.hasPrefix("photo-"), phase == .active, !reduceTransparency, contrast != .increased else { return }
            let data = await Task.detached { try? Data(contentsOf: PersonalPhoto.file) }.value
            if let data, !Task.isCancelled { personal = UIImage(data: data) }
        }
    }
}

private struct OpticalSurface<S: Shape>: ViewModifier {
    let shape: S
    let interactive: Bool
    let tint: Color?
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    @ViewBuilder func body(content: Content) -> some View {
        if reduceTransparency || contrast == .increased {
            content
                .background(tint ?? Color(uiColor: .secondarySystemGroupedBackground), in: shape)
                .overlay(shape.stroke(.primary.opacity(0.18), lineWidth: 1).allowsHitTesting(false))
        } else if #available(iOS 26.0, *) {
            content.glassEffect(.regular.tint(tint).interactive(interactive), in: shape)
        } else {
            content.background(.thinMaterial, in: shape)
                .background((tint ?? .clear).opacity(0.7), in: shape)
                .overlay(shape.stroke(.white.opacity(0.27), lineWidth: 0.75).allowsHitTesting(false))
        }
    }
}

extension View {
    func orbitGlass<S: Shape>(_ shape: S, interactive: Bool = false, tint: Color? = nil) -> some View {
        modifier(OpticalSurface(shape: shape, interactive: interactive, tint: tint))
    }

    @ViewBuilder func orbitCluster(spacing: CGFloat = 8) -> some View {
        if #available(iOS 26.0, *) {
            GlassEffectContainer(spacing: spacing) { self }
        } else { self }
    }

    @ViewBuilder func zoomFromMac(_ id: UUID?, in space: Namespace.ID) -> some View {
        if let id { navigationTransition(.zoom(sourceID: id, in: space)) }
        else { self }
    }

    func orbitPanel(_ radius: CGFloat = 22) -> some View {
        orbitGlass(RoundedRectangle(cornerRadius: radius, style: .continuous))
    }

    func orbitFormRows() -> some View {
        listRowBackground(FormMaterial())
    }
}

private struct FormMaterial: View {
    @Environment(\.accessibilityReduceTransparency) private var solid
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        if solid || contrast == .increased {
            Color.surface
        } else {
            Rectangle().fill(.ultraThinMaterial)
        }
    }
}

struct OrbitPress: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduced
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.79 : 1)
            .scaleEffect(!reduced && configuration.isPressed ? 0.966 : 1)
            .animation(reduced ? nil : .spring(duration: 0.27, bounce: 0.22), value: configuration.isPressed)
    }
}
