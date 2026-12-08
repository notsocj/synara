import SwiftUI

@main
struct SynaraMobileApp: App {
  @State private var model = AppModel()
  @Environment(\.scenePhase) private var scenePhase

  var body: some Scene {
    WindowGroup {
      RootView()
        .environment(model)
        .preferredColorScheme(.dark)
        .tint(Theme.foreground)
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
    ZStack {
      Theme.background.ignoresSafeArea()
      switch model.status {
      case .unpaired:
        PairView().transition(.opacity)
      case .connecting where model.connection == nil:
        VStack(spacing: 14) {
          ProgressView().tint(Theme.muted)
          Text("Connecting to your Mac…").font(.system(size: 15)).foregroundStyle(Theme.muted)
        }
        .transition(.opacity)
      case .failed(let message) where model.connection == nil:
        UnreachableView(message: message).transition(.opacity)
      default:
        ShellView().transition(.opacity)
      }
    }
    .animation(Theme.quick, value: model.status)
  }
}

private struct UnreachableView: View {
  @Environment(AppModel.self) private var model
  let message: String

  var body: some View {
    VStack(spacing: 22) {
      Image(systemName: "desktopcomputer.trianglebadge.exclamationmark")
        .font(.system(size: 40))
        .foregroundStyle(Theme.muted)
      VStack(spacing: 8) {
        Text("Can't reach your Mac")
          .font(.system(size: 22, weight: .semibold))
          .foregroundStyle(Theme.foreground)
        Text("Check that Tailscale is on here and on the Mac, and that Synara is open.")
          .font(.system(size: 16))
          .foregroundStyle(Theme.muted)
          .multilineTextAlignment(.center)
        Text(message)
          .font(.system(size: 13))
          .foregroundStyle(Theme.faint)
          .multilineTextAlignment(.center)
      }
      VStack(spacing: 10) {
        Button { Task { await model.connect() } } label: {
          Text("Try Again")
            .font(.system(size: 17, weight: .semibold))
            .foregroundStyle(.black)
            .frame(maxWidth: .infinity, minHeight: 52)
            .background(Theme.foreground, in: .capsule)
        }
        Button { model.unpair() } label: {
          Text("Pair Again")
            .font(.system(size: 17, weight: .medium))
            .foregroundStyle(Theme.danger)
            .frame(maxWidth: .infinity, minHeight: 52)
        }
      }
      .buttonStyle(PressableStyle())
    }
    .padding(32)
  }
}
