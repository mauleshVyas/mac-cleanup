//  ApplicationLeftovers.swift
//  Mac Cleanup
//
//  Created by Maulesh Vyas on 26/11/2026.

import Darwin
import Foundation

public enum ApplicationLeftoverKind: CaseIterable, Sendable {
    case cache, preferences, support
}

public struct ApplicationLeftover: Identifiable, Equatable, Sendable {
    public var id: String { path }
    public let path: String
    public let kind: ApplicationLeftoverKind
    public let bytes: UInt64
    fileprivate let snapshot: LibrarySnapshot?

    #if DEBUG
    static func fixture(path: String, kind: ApplicationLeftoverKind, bytes: UInt64) -> Self {
        Self(path: path, kind: kind, bytes: bytes, snapshot: nil)
    }
    #endif
}

/// No search by display name or prefix. Never target containers, group data, global
/// preferences, vendor folders, or a Library outside the current user's home.
struct ApplicationLeftoverInspector {
    let library: URL
    let bundleID: String // Previously validated against the live bundle and audit row.

    func target(for kind: ApplicationLeftoverKind) -> URL {
        switch kind {
        case .cache: library.appendingPathComponent("Caches").appendingPathComponent(bundleID)
        case .preferences: library.appendingPathComponent("Preferences").appendingPathComponent(bundleID + ".plist")
        case .support: library.appendingPathComponent("Application Support").appendingPathComponent(bundleID)
        }
    }

    static func excluded(_ path: String, by exclusions: [String]) -> Bool {
        guard let target = AuditPathClaim(path) else { return true }
        return exclusions.contains { exclusion in
            guard let lexical = AuditPathClaim(exclusion) else { return true }
            let resolved = URL(fileURLWithPath: exclusion).standardizedFileURL.resolvingSymlinksInPath().path
            return [lexical, AuditPathClaim(resolved)].compactMap { $0 }.contains { claim in
                claim.key == target.key || claim.parents.contains(target.key) || target.parents.contains(claim.key)
            }
        }
    }

    func discover(excludedPaths: [String]) throws -> (items: [ApplicationLeftover], incomplete: Bool) {
        var items: [ApplicationLeftover] = [], incomplete = false
        for kind in ApplicationLeftoverKind.allCases {
            try Task.checkCancellation()
            let url = target(for: kind)
            guard !Self.excluded(url.path, by: excludedPaths) else { continue }
            do {
                let snapshot = try snapshot(url, kind: kind)
                items.append(.init(path: url.path, kind: kind, bytes: snapshot.bytes, snapshot: snapshot))
            } catch LibraryCheck.missing {
                // An absent exact path is different from an unreadable or redirected path.
            } catch is CancellationError { throw CancellationError() }
            catch { incomplete = true }
        }
        return (items, incomplete)
    }

    func matches(_ item: ApplicationLeftover) throws -> Bool {
        guard let approved = item.snapshot else { return false }
        return try snapshot(target(for: item.kind), kind: item.kind) == approved
    }

    /// A second supported installation (or an unreadable catalog) makes these paths
    /// ambiguous, even if the second copy is not running or not uninstallable.
    func uniqueInstallation(in roots: [URL], ignoring reviewed: URL?) -> Bool {
        do {
            for root in roots {
                do { _ = try LibraryNode.directoryChain(to: root) }
                catch LibraryCheck.missing { continue } // ~/Applications need not exist.
                for sibling in try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
                where sibling.pathExtension.lowercased() == "app" {
                    try Task.checkCancellation()
                    if let reviewed, sibling.path.utf8.elementsEqual(reviewed.path.utf8) { continue }
                    // Apple uses system-owned redirects for some built-in app stubs.
                    // Only read their metadata; neither the link nor its destination is a move target.
                    let resolved = sibling.resolvingSymlinksInPath()
                    guard resolved.path == sibling.path || resolved.path.hasPrefix("/System/") else { return false }
                    let contents = resolved.appendingPathComponent("Contents")
                    guard try LibraryNode(resolved).type == S_IFDIR, try LibraryNode(contents).type == S_IFDIR else { return false }
                    let plist = contents.appendingPathComponent("Info.plist")
                    let metadata = try LibraryNode(plist)
                    guard metadata.type == S_IFREG, metadata.size > 0, metadata.size <= 4 * 1024 * 1024,
                          let info = try PropertyListSerialization.propertyList(from: Data(contentsOf: plist), format: nil) as? [String: Any],
                          let id = info["CFBundleIdentifier"] as? String, !id.isEmpty,
                          id.caseInsensitiveCompare(bundleID) != .orderedSame else { return false }
                }
            }
            return true
        } catch { return false }
    }

