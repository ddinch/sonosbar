import Foundation

/// Parsed semantic version (e.g. `1.2.0` or `v1.2.0`) supporting comparison.
public struct SemanticVersion: Sendable, Equatable, Hashable, Comparable, CustomStringConvertible {
    public let major: Int
    public let minor: Int
    public let patch: Int

    public init(major: Int, minor: Int = 0, patch: Int = 0) {
        self.major = major
        self.minor = minor
        self.patch = patch
    }

    public init?(_ raw: String) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let withoutPrefix = trimmed.hasPrefix("v") || trimmed.hasPrefix("V")
            ? String(trimmed.dropFirst())
            : trimmed
        let core = withoutPrefix.split(separator: "-", maxSplits: 1).first.map(String.init) ?? withoutPrefix
        let parts = core.split(separator: ".").map(String.init)
        guard !parts.isEmpty, parts.count <= 3 else { return nil }
        var nums: [Int] = []
        for part in parts {
            guard let n = Int(part), n >= 0 else { return nil }
            nums.append(n)
        }
        self.major = nums[0]
        self.minor = nums.count > 1 ? nums[1] : 0
        self.patch = nums.count > 2 ? nums[2] : 0
    }

    public var description: String {
        "\(major).\(minor).\(patch)"
    }

    public static func < (lhs: SemanticVersion, rhs: SemanticVersion) -> Bool {
        if lhs.major != rhs.major { return lhs.major < rhs.major }
        if lhs.minor != rhs.minor { return lhs.minor < rhs.minor }
        return lhs.patch < rhs.patch
    }
}

/// Release metadata parsed from the GitHub Releases API (`/releases/latest`).
public struct AppRelease: Sendable, Equatable {
    public let version: SemanticVersion
    public let tagName: String
    public let htmlURL: URL
    public let dmgURL: URL?
    public let dmgSHA256: String?
    public let notes: String

    public init(
        version: SemanticVersion,
        tagName: String,
        htmlURL: URL,
        dmgURL: URL?,
        dmgSHA256: String? = nil,
        notes: String = ""
    ) {
        self.version = version
        self.tagName = tagName
        self.htmlURL = htmlURL
        self.dmgURL = dmgURL
        self.dmgSHA256 = dmgSHA256
        self.notes = notes
    }
}

public enum GitHubReleaseParser {
    private struct RawRelease: Decodable {
        let tagName: String
        let htmlURL: String
        let body: String?
        let draft: Bool?
        let prerelease: Bool?
        let assets: [RawAsset]?

        enum CodingKeys: String, CodingKey {
            case tagName = "tag_name"
            case htmlURL = "html_url"
            case body
            case draft
            case prerelease
            case assets
        }
    }

    private struct RawAsset: Decodable {
        let name: String
        let browserDownloadURL: String
        let digest: String?

        enum CodingKeys: String, CodingKey {
            case name
            case browserDownloadURL = "browser_download_url"
            case digest
        }
    }

    /// Parses a GitHub Releases API JSON payload into an `AppRelease`.
    public static func parse(data: Data) throws -> AppRelease? {
        let raw = try JSONDecoder().decode(RawRelease.self, from: data)
        if raw.draft == true || raw.prerelease == true {
            return nil
        }
        guard let version = SemanticVersion(raw.tagName),
              let htmlURL = URL(string: raw.htmlURL) else {
            return nil
        }

        let assets = raw.assets ?? []
        let preferredAsset = assets.first(where: { $0.name.lowercased() == "sonosbar.dmg" })
            ?? assets.first(where: { $0.name.lowercased().hasSuffix(".dmg") })

        let dmgURL = preferredAsset.flatMap { URL(string: $0.browserDownloadURL) }
        let dmgSHA256 = preferredAsset?.digest.flatMap(parseSHA256Digest)

        return AppRelease(
            version: version,
            tagName: raw.tagName,
            htmlURL: htmlURL,
            dmgURL: dmgURL,
            dmgSHA256: dmgSHA256,
            notes: raw.body ?? ""
        )
    }

    /// Extracts the lowercase hex SHA-256 string from a GitHub asset digest like `"sha256:abcdef..."`.
    public static func parseSHA256Digest(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let hex: String
        if trimmed.hasPrefix("sha256:") {
            hex = String(trimmed.dropFirst("sha256:".count))
        } else {
            hex = trimmed
        }
        guard hex.count == 64, hex.allSatisfy({ $0.isHexDigit }) else {
            return nil
        }
        return hex
    }
}
