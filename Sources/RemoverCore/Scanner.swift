import Foundation

/// Finds the files that belong to an app. Only ever reads.
public struct Scanner: Sendable {
    public let environment: ScanEnvironment
    public let reader: AppReader

    public init(environment: ScanEnvironment = .current, reader: AppReader = AppReader()) {
        self.environment = environment
        self.reader = reader
    }

    /// Apps in the Applications folders, including one level of subfolders.
    public func installedApps() -> [AppIdentity] {
        var apps: [String: AppIdentity] = [:]
        func add(_ url: URL) {
            if let app = try? reader.read(url, includeNested: false) { apps[app.path] = app }
        }
        for folder in environment.appFolders {
            for entry in Self.entries(folder).names {
                let url = folder.appendingPathComponent(entry)
                if url.pathExtension == "app" {
                    add(url)
                } else {
                    for inner in Self.entries(url).names where inner.hasSuffix(".app") { add(url.appendingPathComponent(inner)) }
                }
            }
        }
        return apps.values.sorted { $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending }
    }

    /// - Parameter measureSizes: off by default. Reading inside other apps' containers
    ///   can make macOS show a permission prompt.
    public func scan(_ url: URL, measureSizes: Bool = false) throws -> ScanReport {
        let app = try reader.read(url)
        let others = installedApps().filter { $0.path != app.path }
        let copies = others.filter { $0.bundleID.lowercased() == app.bundleID.lowercased() }
        let matcher = Matcher(app: app, others: others.filter { other in !copies.contains(other) })

        var warnings = copies.map {
            "Another copy of this app is at \($0.path). It uses the same files, so every match is marked low."
        }
        if app.isApple { warnings.append("This is an Apple app. It must not be removed.") }

        var found: [String: FoundItem] = [:]
        var unreadable: [String] = []

        func add(_ url: URL, _ category: Category, _ match: Match) {
            let demote = !copies.isEmpty && category != .app
            let item = FoundItem(
                path: url.path, category: category, confidence: demote ? .low : match.confidence, reason: match.reason,
                isShared: match.isShared || demote,
                requiresAdmin: access(url.deletingLastPathComponent().path, W_OK) != 0)
            if let old = found[item.path], old.confidence >= item.confidence { return }
            found[item.path] = item
        }

        add(URL(fileURLWithPath: app.path), .app, Match(confidence: .high, reason: "The app itself"))
        // Installers may keep the app elsewhere and only link to it from Applications.
        let applications = environment.appFolders.flatMap { folder in
            Self.entries(folder).names.map { folder.appendingPathComponent($0) }
        }
        for link in [url.standardizedFileURL] + applications where Self.isLink(link, to: app.path) {
            add(link, .app, Match(confidence: .high, reason: "Link to the app"))
        }

        for location in environment.locations {
            let listing = Self.entries(location.url)
            if listing.denied { unreadable.append(location.url.path) }
            for entry in listing.names {
                let item = location.url.appendingPathComponent(entry)
                if item.path == app.path { continue }
                if let match = Self.match(entry, at: item, rules: location.rules, with: matcher) {
                    add(item, location.category, match)
                } else if location.rules.contains(.names), matcher.isVendorFolder(entry) {
                    addVendorFolder(item, location.category)
                }
            }
        }

        /// Prefer the app's own part of a developer folder over the whole folder.
        func addVendorFolder(_ folder: URL, _ category: Category) {
            let listing = Self.entries(folder)
            if listing.denied { unreadable.append(folder.path) }
            var matchedInside = false
            for entry in listing.names {
                let item = folder.appendingPathComponent(entry)
                if item.path == app.path {
                    matchedInside = true
                } else if let match = matcher.matchInsideVendorFolder(entry) {
                    add(item, category, match)
                    matchedInside = true
                }
            }
            if !matchedInside {
                add(folder, category, Match(confidence: .low, reason: "The developer's folder; their other apps may use it", isShared: true))
            }
        }

        let order = Dictionary(uniqueKeysWithValues: Category.allCases.enumerated().map { ($1, $0) })
        var items = found.values.sorted {
            if $0.confidence != $1.confidence { return $0.confidence > $1.confidence }
            if $0.category != $1.category { return order[$0.category]! < order[$1.category]! }
            return $0.path < $1.path
        }
        if measureSizes {
            for index in items.indices { items[index].size = Self.size(of: URL(fileURLWithPath: items[index].path)) }
        }
        return ScanReport(app: app, items: items, warnings: warnings, unreadable: unreadable.sorted())
    }

    private static func match(_ entry: String, at url: URL, rules: MatchRules, with matcher: Matcher) -> Match? {
        if rules.contains(.launchd) {
            return entry.lowercased().hasSuffix(".plist") ? matcher.matchLaunchItem(entry, plist: AppReader.plist(url)) : nil
        }
        if rules.contains(.ids), let match = matcher.matchID(entry) { return match }
        if rules.contains(.groups), let match = matcher.matchGroup(entry) { return match }
        if rules.contains(.names), let match = matcher.matchName(entry) { return match }
        if rules.contains(.reports), let match = matcher.matchReport(entry) { return match }
        if rules.contains(.weakNames), let match = matcher.matchWeakName(entry) { return match }
        if rules.contains(.dotfiles), entry.hasPrefix(".") { return matcher.matchWeakName(String(entry.dropFirst())) }
        return nil
    }

    private static func isLink(_ url: URL, to path: String) -> Bool {
        (try? FileManager.default.destinationOfSymbolicLink(atPath: url.path)) != nil
            && url.resolvingSymlinksInPath().path == path
    }

    /// A missing folder is normal. One that exists but cannot be listed is reported.
    private static func entries(_ folder: URL) -> (names: [String], denied: Bool) {
        do {
            return (try FileManager.default.contentsOfDirectory(atPath: folder.path), false)
        } catch let error as CocoaError {
            return ([], error.code == .fileReadNoPermission)
        } catch {
            return ([], false)
        }
    }

    /// Disk space used, without following links. Nil if any part could not be read.
    static func size(of url: URL) -> Int64? {
        let keys: Set<URLResourceKey> = [.totalFileAllocatedSizeKey, .isDirectoryKey]
        guard let values = try? url.resourceValues(forKeys: keys) else { return nil }
        guard values.isDirectory == true else { return Int64(values.totalFileAllocatedSize ?? 0) }
        var failed = false
        guard let walker = FileManager.default.enumerator(
            at: url, includingPropertiesForKeys: Array(keys), errorHandler: { _, _ in failed = true; return true }) else { return nil }
        var total: Int64 = 0
        for case let file as URL in walker {
            total += Int64((try? file.resourceValues(forKeys: keys))?.totalFileAllocatedSize ?? 0)
        }
        return failed ? nil : total
    }
}
