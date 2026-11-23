import Foundation

public enum StagedTrashStore {
    public static func load() -> [StagedTrashItem] {
        guard let data = try? Data(contentsOf: storeURL),
              let items = try? decoder.decode([StagedTrashItem].self, from: data) else {
            return []
        }
        return merging([], with: items)
    }

    public static func merging(_ current: [StagedTrashItem], with updates: [StagedTrashItem]) -> [StagedTrashItem] {
        var byPath: [String: StagedTrashItem] = [:]
        for item in current + updates {
            byPath[item.path] = item
        }
        return byPath.values.sorted { ($0.stagedAt, $0.path) < ($1.stagedAt, $1.path) }
    }

    public static func save(_ items: [StagedTrashItem]) throws {
        let directory = storeURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let data = try encoder.encode(items)
        try data.write(to: storeURL, options: .atomic)
    }

    private static var storeURL: URL {
        let base = (try? FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )) ?? FileManager.default.homeDirectoryForCurrentUser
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
