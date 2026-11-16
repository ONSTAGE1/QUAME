import SwiftUI

/// Shown for a workspace whose module has not been built yet. It states plainly
/// what is planned and in which phase; it offers no controls.
struct PlannedWorkspaceView: View {
    let workspace: Workspace

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: workspace.systemImage)
                .font(.system(size: 44, weight: .thin))
                .foregroundStyle(Theme.accent.opacity(0.7))
            Text(workspace.title)
                .font(.system(size: 24, weight: .light))
                .foregroundStyle(Theme.textPrimary)
            if let module = workspace.module {
                Text("Not built yet · planned for Phase \(module.phase)")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Theme.accent)
                Text(module.summary)
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.textSecondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 420)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.background)
    }
}
