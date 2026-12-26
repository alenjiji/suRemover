import Foundation

/// How sure we are that a file belongs to the app.
public enum Confidence: String, Codable, Sendable, CaseIterable, Comparable {
    /// A guess. Often shared with, or owned by, something else. Never preselect.
    case low
    /// Probably the app's, but matched on something that is not unique. Needs a look.
    case medium
    /// Matched on a unique identifier.
    case high

    private var rank: Int {
        switch self {
        case .low: 0
        case .medium: 1
        case .high: 2
        }
    }

    public static func < (a: Confidence, b: Confidence) -> Bool { a.rank < b.rank }
}

/// What a scan location holds, used to group results.
public enum Category: String, Codable, Sendable, CaseIterable {
    case app = "App"
    case support = "Application Support"
    case caches = "Caches"
    case preferences = "Preferences"
    case containers = "Containers"
    case groupContainers = "Group Containers"
    case scripts = "Application Scripts"
    case web = "Web Data"
    case state = "Saved State"
    case logs = "Logs"
    case launchItems = "Agents and Daemons"
    case helpers = "Privileged Helpers"
    case receipts = "Installer Receipts"
    case home = "Home Folder"
}

public struct FoundItem: Codable, Sendable, Equatable {
    public let path: String
    public let category: Category
    public let confidence: Confidence
    /// Plain-language explanation of why this was matched.
    public let reason: String
    /// Other software may use this too.
    public let isShared: Bool
    /// The current user cannot remove it without administrator rights.
    public let requiresAdmin: Bool
    /// Bytes on disk. Nil when not measured or not fully readable.
    public var size: Int64?
}

public struct ScanReport: Codable, Sendable {
    public let app: AppIdentity
    public let items: [FoundItem]
    public let warnings: [String]
    /// Folders that exist but could not be listed, so the results may be incomplete.
    public let unreadable: [String]

    public func filtered(minimum: Confidence) -> ScanReport {
        ScanReport(app: app, items: items.filter { $0.confidence >= minimum }, warnings: warnings, unreadable: unreadable)
    }
}
