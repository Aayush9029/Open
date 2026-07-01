import OpenKit
import SwiftUI

/// Generic master/detail search panel: a large search field over a scrolling list
/// with a detail pane, arrow-key navigation, and return-to-submit. Adapted from Kopi.
public struct PanelSearchLayout<Item: SearchItem, Row: View, Detail: View>: View {
    private let items: [Item]
    @Binding private var searchText: String
    @Binding private var selection: Item?
    private let prompt: String
    private let onSubmit: (Item) -> Void
    @ViewBuilder private let row: (Item, Bool) -> Row
    @ViewBuilder private let detail: (Item?) -> Detail
    @FocusState private var searchFocused: Bool

    public init(
        items: [Item],
        searchText: Binding<String>,
        selection: Binding<Item?>,
        prompt: String = "Search",
        onSubmit: @escaping (Item) -> Void,
        @ViewBuilder row: @escaping (Item, Bool) -> Row,
        @ViewBuilder detail: @escaping (Item?) -> Detail
    ) {
        self.items = items
        self._searchText = searchText
        self._selection = selection
        self.prompt = prompt
        self.onSubmit = onSubmit
        self.row = row
        self.detail = detail
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Divider()
            content
        }
        .onAppear {
            if selection == nil { selection = items.first }
            searchFocused = true
        }
        .onKeyPress(.upArrow) { move(-1); return .handled }
        .onKeyPress(.downArrow) { move(1); return .handled }
    }

    private var header: some View {
        TextField(prompt, text: $searchText)
            .textFieldStyle(.plain)
            .font(.system(size: 26, weight: .regular))
            .focused($searchFocused)
            .padding(.horizontal, 20)
            .padding(.vertical, 16)
            .onSubmit { if let selection { onSubmit(selection) } }
    }

    private var content: some View {
        HStack(spacing: 0) {
            sidebar
            Divider()
            detail(selection)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var sidebar: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: false) {
                LazyVStack(alignment: .leading, spacing: 4) {
                    ForEach(items) { item in
                        row(item, item == selection)
                            .id(item.id)
                            .contentShape(.rect)
                            .onTapGesture { selection = item }
                            .simultaneousGesture(TapGesture(count: 2).onEnded { onSubmit(item) })
                    }
                }
                .padding(8)
            }
            .frame(width: 240)
            .onChange(of: selection) { _, value in
                guard let value else { return }
                withAnimation(.easeOut(duration: 0.12)) {
                    proxy.scrollTo(value.id, anchor: .center)
                }
            }
        }
    }

    private func move(_ offset: Int) {
        guard !items.isEmpty else { return }
        guard let current = selection, let index = items.firstIndex(of: current) else {
            selection = items.first
            return
        }
        let next = (index + offset + items.count) % items.count
        selection = items[next]
    }
}
