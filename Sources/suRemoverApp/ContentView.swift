import RemoverCore
import SwiftUI

struct ContentView: View {
    @ObservedObject var model: ScanModel
    @State private var isDropTarget = false

    var body: some View {
        NavigationSplitView {
            sidebar.navigationSplitViewColumnWidth(min: 200, ideal: 240, max: 340)
        } detail: {
            detail.frame(minWidth: 480, minHeight: 360)
        }
        .dropDestination(for: URL.self) { urls, _ in
            model.open(urls)
            return true
        } isTargeted: { isDropTarget = $0 }
        .overlay { if isDropTarget { DropHighlight() } }
        // Apps dropped on the Dock icon arrive here.
        .onOpenURL { model.open([$0]) }
        .alert("Cannot scan this", isPresented: showsDropError) {
            Button("OK") {}
        } message: {
            Text(model.dropError ?? "")
        }
        .task { await model.loadApps() }
        .onChange(of: model.selection) { _ in model.scan() }
        .onChange(of: model.measureSizes) { _ in model.scan() }
    }

    private var showsDropError: Binding<Bool> {
        Binding { model.dropError != nil } set: { if !$0 { model.dropError = nil } }
    }

    private var sidebar: some View {
        List(model.visibleApps, id: \.path, selection: $model.selection) { app in
            Label {
                Text(app.displayName).lineLimit(1)
            } icon: {
                FileIcon(path: app.path, size: 20)
            }
            .help(app.path)
        }
        .searchable(text: $model.search, placement: .sidebar, prompt: "Search apps")
        .overlay {
            if model.isLoadingApps && model.apps.isEmpty {
                ProgressView()
            } else if model.visibleApps.isEmpty {
                Text(model.search.isEmpty ? "No apps found" : "No matching apps").foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder private var detail: some View {
        if let report = model.report {
            ReportView(model: model, report: report)
        } else if let message = model.errorMessage {
            Placeholder(symbol: "exclamationmark.triangle", title: "Could not scan this app", message: message)
        } else if model.selection != nil {
            ProgressView("Scanning…")
        } else {
            Placeholder(symbol: "magnifyingglass", title: "Choose an app, or drop one here",
                        message: "See the files it keeps on this Mac. Nothing is changed or removed.")
        }
    }
}

struct ReportView: View {
    @ObservedObject var model: ScanModel
    let report: ScanReport

    var body: some View {
        VStack(spacing: 0) {
            header.padding(16)
            Divider()
            List {
                notices
                ForEach(model.groups, id: \.confidence) { group in
                    // A plain row, not a section header: a pinned header can lag behind
                    // the scroll position and label guesses as certain.
                    GroupHeader(confidence: group.confidence, items: group.items)
                    ForEach(group.items, id: \.path) { ItemRow(item: $0, showsSize: hasSizes) }
                }
            }
            .listStyle(.inset)
        }
        .navigationTitle(report.app.displayName)
        .toolbar {
            ToolbarItemGroup {
                Picker("Show", selection: $model.minimum) {
                    Text("All matches").tag(Confidence.low)
                    Text("Medium and high").tag(Confidence.medium)
                    Text("High only").tag(Confidence.high)
                }
                .help("Choose how certain a match must be to appear")
                Picker("Sort", selection: $model.sort) {
                    Text("By category").tag(SortOrder.category)
                    Text("By size").tag(SortOrder.size)
                }
                .help("Sort each group. Sorting by size measures disk space first.")
                Toggle(isOn: $model.measureSizes) { Label("Sizes", systemImage: "internaldrive") }
                    .help("Measure disk space. macOS may ask for permission to read other apps' data.")
                Button { model.scan() } label: { Label("Scan Again", systemImage: "arrow.clockwise") }
                    .help("Scan again")
            }
        }
    }

    private var hasSizes: Bool { report.items.contains { $0.size != nil } }

    private var header: some View {
        HStack(spacing: 14) {
            FileIcon(path: report.app.path, size: 56)
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(report.app.displayName).font(.title2.bold())
                    if let version = report.app.version { Text(version).foregroundStyle(.secondary) }
                }
                Text(report.app.bundleID).font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
            }
            Spacer()
            if model.isScanning { ProgressView().controlSize(.small) }
            VStack(alignment: .trailing, spacing: 3) {
                let items = model.groups.flatMap(\.items)
                Text(items.count == 1 ? "1 item" : "\(items.count) items").font(.headline)
                if let total = ScanModel.totalSizeText(items) { Text(total).foregroundStyle(.secondary) }
            }
        }
    }

    @ViewBuilder private var notices: some View {
        ForEach(report.warnings, id: \.self) { warning in
            Label(warning, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
        }
        if !report.unreadable.isEmpty {
            HStack {
                Label("Some folders could not be read, so results may be incomplete.", systemImage: "lock.fill")
                    .help(report.unreadable.joined(separator: "\n"))
                Spacer()
                Button("Open Full Disk Access…") {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") {
                        NSWorkspace.shared.open(url)
                    }
                }
            }
        }
    }
}

struct GroupHeader: View {
    let confidence: Confidence
    let items: [FoundItem]

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: confidence.symbol).foregroundStyle(confidence.color)
            Text(confidence.title).fontWeight(.semibold)
            Text(confidence.explanation).foregroundStyle(.secondary)
            Spacer()
            Text(summary).foregroundStyle(.secondary).monospacedDigit()
        }
        .padding(.top, 10)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    private var summary: String {
        let count = items.count == 1 ? "1 item" : "\(items.count) items"
        return ScanModel.totalSizeText(items).map { "\(count), \($0)" } ?? count
    }
}

