//  CleanupModel+ProjectPolicies.swift
//  Mac Cleanup
//
//  Created by Maulesh Vyas on 23/11/2026.

import Foundation
import XcodeCleanupCore

extension CleanupModel {
    var projectWorkspaces: [TestProductWorkspace] {
        (auditSession?.payload.testProductWorkspaces ?? []).sorted {
            if ($0.bytes ?? 0) != ($1.bytes ?? 0) { return ($0.bytes ?? 0) > ($1.bytes ?? 0) }
            return ($0.name, $0.id) < ($1.name, $1.id)
        }
    }

    var missingProjectPolicies: [String] {
        preferences.projectPolicies.keys.filter { key in !projectWorkspaces.contains { $0.id == key } }.sorted()
    }

    func editProject(_ workspace: TestProductWorkspace) {
        guard !isWorking, !isPresentingPrompt else { return }
        editingProject = ProjectPolicyDraft(id: workspace.id, name: workspace.name, policy: preferences.policy(for: workspace.id))
    }

    func saveProjectPolicy(id: String, policy: ProjectRetentionPolicy?) {
        guard !isWorking else { return }
        preferences.projectPolicies[id] = policy?.normalized
        preferences.invalidProjectPolicyIDs.removeAll { $0 == id }
    }
}
