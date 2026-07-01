import SwiftUI

struct SearchHeaderView: View {
    @Binding var text: String
    var isFocused: FocusState<Bool>.Binding
    let onSubmit: () -> Void
    let onOpenSettings: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "magnifyingglass")
                .font(.title2)
                .foregroundStyle(.secondary)
            TextField("Search apps", text: $text)
                .textFieldStyle(.plain)
                .font(.title)
                .focused(isFocused)
                .onSubmit(onSubmit)
            Button(action: onOpenSettings) {
                Label("Settings", systemImage: "gearshape")
                    .labelStyle(.iconOnly)
                    .font(.title3)
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 18)
    }
}

#if DEBUG
#Preview("Search header") {
    @Previewable @State var text = "saf"
    @Previewable @FocusState var focused: Bool
    SearchHeaderView(text: $text, isFocused: $focused, onSubmit: {}, onOpenSettings: {})
        .frame(width: 760)
        .background(.black)
}
#endif
