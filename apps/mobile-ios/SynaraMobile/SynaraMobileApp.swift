import SwiftUI

@main
struct SynaraMobileApp: App {
  @State private var model = AppModel()
  @Environment(\.scenePhase) private var scenePhase

  var body: some Scene {
    WindowGroup {
      RootView()
        .environment(model)
        .task { await model.connect() }
        .onChange(of: scenePhase) { _, phase in
          // iOS drops sockets in the background; reconnect when the app comes back.
          if phase == .active, case .failed = model.status { Task { await model.connect() } }
        }
    }
  }
}

struct RootView: View {
  @Environment(AppModel.self) private var model

  var body: some View {
    switch model.status {
    case .unpaired:
      PairView()
    case .connecting where model.connection == nil:
      ProgressView("Connecting to your Mac…")
    case .failed(let message) where model.connection == nil:
      ContentUnavailableView {
        Label("Can't reach your Mac", systemImage: "desktopcomputer.trianglebadge.exclamationmark")
      } description: {
        Text(message)
        Text("Check that Tailscale is on here and on the Mac, and that Synara is open.")
      } actions: {
        Button("Try Again") { Task { await model.connect() } }
          .buttonStyle(.borderedProminent)
        Button("Pair Again", role: .destructive) { model.unpair() }
      }
    default:
      ProjectsView()
    }
  }
}
