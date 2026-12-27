import UIKit
import rootshellVNC
import SwiftTerm

/// UIKit owns the keyboard. Orbit supplies only the shortcut row.
@MainActor
final class SessionKeyboard: UIInputView {
    static let accessoryHeight: CGFloat = 44

    struct Key {
        let name: String
        let icon: String?
        let caption: String?
        let active: () -> Bool
        let press: () -> Void

        init(_ name: String, _ icon: String? = nil, text: String? = nil,
             active: @escaping () -> Bool = { false }, press: @escaping () -> Void) {
            self.name = name
            self.icon = icon
            self.caption = text
            self.active = active
            self.press = press
        }
    }

    private let keys: [Key]
    private let navigation: [Key]
    private var contextKeys: [Key] = []
    private let functions: [Key]
    private enum Page { case main, extras, functions }
    private var page: Page = .main
    private let strip = UIScrollView()
    private var extraButtons: [UIButton] = []
    private let priority: [Int]
    private var buttons: [UIButton] = []
    private var visible = Set<Int>()
    private let more = UIButton(type: .system)
    private let hide = UIButton(type: .system)
    private let backdrop = UIView()

    // Priority chooses the visible keys without changing their order.
    private init(keys: [Key], priority: [Int], navigation: [Key], functions: [Key] = [],
                 desktop: Bool, dismiss: @escaping () -> Void) {
        self.keys = keys
        self.priority = priority
        self.navigation = navigation
        self.functions = functions
        super.init(frame: CGRect(x: 0, y: 0, width: 375, height: Self.accessoryHeight), inputViewStyle: .keyboard)
        autoresizingMask = .flexibleWidth
        semanticContentAttribute = .forceLeftToRight
        // Use a steady background for contrast over remote pixels.
        backdrop.isUserInteractionEnabled = false
        backdrop.backgroundColor = UIColor { traits in
            traits.userInterfaceStyle == .dark ? UIColor(red: 0.13, green: 0.13, blue: 0.14, alpha: 1)
                : UIColor(red: 0.855, green: 0.864, blue: 0.88, alpha: 1)
        }
        backdrop.layer.cornerCurve = .continuous
        backdrop.layer.cornerRadius = 20
        backdrop.layer.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
        addSubview(backdrop)
        for key in keys {
            let button = UIButton(type: .system)
            style(button, name: key.name, icon: key.icon, text: key.caption)
            button.addAction(UIAction { [weak self] _ in self?.perform(key) }, for: .touchUpInside)
            button.accessibilityIdentifier = "sessionKey." + key.name
            buttons.append(button)
        }
        style(more, name: "More keys", icon: "ellipsis.circle")
        more.accessibilityIdentifier = "moreSessionKeys"
        more.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            show(page == .main ? .extras : .main)
        }, for: .touchUpInside)
        strip.contentInsetAdjustmentBehavior = .never
        strip.showsHorizontalScrollIndicator = false
        strip.delaysContentTouches = false
        strip.isHidden = true
        addSubview(strip)
        style(hide, name: "Hide keyboard", icon: "keyboard.chevron.compact.down")
        hide.accessibilityIdentifier = desktop ? "hideMacKeyboard" : "hideTerminalKeyboard"
        hide.addAction(UIAction { _ in dismiss() }, for: .touchUpInside)
        refresh()
    }

    required init?(coder: NSCoder) { nil }

    private func style(_ button: UIButton, name: String, icon: String?, text: String? = nil) {
        button.accessibilityLabel = name
        button.tintColor = .label
        button.setPreferredSymbolConfiguration(.init(pointSize: 17, weight: .medium), forImageIn: .normal)
        if let icon, let image = UIImage(systemName: icon) { button.setImage(image, for: .normal) }
        else {
            button.setTitle(text ?? name, for: .normal)
            button.titleLabel?.font = .systemFont(ofSize: 15, weight: .medium)
        }
        addSubview(button)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        backdrop.frame = bounds
        let area = bounds.inset(by: safeAreaInsets)
        guard area.width > 0 else { return }
        let capacity = max(1, Int(area.width / 44) - 2)
        let next = Set(priority.prefix(capacity))
        if next != visible {
            visible = next
            show(.main)
        }
        let order = visible.sorted()
        let width = min(54, area.width / CGFloat(order.count + 2))
        let overflow = area.width - CGFloat(order.count + 2) * width
        // Keep dismissal at the trailing edge at every width.
        let gaps = order.indices.filter { i in
            i > 0 && (keys[order[i]].name == "Escape" || keys[order[i]].icon == "arrow.left")
        }
        var x = area.minX
        for i in order.indices {
            if gaps.contains(i) { x += overflow / CGFloat(gaps.count + 1) }
            buttons[order[i]].frame = CGRect(x: x, y: 0, width: width, height: bounds.height)
            x += width
        }
        hide.frame = CGRect(x: area.maxX - width, y: 0, width: width, height: bounds.height)
        more.frame = hide.frame.offsetBy(dx: -width, dy: 0)
        strip.frame = CGRect(x: area.minX, y: 0, width: max(0, more.frame.minX - area.minX), height: bounds.height)
        let stride = max(46, min(60, strip.bounds.width / CGFloat(max(1, extraButtons.count))))
        for (index, button) in extraButtons.enumerated() {
            button.frame = CGRect(x: CGFloat(index) * stride, y: 0, width: stride, height: bounds.height)
        }
        strip.contentSize = CGSize(width: CGFloat(extraButtons.count) * stride, height: bounds.height)
    }

    // Use inline controls because the keyboard can cover an iPad submenu.
    private func show(_ next: Page) {
        page = next
        for i in buttons.indices { buttons[i].isHidden = page != .main || !visible.contains(i) }
        more.setImage(UIImage(systemName: page == .main ? "ellipsis.circle" : "chevron.backward.circle"), for: .normal)
        more.accessibilityLabel = page == .main ? "More keys" : "Back to shortcuts"
        strip.isHidden = page == .main
        extraButtons.forEach { $0.removeFromSuperview() }
        extraButtons.removeAll()
        strip.contentOffset = .zero
        if page != .main {
            var extra = page == .functions ? functions : contextKeys + keys.indices.filter { !visible.contains($0) }.map { keys[$0] } + navigation
            if page == .extras && !functions.isEmpty {
                extra.insert(Key("Function Keys", text: "fn") { [weak self] in self?.show(.functions) }, at: 0)
            }
            for key in extra {
                let button = UIButton(type: .system)
                style(button, name: key.name, icon: key.icon, text: key.caption)
                button.addAction(UIAction { [weak self] _ in
                    guard let self else { return }
                    let old = page
                    perform(key)
                    if page == old { show(.main) }
                }, for: .touchUpInside)
                if key.active() { button.tintColor = .systemBlue; button.accessibilityTraits.insert(.selected) }
                strip.addSubview(button)
                extraButtons.append(button)
            }
        }
        refresh()
        setNeedsLayout()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil && page != .main { show(.main) }
    }

    private func perform(_ key: Key) {
        key.press()
        refresh()
    }

    @objc private func resetModifier(_ note: Notification) { refresh() }

    func refresh() {
        for (button, key) in zip(buttons, keys) {
            let active = key.active()
            button.tintColor = active ? .systemBlue : .label
            button.accessibilityTraits = active ? [.button, .selected] : .button
            button.backgroundColor = active ? UIColor.systemBlue.withAlphaComponent(0.15) : .clear
            button.layer.cornerRadius = 12
        }
        let hidden = keys.indices.filter { !visible.contains($0) }.map { keys[$0] }
        more.tintColor = hidden.contains { $0.active() } ? .systemBlue : .label
    }
}

