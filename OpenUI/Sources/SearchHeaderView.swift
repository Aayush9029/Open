import OpenKit
import SwiftUI

struct SearchHeaderView: View {
    let model: LauncherModel
    var isFocused: FocusState<Bool>.Binding
    let onSubmit: () -> Void
    let onMove: (Int) -> Bool
    let onDelete: () -> Bool
    let onOpenSettings: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            if model.scope == .root {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 20))
                    .foregroundStyle(.secondary)
            } else {
                Button { model.leaveScope() } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 18, weight: .medium))
                        .frame(width: 24)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .accessibilityLabel("Back")
            }
            SearchField(model: model, onSubmit: onSubmit, onMove: onMove, onDelete: onDelete)
                .focused(isFocused)
            Button(action: onOpenSettings) {
                Image(systemName: "gearshape")
                    .font(.system(size: 16))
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
    @Previewable @FocusState var focused: Bool
    SearchHeaderView(model: .preview(searchText: "saf"), isFocused: $focused, onSubmit: {}, onMove: { _ in true }, onDelete: { false }, onOpenSettings: {})
        .frame(width: 760)
        .background(.black)
}
#endif
