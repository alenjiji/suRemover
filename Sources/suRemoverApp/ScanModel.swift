import Foundation
import RemoverCore

/// State behind the window. Scans run off the main thread; nothing here changes files.
@MainActor
final class ScanModel: ObservableObject {
    @Published private(set) var apps: [AppIdentity] = []
    @Published private(set) var isLoadingApps = false
    @Published private(set) var report: ScanReport?
    @Published private(set) var isScanning = false
    @Published private(set) var errorMessage: String?

    /// Path of the selected app.
    @Published var selection: String?
    @Published var search = ""
    @Published var minimum = Confidence.low
    /// Off by default: reading inside other apps' containers can make macOS ask for permission.
    @Published var measureSizes = false

    private let scanner: RemoverCore.Scanner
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
            return matching.isEmpty ? nil : (level, matching)
        }
    }

    func loadApps() async {
        isLoadingApps = true
        apps = await Task.detached { [scanner] in scanner.installedApps() }.value
        isLoadingApps = false
        if let selection, !apps.contains(where: { $0.path == selection }) { self.selection = nil }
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
}