struct ItemRow: View {
    let item: FoundItem
    let showsSize: Bool

    var body: some View {
        HStack(spacing: 10) {
            FileIcon(path: item.path, size: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text((item.path as NSString).lastPathComponent).lineLimit(1).truncationMode(.middle)
                Text(folder).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                Text(item.reason).font(.caption).foregroundStyle(.secondary)
            }
            .help(item.path)
            Spacer(minLength: 12)
            if item.isShared { Tag(text: "May be shared", color: .orange) }
            if item.requiresAdmin { Tag(text: "Admin", color: .blue) }
            Tag(text: item.category.rawValue, color: .secondary)
            if showsSize {
                Text(item.size.map { $0.formatted(.byteCount(style: .file)) } ?? "Unknown")
                    .foregroundStyle(.secondary).monospacedDigit().frame(width: 76, alignment: .trailing)
            }
            Button(action: reveal) { Image(systemName: "arrow.right.circle") }
                .buttonStyle(.borderless)
                .help("Show in Finder")
                .accessibilityLabel("Show in Finder")
        }
        .padding(.vertical, 3)
        .contextMenu {
            Button("Show in Finder", action: reveal)
            Button("Copy Path") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(item.path, forType: .string)
            }
        }
    }

    private var folder: String {
        ((item.path as NSString).deletingLastPathComponent as NSString).abbreviatingWithTildeInPath
    }

    private func reveal() {
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: item.path)])
    }
}

struct Tag: View {
    let text: String
    let color: Color

    var body: some View {
        Text(text).font(.caption2).lineLimit(1).fixedSize()
            .padding(.horizontal, 6).padding(.vertical, 2)
            .foregroundStyle(color)
            .background(color.opacity(0.12), in: Capsule())
    }
}

struct FileIcon: View {
    let path: String
    let size: CGFloat

    var body: some View {
        Image(nsImage: NSWorkspace.shared.icon(forFile: path))
            .resizable().frame(width: size, height: size).accessibilityHidden(true)
    }
}

struct DropHighlight: View {
    var body: some View {
        RoundedRectangle(cornerRadius: 10)
            .strokeBorder(Color.accentColor, lineWidth: 3)
            .background(Color.accentColor.opacity(0.08))
            .overlay {
                Label("Drop to scan", systemImage: "arrow.down.app")
                    .font(.title3.bold())
                    .padding(.horizontal, 18).padding(.vertical, 12)
                    .background(.regularMaterial, in: Capsule())
            }
            .allowsHitTesting(false)
    }
}

struct Placeholder: View {
    let symbol: String
    let title: String
    let message: String

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: symbol).font(.system(size: 36)).foregroundStyle(.tertiary)
            Text(title).font(.title3.bold())
            Text(message).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 360)
        }
        .padding()
    }
}

extension Confidence {
    var title: String {
        switch self {
        case .high: "High"
        case .medium: "Medium"
        case .low: "Low"
        }
    }

    var explanation: String {
        switch self {
        case .high: "Belongs to the app"
        case .medium: "Probably the app's, check first"
        case .low: "A guess, may belong to something else"
        }
    }

    var symbol: String {
        switch self {
        case .high: "checkmark.circle.fill"
        case .medium: "circle.lefthalf.filled"
        case .low: "questionmark.circle"
        }
    }

    var color: Color {
        switch self {
        case .high: .green
        case .medium: .orange
        case .low: .secondary
        }
    }
}