extension SessionKeyboard {
    static func desktop(capture: VNCKeyboardCapture, client: VNCSession, mac: Bool, profile: ShortcutProfile = .standard) -> SessionKeyboard {
        typealias K = KeyboardInputHandler
        let handler = K(
            sendKeyEvent: { [weak client] down, key in client?.sendKeyEvent(downFlag: down, key: key) },
            usesAppleModifierConvention: { [weak client] in client?.serverUsesAppleModifierConvention == true }
        )
        func modifier(_ name: String, _ image: String, _ flag: VNCKeyboardModifiers) -> Key {
            Key(name, image, active: { [weak capture] in capture?.supplementalModifiers.contains(flag) == true }) { [weak capture] in
                capture?.supplementalModifiers.formSymmetricDifference(flag)
            }
        }
        func special(_ name: String, _ image: String?, _ symbol: UInt32, text: String? = nil) -> Key {
            Key(name, image, text: text) { [weak capture] in
                guard let capture, capture.softwareKeyboardRequested else { return }
                capture.noteExternalInput()
                handler.handleKeysymTap(symbol, supplementalModifiers: capture.supplementalModifiers)
                capture.supplementalModifiers = []
            }
        }
        func edit(_ name: String, _ icon: String, _ letter: Character, shift: Bool = false) -> Key {
            Key(name, icon) { [weak capture] in
                guard let capture, capture.softwareKeyboardRequested else { return }
                capture.supplementalModifiers = []
                capture.noteExternalInput()
                var modifiers: VNCKeyboardModifiers = mac ? .command : .control
                if shift { modifiers.insert(.shift) }
                handler.handleKeyTap(letter, supplementalModifiers: modifiers)
            }
        }
        let keys = [
            edit("Undo", "arrow.uturn.backward", "z"), edit("Redo", "arrow.uturn.forward", "z", shift: true),
            edit("Paste on computer", "doc.on.clipboard", "v"),
            special("Escape", nil, K.keysymEscape, text: "esc"), special("Tab", "arrow.right.to.line", K.keysymTab),
            modifier("Control", "control", .control), modifier("Option", "option", .option),
            modifier("Command", "command", .command), modifier("Shift", "shift", .shift),
            special("Left", "arrow.left", K.keysymLeft), special("Up", "arrow.up", K.keysymUp),
            special("Down", "arrow.down", K.keysymDown), special("Right", "arrow.right", K.keysymRight)
        ]
        let contextual: [Key] = mac ? profile.keys.map { item in
            Key(item.name, text: item.caption) { [weak capture] in
                guard let capture, capture.softwareKeyboardRequested else { return }
                capture.supplementalModifiers = []
                capture.noteExternalInput()
                handler.handleKeyTap(item.key, supplementalModifiers: item.flags)
            }
        } : []
        let navigation = [
            special("Home", "arrow.up.to.line", K.keysymHome), special("End", "arrow.down.to.line", K.keysymEnd),
            special("Page Up", nil, K.keysymPageUp, text: "pg↑"), special("Page Down", nil, K.keysymPageDown, text: "pg↓"),
            special("Forward Delete", "delete.forward", K.keysymDelete)
        ]
        let functions = (1...12).map { special("F\($0)", nil, K.keysymForFunctionKey($0)) }
        let bar = SessionKeyboard(keys: keys, priority: [7, 5, 9, 12, 10, 11, 6, 8, 3, 4, 2, 0, 1],
                                  navigation: navigation, functions: functions,
                                  desktop: true) { [weak capture] in
            capture?.supplementalModifiers = []
            capture?.softwareKeyboardRequested = false
        }
        bar.contextKeys = contextual
        capture.onSupplementalModifiersConsumed = { [weak capture, weak bar] in
            capture?.supplementalModifiers = []
            bar?.refresh()
        }
        return bar
    }
}

