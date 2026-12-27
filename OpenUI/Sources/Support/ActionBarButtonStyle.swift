import SwiftUI

/// Glass capsule button for the bottom action bar, taller than the stock `.glass` style.
struct ActionBarButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .padding(.horizontal, 14)
            .frame(height: PanelMetrics.buttonHeight)
            .contentShape(.capsule)
            .glassEffect(.regular.interactive(), in: .capsule)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.snappy(duration: 0.15), value: configuration.isPressed)
    }
}

extension ButtonStyle where Self == ActionBarButtonStyle {
    static var actionBar: Self { .init() }
}

#if DEBUG
#Preview("Action bar buttons") {
    HStack(spacing: 8) {
        Button("Open Application") {}
        Button("Actions") {}
    }
    .buttonStyle(.actionBar)
    .padding(32)
    .background(.black.opacity(0.6))
}
#endif
