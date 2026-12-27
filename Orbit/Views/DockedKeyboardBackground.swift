import UIKit
import SwiftUI

// Match the accessory tint behind the keyboard corners.
struct DockedKeyboardBackground: UIViewRepresentable {
    static let tint = UIColor { traits in
        traits.userInterfaceStyle == .dark ? UIColor(red: 0.13, green: 0.13, blue: 0.14, alpha: 1)
            : UIColor(red: 0.78, green: 0.79, blue: 0.81, alpha: 1)
    }

    static func needsBacking(coveredHeight: CGFloat) -> Bool {
        // A hardware shortcut strip can leave a 62-point inset after rotation.
        coveredHeight > SessionKeyboard.accessoryHeight + 48
    }

    private final class Container: UIView {
        let backing = UIView()

        override func layoutSubviews() {
            super.layoutSubviews()
            let coveredHeight = bounds.maxY - keyboardLayoutGuide.layoutFrame.minY
            backing.isHidden = !DockedKeyboardBackground.needsBacking(coveredHeight: coveredHeight)
        }
    }

    func makeUIView(context: Context) -> UIView {
        let view = Container()
        view.isUserInteractionEnabled = false
        view.clipsToBounds = true
        view.keyboardLayoutGuide.usesBottomSafeArea = false
        view.keyboardLayoutGuide.followsUndockedKeyboard = false
        let backing = view.backing
        backing.isHidden = true
        backing.translatesAutoresizingMaskIntoConstraints = false
        backing.backgroundColor = Self.tint
        view.addSubview(backing)
        NSLayoutConstraint.activate([
            backing.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            backing.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            backing.topAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor, constant: SessionKeyboard.accessoryHeight),
            backing.heightAnchor.constraint(equalTo: view.heightAnchor)
        ])
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {}
}
