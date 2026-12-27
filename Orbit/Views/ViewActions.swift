import SwiftUI

extension EnvironmentValues {
    var hasVerticalToolbar: Bool {
        #if compiler(>=6.4)
        if #available(iOS 27.1, *) { return toolbarVerticalEdge != nil }
        #endif
        return false
    }
}

extension ToolbarContent {
    @ToolbarContentBuilder func preferVerticalBar() -> some ToolbarContent {
        #if compiler(>=6.4)
        if #available(iOS 27.1, *) {
            axisBehavior(.verticalPreferred)
        } else { self }
        #else
        self
        #endif
    }
}

struct PinnedToolbar: ViewModifier {
    func body(content: Content) -> some View {
        #if compiler(>=6.4)
        if #available(iOS 27, *) {
            content.toolbarMinimizationBehavior(.never, for: .navigationBar)
        } else { content }
        #else
        content
        #endif
    }
}

struct CloseButton: ToolbarContent {
    @Environment(\.dismiss) var dismiss
    var body: some ToolbarContent {
        ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
    }
}

extension View {
    func problem(_ error: Binding<String?>) -> some View {
        alert("Orbit", isPresented: Binding(get: { error.wrappedValue != nil }, set: { if !$0 { error.wrappedValue = nil } })) {
            Button("OK") {}
        } message: { Text(error.wrappedValue ?? "") }
    }
}
