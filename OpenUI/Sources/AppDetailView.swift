import OpenKit
import SwiftUI

struct AppDetailView: View {
    let app: AppEntry?
    @Bindable var model: LauncherModel

    var body: some View {
        if let app {
            VStack(spacing: 14) {
                AppIconView(url: app.url)
                    .frame(width: 96, height: 96)
                    .padding(.top, 8)
                Text(app.name)
                    .font(.title2.weight(.semibold))
                    .multilineTextAlignment(.center)
                VStack(spacing: 4) {
                    if let version = app.version {
                        Text("Version \(version)").foregroundStyle(.secondary)
                    }
                    if let bundleID = app.bundleID {
                        Text(bundleID).font(.caption).foregroundStyle(.tertiary)
                    }
                    Text(app.url.path(percentEncoded: false))
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .lineLimit(2)
                        .truncationMode(.middle)
                }
                .multilineTextAlignment(.center)
                HStack(spacing: 10) {
                    Button { model.submit(app) } label: {
                        Label("Open", systemImage: "arrow.up.forward.app.fill")
                    }
                    .buttonStyle(.borderedProminent)
                    Button { model.revealInFinder(app) } label: {
                        Label("Reveal", systemImage: "folder")
                    }
                    .buttonStyle(.bordered)
                }
                .padding(.top, 6)
                Spacer()
            }
            .padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        } else {
            ContentUnavailableView("No matches", systemImage: "magnifyingglass")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}
