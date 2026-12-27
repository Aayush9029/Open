import OpenKit
import SwiftUI

struct SearchHeaderView: View {
    let model: LauncherModel
    var isFocused: FocusState<Bool>.Binding
    let onSubmit: () -> Void
    let onMove: (Int) -> Bool
    let onDelete: () -> Bool

    var body: some View {
        HStack(spacing: PanelMetrics.padding) {
            if model.scope == .root {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 20))
                    .frame(width: PanelMetrics.iconSize)
                    .foregroundStyle(.secondary)
            } else {
                Button { model.leaveScope() } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 18, weight: .medium))
                        .frame(width: PanelMetrics.iconSize, height: 29, alignment: .leading)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .accessibilityLabel("Back")
            }
            SearchField(model: model, onSubmit: onSubmit, onMove: onMove, onDelete: onDelete)
                .focused(isFocused)
        }
        .padding(.horizontal, PanelMetrics.content)
        .padding(.vertical, 18)
    }
}

#if DEBUG
#Preview("Search header") {
    @Previewable @FocusState var focused: Bool
    SearchHeaderView(model: .preview(searchText: "saf"), isFocused: $focused, onSubmit: {}, onMove: { _ in true }, onDelete: { false })
        .frame(width: 760)
        .background(.black)
}
#endif
