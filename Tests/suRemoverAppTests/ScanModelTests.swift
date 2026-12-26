import Foundation
import RemoverCore
import Testing
@testable import suRemoverApp

@MainActor @Suite struct ScanModelTests {
    /// Two fake apps with a few files each, in a temporary folder.
    private func withModel(_ body: (ScanModel, URL) async throws -> Void) async throws {
        let base = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent("suRemoverAppTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: base) }
        for (name, id) in [("Foo", "com.acme.Foo"), ("Bar", "com.other.Bar")] {
            let contents = base.appendingPathComponent("Applications/\(name).app/Contents")
            try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
            try PropertyListSerialization.data(fromPropertyList: ["CFBundleIdentifier": id], format: .xml, options: 0)
                .write(to: contents.appendingPathComponent("Info.plist"))
            for folder in ["Caches/\(id)", "Application Support/\(name)"] {
                try FileManager.default.createDirectory(
                    at: base.appendingPathComponent("home/Library/\(folder)"), withIntermediateDirectories: true)
            }
        }
        try FileManager.default.createDirectory(at: base.appendingPathComponent("home/.foo"), withIntermediateDirectories: true)
        let environment = ScanEnvironment(home: base.appendingPathComponent("home"), root: base)
        let model = ScanModel(scanner: .init(environment: environment, reader: AppReader { _ in SignatureInfo() }))
        await model.loadApps()
        try await body(model, base)
    }

    @Test func listsAndSearchesApps() async throws {
        try await withModel { model, _ in
            #expect(model.apps.map(\.displayName) == ["Bar", "Foo"])
            model.search = " foo "
            #expect(model.visibleApps.map(\.displayName) == ["Foo"])
            model.search = "com.other"
            #expect(model.visibleApps.map(\.displayName) == ["Bar"])
        }
    }

    @Test func groupsResultsAndAppliesTheFilter() async throws {
        try await withModel { model, base in
            model.selection = base.path + "/Applications/Foo.app"
            model.scan()
            #expect(model.isScanning)
            await model.scanTask?.value
            #expect(!model.isScanning)
            #expect(model.groups.map(\.confidence) == [.high, .medium, .low])
            #expect(model.groups.map(\.items.count) == [2, 1, 1])
            model.minimum = .high
            #expect(model.groups.map(\.confidence) == [.high])
        }
    }

    @Test func aSlowerEarlierScanNeverReplacesTheCurrentOne() async throws {
        try await withModel { model, base in
            model.selection = base.path + "/Applications/Foo.app"
            model.scan()
            let first = model.scanTask
            model.selection = base.path + "/Applications/Bar.app"
            model.scan()
            await model.scanTask?.value
            await first?.value
            #expect(model.report?.app.bundleID == "com.other.Bar")
            #expect(!model.isScanning)
        }
    }

    @Test func showsAnErrorForAnAppThatIsGone() async throws {
        try await withModel { model, _ in
            model.selection = "/nowhere/Gone.app"
            model.scan()
            await model.scanTask?.value
            #expect(model.report == nil)
            #expect(model.errorMessage != nil)
        }
    }

    @Test func clearingTheSelectionClearsTheResults() async throws {
        try await withModel { model, base in
            model.selection = base.path + "/Applications/Foo.app"
            model.scan()
            await model.scanTask?.value
            #expect(model.report != nil)
            model.selection = nil
            model.scan()
            #expect(model.report == nil)
            #expect(!model.isScanning)
        }
    }

    @Test func addsUpSizes() async throws {
        try await withModel { model, base in
            model.selection = base.path + "/Applications/Foo.app"
            model.scan()
            await model.scanTask?.value
            #expect(ScanModel.totalSize(model.report?.items ?? []) == nil)
            model.measureSizes = true
            model.scan()
            await model.scanTask?.value
            let total = try #require(ScanModel.totalSize(model.report?.items ?? []))
            #expect(total.bytes > 0)
            #expect(!total.isPartial)
        }
    }

    @Test func sortsLargestFirstInsideEachGroup() async throws {
        try await withModel { model, base in
            // The cache is made larger than the app, which category order lists first.
            try Data(count: 500_000).write(to: base.appendingPathComponent("home/Library/Caches/com.acme.Foo/blob"))
            model.selection = base.path + "/Applications/Foo.app"
            model.sort = .size
            #expect(model.measureSizes, "sorting by size must measure sizes")
            model.scan()
            await model.scanTask?.value
            #expect(model.groups.map(\.confidence) == [.high, .medium, .low])
            #expect(model.groups[0].items.map(\.category) == [.caches, .app])
            model.measureSizes = false
            #expect(model.sort == .category, "size order makes no sense without sizes")
            #expect(model.groups[0].items.map(\.category) == [.app, .caches])
        }
    }

    @Test func unknownSizesComeLastAndTiesKeepTheirOrder() throws {
        func item(_ name: String, _ size: Int64?) throws -> FoundItem {
            var json: [String: Any] = ["path": name, "category": "Caches", "confidence": "high", "reason": "",
                                       "isShared": false, "requiresAdmin": false]
            json["size"] = size
            return try JSONDecoder().decode(FoundItem.self, from: JSONSerialization.data(withJSONObject: json))
        }
        let items = try [item("unknown", nil), item("a", 5), item("zero", 0), item("b", 5), item("big", 9)]
        #expect(ScanModel.largestFirst(items).map(\.path) == ["big", "a", "b", "zero", "unknown"])
    }

    @Test func opensADroppedAppFromAnywhere() async throws {
        try await withModel { model, base in
            let outside = base.appendingPathComponent("Downloads/New.app")
            try FileManager.default.createDirectory(at: outside.deletingLastPathComponent(), withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: base.appendingPathComponent("Applications/Foo.app"), to: outside)
            model.search = "bar"
            model.open([outside])
            #expect(model.selection == outside.path)
            #expect(model.search.isEmpty, "the search must not hide the dropped app")
            #expect(model.apps.map(\.displayName) == ["Bar", "Foo", "New"])
            model.open([outside])
            #expect(model.apps.count == 3)
            await model.loadApps()
            #expect(model.apps.count == 3, "reloading must keep it")
            #expect(model.selection == outside.path)
        }
    }

    @Test func droppingAnInstalledAppJustSelectsIt() async throws {
        try await withModel { model, base in
            model.open([base.appendingPathComponent("Applications/Bar.app")])
            #expect(model.selection == base.path + "/Applications/Bar.app")
            #expect(model.apps.count == 2)
        }
    }

    @Test func rejectsDropsItCannotScan() async throws {
        try await withModel { model, base in
            model.open([base.appendingPathComponent("home")])
            #expect(model.dropError?.contains("is not an app") == true)
            model.dropError = nil
            model.open([base.appendingPathComponent("Applications/Foo.app"), base.appendingPathComponent("Applications/Bar.app")])
            #expect(model.dropError != nil)
            #expect(model.selection == nil)
        }
    }
}
