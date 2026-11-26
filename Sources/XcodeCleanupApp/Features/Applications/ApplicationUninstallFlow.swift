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
        defer { isWorking = false }
        do {
            let bundle = try await uninstaller.review(candidate)
            guard !isPresentingPrompt, matchesApp(candidate, auditURL: auditURL) else { return }
            guard bundle.id == candidate.id, bundle.path == candidate.path, bundle.bytes == candidate.bytes,
                  bundle.bundleIdentifier == candidate.identifier else {
                showProblem(AppStrings.appChanged)
                return
            }
            presentedUninstall = .init(auditURL: auditURL, candidate: candidate, bundle: bundle)
        } catch { showProblem(error.localizedDescription) }
    }

    func confirmUninstall(_ request: ReviewedApplication) async {
        guard !isWorking, presentedUninstall?.id == request.id else { return }
        presentedUninstall = nil
        guard matchesApp(request.candidate, auditURL: request.auditURL) else {
            showProblem(AppStrings.freshScanRequired)
            return
        }
        isWorking = true
        uninstallMessage = nil
        do {
            try await uninstaller.moveToTrash(request.bundle)
            uninstallMessage = AppStrings.uninstalled(request.bundle.name)
        } catch { showProblem(error.localizedDescription) }
        invalidateAfterAppMove()
        isWorking = false
        storage.refresh()
        resumeCleanupRefresh()
    }
}