extension SessionKeyboard {
    static func terminal(_ view: TerminalView, workspace: Bool) -> SessionKeyboard {
        func key(_ name: String, _ icon: String? = nil, text: String? = nil,
                 active: @escaping () -> Bool = { false }, press: @escaping (TerminalView) -> Void) -> Key {
            Key(name, icon, text: text, active: active) { [weak view] in
                guard let view, view.isFirstResponder else { return }
                press(view)
            }
        }
        func bytes(_ name: String, _ value: UInt8, _ icon: String? = nil, text: String? = nil) -> Key {
            key(name, icon, text: text) { view in
                view.controlModifier = false
                view.metaModifier = false
                view.send([value])
            }
        }
        func navigationKey(_ name: String, _ code: String, icon: String? = nil, text: String? = nil) -> Key {
            key(name, icon, text: text) { view in
                let sequence = cursor(code, application: view.getTerminal().applicationCursor,
                                      control: view.controlModifier, meta: view.metaModifier)
                view.controlModifier = false
                view.metaModifier = false
                view.send(txt: sequence)
            }
        }
        var keys = [
            bytes("Escape", 27, text: "esc"), bytes("Tab", 9, "arrow.right.to.line"),
            key("Control", "control", active: { [weak view] in view?.controlModifier == true }) {
                $0.metaModifier = false
                $0.controlModifier.toggle()
            },
            key("Option", "option", active: { [weak view] in view?.metaModifier == true }) {
                $0.controlModifier = false
                $0.metaModifier.toggle()
            },
            navigationKey("Left", "D", icon: "arrow.left"), navigationKey("Up", "A", icon: "arrow.up"),
            navigationKey("Down", "B", icon: "arrow.down"), navigationKey("Right", "C", icon: "arrow.right"),
            bytes("Interrupt", 3, text: "^C"), bytes("End of input", 4, text: "^D"),
            bytes("Clear screen", 12, text: "^L")
        ]
        var priority = [2, 0, 5, 6, 4, 7, 1, 3, 8, 10, 9]
        if workspace {
            priority.insert(keys.count, at: 6)
            keys.append(bytes("tmux prefix", 2, text: "^B"))
        }
        let symbols = ["~", "/", "|", "-", "_"].map { symbol in
            key(symbol) { $0.insertText(symbol) }
        }
        priority += (keys.count..<(keys.count + symbols.count))
        keys += symbols
        let navigation = [
            navigationKey("Home", "H", icon: "arrow.up.to.line"), navigationKey("End", "F", icon: "arrow.down.to.line"),
            navigationKey("Page Up", "5~", text: "pg↑"), navigationKey("Page Down", "6~", text: "pg↓"),
            navigationKey("Forward Delete", "3~", icon: "delete.forward")
        ]
        let bar = SessionKeyboard(keys: keys, priority: priority, navigation: navigation, desktop: false) { [weak view] in
            _ = view?.resignFirstResponder()
        }
        for name in [Notification.Name.terminalViewControlModifierReset, .terminalViewMetaModifierReset] {
            NotificationCenter.default.addObserver(bar, selector: #selector(resetModifier(_:)), name: name, object: view)
        }
        return bar
    }

    nonisolated static func cursor(_ suffix: String, application: Bool, control: Bool, meta: Bool) -> String {
        let modifier = (control ? 4 : 0) + (meta ? 2 : 0)
        if suffix.hasSuffix("~") {
            let parameter = modifier == 0 ? "" : ";\(1 + modifier)"
            return "\u{1b}[" + String(suffix.dropLast()) + parameter + "~"
        }
        if modifier > 0 { return "\u{1b}[1;\(1 + modifier)" + suffix }
        return (application ? "\u{1b}O" : "\u{1b}[") + suffix
    }
}
