//  ApplicationUninstallFlow.swift
//  Mac Cleanup
//
//  Created by Maulesh Vyas on 26/11/2026.

import Foundation
import XcodeCleanupCore

struct ReviewedApplication: Identifiable {
    let id = UUID()
    let auditURL: URL
    let candidate: CleanupCandidate
    let bundle: ApplicationUninstallReview
}

struct AppUninstallReceipt {
    let name: String
    let outcome: ApplicationUninstallOutcome

    var summary: String {
        let selected = outcome.movedLeftoverPaths.count + outcome.keptLeftoverPaths.count
        return selected == 0 ? AppStrings.uninstalled(name)
            : AppStrings.uninstallSummary(name, moved: outcome.movedLeftoverPaths.count, selected: selected)
    }
}

extension CleanupModel {
    // Showing a button is not permission to move anything. Core inspects the
    // actual app twice, including its running state just before the Trash move.
    func offersUninstall(_ candidate: CleanupCandidate) -> Bool {
        guard destination == .applications, candidate.area == .applications, candidate.risk == .preserve,
              candidate.action == "report-only", candidate.fingerprint != nil,
              let id = candidate.identifier?.lowercased(), !id.isEmpty else { return false }
        return !id.hasPrefix("com.apple.") && id != "com.apple" && id != "com.codex.xcode-cleanup"
            && id != Bundle.main.bundleIdentifier?.lowercased()
    }

    private func matchesApp(_ candidate: CleanupCandidate, auditURL: URL) -> Bool {
        isDiscoveryCurrent && stagedHistoryError == nil && auditSession?.auditURL == auditURL && offersUninstall(candidate)
            && !preferences.excludes(path: candidate.path)
            && auditSession?.payload.candidates.filter({ $0.id == candidate.id }) == [candidate]
    }

    func reviewUninstall(_ candidate: CleanupCandidate) async {
        guard !isWorking, !isPresentingPrompt, let auditURL = auditSession?.auditURL,
              matchesApp(candidate, auditURL: auditURL) else { return }
        isWorking = true
        let previousStatus = statusMessage
        let checking = AppStrings.checkingAppFiles(candidate.label)
        statusMessage = checking
        defer {
            isWorking = false
            if statusMessage == checking { statusMessage = previousStatus }
        }
        do {
            let bundle = try await uninstaller.review(candidate, excludedPaths: preferences.normalized.excludedPaths)
            guard !isPresentingPrompt, matchesApp(candidate, auditURL: auditURL) else { return }
            guard bundle.id == candidate.id, bundle.path == candidate.path, bundle.bytes == candidate.bytes,
                  bundle.bundleIdentifier == candidate.identifier,
                  Set(bundle.leftovers.map(\.id)).count == bundle.leftovers.count,
                  !bundle.leftovers.contains(where: { preferences.excludes(path: $0.path) }) else {
                showProblem(AppStrings.appChanged)
                return
            }
            presentedUninstall = .init(auditURL: auditURL, candidate: candidate, bundle: bundle)
        } catch { showProblem(error.localizedDescription) }
    }

    func confirmUninstall(_ presented: ReviewedApplication, selectedLeftoverIDs: Set<String> = []) async {
        guard !isWorking, let request = presentedUninstall, request.id == presented.id else { return }
        presentedUninstall = nil
        guard matchesApp(request.candidate, auditURL: request.auditURL) else {
            showProblem(AppStrings.freshScanRequired)
            return
        }
        let allowed = request.bundle.leftovers.filter { !preferences.excludes(path: $0.path) }
        guard selectedLeftoverIDs.isSubset(of: Set(allowed.map(\.id))) else {
            showProblem(AppStrings.unrelatedAppFiles)
            return
        }
        isWorking = true
        uninstallReceipt = nil
        do {
            let outcome = try await uninstaller.moveToTrash(request.bundle, selectedLeftoverIDs: selectedLeftoverIDs)
            uninstallReceipt = .init(name: request.bundle.name, outcome: outcome)
        } catch { showProblem(error.localizedDescription) }
        invalidateAfterAppMove()
        isWorking = false
        storage.refresh()
        resumeCleanupRefresh()
    }
}
