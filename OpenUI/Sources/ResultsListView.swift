import OpenKit
import SwiftUI

struct ResultsListView: View {
    let apps: [AppEntry]
    let query: String
    let selection: AppEntry?
    let aliasMap: [String: [String]]
    let matchedAlias: (AppEntry) -> String?
    let shortcutHint: (Int) -> String?
    let onSelect: (AppEntry) -> Void
    let onOpen: (AppEntry) -> Void

    private var header: LocalizedStringKey {
        query.isEmpty ? "All Apps" : "Results"
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                Group {
                    if apps.isEmpty, !query.isEmpty {
                        ContentUnavailableView.search(text: query)
                            .frame(maxWidth: .infinity)
                            .padding(.horizontal, 18)
                            .padding(.top, 72)
                    } else {
                        LazyVStack(alignment: .leading, spacing: 2) {
                            Text(header)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 18)
                                .padding(.vertical, 6)
                            ForEach(Array(apps.enumerated()), id: \.element.id) { index, app in
                                AppRowView(
                                    app: app,
                                    query: query,
                                    alias: matchedAlias(app),
                                    aliases: app.bundleID.flatMap { aliasMap[$0] } ?? [],
                                    shortcutHint: shortcutHint(index),
                                    isSelected: app == selection
                                )
                                .id(app.id)
                                .onTapGesture { onSelect(app) }
                                .simultaneousGesture(TapGesture(count: 2).onEnded { onOpen(app) })
                            }
                        }
                        .padding(.horizontal, 8)
                    }
                }
                .padding(.bottom, 84)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .scrollIndicators(.hidden)
            .onChange(of: selection) { _, selected in
                guard let selected else { return }
                withAnimation(.easeOut(duration: 0.1)) {
                    proxy.scrollTo(selected.id, anchor: .center)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
}

#if DEBUG
#Preview("Results") {
    ResultsListView(
        apps: AppEntry.previewSamples,
        query: "",
        selection: AppEntry.previewSamples.first,
        aliasMap: ["com.apple.Music": ["tunes"]],
        matchedAlias: { _ in nil },
        shortcutHint: { "\($0 + 1)" },
        onSelect: { _ in },
        onOpen: { _ in }
    )
    .frame(width: 760, height: 400)
    .background(.black)
}

#Preview("Results — empty search") {
    ResultsListView(
        apps: [],
        query: "xyz",
        selection: nil,
        aliasMap: [:],
        matchedAlias: { _ in nil },
        shortcutHint: { _ in nil },
        onSelect: { _ in },
        onOpen: { _ in }
    )
    .frame(width: 760, height: 400)
    .background(.black)
}
#endif