    private func snapshot(_ url: URL, kind: ApplicationLeftoverKind) throws -> LibrarySnapshot {
        let chain = try LibraryNode.directoryChain(to: url.deletingLastPathComponent())
        let homeThroughParent = chain.suffix(3)
        guard homeThroughParent.count == 3, homeThroughParent.allSatisfy({ $0.owner == getuid() }),
              let device = homeThroughParent.last?.device, homeThroughParent.allSatisfy({ $0.device == device }) else {
            throw LibraryCheck.unsafe
        }
        let node = try LibraryNode(url)
        guard node.type == (kind == .preferences ? S_IFREG : S_IFDIR), try exactFilename(url) else { throw LibraryCheck.unsafe }
        var result = LibrarySnapshot(ancestors: chain.map(\.location))
        try result.record(node, at: "", device: device)
        if node.type == S_IFDIR {
            var failed = false
            guard let entries = FileManager.default.enumerator(at: url, includingPropertiesForKeys: nil, options: [],
                        errorHandler: { _, _ in failed = true; return false }) else { throw LibraryCheck.unsafe }
            let prefix = url.path + "/"
            let deadline = ProcessInfo.processInfo.systemUptime + 5
            for case let child as URL in entries {
                try Task.checkCancellation()
                guard !failed, result.nodes.count < 25_000, ProcessInfo.processInfo.systemUptime < deadline,
                      child.path.hasPrefix(prefix) else { throw LibraryCheck.unsafe }
                // A disappearing child is an incomplete tree, not a missing top-level candidate.
                guard let childNode = try? LibraryNode(child) else { throw LibraryCheck.unsafe }
                try result.record(childNode, at: String(child.path.dropFirst(prefix.count)), device: device)
            }
            guard !failed else { throw LibraryCheck.unsafe }
        }
        guard (try? LibraryNode(url)) == node else { throw LibraryCheck.unsafe }
        return result
    }

    /// A differently cased file must not become a match just because the volume folds case.
    private func exactFilename(_ url: URL) throws -> Bool {
        let fd = open(url.path, O_EVTONLY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { throw LibraryCheck.unsafe }
        defer { close(fd) }
        var name = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        guard fcntl(fd, F_GETPATH, &name) == 0 else { throw LibraryCheck.unsafe }
        return URL(fileURLWithPath: String(cString: name)).lastPathComponent.utf8.elementsEqual(url.lastPathComponent.utf8)
    }
}

private enum LibraryCheck: Error { case missing, unsafe }

/// A bounded metadata manifest also detects replaced or edited nested settings/data of
/// the same size. No file contents are opened for size measurement or fingerprinting.
private struct LibrarySnapshot: Equatable, Sendable {
    let ancestors: [LibraryNode.Location]
    var nodes: [String: LibraryNode] = [:]
    var bytes: UInt64 = 0

    mutating func record(_ node: LibraryNode, at path: String, device: dev_t) throws {
        guard node.owner == getuid(), node.device == device, !node.restricted,
              node.type == S_IFDIR || (node.type == S_IFREG && node.linkCount == 1),
              node.blocks >= 0, UInt64(node.blocks) <= (UInt64.max - bytes) / 512,
              nodes.updateValue(node, forKey: path) == nil else { throw LibraryCheck.unsafe }
        bytes += UInt64(node.blocks) * 512
    }
}

private struct LibraryNode: Equatable, Sendable {
    struct Location: Equatable, Sendable {
        let device: dev_t, inode: ino_t, owner: uid_t
    }
    let location: Location
    var device: dev_t { location.device }
    var owner: uid_t { location.owner }
    let type: mode_t, linkCount: nlink_t, size: Int64, blocks: Int64, restricted: Bool
    let modifiedSeconds: Int, modifiedNanoseconds: Int, changedSeconds: Int, changedNanoseconds: Int

    init(_ url: URL) throws {
        var st = stat()
        guard lstat(url.path, &st) == 0 else { throw errno == ENOENT ? LibraryCheck.missing : LibraryCheck.unsafe }
        let type = st.st_mode & S_IFMT
        guard type == S_IFDIR || type == S_IFREG,
              try url.resourceValues(forKeys: [.isAliasFileKey]).isAliasFile == false else { throw LibraryCheck.unsafe }
        self.type = type
        location = .init(device: st.st_dev, inode: st.st_ino, owner: st.st_uid)
        linkCount = st.st_nlink; size = st.st_size; blocks = st.st_blocks
        restricted = st.st_flags & UInt32(UF_IMMUTABLE | SF_IMMUTABLE | SF_RESTRICTED | SF_NOUNLINK) != 0
        modifiedSeconds = st.st_mtimespec.tv_sec; modifiedNanoseconds = st.st_mtimespec.tv_nsec
        changedSeconds = st.st_ctimespec.tv_sec; changedNanoseconds = st.st_ctimespec.tv_nsec
    }

    static func directoryChain(to url: URL) throws -> [LibraryNode] {
        guard AuditPathClaim(url.path)?.isCanonical == true else { throw LibraryCheck.unsafe }
        var current = URL(fileURLWithPath: "/", isDirectory: true)
        return try url.pathComponents.dropFirst().map { component in
            current.appendPathComponent(component, isDirectory: true)
            let node = try LibraryNode(current)
            guard node.type == S_IFDIR else { throw LibraryCheck.unsafe }
            return node
        }
    }
}
