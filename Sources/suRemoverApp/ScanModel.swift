import Foundation
import RemoverCore

enum SortOrder: Hashable {
    case category
    /// Largest first. Needs sizes to be measured.
    case size
}

/// State behind the window. Scans run off the main thread; nothing here changes files.
@MainActor
final class ScanModel: ObservableObject {
    @Published private(set) var apps: [AppIdentity] = []
    @Published private(set) var isLoadingApps = false
    @Published private(set) var report: ScanReport?
    @Published private(set) var isScanning = false
    @Published private(set) var errorMessage: String?
    /// Why a dropped file was not accepted. Shown as an alert.
    @Published var dropError: String?

    /// Path of the selected app.
    @Published var selection: String?
    @Published var search = ""
    @Published var minimum = Confidence.low
    /// Off by default: reading inside other apps' containers can make macOS ask for permission.
    @Published var measureSizes = false {
        didSet { if !measureSizes && sort == .size { sort = .category } }
    }
    /// Applies inside each confidence group, so a large guess never outranks a certain match.
    @Published var sort = SortOrder.category {
        didSet { if sort == .size && !measureSizes { measureSizes = true } }
    }

    private let scanner: RemoverCore.Scanner
    /// Apps opened from outside the Applications folders.
    private var openedApps: [AppIdentity] = []
    private(set) var scanTask: Task<Void, Never>?

    init(scanner: RemoverCore.Scanner = .init()) {
        self.scanner = scanner
    }

    var visibleApps: [AppIdentity] {
        let query = search.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return apps }
        return apps.filter { app in
            app.bundleID.localizedCaseInsensitiveContains(query)
                || app.names.contains { $0.localizedCaseInsensitiveContains(query) }
        }
    }

    /// Results at or above the chosen confidence, strongest first, without empty groups.
    var groups: [(confidence: Confidence, items: [FoundItem])] {
        guard let items = report?.filtered(minimum: minimum).items else { return [] }
        return Confidence.allCases.reversed().compactMap { level in
            let matching = items.filter { $0.confidence == level }
            return matching.isEmpty ? nil : (level, sort == .size ? Self.largestFirst(matching) : matching)
        }
    }

    /// Items of equal or unknown size keep their order; unknown sizes come last.
    static func largestFirst(_ items: [FoundItem]) -> [FoundItem] {
        items.enumerated().sorted { a, b in
            let (first, second) = (a.element.size ?? -1, b.element.size ?? -1)
            return first == second ? a.offset < b.offset : first > second
        }.map(\.element)
    }

    func loadApps() async {
        isLoadingApps = true
        let installed = await Task.detached { [scanner] in scanner.installedApps() }.value
        apps = merge(installed)
        isLoadingApps = false
        if let selection, !apps.contains(where: { $0.path == selection }) { self.selection = nil }
    }

    /// Selects an app dropped on the window or the Dock icon. Selecting it starts the scan.
    func open(_ urls: [URL]) {
        guard urls.count == 1, let url = urls.first else {
            dropError = "Drop one app at a time."
            return
        }
        do {
            let app = try scanner.reader.read(url, includeNested: false)
            if !apps.contains(where: { $0.path == app.path }) {
                openedApps.append(app)
                apps = merge(apps)
            }
            // Otherwise a search could hide the app that was just opened.
            if !visibleApps.contains(where: { $0.path == app.path }) { search = "" }
            selection = app.path
        } catch AppReadError.notAnApp {
            dropError = "\u{201C}\(url.lastPathComponent)\u{201D} is not an app."
        } catch {
            dropError = "\(error)"
        }
    }

    private func merge(_ installed: [AppIdentity]) -> [AppIdentity] {
        let extra = openedApps.filter { opened in !installed.contains { $0.path == opened.path } }
        return (installed + extra).sorted {
            $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending
        }
    }

    /// Scans the selected app, replacing any scan still running.
    func scan() {
        scanTask?.cancel()
        errorMessage = nil
        guard let path = selection else {
            report = nil
            isScanning = false
            return
        }
        // Keep showing the old results only while rescanning the same app.
        if report?.app.path != path { report = nil }
        isScanning = true
        let sizes = measureSizes
        scanTask = Task { [scanner] in
            let result = await Task.detached {
                Result { try scanner.scan(URL(fileURLWithPath: path), measureSizes: sizes) }
            }.value
            // The user may have picked another app meanwhile.
            guard !Task.isCancelled else { return }
            isScanning = false
            switch result {
            case .success(let report): self.report = report
            case .failure(let error):
                report = nil
                errorMessage = "\(error)"
            }
        }
    }

    /// Total of the measured sizes. Nil when nothing was measured.
    static func totalSize(_ items: [FoundItem]) -> (bytes: Int64, isPartial: Bool)? {
        let known = items.compactMap(\.size)
        guard !known.isEmpty else { return nil }
        return (known.reduce(0, +), known.count < items.count)
    }

    static func totalSizeText(_ items: [FoundItem]) -> String? {
        totalSize(items).map { ($0.isPartial ? "At least " : "") + $0.bytes.formatted(.byteCount(style: .file)) }
    }
}
