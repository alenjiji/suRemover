import Foundation
import Security

/// Everything about an app that can appear in the names of the files it creates.
public struct AppIdentity: Codable, Sendable, Equatable {
    public var path: String
    public var bundleID: String
    /// Display name, bundle name, file name and executable name, without duplicates.
    public var names: [String]
    public var version: String?
    public var teamID: String?
    /// Group containers the app's signature says it may use.
    public var appGroups: [String]
    /// IDs of helpers and extensions inside the bundle.
    public var nestedBundleIDs: [String]
    /// Root helpers the app declares it installs.
    public var privilegedHelperIDs: [String]

    public init(path: String, bundleID: String, names: [String], version: String? = nil,
                teamID: String? = nil, appGroups: [String] = [], nestedBundleIDs: [String] = [],
                privilegedHelperIDs: [String] = []) {
        self.path = path
        self.bundleID = bundleID
        self.names = names
        self.version = version
        self.teamID = teamID
        self.appGroups = appGroups
        self.nestedBundleIDs = nestedBundleIDs
        self.privilegedHelperIDs = privilegedHelperIDs
    }

    public var displayName: String { names.first ?? bundleID }

    public var isApple: Bool {
        let id = bundleID.lowercased()
        return id == "com.apple" || id.hasPrefix("com.apple.")
    }

    /// "mozilla" in org.mozilla.firefox. Nil when it would not identify a developer.
    var vendor: String? {
        let parts = bundleID.lowercased().split(separator: ".").map(String.init)
        guard parts.count >= 3, parts[1].count >= 3, !Self.genericVendors.contains(parts[1]) else { return nil }
        return parts[1]
    }

    /// "vscode" in com.microsoft.VSCode. Nil when too generic to mean anything.
    var idTail: String? {
        guard let tail = bundleID.lowercased().split(separator: ".").last.map(String.init),
              tail.count >= 3, !Self.genericNames.contains(tail) else { return nil }
        return tail
    }

    static let genericVendors: Set<String> = ["github", "gitlab", "electron", "apple", "example", "yourcompany"]
    static let genericNames: Set<String> = [
        "app", "applet", "application", "client", "desktop", "droplet", "electron", "helper", "java",
        "launcher", "mac", "macos", "main", "osx", "python", "updater",
    ]
}

public enum AppReadError: Error, Equatable, CustomStringConvertible {
    case notAnApp(String)
    case noBundleID(String)

    public var description: String {
        switch self {
        case .notAnApp(let p): "Not an app bundle: \(p)"
        case .noBundleID(let p): "This app has no bundle identifier, so its files cannot be matched safely: \(p)"
        }
    }
}

/// The parts of a code signature the scanner needs.
public struct SignatureInfo: Sendable {
    public var teamID: String?
    public var appGroups: [String]

    public init(teamID: String? = nil, appGroups: [String] = []) {
        self.teamID = teamID
        self.appGroups = appGroups
    }

    /// Reads the signature without validating it. An unsigned app gives empty values.
    public static func read(_ url: URL) -> SignatureInfo {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess, let code else { return .init() }
        var raw: CFDictionary?
        let flags = SecCSFlags(rawValue: kSecCSSigningInformation)
        guard SecCodeCopySigningInformation(code, flags, &raw) == errSecSuccess,
              let info = raw as? [String: Any] else { return .init() }
        let entitlements = info[kSecCodeInfoEntitlementsDict as String] as? [String: Any]
        return .init(teamID: info[kSecCodeInfoTeamIdentifier as String] as? String,
                     appGroups: entitlements?["com.apple.security.application-groups"] as? [String] ?? [])
    }
}

public struct AppReader: Sendable {
    var signature: @Sendable (URL) -> SignatureInfo

    public init(signature: @escaping @Sendable (URL) -> SignatureInfo = SignatureInfo.read) {
        self.signature = signature
    }

    /// - Parameter includeNested: also look for helpers inside the bundle, which is slower.
    public func read(_ url: URL, includeNested: Bool = true) throws -> AppIdentity {
        let app = url.resolvingSymlinksInPath()
        guard app.pathExtension.lowercased() == "app", let info = Self.infoPlist(app) else {
            throw AppReadError.notAnApp(url.path)
        }
        guard let id = info["CFBundleIdentifier"] as? String, !id.isEmpty else {
            throw AppReadError.noBundleID(url.path)
        }

        var names: [String] = []
        let candidates = [app.deletingPathExtension().lastPathComponent, info["CFBundleDisplayName"] as? String,
                          info["CFBundleName"] as? String, info["CFBundleExecutable"] as? String]
        for case let name? in candidates {
            let lower = name.lowercased()
            if name.count >= 2, !AppIdentity.genericNames.contains(lower),
               !names.contains(where: { $0.lowercased() == lower }) {
                names.append(name)
            }
        }

        let sign = signature(app)
        var groups = Set(sign.appGroups)
        var nested = Set<String>()
        if includeNested {
            for bundle in Self.nestedBundles(app) {
                if let nestedID = Self.infoPlist(bundle)?["CFBundleIdentifier"] as? String,
                   nestedID.lowercased() != id.lowercased() {
                    nested.insert(nestedID)
                }
                if bundle.pathExtension == "appex" { groups.formUnion(signature(bundle).appGroups) }
            }
        }

        return AppIdentity(
            path: app.path, bundleID: id, names: names,
            version: info["CFBundleShortVersionString"] as? String,
            teamID: sign.teamID, appGroups: groups.sorted(), nestedBundleIDs: nested.sorted(),
            privilegedHelperIDs: (info["SMPrivilegedExecutables"] as? [String: Any])?.keys.sorted() ?? [])
    }

    static func infoPlist(_ bundle: URL) -> [String: Any]? {
        plist(bundle.appendingPathComponent("Contents/Info.plist"))
    }

    static func plist(_ url: URL) -> [String: Any]? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any]
    }

    private static func nestedBundles(_ app: URL) -> [URL] {
        guard let walker = FileManager.default.enumerator(
            at: app.appendingPathComponent("Contents"), includingPropertiesForKeys: nil) else { return [] }
        var found: [URL] = []
        for case let url as URL in walker {
            switch url.pathExtension {
            case "app", "appex", "xpc", "systemextension": found.append(url)
            default:
                // Large, and never holds bundles that own data.
                if ["Resources", "_CodeSignature"].contains(url.lastPathComponent) { walker.skipDescendants() }
            }
        }
        return found
    }
}
