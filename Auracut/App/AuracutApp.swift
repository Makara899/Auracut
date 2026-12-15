import SwiftUI

@main
struct AuracutApp: App {
    @StateObject private var appState = AppState()

    var body: some Scene {
        WindowGroup {
            Group {
                if appState.activeProject != nil {
                    EditorMainView()
                        .environmentObject(appState)
                        .transition(.opacity)
                } else {
                    ProjectDashboardView()
                        .environmentObject(appState)
                        .transition(.opacity)
                }
            }
            .preferredColorScheme(.dark)
            .tint(AuracutTheme.accentCyan)
            .task {
                await appState.refreshProjectSummaries()
            }
        }
    }
}
