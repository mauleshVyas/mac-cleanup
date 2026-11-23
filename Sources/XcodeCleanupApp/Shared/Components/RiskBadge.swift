//  RiskBadge.swift
//  Mac Cleanup
//
//  Created by Maulesh Vyas on 23/11/2026.

import SwiftUI
import XcodeCleanupCore

struct RiskBadge: View {
    let risk: CandidateRisk

    var body: some View {
        Text(risk.displayName)
            .font(.caption2.bold())
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .foregroundStyle(color)
            .background(color.opacity(0.13), in: .capsule)
    }

    private var color: Color {
        switch risk {
        case .regenerable: .green
        case .destructive: .orange
        case .preserve: .blue
        }
    }
}
