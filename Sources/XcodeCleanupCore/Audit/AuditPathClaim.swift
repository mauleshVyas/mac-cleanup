//  AuditPathClaim.swift
//  Mac Cleanup
//
//  Created by Maulesh Vyas on 26/11/2026.

/// A lexical path claim for collision detection. It neither reads the filesystem nor authorizes access.
struct AuditPathClaim {
    let key: String
    let parents: [String]
    let isCanonical: Bool

    init?(_ path: String) {
        guard path.utf8.first == 0x2f, !path.utf8.contains(0) else { return nil }
        var parts: [String] = []
        for bytes in path.utf8.split(separator: 0x2f) {
            let part = String(decoding: bytes, as: UTF8.self)
            if part == "." { continue }
            if part == ".." { if !parts.isEmpty { parts.removeLast() }; continue }
            parts.append(part)
        }
        let canonical = "/" + parts.joined(separator: "/")
        isCanonical = !parts.isEmpty && canonical.utf8.elementsEqual(path.utf8)
        // Without filesystem access, err on the side of a collision on case-sensitive volumes.
        key = canonical.lowercased()
        var ancestors: [String] = []
        var parent = "/"
        for part in parts {
            ancestors.append(parent)
            parent = (parent == "/" ? parent : parent + "/") + part.lowercased()
        }
        parents = ancestors
    }
}
