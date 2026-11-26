import Foundation

public enum StagedTrashStore {
    /// Only a missing receipt file means there is no recorded history.
    public static func load(from url: URL = storeURL) throws -> [StagedTrashItem] {
        let data: Data
        do { data = try Data(contentsOf: url) }
        catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return []
        }
        let items = try decoder.decode([StagedTrashItem].self, from: data)
        return merging([], with: items)
    }

    public static func merging(_ current: [StagedTrashItem], with updates: [StagedTrashItem]) -> [StagedTrashItem] {
        var byPath: [String: StagedTrashItem] = [:]
        for item in current + updates {
            byPath[item.path] = item
        }
        return byPath.values.sorted { ($0.stagedAt, $0.path) < ($1.stagedAt, $1.path) }
    }

    public static func save(_ items: [StagedTrashItem], to url: URL = storeURL) throws {
        // The file may have become unreadable since launch. Never replace it
        // with a partial in-memory history when its receipts cannot be verified.
        _ = try load(from: url)
        let directory = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let data = try encoder.encode(items)
        try data.write(to: url, options: .atomic)
    }

    /// On-disk ISO 8601 dates have second precision. Compare in that representation
    /// so a newly staged receipt matches its own saved copy without weakening file identity.
    public static func persistedForm(_ items: [StagedTrashItem]) throws -> [StagedTrashItem] {
        try decoder.decode([StagedTrashItem].self, from: encoder.encode(items))
    }

    public static var storeURL: URL {
        let base = URL.applicationSupportDirectory
        return base
            .appendingPathComponent("Xcode Cleanup", isDirectory: true)
            .appendingPathComponent("staged-items.json")
    }

    private static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }()

    private static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()
}
